from __future__ import annotations

from pathlib import Path

import pytest

from support import make_dataset
from walsey_wake.dataset import load_manifest
from walsey_wake.splits import (
    SplitError,
    assert_held_out_has_negatives,
    assert_held_out_has_positives,
    split_samples,
)


def test_sessions_are_not_split_across_sets(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=9, sessions=3, negatives=6, noise=1)
    dataset = load_manifest(tmp_path)
    split = split_samples(dataset.samples, seed=7)
    by_id = {sample.id: sample for sample in dataset.samples}

    def keys(ids: tuple[str, ...]) -> set[str]:
        return {by_id[sample_id].session_id for sample_id in ids}

    train = keys(split.train)
    validation = keys(split.validation)
    test = keys(split.test)
    assert not (train & validation)
    assert not (train & test)
    assert not (validation & test)
    assert train | validation | test == {sample.session_id for sample in dataset.samples if sample.accepted}


def test_split_is_deterministic_for_a_seed(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=9, sessions=4, negatives=6, noise=1)
    dataset = load_manifest(tmp_path)
    first = split_samples(dataset.samples, seed=11)
    second = split_samples(dataset.samples, seed=11)
    assert first == second


def test_single_session_is_refused_by_default(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=3, sessions=1, negatives=2, noise=0)
    dataset = load_manifest(tmp_path)
    with pytest.raises(SplitError, match="at least 3 sessions"):
        split_samples(dataset.samples)


def test_single_session_can_be_allowed_for_smoke(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=3, sessions=1, negatives=2, noise=0)
    dataset = load_manifest(tmp_path)
    split = split_samples(dataset.samples, allow_single_session=True)
    assert split.train


def test_held_out_split_must_contain_a_positive(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=6, noise=0)
    dataset = load_manifest(tmp_path)
    split = split_samples(dataset.samples, seed=3)
    with pytest.raises(SplitError, match="contains no positive"):
        assert_held_out_has_positives(
            type(split)(
                train=split.train,
                validation=(),
                test=split.test,
            ),
            dataset.samples,
        )


def test_held_out_split_must_contain_a_negative(tmp_path: Path) -> None:
    make_dataset(tmp_path, positives=6, sessions=3, negatives=6, noise=0)
    dataset = load_manifest(tmp_path)
    split = split_samples(dataset.samples, seed=3)
    by_id = {sample.id: sample for sample in dataset.samples}
    test_positives = tuple(
        sample_id
        for sample_id in split.test
        if by_id[sample_id].label == "positive"
    )
    assert test_positives
    without_negatives = type(split)(
        train=split.train,
        validation=split.validation,
        test=test_positives,
    )

    with pytest.raises(SplitError, match="contains no negative"):
        assert_held_out_has_negatives(without_negatives, dataset.samples)
    assert_held_out_has_negatives(
        without_negatives, dataset.samples, required=False
    )
