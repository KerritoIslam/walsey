"""Evaluate a trained run on its held-out test split."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import numpy as np

from .dataset import load_manifest, utc_now
from .features import WINDOW_SAMPLES
from .splits import Split


class EvaluationError(RuntimeError):
    """The run is missing a checkpoint, split or dataset."""


def evaluate_run(run_directory: Path) -> dict[str, Any]:
    import torch

    from .train import (
        TrainConfig,
        WakeTorchDataset,
        _build_items,
        _evaluate_loss,
        _metrics,
        _best_threshold,
        _seed_everything,
    )
    from .model import WakeDSCNN

    run_directory = Path(run_directory)
    report_path = run_directory / "training_report.json"
    checkpoint_path = run_directory / "best.pt"
    splits_path = run_directory / "splits.json"
    for path in (report_path, checkpoint_path, splits_path):
        if not path.is_file():
            raise EvaluationError(f"missing {path}")

    training_report = json.loads(report_path.read_text(encoding="utf-8"))
    dataset_root = Path(training_report["dataset"]["path"])
    if not dataset_root.is_dir():
        raise EvaluationError(f"dataset no longer exists at {dataset_root}")
    dataset = load_manifest(dataset_root)

    split_data = json.loads(splits_path.read_text(encoding="utf-8"))
    split = Split(
        train=tuple(split_data["train"]),
        validation=tuple(split_data["validation"]),
        test=tuple(split_data["test"]),
    )
    config_data = training_report.get("config", {})
    config = TrainConfig(**config_data)
    _seed_everything(config.seed)

    items = _build_items(dataset, split)
    validation_dataset = WakeTorchDataset(
        items["validation"], augment=False, noise_beds=[], seed=config.seed
    )
    test_dataset = WakeTorchDataset(
        items["test"], augment=False, noise_beds=[], seed=config.seed
    )
    from torch.utils.data import DataLoader

    validation_loader = DataLoader(
        validation_dataset, batch_size=config.batch_size, shuffle=False
    )
    test_loader = DataLoader(
        test_dataset, batch_size=config.batch_size, shuffle=False
    )

    checkpoint = torch.load(
        checkpoint_path, map_location="cpu", weights_only=False
    )
    model = WakeDSCNN(dropout=0.0)
    model.load_state_dict(checkpoint["state_dict"])
    model.eval()

    positives = sum(1 for item in items["train"] if item.label == 1)
    negatives = max(1, len(items["train"]) - positives)
    criterion = torch.nn.BCEWithLogitsLoss(
        pos_weight=torch.tensor([negatives / max(1, positives)])
    )
    _, validation_scores, validation_labels = _evaluate_loss(
        model, validation_loader, criterion, torch.device("cpu")
    )
    threshold = _best_threshold(validation_scores, validation_labels)
    _, test_scores, test_labels = _evaluate_loss(
        model, test_loader, criterion, torch.device("cpu")
    )
    metrics = _metrics(test_scores, test_labels, threshold)

    by_id = {sample.id: sample for sample in dataset.samples}
    negative_seconds = 0.0
    for sample_id in split.test:
        sample = by_id[sample_id]
        if sample.label in ("negative", "noise"):
            negative_seconds += sample.frames / sample.sample_rate
    metrics["testNegativeSeconds"] = round(negative_seconds, 2)
    metrics["falseActivationsPerHour"] = (
        round(metrics["falsePositives"] / negative_seconds * 3600, 4)
        if negative_seconds > 0
        else None
    )
    metrics["positivesInTest"] = int(
        sum(1 for sample_id in split.test if by_id[sample_id].label == "positive")
    )
    metrics["negativesInTest"] = int(
        sum(
            1
            for sample_id in split.test
            if by_id[sample_id].label in ("negative", "noise")
        )
    )

    evaluation = {
        "schemaVersion": 1,
        "evaluatedAtUtc": utc_now(),
        "runId": training_report.get("runId"),
        "thresholdSource": "validation split only",
        "metrics": metrics,
        "note": (
            "Single-speaker dataset unless other speakers were added; do not "
            "read this as speaker-independent accuracy."
        ),
    }
    (run_directory / "evaluation.json").write_text(
        json.dumps(evaluation, indent=2) + "\n", encoding="utf-8"
    )
    return evaluation
