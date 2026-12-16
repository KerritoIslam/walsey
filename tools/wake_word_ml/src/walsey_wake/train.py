"""Train the Walsey DS-CNN, then export and verify ONNX.

The run refuses a dataset that is not training-ready unless ``--smoke`` is used.
The test split is only touched after the epoch loop finishes; it is never used
for threshold selection.
"""

from __future__ import annotations

import json
import math
import platform
import random
import sys
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

import numpy as np

from .dataset import Dataset, Sample, load_manifest, sha256_file, utc_now
from .features import (
    HOP_SAMPLES,
    SAMPLE_RATE,
    WINDOW_SAMPLES,
    augment_waveform,
    log_mel_window,
    read_wav,
)
from .splits import (
    Split,
    assert_held_out_has_negatives,
    assert_held_out_has_positives,
    split_samples,
)
from .validate import validate_dataset

try:
    import torch
    from torch import nn
    from torch.utils.data import DataLoader, Dataset as TorchDataset
except ImportError as error:  # pragma: no cover - CLI explains this
    raise ImportError(
        "PyTorch is not installed. Run:\n"
        "  py -3.13 -m pip install -e \"tools/wake_word_ml[train]\""
    ) from error

from .model import ExportWrapper, WakeDSCNN, parameter_count

NEGATIVE_WINDOW_HOP = 6_400  # 0.4 s
MAX_NEGATIVE_WINDOWS_PER_FILE = 24


@dataclass(frozen=True)
class TrainConfig:
    epochs: int = 40
    batch_size: int = 16
    learning_rate: float = 1e-3
    weight_decay: float = 1e-4
    dropout: float = 0.2
    patience: int = 8
    seed: int = 1337
    validation_fraction: float = 0.15
    test_fraction: float = 0.15
    augment: bool = True
    smoke: bool = False
    allow_single_session: bool = False


@dataclass(frozen=True)
class Item:
    sample_id: str
    label: int
    waveform: np.ndarray
    start: int | None
    training: bool


def _seed_everything(seed: int) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    torch.use_deterministic_algorithms(True, warn_only=True)


