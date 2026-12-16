"""Offline Walsey wake-word dataset, training and ONNX tooling."""

from __future__ import annotations

__version__ = "0.1.0"

from .spec import (
    FEATURE_SPEC_VERSION,
    INPUT_SHAPE,
    OUTPUT_SHAPE,
    SAMPLE_RATE,
    WINDOW_SAMPLES,
)

__all__ = [
    "FEATURE_SPEC_VERSION",
    "INPUT_SHAPE",
    "OUTPUT_SHAPE",
    "SAMPLE_RATE",
    "WINDOW_SAMPLES",
    "__version__",
]
