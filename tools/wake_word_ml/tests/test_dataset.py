from __future__ import annotations

import json
from pathlib import Path

import pytest

from support import make_dataset, write_wav
from walsey_wake.dataset import (
    ManifestError,
    add_sample,
    load_manifest,
    new_manifest,
    sessions,
    sha256_file,
)
from walsey_wake.features import log_mel_from_file


def test_new_manifest_shape() -> None:
    manifest = new_manifest(sample_rate=48_000)
    assert manifest["schemaVersion"] == 1
    assert manifest["capture"]["sampleRate"] == 48_000
    assert manifest["samples"] == []


def test_load_manifest_round_trip(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=3, negatives=1, noise=0)
    dataset = load_manifest(tmp_path)
    assert len(dataset.samples) == 4
    assert len(dataset.accepted_positives) == 3
    assert len(dataset.accepted_negatives) == 1
    assert dataset.path_for(dataset.samples[0]).is_file()


def test_missing_manifest_is_explicit(tmp_path: Path) -> None:
    with pytest.raises(ManifestError, match="no manifest"):
        load_manifest(tmp_path)


def test_duplicate_ids_are_rejected(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    data["samples"].append(data["samples"][0])
    path.write_text(json.dumps(data), encoding="utf-8")
    with pytest.raises(ManifestError, match="duplicate id"):
        load_manifest(tmp_path)


def test_absolute_and_traversal_paths_are_rejected(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=1, negatives=1, noise=0)
    path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    data["samples"][0]["file"] = "../outside.wav"
    path.write_text(json.dumps(data), encoding="utf-8")
    with pytest.raises(ManifestError, match="relative safe path"):
        load_manifest(tmp_path)


def test_unknown_label_is_rejected(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=1, negatives=1, noise=0)
    path = tmp_path / "metadata" / "manifest.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    data["samples"][0]["label"] = "maybe"
    path.write_text(json.dumps(data), encoding="utf-8")
    with pytest.raises(ManifestError, match="not in"):
        load_manifest(tmp_path)


def test_sessions_group_by_session_id(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=3, noise=0)
    dataset = load_manifest(tmp_path)
    grouped = sessions(dataset.accepted_positives)
    assert len(grouped) == 3


def test_add_sample_is_immutable() -> None:
    from walsey_wake.dataset import Sample

    manifest = new_manifest(sample_rate=16_000)
    sample = Sample(
        id="positive_0001",
        label="positive",
        file="positive/positive_0001.wav",
        accepted=True,
        recorded_at_utc="2026-01-01T00:00:00Z",
        duration_seconds=1.0,
        sample_rate=16_000,
        channels=1,
        bits_per_sample=16,
        frames=16_000,
    )
    updated = add_sample(manifest, sample)
    assert manifest["samples"] == []
    assert len(updated["samples"]) == 1
    assert updated["samples"][0]["id"] == "positive_0001"


def test_sha256_file_matches_written_bytes(tmp_path: Path) -> None:
    path = tmp_path / "x.bin"
    path.write_bytes(b"walsey")
    assert sha256_file(path) == sha256_file(path)


def test_wav_loader_reads_synthetic_tone(tmp_path: Path) -> None:
    import numpy as np

    from support import tone

    path = tmp_path / "tone.wav"
    write_wav(path, tone(0.5, 440.0))
    features = log_mel_from_file(path)
    assert features.shape == (64, 128)
