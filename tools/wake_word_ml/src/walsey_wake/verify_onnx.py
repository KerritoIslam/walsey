"""ONNX validation, numerical parity and CPU benchmark.

``verify`` must work with only ONNX Runtime installed (no checkpoint, no torch).
When a PyTorch wrapper is passed it additionally compares framework output.
"""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

import numpy as np

from .spec import (
    INPUT_NAME,
    INPUT_SHAPE,
    MODEL_SCHEMA_VERSION,
    OUTPUT_NAME,
    OUTPUT_SHAPE,
)


class VerificationError(RuntimeError):
    """The exported graph is invalid or disagrees with the manifest."""


def _dtype_name(value: Any) -> str:
    return {
        "tensor(float)": "float32",
        "tensor(float16)": "float16",
        "tensor(double)": "float64",
        "tensor(int64)": "int64",
        "tensor(int32)": "int32",
    }.get(str(value), str(value))


def verify_model(
    model_path: Path,
    *,
    torch_model: Any | None = None,
    manifest: dict[str, Any] | None = None,
    samples: int = 24,
    benchmark_runs: int = 20,
) -> dict[str, Any]:
    import onnx
    import onnxruntime as ort

    path = Path(model_path)
    if not path.is_file():
        raise VerificationError(f"no model at {path}")

    model = onnx.load(str(path))
    onnx.checker.check_model(model)

    session = ort.InferenceSession(
        str(path), providers=["CPUExecutionProvider"]
    )
    inputs = session.get_inputs()
    outputs = session.get_outputs()
    if len(inputs) != 1 or len(outputs) != 1:
        raise VerificationError(
            f"expected one input and one output, got {len(inputs)} and {len(outputs)}"
        )
    input_meta = inputs[0]
    output_meta = outputs[0]
    if input_meta.name != INPUT_NAME:
        raise VerificationError(
            f"input name {input_meta.name!r} != {INPUT_NAME!r}"
        )
    if output_meta.name != OUTPUT_NAME:
        raise VerificationError(
            f"output name {output_meta.name!r} != {OUTPUT_NAME!r}"
        )
    if tuple(input_meta.shape) != tuple(INPUT_SHAPE):
        raise VerificationError(
            f"input shape {input_meta.shape} != {list(INPUT_SHAPE)}"
        )
    if tuple(output_meta.shape) != tuple(OUTPUT_SHAPE):
        raise VerificationError(
            f"output shape {output_meta.shape} != {list(OUTPUT_SHAPE)}"
        )
    if _dtype_name(input_meta.type) != "float32":
        raise VerificationError(f"input dtype {input_meta.type} is not float32")
    if _dtype_name(output_meta.type) != "float32":
        raise VerificationError(f"output dtype {output_meta.type} is not float32")

    rng = np.random.default_rng(1234)
    probe = rng.standard_normal(INPUT_SHAPE, dtype=np.float32)
    first = session.run([OUTPUT_NAME], {INPUT_NAME: probe})[0]
    second = session.run([OUTPUT_NAME], {INPUT_NAME: probe})[0]
    if not np.array_equal(first, second):
        raise VerificationError("repeated inference is not deterministic")
    if not np.isfinite(first).all():
        raise VerificationError("output contains NaN or infinity")
    if float(first.min()) < 0.0 or float(first.max()) > 1.0:
        raise VerificationError("output is not a probability in 0..1")

    parity: dict[str, Any] = {"checked": False}
    if torch_model is not None:
        import torch

        with torch.no_grad():
            expected = torch_model(torch.from_numpy(probe)).numpy()
        difference = float(np.max(np.abs(first - expected)))
        parity = {
            "checked": True,
            "maxAbsoluteDifference": difference,
            "tolerance": 1e-5,
            "passed": difference <= 1e-5,
        }
        if not parity["passed"]:
            raise VerificationError(
                f"PyTorch/ONNX parity failed: max |diff| = {difference}"
            )

    started = time.perf_counter()
    for _ in range(benchmark_runs):
        session.run([OUTPUT_NAME], {INPUT_NAME: probe})
    elapsed = time.perf_counter() - started
    latency_ms = elapsed / benchmark_runs * 1000.0

    verification: dict[str, Any] = {
        "schemaVersion": MODEL_SCHEMA_VERSION,
        "verifiedAtUtc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "onnxChecker": "passed",
        "input": {
            "name": input_meta.name,
            "shape": list(input_meta.shape),
            "dtype": _dtype_name(input_meta.type),
        },
        "output": {
            "name": output_meta.name,
            "shape": list(output_meta.shape),
            "dtype": _dtype_name(output_meta.type),
        },
        "deterministic": True,
        "parity": parity,
        "cpuLatencyMs": round(latency_ms, 3),
        "benchmarkRuns": benchmark_runs,
        "onnxruntime": ort.__version__,
    }
    if manifest is not None:
        from .dataset import sha256_file

        if manifest.get("sha256") and manifest["sha256"] != sha256_file(path):
            raise VerificationError("model SHA-256 does not match the manifest")
        if int(manifest.get("sizeBytes", path.stat().st_size)) != path.stat().st_size:
            raise VerificationError("model size does not match the manifest")
    return verification


def verify_file(model_path: Path, *, manifest_path: Path | None = None) -> dict[str, Any]:
    manifest = None
    if manifest_path is not None:
        manifest = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
    return verify_model(model_path, manifest=manifest)
