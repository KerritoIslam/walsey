# Walsey wake-word ML tool

Offline dataset validation, training, evaluation and ONNX export for the
personal "Walsey" wake word.

The Flutter **Wake Word Studio** writes recordings and metadata. This tool never
records, never uploads and never downloads anything implicitly.

## Environment

The shared log-Mel/WAV code lives in `tools/voice_intent_ml`. Install both
editable packages with the pinned training extras:

```powershell
cd C:\Users\NITRO\Desktop\my_projects\walsey
py -3.13 -m pip install -e tools/voice_intent_ml
py -3.13 -m pip install -e "tools/wake_word_ml[train,dev]"
```

`python` on this machine may point at an unrelated virtual environment; always
use `py -3.13`.

## Commands

```powershell
# Validate the dataset the app collected. <dataset> is the path shown in
# Wake Word Studio (…\walsey_wakeword).
py -3.13 -m walsey_wake validate --dataset "<dataset>" --out "<dataset>\reports"

# Import an existing local negative/noise corpus (no download happens here).
# Only PCM16 mono WAVs at >= 16 kHz are accepted; the source and licence are
# stored on every row.
py -3.13 -m walsey_wake import-negative `
  --dataset "<dataset>" `
  --source-dir "<folder-with-wavs>" `
  --label noise `
  --source "Corpus name" `
  --licence "CC BY 4.0" `
  --tags imported

# Train, evaluate and export. Refuses a dataset that is not training-ready.
# The export is written to <dataset>\models\exported (model.onnx + model.json).
py -3.13 -m walsey_wake train --dataset "<dataset>" --out "<dataset>\training"

# Evaluate the best checkpoint on the held-out test split.
py -3.13 -m walsey_wake evaluate --run "<dataset>\training\runs\<run-id>"

# Export and verify ONNX (also runs at the end of train).
py -3.13 -m walsey_wake export --run "<dataset>\training\runs\<run-id>" --dataset "<dataset>"
py -3.13 -m walsey_wake verify --model "<dataset>\models\exported\model.onnx"

# Exercise the whole chain without personal audio.
py -3.13 -m walsey_wake train --smoke --out "<temp>\walsey-wake-smoke"
```

## Honesty rules

- No personal recording is uploaded, transcribed by a cloud service or used to
  train anything outside this machine.
- A run is only `trainingReady` when `configs/readiness.json` passes. Fifty
  positives alone are not enough.
- The dataset is single-speaker unless you add other speakers; reports say so
  and never claim speaker-independent accuracy.
- Test metrics come from sessions held out before training. The test split is
  never used for threshold selection.
