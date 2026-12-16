"""Offline wake-word feature extraction and augmentation.

The transform is defined here once and mirrored in
``walsey_voice_speech/lib/src/wake/features/wake_logmel.dart``. It deliberately
does not use ``scipy.signal.stft``: the framing rule is explicit so the Dart
implementation can match it exactly and a golden-vector test can prove it.

Framing rule (``wake-logmel-v1``):

* take the last ``WINDOW_SAMPLES`` samples, zero-padding on the left if shorter;
* frame ``i`` starts at ``i * HOP_LENGTH`` for ``i`` in ``0..FRAMES-1``;
* each 400-sample frame is multiplied by a periodic Hann window and zero-padded
  to 512 samples before the real FFT;
* power is ``|X| / sum(window)`` squared;
* 64 sum-normalized HTK mel filters (0..8000 Hz) are applied;
* the result is ``log(max(power, 1e-10))`` as float32 ``[64, 128]``.
"""

from __future__ import annotations

import math
import wave
from pathlib import Path
from typing import Any

import numpy as np

from .spec import (
    DEFAULT_SPEC,
    F_MAX_HZ,
    F_MIN_HZ,
    FRAMES,
    HOP_LENGTH,
    HOP_SAMPLES,
    LOG_FLOOR,
    N_FFT,
    N_MELS,
    SAMPLE_RATE,
    WIN_LENGTH,
    WINDOW_SAMPLES,
)

try:  # The shared pipeline is a sibling editable package.
    from walsey_intent.audio_features import AudioProcessingError, load_wav
except ImportError as error:  # pragma: no cover - exercised by the CLI guard
    raise ImportError(
        "walsey_intent is not installed. Run:\n"
        "  py -3.13 -m pip install -e tools/voice_intent_ml"
    ) from error


class FeatureError(ValueError):
    """The audio or configuration cannot produce wake features."""


def periodic_hann(length: int) -> np.ndarray:
    """Hann window matching ``fftbins=True`` (not ``np.hanning``)."""

    if length <= 0:
        raise FeatureError("window length must be positive")
    n = np.arange(length, dtype=np.float64)
    return (0.5 - 0.5 * np.cos(2.0 * math.pi * n / length)).astype(np.float32)


def mel_filterbank() -> np.ndarray:
    """64 sum-normalized HTK mel filters for a 512-point FFT at 16 kHz."""

    def hz_to_mel(hz: np.ndarray) -> np.ndarray:
        return 2595.0 * np.log10(1.0 + hz / 700.0)

    def mel_to_hz(mel: np.ndarray) -> np.ndarray:
        return 700.0 * (np.power(10.0, mel / 2595.0) - 1.0)

    edges = np.linspace(
        hz_to_mel(np.array([F_MIN_HZ]))[0],
        hz_to_mel(np.array([F_MAX_HZ]))[0],
        N_MELS + 2,
    )
    hz_edges = mel_to_hz(edges)
    frequencies = np.fft.rfftfreq(N_FFT, d=1.0 / SAMPLE_RATE)
    filters = np.zeros((N_MELS, frequencies.size), dtype=np.float64)
    for band in range(N_MELS):
        left, center, right = hz_edges[band : band + 3]
        rising = (frequencies - left) / (center - left)
        falling = (right - frequencies) / (right - center)
        filters[band] = np.maximum(0.0, np.minimum(rising, falling))
        total = filters[band].sum()
        if total == 0:
            raise FeatureError("empty mel band; the spec is inconsistent")
        filters[band] /= total
    return filters.astype(np.float32)


_MEL = mel_filterbank()
_WINDOW = periodic_hann(WIN_LENGTH)


def read_wav(path: Path) -> np.ndarray:
    """Read a PCM16 WAV as mono float32 at 16 kHz.

    Reuses the tested loader from ``tools/voice_intent_ml`` so 48 kHz studio
    recordings and 16 kHz captures go through the same polyphase resampler.
    """

    try:
        clip = load_wav(Path(path))
    except AudioProcessingError as error:
        raise FeatureError(f"{path}: {error}") from error
    return np.asarray(clip.samples, dtype=np.float32)


def read_wav_metadata(path: Path) -> dict[str, int]:
    """Return the raw WAV header values without resampling."""

    try:
        with wave.open(str(path), "rb") as handle:
            return {
                "channels": handle.getnchannels(),
                "sample_rate": handle.getframerate(),
                "bits_per_sample": handle.getsampwidth() * 8,
                "frames": handle.getnframes(),
                "compression": handle.getcomptype(),
            }
    except (wave.Error, EOFError) as error:
        raise FeatureError(f"{path}: not a readable WAV file") from error