def _center_window(samples: np.ndarray) -> np.ndarray:
    values = np.asarray(samples, dtype=np.float32)
    if values.size >= WINDOW_SAMPLES:
        start = (values.size - WINDOW_SAMPLES) // 2
        return values[start : start + WINDOW_SAMPLES]
    missing = WINDOW_SAMPLES - values.size
    return np.pad(values, (missing // 2, missing - missing // 2))


def _build_items(dataset: Dataset, split: Split) -> dict[str, list[Item]]:
    by_id = {sample.id: sample for sample in dataset.samples}
    training_ids = set(split.train)
    items: dict[str, list[Item]] = {"train": [], "validation": [], "test": []}
    for name, ids in (
        ("train", split.train),
        ("validation", split.validation),
        ("test", split.test),
    ):
        for sample_id in ids:
            sample = by_id[sample_id]
            waveform = read_wav(dataset.path_for(sample))
            label = 1 if sample.label == "positive" else 0
            if label == 1:
                items[name].append(
                    Item(sample_id, 1, waveform, None, name == "train")
                )
                continue
            if waveform.size <= WINDOW_SAMPLES:
                starts: Iterable[int] = [0]
            else:
                starts = range(
                    0,
                    waveform.size - WINDOW_SAMPLES + 1,
                    NEGATIVE_WINDOW_HOP,
                )
            for index, start in enumerate(starts):
                if index >= MAX_NEGATIVE_WINDOWS_PER_FILE:
                    break
                items[name].append(
                    Item(sample_id, 0, waveform, int(start), name == "train")
                )
    return items


class WakeTorchDataset(TorchDataset):
    def __init__(
        self,
        items: list[Item],
        *,
        augment: bool,
        noise_beds: list[np.ndarray],
        seed: int,
    ):
        self._items = items
        self._augment = augment
        self._noise_beds = noise_beds
        self._seed = seed
        self._epoch = 0

    def set_epoch(self, epoch: int) -> None:
        self._epoch = epoch

    def __len__(self) -> int:
        return len(self._items)

    def __getitem__(self, index: int) -> tuple[torch.Tensor, torch.Tensor]:
        item = self._items[index]
        rng = np.random.default_rng(self._seed + self._epoch * 100_003 + index)
        if item.start is None:
            waveform = _center_window(item.waveform)
            if item.training and self._augment:
                noise = None
                if self._noise_beds and rng.random() < 0.6:
                    noise = self._noise_beds[
                        int(rng.integers(0, len(self._noise_beds)))
                    ]
                waveform = augment_waveform(waveform, rng, noise=noise)
                waveform = _center_window(waveform)
        else:
            start = item.start
            if item.training and self._augment:
                jitter = int(rng.integers(-HOP_SAMPLES, HOP_SAMPLES + 1))
                start = max(0, min(item.waveform.size - 1, start + jitter))
            waveform = item.waveform[start : start + WINDOW_SAMPLES]
            if waveform.size < WINDOW_SAMPLES:
                waveform = np.pad(waveform, (0, WINDOW_SAMPLES - waveform.size))
            if item.training and self._augment:
                waveform = augment_waveform(waveform, rng, noise=None)
                waveform = waveform[:WINDOW_SAMPLES]
                if waveform.size < WINDOW_SAMPLES:
                    waveform = np.pad(
                        waveform, (0, WINDOW_SAMPLES - waveform.size)
                    )
        features = log_mel_window(waveform)
        tensor = torch.from_numpy(features).unsqueeze(0)
        return tensor, torch.tensor([float(item.label)], dtype=torch.float32)


def _evaluate_loss(
    model: nn.Module,
    loader: DataLoader,
    criterion: nn.Module,
    device: torch.device,
) -> tuple[float, np.ndarray, np.ndarray]:
    model.eval()
    losses: list[float] = []
    scores: list[float] = []
    labels: list[float] = []
    with torch.no_grad():
        for features, targets in loader:
            features = features.to(device)
            targets = targets.to(device)
            logits = model(features)
            losses.append(float(criterion(logits, targets).item()))
            scores.extend(torch.sigmoid(logits).flatten().cpu().numpy().tolist())
            labels.extend(targets.flatten().cpu().numpy().tolist())
    return (
        float(np.mean(losses)) if losses else float("nan"),
        np.asarray(scores, dtype=np.float64),
        np.asarray(labels, dtype=np.float64),
    )


def _roc_auc(scores: np.ndarray, labels: np.ndarray) -> float:
    positives = scores[labels >= 0.5]
    negatives = scores[labels < 0.5]
    if positives.size == 0 or negatives.size == 0:
        return float("nan")
    comparisons = positives[:, None] - negatives[None, :]
    wins = float(np.sum(comparisons > 0))
    ties = float(np.sum(comparisons == 0))
    return (wins + 0.5 * ties) / (positives.size * negatives.size)


def _best_threshold(scores: np.ndarray, labels: np.ndarray) -> float:
    """Choose a threshold on validation only (max TPR under 1% FPR)."""

    negatives = np.sort(scores[labels < 0.5])
    if negatives.size == 0:
        return 0.5
    allowed = max(1, int(math.floor(0.01 * negatives.size)))
    cutoff = negatives[-allowed] if allowed <= negatives.size else negatives[-1]
    return float(min(0.999, max(0.01, cutoff + 1e-6)))


def _metrics(scores: np.ndarray, labels: np.ndarray, threshold: float) -> dict[str, Any]:
    predicted = scores >= threshold
    positives = labels >= 0.5
    negatives = ~positives
    tp = int(np.sum(predicted & positives))
    fn = int(np.sum(~predicted & positives))
    fp = int(np.sum(predicted & negatives))
    tn = int(np.sum(~predicted & negatives))
    return {
        "threshold": round(float(threshold), 6),
        "truePositives": tp,
        "falseNegatives": fn,
        "falsePositives": fp,
        "trueNegatives": tn,
        "detectionRate": round(tp / max(1, tp + fn), 4),
        "falseRejectionRate": round(fn / max(1, tp + fn), 4),
        "falseAcceptanceRate": round(fp / max(1, fp + tn), 4),
        "rocAuc": round(float(_roc_auc(scores, labels)), 6),
    }


def _synthetic_dataset(root: Path) -> Path:
    """Build a tiny, clearly synthetic dataset for ``--smoke`` only."""

    import wave

    root.mkdir(parents=True, exist_ok=True)
    (root / "metadata").mkdir(parents=True, exist_ok=True)
    for folder in ("positive", "negative"):
        (root / folder).mkdir(parents=True, exist_ok=True)
    samples: list[dict[str, Any]] = []
    rng = np.random.default_rng(7)
    rate = SAMPLE_RATE

    def write_pcm(path: Path, values: np.ndarray) -> tuple[int, str]:
        pcm = np.clip(values * 32767.0, -32768, 32767).astype("<i2").tobytes()
        with wave.open(str(path), "wb") as handle:
            handle.setnchannels(1)
            handle.setsampwidth(2)
            handle.setframerate(rate)
            handle.writeframes(pcm)
        import hashlib

        return len(pcm) // 2, hashlib.sha256(path.read_bytes()).hexdigest()

    def tone(duration: float, frequency: float, noise: float) -> np.ndarray:
        t = np.arange(int(rate * duration), dtype=np.float32) / rate
        envelope = np.minimum(1.0, np.minimum(t * 20, (duration - t) * 20))
        signal = 0.35 * np.sin(2 * math.pi * frequency * t) * envelope
        return (signal + noise * rng.standard_normal(t.size)).astype(np.float32)

    for index in range(12):
        session = f"session_{index % 3}"
        duration = 0.7 + 0.05 * (index % 4)
        values = tone(duration, 180.0 + 7 * index, 0.01)
        path = root / "positive" / f"positive_{index:04d}.wav"
        frames, digest = write_pcm(path, values)
        samples.append(
            {
                "id": f"positive_{index:04d}",
                "label": "positive",
                "file": f"positive/positive_{index:04d}.wav",
                "accepted": True,
                "recordedAtUtc": f"2026-01-0{index % 9 + 1}T10:00:00Z",
                "sessionId": session,
                "durationSeconds": round(frames / rate, 4),
                "sampleRate": rate,
                "channels": 1,
                "bitsPerSample": 16,
                "frames": frames,
                "sha256": digest,
                "rejectionReasons": [],
                "tags": [],
                "quality": {},
                "source": "synthetic-smoke",
            }
        )
    for index in range(24):
        duration = 2.0 + 0.1 * (index % 5)
        values = tone(duration, 90.0 + 5 * index, 0.05)
        path = root / "negative" / f"negative_{index:04d}.wav"
        frames, digest = write_pcm(path, values)
        samples.append(
            {
                "id": f"negative_{index:04d}",
                "label": "negative",
                "file": f"negative/negative_{index:04d}.wav",
                "accepted": True,
                "recordedAtUtc": f"2026-01-0{index % 9 + 1}T11:00:00Z",
                "sessionId": f"session_{index % 3}",
                "durationSeconds": round(frames / rate, 4),
                "sampleRate": rate,
                "channels": 1,
                "bitsPerSample": 16,
                "frames": frames,
                "sha256": digest,
                "rejectionReasons": [],
                "tags": ["confusable"] if index < 6 else [],
                "quality": {},
                "source": "synthetic-smoke",
            }
        )
    manifest = {
        "schemaVersion": 1,
        "datasetId": "synthetic-smoke",
        "createdAtUtc": utc_now(),
        "updatedAtUtc": utc_now(),
        "capture": {"sampleRate": rate, "channels": 1, "format": "pcm16-wav"},
        "samples": samples,
    }
    (root / "metadata" / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    return root


def train(
    dataset_root: Path,
    output_root: Path,
    *,
    config: TrainConfig | None = None,
    readiness_policy: dict[str, Any] | None = None,
) -> dict[str, Any]:
    config = config or TrainConfig()
    _seed_everything(config.seed)
    device = torch.device("cpu")

    if config.smoke:
        dataset_root = _synthetic_dataset(Path(output_root) / "synthetic-dataset")

    report = validate_dataset(dataset_root, policy=readiness_policy)
    if not config.smoke and not report["status"]["trainingReady"]:
        reasons = "; ".join(report["blockingReasons"]) or "dataset is not ready"
        raise ValueError(f"dataset is not training-ready: {reasons}")

    dataset = load_manifest(dataset_root)
    split = split_samples(
        dataset.samples,
        seed=config.seed,
        validation_fraction=config.validation_fraction,
        test_fraction=config.test_fraction,
        allow_single_session=config.allow_single_session or config.smoke,
    )
    assert_held_out_has_positives(split, dataset.samples)
    assert_held_out_has_negatives(
        split, dataset.samples, required=not config.smoke
    )

    items = _build_items(dataset, split)
    training_ids = set(split.train)
    noise_beds = [
        read_wav(dataset.path_for(sample))
        for sample in dataset.accepted_negatives
        if sample.label == "noise" and sample.id in training_ids
    ]

    train_dataset = WakeTorchDataset(
        items["train"],
        augment=config.augment and not config.smoke,
        noise_beds=noise_beds,
        seed=config.seed,
    )
    validation_dataset = WakeTorchDataset(
        items["validation"],
        augment=False,
        noise_beds=[],
        seed=config.seed,
    )
    test_dataset = WakeTorchDataset(
        items["test"],
        augment=False,
        noise_beds=[],
        seed=config.seed,
    )

    train_loader = DataLoader(
        train_dataset, batch_size=config.batch_size, shuffle=True, num_workers=0
    )
    validation_loader = DataLoader(
        validation_dataset, batch_size=config.batch_size, shuffle=False, num_workers=0
    )
    test_loader = DataLoader(
        test_dataset, batch_size=config.batch_size, shuffle=False, num_workers=0
    )

    model = WakeDSCNN(dropout=config.dropout).to(device)
    positives = sum(1 for item in items["train"] if item.label == 1)
    negatives = max(1, len(items["train"]) - positives)
    pos_weight = torch.tensor([negatives / max(1, positives)], device=device)
    criterion = nn.BCEWithLogitsLoss(pos_weight=pos_weight)
    optimizer = torch.optim.AdamW(
        model.parameters(),
        lr=config.learning_rate,
        weight_decay=config.weight_decay,
    )
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(
        optimizer, T_max=max(1, config.epochs)
    )

    run_id = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    run_directory = Path(output_root) / "runs" / run_id
    run_directory.mkdir(parents=True, exist_ok=True)

    history: list[dict[str, Any]] = []
    best_loss = float("inf")
    best_epoch = 0
    stale = 0
    best_path = run_directory / "best.pt"

    for epoch in range(1, config.epochs + 1):
        train_dataset.set_epoch(epoch)
        model.train()
        epoch_losses: list[float] = []
        started = time.perf_counter()
        for features, targets in train_loader:
            features = features.to(device)
            targets = targets.to(device)
            optimizer.zero_grad(set_to_none=True)
            logits = model(features)
            loss = criterion(logits, targets)
            loss.backward()
            optimizer.step()
            epoch_losses.append(float(loss.item()))
        scheduler.step()

        validation_loss, validation_scores, validation_labels = _evaluate_loss(
            model, validation_loader, criterion, device
        )
        auc = _roc_auc(validation_scores, validation_labels)
        history.append(
            {
                "epoch": epoch,
                "trainLoss": round(float(np.mean(epoch_losses)), 6),
                "validationLoss": round(validation_loss, 6),
                "validationAuc": round(float(auc), 6),
                "seconds": round(time.perf_counter() - started, 3),
            }
        )
        print(
            f"epoch {epoch:03d}  train {np.mean(epoch_losses):.4f}  "
            f"val {validation_loss:.4f}  auc {auc:.4f}"
        )

        improved = validation_loss < best_loss - 1e-4
        if improved:
            best_loss = validation_loss
            best_epoch = epoch
            stale = 0
            torch.save(
                {
                    "state_dict": model.state_dict(),
                    "config": asdict(config),
                    "epoch": epoch,
                },
                best_path,
            )
        else:
            stale += 1
            if stale >= config.patience:
                print(f"early stop at epoch {epoch}")
                break

    checkpoint = torch.load(best_path, map_location=device, weights_only=False)
    model.load_state_dict(checkpoint["state_dict"])
    model.eval()

    _, validation_scores, validation_labels = _evaluate_loss(
        model, validation_loader, criterion, device
    )
    threshold = _best_threshold(validation_scores, validation_labels)
    _, test_scores, test_labels = _evaluate_loss(
        model, test_loader, criterion, device
    )
    test_metrics = _metrics(test_scores, test_labels, threshold)
    validation_metrics = _metrics(validation_scores, validation_labels, threshold)

    negative_seconds = float(
        sum(
            WINDOW_SAMPLES / SAMPLE_RATE
            for item in items["test"]
            if item.label == 0
        )
    )
    false_activations = (
        test_metrics["falsePositives"] / negative_seconds * 3600
        if negative_seconds > 0
        else None
    )

    training_report: dict[str, Any] = {
        "schemaVersion": 1,
        "runId": run_id,
        "createdAtUtc": utc_now(),
        "config": asdict(config),
        "dataset": {
            "path": dataset_root.as_posix(),
            "datasetId": dataset.manifest.get("datasetId"),
            "manifestSha256": sha256_file(
                dataset_root / "metadata" / "manifest.json"
            ),
            "positives": len(dataset.accepted_positives),
            "negatives": len(dataset.accepted_negatives),
            "sessions": len({sample.session_id or sample.id for sample in dataset.samples}),
        },
        "split": split.to_dict(),
        "items": {name: len(value) for name, value in items.items()},
        "model": {
            "architecture": "dscnn-logmel-v1",
            "parameters": parameter_count(model),
        },
        "training": {
            "epochsRun": len(history),
            "bestEpoch": best_epoch,
            "bestValidationLoss": round(best_loss, 6),
            "history": history,
        },
        "validation": validation_metrics,
        "test": test_metrics,
        "falseActivationsPerHour": (
            round(float(false_activations), 4)
            if false_activations is not None
            else None
        ),
        "testNegativeSeconds": round(negative_seconds, 2),
        "environment": {
            "python": sys.version.split()[0],
            "platform": platform.platform(),
            "torch": torch.__version__,
            "numpy": np.__version__,
        },
        "notes": [
            "Personal single-speaker dataset unless other speakers were added.",
            "The test split was held out by session and was not used for tuning.",
            "Augmentation was applied to the training split only.",
        ],
    }
    (run_directory / "training_report.json").write_text(
        json.dumps(training_report, indent=2) + "\n", encoding="utf-8"
    )
    (run_directory / "splits.json").write_text(
        json.dumps(split.to_dict(), indent=2) + "\n", encoding="utf-8"
    )

    from .export_onnx import export_run

    export_info = export_run(run_directory, dataset_root=dataset_root)
    training_report["export"] = export_info
    (run_directory / "training_report.json").write_text(
        json.dumps(training_report, indent=2) + "\n", encoding="utf-8"
    )
    print(f"run: {run_directory}")
    print(f"model: {export_info['modelPath']}")
    print(f"test detection rate: {test_metrics['detectionRate']}")
    print(f"test false acceptance rate: {test_metrics['falseAcceptanceRate']}")
    return training_report
