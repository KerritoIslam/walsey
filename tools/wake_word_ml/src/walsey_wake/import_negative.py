"""Explicit, local-only import of public negative audio.

There is no downloader here. The caller points at WAV files they already have,
states where they came from and under which licence, and the tool copies the
canonical PCM16 mono WAVs into the dataset, adds a manifest row per file and
records the source/licence. It never re-encodes, resamples or normalises, so a
lossy or 8-bit source is refused instead of silently converted.

Only ``negative`` (ordinary speech) and ``noise`` are accepted labels. Positives
must come from the Studio so the speaker, room and session stay traceable.
"""

from __future__ import annotations

import hashlib
import json
import re
import wave
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable

from .dataset import load_manifest, utc_now, write_manifest
from .quality import QualityError, measure_pcm16

IMPORT_LABELS = ("negative", "noise")
MIN_DURATION_SECONDS = 0.5
MIN_SAMPLE_RATE = 16_000
MAX_CLIPPING_RATIO = 0.01


class ImportAudioError(ValueError):
    """The import request or a source file cannot be used."""


@dataclass(frozen=True)
class ImportedFile:
    sourcePath: str
    sampleId: str | None
    status: str
    reason: str | None = None
    durationSeconds: float | None = None

    def to_dict(self) -> dict[str, Any]:
        return {
            "sourcePath": self.sourcePath,
            "sampleId": self.sampleId,
            "status": self.status,
            "reason": self.reason,
            "durationSeconds": self.durationSeconds,
        }


@dataclass(frozen=True)
class ImportReport:
    label: str
    source: str
    licence: str
    dryRun: bool
    imported: tuple[ImportedFile, ...]
    skipped: tuple[ImportedFile, ...]

    @property
    def importedCount(self) -> int:
        return sum(1 for item in self.imported if item.status == "imported")

    def to_dict(self) -> dict[str, Any]:
        return {
            "label": self.label,
            "source": self.source,
            "licence": self.licence,
            "dryRun": self.dryRun,
            "importedCount": self.importedCount,
            "imported": [item.to_dict() for item in self.imported],
            "skipped": [item.to_dict() for item in self.skipped],
        }


def _next_id(manifest: dict[str, Any], label: str) -> str:
    pattern = re.compile(rf"^{re.escape(label)}_(\d+)$")
    maximum = 0
    for sample in manifest.get("samples", []):
        match = pattern.match(str(sample.get("id", "")))
        if match:
            maximum = max(maximum, int(match.group(1)))
    return f"{label}_{maximum + 1:04d}"


def _inspect_wav(path: Path) -> tuple[dict[str, int], bytes]:
    try:
        with wave.open(str(path), "rb") as handle:
            header = {
                "channels": handle.getnchannels(),
                "sample_rate": handle.getframerate(),
                "bits_per_sample": handle.getsampwidth() * 8,
                "frames": handle.getnframes(),
                "compression": handle.getcomptype(),
            }
            pcm = handle.readframes(header["frames"])
    except (wave.Error, EOFError) as error:
        raise ImportAudioError(f"not a readable WAV file ({error})") from error

    if header["compression"] != "NONE":
        raise ImportAudioError("compressed WAV is not accepted; convert to PCM16 first")
    if header["bits_per_sample"] != 16:
        raise ImportAudioError(
            f"{header['bits_per_sample']}-bit WAV is not accepted; convert to 16-bit PCM"
        )
    if header["channels"] != 1:
        raise ImportAudioError(
            f"{header['channels']}-channel WAV is not accepted; downmix to mono first"
        )
    if header["sample_rate"] < MIN_SAMPLE_RATE:
        raise ImportAudioError(
            f"{header['sample_rate']} Hz is below the {MIN_SAMPLE_RATE} Hz minimum"
        )
    if header["frames"] <= 0:
        raise ImportAudioError("the WAV contains no frames")
    duration = header["frames"] / header["sample_rate"]
    if duration < MIN_DURATION_SECONDS:
        raise ImportAudioError(
            f"{duration:.2f}s is shorter than the {MIN_DURATION_SECONDS}s minimum"
        )
    return header, pcm