def fit_window(samples: np.ndarray, *, left_pad: bool = True) -> np.ndarray:
    """Return exactly ``WINDOW_SAMPLES`` samples, padding or cropping."""

    values = np.asarray(samples, dtype=np.float32)
    if values.ndim != 1:
        raise FeatureError(f"expected mono audio, got shape {values.shape}")
    if values.size == 0:
        raise FeatureError("audio contains no samples")
    if not np.isfinite(values).all():
        raise FeatureError("audio contains NaN or infinity")
    if values.size >= WINDOW_SAMPLES:
        return values[-WINDOW_SAMPLES:].copy()
    missing = WINDOW_SAMPLES - values.size
    if left_pad:
        return np.pad(values, (missing, 0))
    return np.pad(values, (0, missing))


def log_mel_window(samples: np.ndarray) -> np.ndarray:
    """Transform one 1.28 s window into float32 ``[64, 128]`` features."""

    values = fit_window(samples)
    padded = np.pad(values, (0, WIN_LENGTH))
    windows = np.lib.stride_tricks.sliding_window_view(padded, WIN_LENGTH)[
        ::HOP_LENGTH
    ][:FRAMES]
    if windows.shape[0] != FRAMES:
        raise FeatureError(
            f"framing produced {windows.shape[0]} frames, expected {FRAMES}"
        )
    spectrum = np.fft.rfft(windows * _WINDOW, n=N_FFT, axis=1)
    power = np.square(np.abs(spectrum) / float(_WINDOW.sum()), dtype=np.float64)
    mel_power = _MEL @ power.T
    features = np.log(np.maximum(mel_power, LOG_FLOOR))
    return np.asarray(features, dtype=np.float32)


def log_mel_from_file(path: Path) -> np.ndarray:
    return log_mel_window(read_wav(path))


def frame_offsets(total: int, *, hop: int = HOP_SAMPLES) -> list[int]:
    """Start offsets for scoring windows inside a longer recording."""

    if total < WINDOW_SAMPLES:
        return [0]
    return list(range(0, total - WINDOW_SAMPLES + 1, hop))


def window_at(samples: np.ndarray, start: int) -> np.ndarray:
    values = np.asarray(samples, dtype=np.float32)
    chunk = values[start : start + WINDOW_SAMPLES]
    if chunk.size < WINDOW_SAMPLES:
        chunk = np.pad(chunk, (0, WINDOW_SAMPLES - chunk.size))
    return chunk


# --- augmentation ---------------------------------------------------------


def augment_waveform(
    samples: np.ndarray,
    rng: np.random.Generator,
    *,
    noise: np.ndarray | None = None,
    allow_speed: bool = True,
) -> np.ndarray:
    """Mild, label-preserving augmentation applied to the waveform.

    The original file is never modified. Augmentation is only used on the
    training split; validation and test always use the unmodified waveform.
    """

    values = np.asarray(samples, dtype=np.float32)
    if values.size == 0:
        raise FeatureError("cannot augment empty audio")

    if allow_speed:
        speed = float(rng.uniform(0.9, 1.1))
        if abs(speed - 1.0) > 1e-3:
            target = max(1, int(round(values.size / speed)))
            source_positions = np.linspace(0, values.size - 1, target)
            values = np.interp(
                source_positions,
                np.arange(values.size),
                values,
            ).astype(np.float32)

    gain_db = float(rng.uniform(-6.0, 6.0))
    values = values * (10.0 ** (gain_db / 20.0))

    shift = int(rng.integers(-800, 801))
    if shift > 0:
        values = np.concatenate([np.zeros(shift, np.float32), values])
    elif shift < 0:
        values = values[-shift:]

    if noise is not None and noise.size:
        snr_db = float(rng.uniform(5.0, 20.0))
        start = int(rng.integers(0, max(1, noise.size - values.size)))
        bed = noise[start : start + values.size]
        if bed.size < values.size:
            bed = np.pad(bed, (0, values.size - bed.size))
        signal_power = float(np.mean(values**2)) or 1e-8
        noise_power = float(np.mean(bed**2)) or 1e-8
        target_noise = signal_power / (10.0 ** (snr_db / 10.0))
        values = values + bed * math.sqrt(target_noise / noise_power)

    peak = float(np.max(np.abs(values)))
    if peak > 0.99:
        values = values * (0.99 / peak)
    return values.astype(np.float32)


def features_from_windows(windows: np.ndarray) -> np.ndarray:
    """Stack ``[N, WINDOW_SAMPLES]`` into ``[N, 1, 64, 128]``."""

    values = np.asarray(windows, dtype=np.float32)
    if values.ndim != 2 or values.shape[1] != WINDOW_SAMPLES:
        raise FeatureError(
            f"expected [N, {WINDOW_SAMPLES}] windows, got {values.shape}"
        )
    stacked = np.stack([log_mel_window(row) for row in values], axis=0)
    return stacked[:, np.newaxis, :, :]


def spec_summary() -> dict[str, Any]:
    return DEFAULT_SPEC.to_dict()
