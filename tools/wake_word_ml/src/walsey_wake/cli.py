"""Command-line entry point for the Walsey wake-word tool."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .dataset import load_manifest
from .validate import DEFAULT_READINESS, load_readiness, render_text, validate_dataset


def _validate(args: argparse.Namespace) -> int:
    policy = load_readiness(args.config)
    report = validate_dataset(Path(args.dataset), policy=policy)
    output = Path(args.out) if args.out else Path(args.dataset) / "reports"
    output.mkdir(parents=True, exist_ok=True)
    (output / "validation_report.json").write_text(
        json.dumps(report, indent=2) + "\n", encoding="utf-8"
    )
    text = render_text(report)
    (output / "validation_report.txt").write_text(text, encoding="utf-8")
    readiness = {
        "generatedAtUtc": report["generatedAtUtc"],
        "status": report["status"],
        "blockingReasons": report["blockingReasons"],
        "counts": report["counts"],
        "policy": report["policy"],
    }
    (output / "training_readiness.json").write_text(
        json.dumps(readiness, indent=2) + "\n", encoding="utf-8"
    )
    print(text)
    return 0 if report["status"]["trainingReady"] else 2


def _train(args: argparse.Namespace) -> int:
    from .train import TrainConfig, train

    config = TrainConfig(
        epochs=args.epochs,
        batch_size=args.batch_size,
        learning_rate=args.learning_rate,
        seed=args.seed,
        augment=not args.no_augment,
        smoke=args.smoke,
        allow_single_session=args.allow_single_session,
    )
    policy = load_readiness(args.config)
    report = train(
        Path(args.dataset),
        Path(args.out),
        config=config,
        readiness_policy=policy,
    )
    print(json.dumps(report["test"], indent=2))
    return 0


def _evaluate(args: argparse.Namespace) -> int:
    from .evaluate import evaluate_run

    evaluation = evaluate_run(Path(args.run))
    print(json.dumps(evaluation["metrics"], indent=2))
    return 0


def _export(args: argparse.Namespace) -> int:
    from .export_onnx import export_run

    info = export_run(
        Path(args.run),
        dataset_root=Path(args.dataset) if args.dataset else None,
        threshold=args.threshold,
    )
    print(json.dumps(info, indent=2))
    return 0


def _verify(args: argparse.Namespace) -> int:
    from .verify_onnx import verify_file

    info = verify_file(
        Path(args.model),
        manifest_path=Path(args.manifest) if args.manifest else None,
    )
    print(json.dumps(info, indent=2))
    return 0


def _import_negative(args: argparse.Namespace) -> int:
    from .import_negative import import_negative_audio

    report = import_negative_audio(
        Path(args.dataset),
        Path(args.source_dir),
        label=args.label,
        source=args.source,
        licence=args.licence,
        tags=args.tags,
        dry_run=args.dry_run,
    )
    print(json.dumps(report.to_dict(), indent=2))
    return 0


def _info(args: argparse.Namespace) -> int:
    dataset = load_manifest(Path(args.dataset))
    payload = {
        "datasetId": dataset.manifest.get("datasetId"),
        "samples": len(dataset.samples),
        "acceptedPositives": len(dataset.accepted_positives),
        "acceptedNegatives": len(dataset.accepted_negatives),
        "rejected": len(dataset.rejected),
        "capture": dataset.manifest.get("capture"),
    }
    print(json.dumps(payload, indent=2))
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="walsey-wake")
    sub = parser.add_subparsers(dest="command", required=True)

    validate = sub.add_parser("validate", help="validate the collected dataset")
    validate.add_argument("--dataset", required=True)
    validate.add_argument("--out")
    validate.add_argument(
        "--config",
        help="readiness policy JSON (default: configs/readiness.json next to the package)",
    )
    validate.set_defaults(handler=_validate)

    train = sub.add_parser("train", help="train, evaluate and export")
    train.add_argument("--dataset", required=True)
    train.add_argument("--out", required=True)
    train.add_argument("--epochs", type=int, default=40)
    train.add_argument("--batch-size", type=int, default=16)
    train.add_argument("--learning-rate", type=float, default=1e-3)
    train.add_argument("--seed", type=int, default=1337)
    train.add_argument("--config", help="readiness policy JSON")
    train.add_argument("--smoke", action="store_true")
    train.add_argument("--allow-single-session", action="store_true")
    train.add_argument("--no-augment", action="store_true")
    train.set_defaults(handler=_train)

    evaluate = sub.add_parser("evaluate", help="evaluate a completed run")
    evaluate.add_argument("--run", required=True)
    evaluate.set_defaults(handler=_evaluate)

    export = sub.add_parser("export", help="export a run to ONNX")
    export.add_argument("--run", required=True)
    export.add_argument("--dataset")
    export.add_argument("--threshold", type=float)
    export.set_defaults(handler=_export)

    verify = sub.add_parser("verify", help="verify an exported ONNX model")
    verify.add_argument("--model", required=True)
    verify.add_argument("--manifest")
    verify.set_defaults(handler=_verify)

    info = sub.add_parser("info", help="summarise a dataset")
    info.add_argument("--dataset", required=True)
    info.set_defaults(handler=_info)

    importer = sub.add_parser(
        "import-negative",
        help="copy an existing local negative/noise corpus into the dataset",
    )
    importer.add_argument("--dataset", required=True)
    importer.add_argument("--source-dir", required=True)
    importer.add_argument(
        "--label", choices=("negative", "noise"), default="noise"
    )
    importer.add_argument(
        "--source", required=True, help="human-readable corpus name"
    )
    importer.add_argument(
        "--licence",
        required=True,
        help="licence name/version, for example 'CC BY 4.0'",
    )
    importer.add_argument(
        "--tags", nargs="*", default=[], help="tags stored on every row"
    )
    importer.add_argument("--dry-run", action="store_true")
    importer.set_defaults(handler=_import_negative)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.command == "validate" and args.config is None:
        default = Path(__file__).resolve().parents[2] / "configs" / "readiness.json"
        args.config = str(default) if default.is_file() else None
    try:
        return int(args.handler(args))
    except (ValueError, RuntimeError, FileNotFoundError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
