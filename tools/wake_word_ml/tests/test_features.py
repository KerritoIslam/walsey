from __future__ import annotations

import numpy as np
import pytest

from walsey_wake.features import (
    FRAMES,
    HOP_SAMPLES,
    N_MELS,
    WINDOW_SAMPLES,
    fit_window,
    log_mel_window,
    periodic_hann,
)
from walsey_wake.spec import DEFAULT_SPEC


def test_spec_consistency() -> None:
    DEFAULT_SPEC.validate()
    assert DEFAULT_SPEC.window_samples == DEFAULT_SPEC.hop_length * DEFAULT_SPEC.frames
    assert DEFAULT_SPEC.sample_rate == 16_000


def test_log_mel_shape_and_dtype() -> None:
    features = log_mel_window(np.zeros(WINDOW_SAMPLES, dtype=np.float32))
    assert features.shape == (N_MELS, FRAMES)
    assert features.dtype == np.float32


def test_log_mel_is_deterministic() -> None:
    rng = np.random.default_rng(3)
    samples = rng.standard_normal(WINDOW_SAMPLES).astype(np.float32) * 0.1
    first = log_mel_window(samples)
    second = log_mel_window(samples.copy())
    np.testing.assert_array_equal(first, second)


def test_periodic_hann_is_not_symmetric() -> None:
    window = periodic_hann(400)
    assert window.shape == (400,)
    assert window[0] == pytest.approx(0.0)
    assert window[-1] != pytest.approx(0.0)
    assert np.all(window >= 0.0)


def test_short_audio_is_left_padded() -> None:
    short = np.ones(1_000, dtype=np.float32) * 0.1
    window = fit_window(short)
    assert window.shape == (WINDOW_SAMPLES,)
    assert np.all(window[: WINDOW_SAMPLES - 1_000] == 0.0)


def test_silence_hits_the_log_floor() -> None:
    features = log_mel_window(np.zeros(WINDOW_SAMPLES, dtype=np.float32))
    np.testing.assert_allclose(features, np.log(1e-10), rtol=0, atol=1e-6)


def test_energy_increases_with_amplitude() -> None:
    t = np.arange(WINDOW_SAMPLES, dtype=np.float32) / 16_000.0
    quiet = log_mel_window(0.01 * np.sin(2 * np.pi * 440 * t))
    loud = log_mel_window(0.5 * np.sin(2 * np.pi * 440 * t))
    assert loud.mean() > quiet.mean()


def test_mel_filterbank_matches_shared_pipeline() -> None:
    """The wake tool and the intent pipeline must build the same filters."""

    pytest.importorskip("walsey_intent")
    from walsey_intent.audio_features import AudioFeatureConfig, _mel_filterbank

    from walsey_wake.features import mel_filterbank

    shared = _mel_filterbank(AudioFeatureConfig())
    ours = mel_filterbank().astype(np.float64)
    np.testing.assert_allclose(ours, shared, rtol=1e-6, atol=1e-9)
