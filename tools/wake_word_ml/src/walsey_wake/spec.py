"""The single wake-word feature/model contract.

Both the Python trainer and the Dart runtime implement exactly these numbers.
Changing anything here is a new feature spec, not a tweak: bump
``FEATURE_SPEC_VERSION``, regenerate the parity fixtures and retrain.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass

FEATURE_SPEC_VERSION = "wake-logmel-v1"
MODEL_SCHEMA_VERSION = 1

SAMPLE_RATE = 16_000
WINDOW_SAMPLES = 20_480  # 1.28 s of context
HOP_SAMPLES = 1_280  # 80 ms between scores
FRAMES = 128
N_FFT = 512
WIN_LENGTH = 400
HOP_LENGTH = 160
N_MELS = 64
F_MIN_HZ = 0.0
F_MAX_HZ = 8_000.0
LOG_FLOOR = 1e-10
WINDOW_FUNCTION = "periodic-hann"
MEL_SCALE = "htk"
MEL_NORMALIZATION = "sum"

INPUT_NAME = "input"
OUTPUT_NAME = "prob"
INPUT_SHAPE = (1, 1, N_MELS, FRAMES)
OUTPUT_SHAPE = (1, 1)
INPUT_DTYPE = "float32"
OUTPUT_DTYPE = "float32"


@dataclass(frozen=True)
class FeatureSpec:
    version: str = FEATURE_SPEC_VERSION
    sample_rate: int = SAMPLE_RATE
    window_samples: int = WINDOW_SAMPLES
    hop_samples: int = HOP_SAMPLES
    frames: int = FRAMES
    n_fft: int = N_FFT
    win_length: int = WIN_LENGTH
    hop_length: int = HOP_LENGTH
    n_mels: int = N_MELS
    f_min_hz: float = F_MIN_HZ
    f_max_hz: float = F_MAX_HZ
    log_floor: float = LOG_FLOOR
    window: str = WINDOW_FUNCTION
    mel_scale: str = MEL_SCALE
    mel_normalization: str = MEL_NORMALIZATION

    def to_dict(self) -> dict[str, object]:
        return asdict(self)

    def validate(self) -> None:
        if self.window_samples != self.hop_length * self.frames:
            raise ValueError(
                "window_samples must equal hop_length * frames "
                f"({self.window_samples} != {self.hop_length} * {self.frames})"
            )
        if self.hop_samples % self.hop_length != 0:
            raise ValueError("hop_samples must be a multiple of hop_length")
        if self.n_fft < self.win_length:
            raise ValueError("n_fft must be >= win_length")
        if not 0 <= self.f_min_hz < self.f_max_hz <= self.sample_rate / 2:
            raise ValueError("frequency bounds must lie inside Nyquist")


DEFAULT_SPEC = FeatureSpec()
DEFAULT_SPEC.validate()
