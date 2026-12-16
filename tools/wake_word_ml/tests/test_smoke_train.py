from __future__ import annotations

from pathlib import Path

import pytest

torch = pytest.importorskip("torch")
pytest.importorskip("onnx")
pytest.importorskip("onnxruntime")

from walsey_wake.train import TrainConfig, train  # noqa: E402


def test_smoke_training_exports_a_verified_model(tmp_path: Path) -> None:
    report = train(
        tmp_path / "unused",
        tmp_path / "out",
        config=TrainConfig(
            epochs=2,
            batch_size=4,
            patience=2,
            smoke=True,
            augment=False,
        ),
    )
    assert report["test"]["threshold"] > 0
    assert report["export"]["verification"]["onnxChecker"] == "passed"
    assert report["export"]["verification"]["parity"]["checked"] is True
    assert Path(report["export"]["modelPath"]).is_file()
    assert Path(report["export"]["manifestPath"]).is_file()
