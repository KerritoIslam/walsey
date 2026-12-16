"""Dataset manifest schema shared by the Flutter studio and this tool.

The manifest is the reproduction contract. It records the real WAV header
values, a SHA-256 per file and the quality measurements taken at record time;
the validator re-measures everything and refuses a file that disagrees.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

MANIFEST_SCHEMA_VERSION = 1
LABELS = ("positive", "negative", "noise")
CAPTURE_FORMAT = "pcm16-wav"


class ManifestError(ValueError):
    """The manifest is missing a field or contradicts the dataset."""


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


@dataclass(frozen=True)
class Sample:
    id: str
    label: str
    file: str
    accepted: bool
    recorded_at_utc: str
    duration_seconds: float
    sample_rate: int
    channels: int
    bits_per_sample: int
    frames: int
    sha256: str | None = None
    session_id: str | None = None
    rejection_reasons: tuple[str, ...] = ()
    tags: tuple[str, ...] = ()
    quality: dict[str, float | None] = field(default_factory=dict)
    source: str = "studio"
    licence: str | None = None

    @classmethod
    def from_dict(cls, data: dict[str, Any], *, where: str) -> "Sample":
        required = (
            "id",
            "label",
            "file",
            "accepted",
            "recordedAtUtc",
            "durationSeconds",
            "sampleRate",
            "channels",
            "bitsPerSample",
            "frames",
        )
        missing = [key for key in required if key not in data]
        if missing:
            raise ManifestError(f"{where}: missing keys {missing}")

        sample_id = data["id"]
        if not isinstance(sample_id, str) or not sample_id:
            raise ManifestError(f"{where}: id must be a non-empty string")
        label = data["label"]
        if label not in LABELS:
            raise ManifestError(f"{where}: label {label!r} not in {LABELS}")
        file_name = data["file"]
        if not isinstance(file_name, str) or not file_name:
            raise ManifestError(f"{where}: file must be a non-empty string")
        if Path(file_name).is_absolute() or ".." in Path(file_name).parts:
            raise ManifestError(f"{where}: file must be a relative safe path")
        if not isinstance(data["accepted"], bool):
            raise ManifestError(f"{where}: accepted must be a boolean")

        def positive_int(key: str) -> int:
            value = data[key]
            if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
                raise ManifestError(f"{where}: {key} must be a positive integer")
            return value

        duration = data["durationSeconds"]
        if not isinstance(duration, (int, float)) or duration <= 0:
            raise ManifestError(f"{where}: durationSeconds must be positive")

        reasons = data.get("rejectionReasons", [])
        if not isinstance(reasons, list) or not all(
            isinstance(item, str) for item in reasons
        ):
            raise ManifestError(f"{where}: rejectionReasons must be strings")
        tags = data.get("tags", [])
        if not isinstance(tags, list) or not all(
            isinstance(item, str) for item in tags
        ):
            raise ManifestError(f"{where}: tags must be strings")
        quality = data.get("quality", {})
        if not isinstance(quality, dict):
            raise ManifestError(f"{where}: quality must be an object")

        return cls(
            id=sample_id,
            label=label,
            file=file_name,
            accepted=data["accepted"],
            recorded_at_utc=str(data["recordedAtUtc"]),
            duration_seconds=float(duration),
            sample_rate=positive_int("sampleRate"),
            channels=positive_int("channels"),
            bits_per_sample=positive_int("bitsPerSample"),
            frames=positive_int("frames"),
            sha256=data.get("sha256"),
            session_id=data.get("sessionId"),
            rejection_reasons=tuple(reasons),
            tags=tuple(tags),
            quality={str(k): v for k, v in quality.items()},
            source=str(data.get("source", "studio")),
            licence=data.get("licence"),
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "label": self.label,
            "file": self.file,
            "accepted": self.accepted,
            "recordedAtUtc": self.recorded_at_utc,
            "sessionId": self.session_id,
            "durationSeconds": self.duration_seconds,
            "sampleRate": self.sample_rate,
            "channels": self.channels,
            "bitsPerSample": self.bits_per_sample,
            "frames": self.frames,
            "sha256": self.sha256,
            "rejectionReasons": list(self.rejection_reasons),
            "tags": list(self.tags),
            "quality": self.quality,
            "source": self.source,
            "licence": self.licence,
        }


@dataclass(frozen=True)
class Dataset:
    root: Path
    manifest: dict[str, Any]
    samples: tuple[Sample, ...]

    def path_for(self, sample: Sample) -> Path:
        return self.root / sample.file

    @property
    def accepted_positives(self) -> tuple[Sample, ...]:
        return tuple(
            sample
            for sample in self.samples
            if sample.label == "positive" and sample.accepted
        )

    @property
    def accepted_negatives(self) -> tuple[Sample, ...]:
        return tuple(
            sample
            for sample in self.samples
            if sample.label in ("negative", "noise") and sample.accepted
        )

    @property
    def rejected(self) -> tuple[Sample, ...]:
        return tuple(sample for sample in self.samples if not sample.accepted)


def load_manifest(root: Path) -> Dataset:
    manifest_path = root / "metadata" / "manifest.json"
    if not manifest_path.is_file():
        raise ManifestError(f"no manifest at {manifest_path}")
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        raise ManifestError(f"{manifest_path}: invalid JSON ({error.msg})") from error
    if not isinstance(data, dict):
        raise ManifestError(f"{manifest_path}: expected a JSON object")
    if data.get("schemaVersion") != MANIFEST_SCHEMA_VERSION:
        raise ManifestError(
            f"{manifest_path}: schemaVersion {data.get('schemaVersion')!r} "
            f"!= {MANIFEST_SCHEMA_VERSION}"
        )
    raw_samples = data.get("samples")
    if not isinstance(raw_samples, list):
        raise ManifestError(f"{manifest_path}: samples must be a list")
    samples: list[Sample] = []
    seen: set[str] = set()
    for index, item in enumerate(raw_samples):
        if not isinstance(item, dict):
            raise ManifestError(f"{manifest_path}:samples[{index}] must be an object")
        sample = Sample.from_dict(item, where=f"{manifest_path}:samples[{index}]")
        if sample.id in seen:
            raise ManifestError(f"{manifest_path}: duplicate id {sample.id!r}")
        seen.add(sample.id)
        samples.append(sample)
    return Dataset(root=root, manifest=data, samples=tuple(samples))


def write_manifest(root: Path, manifest: dict[str, Any]) -> Path:
    path = root / "metadata" / "manifest.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".json.tmp")
    temporary.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    temporary.replace(path)
    return path


def new_manifest(*, sample_rate: int, dataset_id: str | None = None) -> dict[str, Any]:
    now = utc_now()
    return {
        "schemaVersion": MANIFEST_SCHEMA_VERSION,
        "datasetId": dataset_id
        or f"walsey-personal-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}",
        "createdAtUtc": now,
        "updatedAtUtc": now,
        "capture": {
            "sampleRate": sample_rate,
            "channels": 1,
            "format": CAPTURE_FORMAT,
        },
        "samples": [],
    }


def add_sample(manifest: dict[str, Any], sample: Sample) -> dict[str, Any]:
    updated = dict(manifest)
    updated["samples"] = [*manifest.get("samples", []), sample.to_dict()]
    updated["updatedAtUtc"] = utc_now()
    return updated


def sessions(samples: Iterable[Sample]) -> dict[str, list[Sample]]:
    grouped: dict[str, list[Sample]] = {}
    for sample in samples:
        key = sample.session_id or sample.id
        grouped.setdefault(key, []).append(sample)
    return grouped
