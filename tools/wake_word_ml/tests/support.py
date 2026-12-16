"""Shared synthetic-fixture helpers. No personal recording is ever used."""

from __future__ import annotations

import hashlib
import json
import math
import wave
from pathlib import Path

import numpy as np

from walsey_wake.dataset import new_manifest
from walsey_wake.spec import SAMPLE_RATE


def write_wav(
    path: Path,
    samples: np.ndarray,
    *,
    sample_rate: int = SAMPLE_RATE,
    channels: int = 1,
) -> dict[str, object]:
    path.parent.mkdir(parents=True, exist_ok=True)
    values = np.asarray(samples, dtype=np.float32)
    if channels > 1:
        values = np.repeat(values[:, None], channels, axis=1).reshape(-1)
    pcm = np.clip(values * 32767.0, -32768, 32767).astype("<i2").tobytes()
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(channels)
        handle.setsampwidth(2)
        handle.setframerate(sample_rate)
        handle.writeframes(pcm)
    return {
        "frames": len(pcm) // 2 // channels,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    }


def tone(
    duration: float,
    frequency: float,
    *,
    amplitude: float = 0.35,
    noise: float = 0.01,
    seed: int = 0,
) -> np.ndarray:
    rng = np.random.default_rng(seed)
    rate = SAMPLE_RATE
    t = np.arange(int(rate * duration), dtype=np.float32) / rate
    envelope = np.minimum(1.0, np.minimum(t * 20, (duration - t) * 20))
    signal = amplitude * np.sin(2 * math.pi * frequency * t) * envelope
    return (signal + noise * rng.standard_normal(t.size)).astype(np.float32)


def make_dataset(
    root: Path,
    *,
    positives: int = 6,
    sessions: int = 3,
    negatives: int = 4,
    negative_seconds: float = 4.0,
    noise: int = 1,
    rate: int = SAMPLE_RATE,
    with_manifest: bool = True,
) -> Path:
    root.mkdir(parents=True, exist_ok=True)
    manifest = new_manifest(sample_rate=rate)
    samples: list[dict[str, object]] = []

    for index in range(positives):
        duration = 0.55 + 0.07 * (index % 5)
        amplitude = 0.08 + 0.07 * (index % 6)
        values = tone(
            duration,
            160.0 + 9 * index,
            amplitude=amplitude,
            noise=0.01,
            seed=index,
        )
        relative = f"positive/positive_{index:04d}.wav"
        info = write_wav(root / relative, values, sample_rate=rate)
        samples.append(
            {
                "id": f"positive_{index:04d}",
                "label": "positive",
                "file": relative,
                "accepted": True,
                "recordedAtUtc": f"2026-01-0{index % 9 + 1}T10:00:00Z",
                "sessionId": f"session_{index % sessions}",
                "durationSeconds": round(int(info["frames"]) / rate, 4),
                "sampleRate": rate,
                "channels": 1,
                "bitsPerSample": 16,
                "frames": info["frames"],
                "sha256": info["sha256"],
                "rejectionReasons": [],
                "tags": [],
                "quality": {},
                "source": "synthetic",
            }
        )

    for index in range(negatives):
        values = tone(
            negative_seconds,
            90.0 + 13 * index,
            amplitude=0.2,
            noise=0.04,
            seed=100 + index,
        )
        relative = f"negative/negative_{index:04d}.wav"
        info = write_wav(root / relative, values, sample_rate=rate)
        samples.append(
            {
                "id": f"negative_{index:04d}",
                "label": "negative",
                "file": relative,
                "accepted": True,
                "recordedAtUtc": f"2026-01-0{index % 9 + 1}T11:00:00Z",
                "sessionId": f"session_{index % sessions}",
                "durationSeconds": round(int(info["frames"]) / rate, 4),
                "sampleRate": rate,
                "channels": 1,
                "bitsPerSample": 16,
                "frames": info["frames"],
                "sha256": info["sha256"],
                "rejectionReasons": [],
                "tags": ["confusable:wow"] if index == 0 else [],
                "quality": {},
                "source": "synthetic",
            }
        )

    for index in range(noise):
        values = tone(
            negative_seconds,
            60.0 + 7 * index,
            amplitude=0.1,
            noise=0.2,
            seed=200 + index,
        )
        relative = f"noise/noise_{index:04d}.wav"
        info = write_wav(root / relative, values, sample_rate=rate)
        samples.append(
            {
                "id": f"noise_{index:04d}",
                "label": "noise",
                "file": relative,
                "accepted": True,
                "recordedAtUtc": "2026-01-05T12:00:00Z",
                "sessionId": "session_0",
                "durationSeconds": round(int(info["frames"]) / rate, 4),
                "sampleRate": rate,
                "channels": 1,
                "bitsPerSample": 16,
                "frames": info["frames"],
                "sha256": info["sha256"],
                "rejectionReasons": [],
                "tags": ["music"],
                "quality": {},
                "source": "synthetic",
            }
        )

    if with_manifest:
        manifest["samples"] = samples
        (root / "metadata").mkdir(parents=True, exist_ok=True)
        (root / "metadata" / "manifest.json").write_text(
            json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
        )
    return root


def relaxed_policy(**overrides: object) -> dict[str, object]:
    from walsey_wake.validate import DEFAULT_READINESS

    policy = dict(DEFAULT_READINESS)
    policy.update(
        {
            "minAcceptedPositives": 5,
            "minSessions": 3,
            "minNegativeSeconds": 10,
            "minConfusableNegatives": 1,
            "minHeldOutPositives": 1,
            "minHeldOutNegativeSeconds": 1,
            "maxDuplicateRatio": 1.0,
            "minRmsSpreadDb": 2.0,
        }
    )
    policy.update(overrides)
    return policy
