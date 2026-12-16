from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import pytest

from walsey_wake.spec import INPUT_NAME, INPUT_SHAPE, OUTPUT_NAME

onnx = pytest.importorskip("onnx")
ort = pytest.importorskip("onnxruntime")


def _tiny_model(path: Path) -> None:
    from onnx import TensorProto, helper

    node = helper.make_node("GlobalAveragePool", ["input"], ["pooled"])
    flatten = helper.make_node("Flatten", ["pooled"], ["flat"], axis=1)
    weight = helper.make_tensor(
        "weight",
        TensorProto.FLOAT,
        [1],
        [0.0],
    )
    bias = helper.make_tensor("bias", TensorProto.FLOAT, [1], [0.0])
    matmul = helper.make_node("MatMul", ["flat", "weight"], ["logit"])
    add = helper.make_node("Add", ["logit", "bias"], ["logit2"])
    sigmoid = helper.make_node("Sigmoid", ["logit2"], ["prob"])
    graph = helper.make_graph(
        [node, flatten, matmul, add, sigmoid],
        "tiny-wake",
        [helper.make_tensor_value_info(INPUT_NAME, TensorProto.FLOAT, INPUT_SHAPE)],
        [helper.make_tensor_value_info(OUTPUT_NAME, TensorProto.FLOAT, [1, 1])],
        [weight, bias],
    )
    model = helper.make_model(
        graph,
        opset_imports=[helper.make_opsetid("", 17)],
        producer_name="walsey-test",
    )
    onnx.save(model, str(path))


def test_verify_accepts_a_matching_graph(tmp_path: Path) -> None:
    from walsey_wake.verify_onnx import verify_model

    path = tmp_path / "model.onnx"
    _tiny_model(path)
    report = verify_model(path)
    assert report["onnxChecker"] == "passed"
    assert report["input"]["shape"] == list(INPUT_SHAPE)
    assert report["output"]["shape"] == [1, 1]
    assert report["deterministic"] is True
    assert report["parity"]["checked"] is False
    assert report["cpuLatencyMs"] >= 0.0


def test_verify_rejects_a_wrong_shape(tmp_path: Path) -> None:
    from onnx import TensorProto, helper

    from walsey_wake.verify_onnx import VerificationError, verify_model

    graph = helper.make_graph(
        [helper.make_node("Identity", ["input"], ["prob"])],
        "wrong",
        [helper.make_tensor_value_info("input", TensorProto.FLOAT, [1, 1, 32, 32])],
        [helper.make_tensor_value_info("prob", TensorProto.FLOAT, [1, 1])],
    )
    model = helper.make_model(
        graph, opset_imports=[helper.make_opsetid("", 17)]
    )
    path = tmp_path / "wrong.onnx"
    onnx.save(model, str(path))
    with pytest.raises(VerificationError, match="shape"):
        verify_model(path)


def test_manifest_digest_mismatch_is_rejected(tmp_path: Path) -> None:
    from walsey_wake.verify_onnx import VerificationError, verify_model

    path = tmp_path / "model.onnx"
    _tiny_model(path)
    with pytest.raises(VerificationError, match="SHA-256"):
        verify_model(path, manifest={"sha256": "0" * 64})
