"""Near-duplicate detection for accepted positive recordings.

The fingerprint is the mean and standard deviation of the log-Mel features.
It is cheap, deterministic and good enough to catch an accidental double-save;
it is reported as a *warning*, never used to silently drop a sample.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import numpy as np

from .features import log_mel_from_file

DEFAULT_THRESHOLD = 0.995


@dataclass(frozen=True)
class DuplicatePair:
    left: str
    right: str
    similarity: float

    def to_dict(self) -> dict[str, object]:
        return {
            "left": self.left,
            "right": self.right,
            "similarity": round(self.similarity, 6),
        }


def fingerprint(path: Path) -> np.ndarray:
    features = log_mel_from_file(path)
    vector = np.concatenate(
        [features.mean(axis=1), features.std(axis=1)]
    ).astype(np.float64)
    norm = float(np.linalg.norm(vector))
    if norm == 0.0:
        return vector
    return vector / norm


def find_duplicates(
    samples: list[tuple[str, Path]],
    *,
    threshold: float = DEFAULT_THRESHOLD,
) -> list[DuplicatePair]:
    fingerprints: list[tuple[str, np.ndarray]] = []
    for sample_id, path in samples:
        try:
            fingerprints.append((sample_id, fingerprint(path)))
        except Exception:
            continue
    pairs: list[DuplicatePair] = []
    for left in range(len(fingerprints)):
        left_id, left_vector = fingerprints[left]
        for right in range(left + 1, len(fingerprints)):
            right_id, right_vector = fingerprints[right]
            similarity = float(np.dot(left_vector, right_vector))
            if similarity >= threshold:
                pairs.append(
                    DuplicatePair(left=left_id, right=right_id, similarity=similarity)
                )
    return pairs
