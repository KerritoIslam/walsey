"""Dataset validation and the honest training-readiness policy."""

from __future__ import annotations

import json
import math
import wave
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import numpy as np

from .dataset import Dataset, Sample, load_manifest, sha256_file, utc_now
from .duplicates import DEFAULT_THRESHOLD, find_duplicates
from .features import read_wav_metadata
from .quality import Quality, QualityError, measure_pcm16

DEFAULT_READINESS: dict[str, Any] = {
    "minAcceptedPositives": 50,
    "minSessions": 3,
    "minNegativeSeconds": 600,
    "minConfusableNegatives": 5,
    "maxDuplicateRatio": 0.05,
    "duplicateSimilarity": DEFAULT_THRESHOLD,
    "minPositiveDurationSeconds": 0.35,
    "maxPositiveDurationSeconds": 2.5,
    "minHeldOutPositives": 5,
    "minHeldOutNegativeSeconds": 30,
    "maxClippingRatio": 0.01,
    "maxSilenceRatio": 0.9,
    "minRmsDbfs": -45.0,
    "maxRmsDbfs": -3.0,
    "minSampleRate": 16000,
    "minDurationSpreadSeconds": 0.1,
    "minRmsSpreadDb": 3.0,
}


class ValidationError(ValueError):
    """The dataset cannot be validated at all (bad manifest, bad config)."""


@dataclass(frozen=True)
class Issue:
    sample_id: str
    severity: str  # error | warning
    message: str

    def to_dict(self) -> dict[str, str]:
        return {
            "sampleId": self.sample_id,
            "severity": self.severity,
            "message": self.message,
        }


def load_readiness(path: Path | None) -> dict[str, Any]:
    policy = dict(DEFAULT_READINESS)
    if path is None:
        return policy
    if not path.is_file():
        raise ValidationError(f"no readiness policy at {path}")
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValidationError(f"{path}: expected a JSON object")
    unknown = sorted(set(data) - set(DEFAULT_READINESS))
    if unknown:
        raise ValidationError(f"{path}: unknown readiness keys {unknown}")
    policy.update(data)
    return policy


def _measure(sample: Sample, path: Path) -> Quality:
    with wave.open(str(path), "rb") as handle:
        pcm = handle.readframes(handle.getnframes())
    return measure_pcm16(
        pcm,
        sample_rate=sample.sample_rate,
        channels=sample.channels,
    )


