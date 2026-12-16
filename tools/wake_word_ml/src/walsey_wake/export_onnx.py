"""Export the trained DS-CNN to ONNX and write the runtime model manifest."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from .dataset import sha256_file, utc_now
from .spec import (
    DEFAULT_SPEC,
    HOP_SAMPLES,
    INPUT_DTYPE,
    INPUT_NAME,
    INPUT_SHAPE,
    MODEL_SCHEMA_VERSION,
    OUTPUT_DTYPE,
    OUTPUT_NAME,
    OUTPUT_SHAPE,
    SAMPLE_RATE,
    WINDOW_SAMPLES,
)

MODEL_ID = "walsey-wake-dscnn-v1"
MODEL_FILE = "model.onnx"
MANIFEST_FILE = "model.json"


class ExportError(RuntimeError):
    """The checkpoint cannot be exported or verified."""


def export_run(
    run_directory: Path,
    *,
    dataset_root: Path | None = None,
    threshold: float | None = None,
    required_consecutive_frames: int = 2,
) -> dict[str, Any]:
    import torch

    from .model import ExportWrapper, WakeDSCNN
    from .verify_onnx import verify_model

    run_directory = Path(run_directory)
    checkpoint_path = run_directory / "best.pt"
    if not checkpoint_path.is_file():
        raise ExportError(f"no checkpoint at {checkpoint_path}")
    report_path = run_directory / "training_report.json"
    report: dict[str, Any] = {}
    if report_path.is_file():
        report = json.loads(report_path.read_text(encoding="utf-8"))

    checkpoint = torch.load(
        checkpoint_path, map_location="cpu", weights_only=False
    )
    model = WakeDSCNN(dropout=0.0)
    model.load_state_dict(checkpoint["state_dict"])
    model.eval()
    wrapper = ExportWrapper(model).eval()

    run_model = run_directory / MODEL_FILE
    dummy = torch.zeros(*INPUT_SHAPE, dtype=torch.float32)
    try:
        torch.onnx.export(
            wrapper,
            dummy,
            run_model,
            input_names=[INPUT_NAME],
            output_names=[OUTPUT_NAME],
            opset_version=17,
            do_constant_folding=True,
            dynamic_axes=None,
            dynamo=False,
        )
    except TypeError:  # older torch without the dynamo switch
        torch.onnx.export(
            wrapper,
            dummy,
            run_model,
            input_names=[INPUT_NAME],
            output_names=[OUTPUT_NAME],
            opset_version=17,
            do_constant_folding=True,
            dynamic_axes=None,
        )

    chosen_threshold = float(
        threshold
        if threshold is not None
        else report.get("validation", {}).get("threshold", 0.5)
    )
    dataset_info = report.get("dataset", {})
    metrics = {
        "validation": report.get("validation"),
        "test": report.get("test"),
        "falseActivationsPerHour": report.get("falseActivationsPerHour"),
        "testNegativeSeconds": report.get("testNegativeSeconds"),
    }
    manifest: dict[str, Any] = {
        "schemaVersion": MODEL_SCHEMA_VERSION,
        "id": MODEL_ID,
        "createdAtUtc": utc_now(),
        "featureSpec": DEFAULT_SPEC.version,
        "feature": DEFAULT_SPEC.to_dict(),
        "sampleRate": SAMPLE_RATE,
        "frameSamples": HOP_SAMPLES,
        "windowSamples": WINDOW_SAMPLES,
        "inputName": INPUT_NAME,
        "inputShape": list(INPUT_SHAPE),
        "inputDtype": INPUT_DTYPE,
        "outputName": OUTPUT_NAME,
        "outputShape": list(OUTPUT_SHAPE),
        "outputDtype": OUTPUT_DTYPE,
        "threshold": round(chosen_threshold, 6),
        "requiredConsecutiveFrames": int(required_consecutive_frames),
        "modelFile": MODEL_FILE,
        "sha256": sha256_file(run_model),
        "sizeBytes": run_model.stat().st_size,
        "metrics": metrics,
        "dataset": {
            "positives": dataset_info.get("positives"),
            "negatives": dataset_info.get("negatives"),
            "sessions": dataset_info.get("sessions"),
            "speaker": "single",
            "note": "Personal single-speaker dataset; not speaker-independent.",
        },
        "trainingRun": report.get("runId"),
    }
    run_manifest = run_directory / MANIFEST_FILE
    run_manifest.write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )

    verification = verify_model(run_model, torch_model=wrapper, manifest=manifest)
    manifest["verification"] = verification
    run_manifest.write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )

    exported_directory = (
        Path(dataset_root) / "models" / "exported"
        if dataset_root is not None
        else run_directory / "exported"
    )
    exported_directory.mkdir(parents=True, exist_ok=True)
    exported_model = exported_directory / MODEL_FILE
    exported_manifest = exported_directory / MANIFEST_FILE
    exported_model.write_bytes(run_model.read_bytes())
    exported_manifest.write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )

    return {
        "modelPath": exported_model.as_posix(),
        "manifestPath": exported_manifest.as_posix(),
        "sha256": manifest["sha256"],
        "sizeBytes": manifest["sizeBytes"],
        "threshold": manifest["threshold"],
        "verification": verification,
    }


def export_directory(model_directory: Path) -> dict[str, Any]:
    """Export an already-exported run directory to itself (idempotent)."""

    directory = Path(model_directory)
    manifest_path = directory / MANIFEST_FILE
    if not manifest_path.is_file():
        raise ExportError(f"no model manifest at {manifest_path}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    model_path = directory / manifest.get("modelFile", MODEL_FILE)
    if not model_path.is_file():
        raise ExportError(f"no model file at {model_path}")
    verification = verify_model(model_path, manifest=manifest)
    manifest["verification"] = verification
    manifest_path.write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    return {
        "modelPath": model_path.as_posix(),
        "manifestPath": manifest_path.as_posix(),
        "verification": verification,
    }
