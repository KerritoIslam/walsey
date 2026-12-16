from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import pytest

from support import make_dataset, tone, write_wav
from walsey_wake.dataset import load_manifest
from walsey_wake.import_negative import (
    ImportAudioError,
    import_negative_audio,
)


def _source(tmp_path: Path) -> Path:
    source = tmp_path / "corpus"
    write_wav(source / "room.wav", tone(1.2, 70.0, amplitude=0.2, noise=0.1))
    write_wav(source / "street.wav", tone(0.8, 110.0, amplitude=0.15, noise=0.2))
    return source


def test_import_copies_canonical_wavs_and_records_provenance(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    source = _source(tmp_path)

    report = import_negative_audio(
        tmp_path,
        source,
        label="noise",
        source="Synthetic test corpus",
        licence="CC0 1.0",
        tags=["imported", "room"],
    )

    assert report.importedCount == 2
    assert report.skipped == ()
    dataset = load_manifest(tmp_path)
    imported = [s for s in dataset.samples if s.label == "noise"]
    assert {s.id for s in imported} == {"noise_0001", "noise_0002"}
    for sample in imported:
        assert sample.accepted is True
        assert sample.source == "Synthetic test corpus"
        assert sample.licence == "CC0 1.0"
        assert sample.tags == ("imported", "room")
        assert sample.session_id == "import:Synthetic test corpus"
        assert sample.sha256
        assert (tmp_path / sample.file).is_file()
        assert sample.duration_seconds > 0.5
        assert sample.quality["rmsDbfs"] < 0


def test_import_is_idempotent_by_digest(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    source = _source(tmp_path)
    import_negative_audio(
        tmp_path, source, label="noise", source="Corpus", licence="CC BY 4.0"
    )

    report = import_negative_audio(
        tmp_path, source, label="noise", source="Corpus", licence="CC BY 4.0"
    )

    assert report.importedCount == 0
    assert {item.status for item in report.skipped} == {"duplicate"}
    assert len(load_manifest(tmp_path).samples) == 5


def test_dry_run_writes_nothing(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    source = _source(tmp_path)
    before = json.loads((tmp_path / "metadata" / "manifest.json").read_text())

    report = import_negative_audio(
        tmp_path,
        source,
        label="noise",
        source="Corpus",
        licence="CC BY 4.0",
        dry_run=True,
    )

    assert report.importedCount == 0
    assert {item.status for item in report.imported} == {"wouldImport"}
    assert not (tmp_path / "noise").exists()
    after = json.loads((tmp_path / "metadata" / "manifest.json").read_text())
    assert before == after


def test_import_requires_source_and_licence(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    source = _source(tmp_path)

    with pytest.raises(ImportAudioError, match="--source"):
        import_negative_audio(
            tmp_path, source, label="noise", source=" ", licence="CC0 1.0"
        )
    with pytest.raises(ImportAudioError, match="--licence"):
        import_negative_audio(
            tmp_path, source, label="noise", source="Corpus", licence=" "
        )
    with pytest.raises(ImportAudioError, match="label"):
        import_negative_audio(
            tmp_path, source, label="positive", source="Corpus", licence="CC0 1.0"
        )


def test_non_canonical_audio_is_skipped_with_a_reason(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    source = tmp_path / "corpus"
    write_wav(source / "stereo.wav", tone(1.0, 80.0), channels=2)
    write_wav(source / "low-rate.wav", tone(1.0, 90.0), sample_rate=8000)

    report = import_negative_audio(
        tmp_path, source, label="noise", source="Corpus", licence="CC0 1.0"
    )

    assert report.importedCount == 0
    assert {item.status for item in report.skipped} == {"invalid"}
    reasons = " ".join(item.reason or "" for item in report.skipped)
    assert "mono" in reasons
    assert "8000 Hz" in reasons
    assert not (tmp_path / "noise").exists()


def test_short_or_clipped_audio_is_skipped(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=2, negatives=1, noise=0)
    source = tmp_path / "corpus"
    write_wav(source / "short.wav", tone(0.2, 80.0))
    clipped = np.ones(16_000, dtype=np.float32)
    write_wav(source / "clipped.wav", clipped)

    report = import_negative_audio(
        tmp_path, source, label="noise", source="Corpus", licence="CC0 1.0"
    )

    assert report.importedCount == 0
    reasons = " ".join(item.reason or "" for item in report.skipped)
    assert "shorter" in reasons
    assert "clipping" in reasons