def _check_sample(
    dataset: Dataset,
    sample: Sample,
    policy: dict[str, Any],
) -> tuple[list[Issue], Quality | None]:
    issues: list[Issue] = []
    path = dataset.path_for(sample)
    if not path.is_file():
        return [
            Issue(sample.id, "error", f"missing file: {sample.file}")
        ], None

    if sample.sha256:
        actual = sha256_file(path)
        if actual != sample.sha256:
            issues.append(
                Issue(
                    sample.id,
                    "error",
                    f"sha256 mismatch (manifest {sample.sha256[:12]}…, "
                    f"file {actual[:12]}…)",
                )
            )

    try:
        header = read_wav_metadata(path)
    except Exception as error:
        return [Issue(sample.id, "error", f"unreadable WAV: {error}")], None

    if header["compression"] != "NONE":
        issues.append(Issue(sample.id, "error", "compressed WAV is not allowed"))
    if header["bits_per_sample"] != 16:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"{header['bits_per_sample']}-bit WAV; need 16-bit PCM",
            )
        )
    if header["channels"] != sample.channels:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"header has {header['channels']} channel(s), manifest says "
                f"{sample.channels}",
            )
        )
    if header["channels"] != 1:
        issues.append(Issue(sample.id, "error", "wake samples must be mono"))
    if header["sample_rate"] != sample.sample_rate:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"header rate {header['sample_rate']} Hz, manifest says "
                f"{sample.sample_rate} Hz",
            )
        )
    if header["sample_rate"] < policy["minSampleRate"]:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"sample rate {header['sample_rate']} Hz is below "
                f"{policy['minSampleRate']} Hz",
            )
        )
    if header["frames"] != sample.frames:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"header has {header['frames']} frames, manifest says "
                f"{sample.frames}",
            )
        )
    if header["frames"] <= 0:
        return issues + [Issue(sample.id, "error", "empty recording")], None

    duration = header["frames"] / header["sample_rate"]
    if abs(duration - sample.duration_seconds) > 0.05:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"duration {duration:.3f}s disagrees with manifest "
                f"{sample.duration_seconds:.3f}s",
            )
        )

    try:
        quality = _measure(sample, path)
    except (QualityError, wave.Error, EOFError) as error:
        return issues + [Issue(sample.id, "error", f"audio decode failed: {error}")], None

    if quality.clipping_ratio > policy["maxClippingRatio"]:
        issues.append(
            Issue(
                sample.id,
                "error",
                f"clipping ratio {quality.clipping_ratio:.3f} exceeds "
                f"{policy['maxClippingRatio']}",
            )
        )
    if sample.label == "positive":
        if quality.duration_seconds < policy["minPositiveDurationSeconds"]:
            issues.append(
                Issue(
                    sample.id,
                    "error",
                    f"positive is {quality.duration_seconds:.2f}s; minimum is "
                    f"{policy['minPositiveDurationSeconds']}s",
                )
            )
        if quality.duration_seconds > policy["maxPositiveDurationSeconds"]:
            issues.append(
                Issue(
                    sample.id,
                    "error",
                    f"positive is {quality.duration_seconds:.2f}s; maximum is "
                    f"{policy['maxPositiveDurationSeconds']}s",
                )
            )
        if quality.silence_ratio > policy["maxSilenceRatio"]:
            issues.append(
                Issue(
                    sample.id,
                    "error",
                    f"silence ratio {quality.silence_ratio:.2f} exceeds "
                    f"{policy['maxSilenceRatio']}",
                )
            )
        if quality.rms_dbfs < policy["minRmsDbfs"]:
            issues.append(
                Issue(
                    sample.id,
                    "error",
                    f"RMS {quality.rms_dbfs:.1f} dBFS is too quiet "
                    f"(minimum {policy['minRmsDbfs']})",
                )
            )
        if quality.rms_dbfs > policy["maxRmsDbfs"]:
            issues.append(
                Issue(
                    sample.id,
                    "error",
                    f"RMS {quality.rms_dbfs:.1f} dBFS is too loud "
                    f"(maximum {policy['maxRmsDbfs']})",
                )
            )

    if not sample.accepted and not sample.rejection_reasons:
        issues.append(
            Issue(sample.id, "warning", "rejected sample has no rejection reason")
        )
    if sample.accepted and any(issue.severity == "error" for issue in issues):
        issues.append(
            Issue(
                sample.id,
                "error",
                "manifest marks this sample accepted but its audio fails checks",
            )
        )
    return issues, quality


def _spread(values: list[float]) -> float:
    if len(values) < 2:
        return 0.0
    low, high = np.percentile(np.asarray(values, dtype=np.float64), [10, 90])
    return float(high - low)