def import_negative_audio(
    dataset_root: Path,
    source_directory: Path,
    *,
    label: str,
    source: str,
    licence: str,
    tags: Iterable[str] = (),
    dry_run: bool = False,
) -> ImportReport:
    """Copy canonical negative WAVs into ``dataset_root``.

    ``source`` and ``licence`` are required and are stored on every row. Files
    are matched by SHA-256, so importing the same corpus twice is a no-op. A
    dry run reports what would happen and writes nothing.
    """

    if label not in IMPORT_LABELS:
        raise ImportAudioError(
            f"label must be one of {IMPORT_LABELS}; positives come from the Studio"
        )
    if not source.strip():
        raise ImportAudioError("--source is required so the origin is recorded")
    if not licence.strip():
        raise ImportAudioError("--licence is required so the terms are recorded")

    root = Path(dataset_root)
    dataset = load_manifest(root)
    source_directory = Path(source_directory)
    if not source_directory.is_dir():
        raise ImportAudioError(f"no source directory at {source_directory}")

    manifest = json.loads(json.dumps(dataset.manifest))
    existing_digests = {
        str(sample.get("sha256"))
        for sample in manifest.get("samples", [])
        if sample.get("sha256")
    }
    tag_list = [tag.strip() for tag in tags if tag.strip()]
    imported: list[ImportedFile] = []
    skipped: list[ImportedFile] = []

    files = sorted(
        path
        for path in source_directory.rglob("*")
        if path.is_file() and path.suffix.lower() == ".wav"
    )
    if not files:
        raise ImportAudioError(f"no .wav files under {source_directory}")

    target_directory = root / label

    for path in files:
        relative = path.relative_to(source_directory).as_posix()
        try:
            header, pcm = _inspect_wav(path)
            quality = measure_pcm16(
                pcm,
                sample_rate=header["sample_rate"],
                channels=header["channels"],
            )
        except (ImportAudioError, QualityError) as error:
            skipped.append(
                ImportedFile(relative, None, "invalid", reason=str(error))
            )
            continue

        if quality.clipping_ratio > MAX_CLIPPING_RATIO:
            skipped.append(
                ImportedFile(
                    relative,
                    None,
                    "invalid",
                    reason=(
                        f"clipping ratio {quality.clipping_ratio:.3f} exceeds "
                        f"{MAX_CLIPPING_RATIO}"
                    ),
                    durationSeconds=quality.duration_seconds,
                )
            )
            continue

        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if digest in existing_digests:
            skipped.append(
                ImportedFile(
                    relative,
                    None,
                    "duplicate",
                    reason="the same audio is already in the dataset",
                    durationSeconds=quality.duration_seconds,
                )
            )
            continue

        sample_id = _next_id(manifest, label)
        status = "wouldImport" if dry_run else "imported"
        record = ImportedFile(
            relative,
            sample_id,
            status,
            durationSeconds=quality.duration_seconds,
        )
        imported.append(record)
        if dry_run:
            continue

        target = target_directory / f"{sample_id}.wav"
        target_directory.mkdir(parents=True, exist_ok=True)
        if target.exists():
            raise ImportAudioError(f"refusing to overwrite {target}")
        temporary = target.with_suffix(".wav.tmp")
        temporary.write_bytes(path.read_bytes())
        temporary.replace(target)

        manifest["samples"].append(
            {
                "id": sample_id,
                "label": label,
                "file": f"{label}/{sample_id}.wav",
                "accepted": True,
                "recordedAtUtc": utc_now(),
                "sessionId": f"import:{source}",
                "durationSeconds": quality.duration_seconds,
                "sampleRate": header["sample_rate"],
                "channels": header["channels"],
                "bitsPerSample": header["bits_per_sample"],
                "frames": header["frames"],
                "sha256": digest,
                "rejectionReasons": [],
                "tags": tag_list,
                "quality": quality.to_manifest_dict(),
                "source": source,
                "licence": licence,
            }
        )
        manifest["updatedAtUtc"] = utc_now()
        write_manifest(root, manifest)
        existing_digests.add(digest)

    return ImportReport(
        label=label,
        source=source,
        licence=licence,
        dryRun=dry_run,
        imported=tuple(imported),
        skipped=tuple(skipped),
    )
