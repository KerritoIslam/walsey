from __future__ import annotations

import numpy as np

from walsey_wake.quality import measure_pcm16


def _pcm(values: np.ndarray) -> bytes:
    return np.clip(values * 32767.0, -32768, 32767).astype("<i2").tobytes()


def test_silence_is_quiet_and_silent() -> None:
    quality = measure_pcm16(_pcm(np.zeros(16_000, dtype=np.float32)), sample_rate=16_000)
    assert quality.peak_dbfs == -120.0
    assert quality.silence_ratio == 1.0
    assert quality.clipping_ratio == 0.0


def test_clipping_is_detected() -> None:
    values = np.ones(16_000, dtype=np.float32)
    quality = measure_pcm16(_pcm(values), sample_rate=16_000)
    assert quality.clipping_ratio == 1.0
    assert quality.peak_dbfs >= -0.1


def test_duration_uses_the_real_sample_count() -> None:
    values = np.zeros(8_000, dtype=np.float32)
    quality = measure_pcm16(_pcm(values), sample_rate=16_000)
    assert quality.duration_seconds == 0.5


def test_odd_byte_length_is_rejected() -> None:
    import pytest

    with pytest.raises(ValueError, match="odd"):
        measure_pcm16(b"\x00", sample_rate=16_000)