def validate_dataset(
    dataset_root: Path,
    *,
    policy: dict[str, Any] | None = None,
) -> dict[str, Any]:
    root = Path(dataset_root)
    dataset = load_manifest(root)
    policy = policy or dict(DEFAULT_READINESS)

    issues: list[Issue] = []
    qualities: dict[str, Quality] = {}
    for sample in dataset.samples:
        sample_issues, quality = _check_sample(dataset, sample, policy)
        issues.extend(sample_issues)
        if quality is not None:
            qualities[sample.id] = quality

    errors = [issue for issue in issues if issue.severity == "error"]
    warnings = [issue for issue in issues if issue.severity == "warning"]

    accepted_positives = dataset.accepted_positives
    accepted_negatives = dataset.accepted_negatives
    negative_seconds = sum(
        qualities[sample.id].duration_seconds
        for sample in accepted_negatives
        if sample.id in qualities
    )
    confusables = [
        sample
        for sample in accepted_negatives
        if any(tag.startswith("confusable") for tag in sample.tags)
    ]

    duplicate_pairs = find_duplicates(
        [
            (sample.id, dataset.path_for(sample))
            for sample in accepted_positives
            if sample.id not in {issue.sample_id for issue in errors}
        ],
        threshold=float(policy["duplicateSimilarity"]),
    )
    duplicate_ids = {
        sample_id
        for pair in duplicate_pairs
        for sample_id in (pair.left, pair.right)
    }
    duplicate_ratio = (
        len(duplicate_ids) / len(accepted_positives)
        if accepted_positives
        else 0.0
    )

    positive_durations = [
        qualities[sample.id].duration_seconds
        for sample in accepted_positives
        if sample.id in qualities
    ]
    positive_rms = [
        qualities[sample.id].rms_dbfs
        for sample in accepted_positives
        if sample.id in qualities
    ]
    session_ids = {sample.session_id or sample.id for sample in accepted_positives}

    collection_complete = len(accepted_positives) >= int(
        policy["minAcceptedPositives"]
    )
    structurally_valid = not errors
    diversity_reasons: list[str] = []
    if len(session_ids) < int(policy["minSessions"]):
        diversity_reasons.append(
            f"only {len(session_ids)} recording session(s); "
            f"need at least {policy['minSessions']}"
        )
    if _spread(positive_durations) < float(policy["minDurationSpreadSeconds"]):
        diversity_reasons.append(
            f"positive durations are too uniform "
            f"(p10–p90 spread {_spread(positive_durations):.2f}s)"
        )
    if _spread(positive_rms) < float(policy["minRmsSpreadDb"]):
        diversity_reasons.append(
            f"positive loudness is too uniform "
            f"(p10–p90 spread {_spread(positive_rms):.1f} dB)"
        )
    if duplicate_ratio > float(policy["maxDuplicateRatio"]):
        diversity_reasons.append(
            f"{len(duplicate_pairs)} near-duplicate pair(s) "
            f"({duplicate_ratio:.1%}) exceed {policy['maxDuplicateRatio']:.1%}"
        )
    sufficiently_diverse = not diversity_reasons

    held_out_positives = math.ceil(0.15 * len(accepted_positives))
    held_out_negative_seconds = 0.15 * negative_seconds
    readiness_reasons: list[str] = []
    if not collection_complete:
        readiness_reasons.append(
            f"{len(accepted_positives)} accepted positive(s); need "
            f"{policy['minAcceptedPositives']}"
        )
    if not structurally_valid:
        readiness_reasons.append(
            f"{len(errors)} structural audio error(s) must be fixed"
        )
    if not sufficiently_diverse:
        readiness_reasons.extend(diversity_reasons)
    if negative_seconds < float(policy["minNegativeSeconds"]):
        readiness_reasons.append(
            f"{negative_seconds:.0f}s of negative audio; need "
            f"{policy['minNegativeSeconds']}s"
        )
    if len(confusables) < int(policy["minConfusableNegatives"]):
        readiness_reasons.append(
            f"{len(confusables)} confusable negative(s); need "
            f"{policy['minConfusableNegatives']}"
        )
    if held_out_positives < int(policy["minHeldOutPositives"]):
        readiness_reasons.append(
            f"held-out test would contain {held_out_positives} positive(s); "
            f"need {policy['minHeldOutPositives']}"
        )
    if held_out_negative_seconds < float(policy["minHeldOutNegativeSeconds"]):
        readiness_reasons.append(
            f"held-out test would contain {held_out_negative_seconds:.0f}s of "
            f"negative audio; need {policy['minHeldOutNegativeSeconds']}s"
        )
    training_ready = not readiness_reasons

    if len(accepted_negatives) < 2 * len(accepted_positives):
        warnings.append(
            Issue(
                "dataset",
                "warning",
                "fewer than two negative recordings per positive; add ordinary "
                "speech, confusables and noise before training",
            )
        )

    report: dict[str, Any] = {
        "schemaVersion": 1,
        "generatedAtUtc": utc_now(),
        "dataset": {
            "path": root.as_posix(),
            "datasetId": dataset.manifest.get("datasetId"),
            "samples": len(dataset.samples),
        },
        "counts": {
            "positiveAccepted": len(accepted_positives),
            "positiveRejected": sum(
                1 for sample in dataset.rejected if sample.label == "positive"
            ),
            "negativeAccepted": sum(
                1 for sample in accepted_negatives if sample.label == "negative"
            ),
            "noiseAccepted": sum(
                1 for sample in accepted_negatives if sample.label == "noise"
            ),
            "negativeSeconds": round(negative_seconds, 2),
            "confusableNegatives": len(confusables),
            "sessions": len(session_ids),
        },
        "audioIntegrity": {
            "valid": len(qualities),
            "invalid": len({issue.sample_id for issue in errors}),
        },
        "duplicates": {
            "potential": len(duplicate_pairs),
            "ratio": round(duplicate_ratio, 4),
            "pairs": [pair.to_dict() for pair in duplicate_pairs],
        },
        "status": {
            "collectionComplete": collection_complete,
            "structurallyValid": structurally_valid,
            "sufficientlyDiverse": sufficiently_diverse,
            "trainingReady": training_ready,
        },
        "blockingReasons": readiness_reasons,
        "warnings": [issue.to_dict() for issue in warnings],
        "issues": [issue.to_dict() for issue in issues],
        "policy": policy,
    }
    return report


