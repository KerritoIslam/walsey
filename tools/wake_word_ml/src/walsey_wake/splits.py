"""Session-aware train/validation/test splits.

Recordings from one session are never spread across splits: a session shares
microphone, room and mood, so splitting inside it leaks those conditions into
the test set. The test split is selected once and never used for threshold
tuning.
"""

from __future__ import annotations

import math
import random
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Iterable

from .dataset import Sample


class SplitError(ValueError):
    """The dataset cannot be split without leaking a session."""


@dataclass(frozen=True)
class Split:
    train: tuple[str, ...]
    validation: tuple[str, ...]
    test: tuple[str, ...]

    def to_dict(self) -> dict[str, list[str]]:
        return {
            "train": list(self.train),
            "validation": list(self.validation),
            "test": list(self.test),
        }


def _timestamp(sample: Sample) -> float:
    try:
        return datetime.fromisoformat(
            sample.recorded_at_utc.replace("Z", "+00:00")
        ).timestamp()
    except ValueError:
        return 0.0


def session_key(sample: Sample) -> str:
    return sample.session_id or f"sample:{sample.id}"


def split_samples(
    samples: Iterable[Sample],
    *,
    seed: int = 1337,
    validation_fraction: float = 0.15,
    test_fraction: float = 0.15,
    allow_single_session: bool = False,
) -> Split:
    accepted = [sample for sample in samples if sample.accepted]
    if not accepted:
        raise SplitError("no accepted samples to split")
    if not 0 < validation_fraction < 1 or not 0 < test_fraction < 1:
        raise SplitError("split fractions must lie strictly between 0 and 1")
    if validation_fraction + test_fraction >= 1:
        raise SplitError("validation + test fractions must be below 1")

    groups: dict[str, list[Sample]] = {}
    for sample in accepted:
        groups.setdefault(session_key(sample), []).append(sample)
    keys = sorted(groups, key=lambda key: min(_timestamp(s) for s in groups[key]))
    rng = random.Random(seed)
    if len(keys) < 3 and allow_single_session:
        # Smoke-only path: split individual samples so a single-session
        # fixture can exercise the trainer. Never used for a real run.
        rng.shuffle(accepted)
        count = len(accepted)
        test_count = max(1, math.floor(count * test_fraction))
        validation_count = max(1, math.floor(count * validation_fraction))
        while test_count + validation_count >= count:
            if test_count >= validation_count and test_count > 1:
                test_count -= 1
            elif validation_count > 1:
                validation_count -= 1
            else:
                break
        test_ids = {sample.id for sample in accepted[:test_count]}
        validation_ids = {
            sample.id
            for sample in accepted[test_count : test_count + validation_count]
        }
        train_ids = {
            sample.id for sample in accepted
        } - test_ids - validation_ids
        if not train_ids:
            raise SplitError("the split would leave no training sample")
        return Split(
            train=tuple(sorted(train_ids)),
            validation=tuple(sorted(validation_ids)),
            test=tuple(sorted(test_ids)),
        )

    if len(keys) < 3 and not allow_single_session:
        raise SplitError(
            f"only {len(keys)} recording session(s); record at least 3 sessions "
            "so validation and test can hold out whole sessions "
            "(use --allow-single-session only for a smoke run)"
        )

    rng.shuffle(keys)
    count = len(keys)
    test_count = max(1, math.floor(count * test_fraction))
    validation_count = max(1, math.floor(count * validation_fraction))
    while test_count + validation_count >= count:
        if test_count >= validation_count and test_count > 1:
            test_count -= 1
        elif validation_count > 1:
            validation_count -= 1
        else:
            break

    test_keys = set(keys[:test_count])
    validation_keys = set(keys[test_count : test_count + validation_count])
    train_keys = set(keys) - test_keys - validation_keys
    if not train_keys:
        raise SplitError("the split would leave no training session")

    def ids(selected: set[str]) -> tuple[str, ...]:
        return tuple(
            sorted(
                sample.id
                for key in selected
                for sample in groups[key]
            )
        )

    return Split(
        train=ids(train_keys),
        validation=ids(validation_keys),
        test=ids(test_keys),
    )


def assert_held_out_has_positives(
    split: Split,
    samples: Iterable[Sample],
) -> None:
    by_id = {sample.id: sample for sample in samples}
    for name, ids in (
        ("validation", split.validation),
        ("test", split.test),
    ):
        if not any(by_id[sample_id].label == "positive" for sample_id in ids):
            raise SplitError(
                f"the {name} split contains no positive recording; record more "
                "sessions or lower the held-out fraction"
            )


def assert_held_out_has_negatives(
    split: Split,
    samples: Iterable[Sample],
    *,
    required: bool = True,
) -> None:
    """Refuse a held-out split with no negative audio.

    A test split without negatives cannot measure false acceptance, and a
    validation split without negatives cannot select a threshold. Imported
    corpora are grouped into one session per source, so importing a single
    source can leave every negative in one split; the error says what to do
    instead of reporting a misleading 0% false-acceptance rate.
    """

    if not required:
        return
    by_id = {sample.id: sample for sample in samples}
    for name, ids in (
        ("validation", split.validation),
        ("test", split.test),
    ):
        if not any(
            by_id[sample_id].label in ("negative", "noise") for sample_id in ids
        ):
            raise SplitError(
                f"the {name} split contains no negative recording; record or "
                "import negatives in at least two separate sessions/sources so "
                "both held-out splits contain ordinary speech or noise"
            )
