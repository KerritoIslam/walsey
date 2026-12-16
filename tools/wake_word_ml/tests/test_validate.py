from __future__ import annotations

import json
from pathlib import Path

import numpy as np

from support import make_dataset, relaxed_policy, tone, write_wav
from walsey_wake.validate import render_text, validate_dataset


def test_relaxed_synthetic_dataset_is_training_ready(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert report["status"]["collectionComplete"] is True
    assert report["status"]["structurallyValid"] is True
    assert report["status"]["sufficientlyDiverse"] is True
    assert report["status"]["trainingReady"] is True, report["blockingReasons"]
    assert report["counts"]["positiveAccepted"] == 6
    assert report["counts"]["negativeSeconds"] > 0
    text = render_text(report)
    assert "WALSEY DATASET VALIDATION" in text
    assert "Training ready: YES" in text


def test_default_policy_blocks_small_dataset(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    report = validate_dataset(tmp_path)
    assert report["status"]["collectionComplete"] is False
    assert report["status"]["trainingReady"] is False
    assert any("accepted positive" in reason for reason in report["blockingReasons"])


def test_missing_file_is_a_structural_error(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    (tmp_path / "positive" / "positive_0000.wav").unlink()
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert report["status"]["structurallyValid"] is False
    assert report["status"]["trainingReady"] is False
    assert any("missing file" in issue["message"] for issue in report["issues"])


def test_corrupt_wav_is_reported(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    (tmp_path / "positive" / "positive_0000.wav").write_bytes(b"not a wav")
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert report["status"]["structurallyValid"] is False
    assert any(
        "unreadable WAV" in issue["message"] or "decode" in issue["message"]
        for issue in report["issues"]
    )


def test_sha_mismatch_is_reported(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    manifest_path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    data["samples"][0]["sha256"] = "0" * 64
    manifest_path.write_text(json.dumps(data), encoding="utf-8")
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert any("sha256 mismatch" in issue["message"] for issue in report["issues"])


def test_duplicate_recordings_are_flagged(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    manifest_path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    source = tmp_path / "positive" / "positive_0000.wav"
    copy = tmp_path / "positive" / "positive_0006.wav"
    copy.write_bytes(source.read_bytes())
    info = {
        "id": "positive_0006",
        "label": "positive",
        "file": "positive/positive_0006.wav",
        "accepted": True,
        "recordedAtUtc": "2026-01-09T10:00:00Z",
        "sessionId": "session_0",
        "durationSeconds": data["samples"][0]["durationSeconds"],
        "sampleRate": data["samples"][0]["sampleRate"],
        "channels": 1,
        "bitsPerSample": 16,
        "frames": data["samples"][0]["frames"],
        "sha256": data["samples"][0]["sha256"],
        "rejectionReasons": [],
        "tags": [],
        "quality": {},
        "source": "synthetic",
    }
    data["samples"].append(info)
    manifest_path.write_text(json.dumps(data), encoding="utf-8")
    report = validate_dataset(
        tmp_path,
        policy=relaxed_policy(maxDuplicateRatio=0.01),
    )
    assert report["duplicates"]["potential"] >= 1
    assert report["status"]["sufficientlyDiverse"] is False


def test_clipped_audio_is_rejected(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    manifest_path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    sample = data["samples"][0]
    clipped = np.ones(16_000, dtype=np.float32)
    info = write_wav(tmp_path / sample["file"], clipped)
    sample["frames"] = info["frames"]
    sample["sha256"] = info["sha256"]
    sample["durationSeconds"] = 1.0
    manifest_path.write_text(json.dumps(data), encoding="utf-8")
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert any("clipping" in issue["message"] for issue in report["issues"])


def test_quiet_positive_is_rejected(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    manifest_path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    sample = data["samples"][0]
    quiet = tone(0.8, 220.0, amplitude=0.0005, noise=0.0)
    info = write_wav(tmp_path / sample["file"], quiet)
    sample["frames"] = info["frames"]
    sample["sha256"] = info["sha256"]
    sample["durationSeconds"] = 0.8
    manifest_path.write_text(json.dumps(data), encoding="utf-8")
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert any("too quiet" in issue["message"] for issue in report["issues"])


def test_too_short_positive_is_rejected(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    manifest_path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    sample = data["samples"][0]
    short = tone(0.1, 220.0, amplitude=0.2, noise=0.0)
    info = write_wav(tmp_path / sample["file"], short)
    sample["frames"] = info["frames"]
    sample["sha256"] = info["sha256"]
    sample["durationSeconds"] = 0.1
    manifest_path.write_text(json.dumps(data), encoding="utf-8")
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert any("minimum is" in issue["message"] for issue in report["issues"])


def test_missing_confusables_block_readiness(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=4, noise=1)
    manifest_path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    for sample in data["samples"]:
        sample["tags"] = [tag for tag in sample["tags"] if tag != "confusable:wow"]
    manifest_path.write_text(json.dumps(data), encoding="utf-8")
    report = validate_dataset(tmp_path, policy=relaxed_policy())
    assert report["status"]["trainingReady"] is False
    assert any("confusable" in reason for reason in report["blockingReasons"])