def render_text(report: dict[str, Any]) -> str:
    counts = report["counts"]
    status = report["status"]
    lines = [
        "WALSEY DATASET VALIDATION",
        "",
        f"Positive samples:",
        f"  Accepted: {counts['positiveAccepted']}",
        f"  Rejected: {counts['positiveRejected']}",
        "",
        f"Negative samples:",
        f"  Speech: {counts['negativeAccepted']}",
        f"  Noise: {counts['noiseAccepted']}",
        f"  Duration: {counts['negativeSeconds']:.0f}s",
        f"  Confusables: {counts['confusableNegatives']}",
        "",
        f"Audio integrity:",
        f"  Valid: {report['audioIntegrity']['valid']}",
        f"  Invalid: {report['audioIntegrity']['invalid']}",
        "",
        f"Duplicate detection:",
        f"  Potential duplicates: {report['duplicates']['potential']}",
        "",
        "Status:",
        f"  Collection complete: {'YES' if status['collectionComplete'] else 'NO'}",
        f"  Structurally valid: {'YES' if status['structurallyValid'] else 'NO'}",
        f"  Sufficiently diverse: {'YES' if status['sufficientlyDiverse'] else 'NO'}",
        f"  Training ready: {'YES' if status['trainingReady'] else 'BLOCKED'}",
    ]
    if report["blockingReasons"]:
        lines.extend(["", "Reason:"])
        lines.extend(f"  - {reason}" for reason in report["blockingReasons"])
    if report["warnings"]:
        lines.extend(["", "Warnings:"])
        lines.extend(
            f"  - {warning['sampleId']}: {warning['message']}"
            for warning in report["warnings"]
        )
    errors = [issue for issue in report["issues"] if issue["severity"] == "error"]
    if errors:
        lines.extend(["", "Errors:"])
        lines.extend(
            f"  - {issue['sampleId']}: {issue['message']}" for issue in errors
        )
    lines.append("")
    return "\n".join(lines)
