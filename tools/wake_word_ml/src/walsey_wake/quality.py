"""Objective audio-quality measurements for one PCM16 recording."""

from __future__ import annotations

import math
from dataclasses import asdict, dataclass

import numpy as np

SILENCE_DBFS = -50.0
CLIP_LEVEL = 0.99
DBFS_FLOOR = -120.0


class QualityError(ValueError):
    """The PCM buffer cannot be measured."""


def _dbfs(value: float) -> float:
    if value <= 0.0:
        return DBFS_FLOOR
    return max(DBFS_FLOOR, 20.0 * math.log10(value))


@dataclass(frozen=True)
class Quality:
    peak_dbfs: float
    rms_dbfs: float
    clipping_ratio: float
    silence_ratio: float
    dc_offset: float
    duration_seconds: float

    def to_dict(self) -> dict[str, float]:
        return asdict(self)

    def to_manifest_dict(self) -> dict[str, float]:
        """Camel-case keys shared with the Flutter ``WakeQuality.toJson``."""

        return {
            "peakDbfs": self.peak_dbfs,
            "rmsDbfs": self.rms_dbfs,
            "clippingRatio": self.clipping_ratio,
            "silenceRatio": self.silence_ratio,
            "dcOffset": self.dc_offset,
            "durationSeconds": self.duration_seconds,
        }


def measure_pcm16(
    pcm: bytes | bytearray | memoryview,
    *,
    sample_rate: int,
    channels: int = 1,
    frame_ms: float = 20.0,
) -> Quality:
    if sample_rate <= 0 or channels <= 0:
        raise QualityError("sample rate and channels must be positive")
    if len(pcm) % 2:
        raise QualityError("PCM16 byte length is odd")
    values = np.frombuffer(pcm, dtype="<i2")
    if values.size == 0:
        raise QualityError("audio contains no samples")
    if values.size % channels:
        raise QualityError("sample count is not divisible by channels")
    mono = values.reshape(-1, channels).astype(np.float32) / 32768.0
    mono = mono.mean(axis=1, dtype=np.float32)
    absolute = np.abs(mono)
    peak = float(absolute.max())
    rms = float(np.sqrt(np.mean(np.square(mono, dtype=np.float64))))
    clipping = float(np.mean(absolute >= CLIP_LEVEL))

    frame_samples = max(1, int(round(sample_rate * frame_ms / 1000.0)))
    usable = mono.size - (mono.size % frame_samples)
    if usable:
        frames = mono[:usable].reshape(-1, frame_samples)
        frame_rms = np.sqrt(np.mean(np.square(frames, dtype=np.float64), axis=1))
        silence = float(np.mean(20.0 * np.log10(np.maximum(frame_rms, 1e-8)) < SILENCE_DBFS))
    else:
        silence = 1.0

    return Quality(
        peak_dbfs=round(_dbfs(peak), 3),
        rms_dbfs=round(_dbfs(rms), 3),
        clipping_ratio=round(clipping, 6),
        silence_ratio=round(silence, 6),
        dc_offset=round(float(mono.mean()), 6),
        duration_seconds=round(mono.size / sample_rate, 4),
    )
