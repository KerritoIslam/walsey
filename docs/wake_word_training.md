# Wake-word training, evaluation and ONNX export

Status: **tooling implemented and tested; no trained model is committed and no
wake-word metric is claimed.** `torch`, `onnx` and `onnxruntime` are optional
training dependencies and are not installed by default in this environment.
The Flutter side already has the matching feature transform, manifest checks,
model installer and ONNX scorer, so a verified export can be installed without
editing source code.

This document covers the terminal pipeline. Dataset collection is described in
[`wake_word_studio.md`](wake_word_studio.md); public negative corpora and
licences are in [`negative_data.md`](negative_data.md).

## 1. Environment

The shared WAV/polyphase-resampler code lives in `tools/voice_intent_ml`. Use
`py -3.13` explicitly; the bare `python` on this machine may point at an
unrelated environment.

```powershell
cd C:\Users\NITRO\Desktop\my_projects\walsey

# Shared audio helpers (required by the wake tool).
py -3.13 -m pip install -e tools/voice_intent_ml

# Validation only (numpy + scipy + pytest).
py -3.13 -m pip install -e "tools/wake_word_ml[dev]"

# Training, ONNX export and ONNX Runtime verification.
py -3.13 -m pip install -e "tools/wake_word_ml[train,dev]"
```

Pinned ranges are in `tools/wake_word_ml/pyproject.toml`: Python 3.11–3.13,
NumPy ≥ 2.1, SciPy ≥ 1.14, PyTorch ≥ 2.6, ONNX ≥ 1.17, ONNX Runtime ≥ 1.20,
pytest ≥ 8.3. There is no lockfile; record the versions a run used (they are
written into `training_report.json`).

## 2. Dataset prerequisites

Training refuses a dataset that is not **training ready**. Run validation
first; it exits with code `2` when blocked and prints the reasons.

```powershell
py -3.13 -m walsey_wake validate `
  --dataset "<dataset shown in Wake Word Studio>" `
  --out "<dataset>\reports"
```

Readiness is more than a positive count. The policy in
`tools/wake_word_ml/configs/readiness.json` requires:

| Requirement | Value |
|---|---:|
| Accepted positives | 50 |
| Recording sessions | 3 |
| Accepted negative audio | 600 s |
| Confusable negatives | 5 |
| Maximum near-duplicate ratio | 5% |
| Positive duration | 0.35–2.5 s |
| Held-out test positives | 5 |
| Held-out test negative audio | 30 s |
| Positive duration spread (p10–p90) | ≥ 0.1 s |
| Positive loudness spread (p10–p90) | ≥ 3 dB |

Structural checks are separate: every accepted WAV must be uncompressed PCM16,
mono, at least 16 kHz, with a header and SHA-256 that agree with the manifest.
The validator re-measures every file; it never trusts the stored quality values.

The splitter needs at least three sessions so whole sessions can be held out.
`--allow-single-session` exists only for a smoke run and is not a shortcut for a
real dataset.

## 3. Model and feature contract

### Architecture

`wake-dscnn-v1` is a depthwise-separable CNN chosen because no pretrained
"Walsey" model exists and the personal dataset is small:

| Property | Value |
|---|---|
| Input | `[1, 1, 64, 128]` float32 log-Mel |
| Output | `[1, 1]` float32 probability (sigmoid inside the graph) |
| Parameters | ~34 k |
| Front end | Conv 1→32, then four depthwise-separable blocks (32→64→64→128→128) |
| Pooling | global average |
| Classifier | dropout 0.2 + linear 128→1 |
| Runtime | one fixed-shape CPU graph, one 1.28 s window per score |

This is deliberately not an openWakeWord-style pretrained stack. Such a stack
would need synthetic-speech augmentation and pretrained embedding models that
are not part of this repository, and shipping borrowed weights would not be a
"Walsey" model.

### Feature spec `wake-logmel-v1`

The Python trainer and the Dart runtime implement the same numbers:

| Parameter | Value |
|---|---:|
| Sample rate | 16,000 Hz |
| Window | 20,480 samples (1.28 s) |
| Score hop | 1,280 samples (80 ms) |
| Analysis frame | 400 samples, periodic Hann |
| FFT | 512 |
| Analysis hop | 160 samples (10 ms) |
| Mel bands | 64, HTK, sum-normalized, 0–8000 Hz |
| Power | `(|X| / sum(window))²` |
| Log | natural log with a `1e-10` floor |
| Output | float32 `[64, 128]` |

Framing is explicit: take the last 20,480 samples (left-pad if shorter), frame
`i` starts at `i * 160`, each frame is zero-padded to 512 before the real FFT.
The transform lives in
`walsey_voice_speech/lib/src/wake/features/wake_logmel.dart` and mirrors
`tools/wake_word_ml/src/walsey_wake/features.py`.

### Parity

`walsey_voice_speech/test/wake_logmel_test.dart` compares the Dart transform
against the Python-generated golden vector in
`test/fixtures/wake_logmel_v1.f32` (float32, `[64, 128]`). It asserts the same
length and a maximum absolute difference below `1e-3`; the current run is well
inside that bound. If the feature spec changes, bump the version, regenerate the
fixture and retrain — never edit only one side.

```powershell
cd walsey_voice_speech
flutter test test/wake_logmel_test.dart
```

## 4. Train, evaluate, export

### One command

```powershell
py -3.13 -m walsey_wake train `
  --dataset "<dataset>" `
  --out "<dataset>\training"
```

`train` does all of the following:

1. validates the dataset against the readiness policy and refuses to continue
   when it is blocked;
2. splits accepted samples by session;
3. trains the DS-CNN on the training split only;
4. selects the threshold on the validation split;
5. evaluates the untouched test split once;
6. writes `training_report.json`, `splits.json` and `best.pt` under
   `<out>\runs\<run-id>\`;
7. exports `model.onnx` + `model.json` and copies them to
   `<dataset>\models\exported\`.

Useful options:

```powershell
py -3.13 -m walsey_wake train --dataset "<dataset>" --out "<dataset>\training" `
  --epochs 40 --batch-size 16 --learning-rate 0.001 --seed 1337

# No augmentation (ablation only; the default is on).
py -3.13 -m walsey_wake train --dataset "<dataset>" --out "<dataset>\training" --no-augment
```

### Splits

- Fractions: 70% train, 15% validation, 15% test, by **session**, seeded
  (`--seed`, default 1337).
- A session is never spread across splits: microphone, room and mood stay
  together, so the test set measures a different condition rather than a
  memorised take.
- The test split is touched only after the epoch loop. It is never used for
  early stopping or threshold selection.
- Both validation and test must contain at least one positive, or the splitter
  refuses the run.

### Augmentation

Applied to the **training split only**, on the waveform before feature
extraction:

- speed perturbation 0.9–1.1×;
- gain −6 … +6 dB;
- time shift ±800 samples;
- background noise mixed at 5–20 dB SNR, using noise recordings from the
  training split only;
- peak limit at 0.99.

Validation and test always use the unmodified waveform. Noise beds are selected
from training-split `noise` recordings, so a held-out noise file cannot leak
into augmentation.

### Loss, optimiser and early stopping

- `BCEWithLogitsLoss` with `pos_weight = negatives / positives` from the
  training split, because negatives outnumber positives.
- AdamW, learning rate `1e-3`, weight decay `1e-4`.
- Cosine annealing over the configured epochs.
- Batch size 16, dropout 0.2, early stopping after 8 epochs without a
  validation-loss improvement (patience), maximum 40 epochs.
- CPU only. There is no GPU requirement and no cloud step.

### Threshold

`_best_threshold` picks the threshold on the **validation** split: the highest
score cutoff that keeps false positives at or below 1% of validation negatives.
It is clamped to `0.01…0.999`. The test split then uses that fixed threshold.
The exported manifest stores the threshold and `requiredConsecutiveFrames`
(default 2); the app does not tune either at runtime.

### Metrics

`training_report.json` contains literal counts and rates for validation and
test:

| Field | Meaning |
|---|---|
| `threshold` | fixed validation-selected threshold |
| `truePositives`, `falseNegatives`, `falsePositives`, `trueNegatives` | counts |
| `detectionRate` | `TP / (TP + FN)` |
| `falseRejectionRate` | `FN / (TP + FN)` |
| `falseAcceptanceRate` | `FP / (FP + TN)` |
| `rocAuc` | rank-based AUC |
| `falseActivationsPerHour` | test false positives ÷ test negative seconds × 3600 |
| `testNegativeSeconds` | real negative duration in the test split |

The report also records the dataset id and manifest digest, the split ids, item
counts, model parameter count, epoch history, Python/platform/PyTorch/NumPy
versions and explicit notes. It says **single-speaker** unless other speakers
were actually added. Do not quote these numbers as speaker-independent.

### Re-evaluate a run

```powershell
py -3.13 -m walsey_wake evaluate --run "<dataset>\training\runs\<run-id>"
```

This reloads `best.pt`, rebuilds the validation and test loaders from the saved
split and dataset path, re-selects the threshold on validation and writes
`evaluation.json`. It fails if the original dataset folder no longer exists, so
keep the dataset until evaluation is done.

### Export and verify separately

`train` already exports. To re-export or verify:

```powershell
py -3.13 -m walsey_wake export `
  --run "<dataset>\training\runs\<run-id>" `
  --dataset "<dataset>"

py -3.13 -m walsey_wake verify `
  --model "<dataset>\models\exported\model.onnx"
```

`export` loads `best.pt`, exports with opset 17 and constant folding, applies
sigmoid inside the graph, writes the manifest, runs verification and copies the
pair to `models\exported`. `verify` can run with only ONNX + ONNX Runtime
installed.

### Smoke run without personal audio

```powershell
py -3.13 -m walsey_wake train --smoke --out "$env:TEMP\walsey-wake-smoke"
```

The smoke path generates a tiny synthetic dataset under the output folder,
allows a single session and disables augmentation. It proves the code path
works; it is **not** a model and its metrics mean nothing about "Walsey".

## 5. ONNX verification

`verify_model` checks, before a model can be installed:

- `onnx.checker` passes;
- exactly one input and one output;
- input name `input`, output name `prob`;
- input shape `[1, 1, 64, 128]`, output shape `[1, 1]`;
- both dtypes are float32;
- two runs on the same probe are bit-identical (deterministic);
- output is finite and inside `0..1`;
- when a PyTorch wrapper is available, max absolute parity difference is
  ≤ `1e-5`;
- model SHA-256 and byte size match the manifest;
- a CPU benchmark reports `cpuLatencyMs` over 20 runs.

Verification is written into `model.json` under `verification`. The benchmark is
recorded **before** any quantization discussion. No quantized model is produced
or shipped by this tool; adding one would require re-running parity, digest and
runtime checks and a new feature/manifest decision.

## 6. Runtime contract and installation

The exported pair is:

```text
<dataset>\models\exported\
  model.onnx
  model.json
```

`model.json` contains `schemaVersion`, `id`, `featureSpec`, `sampleRate`,
`frameSamples`, `windowSamples`, input/output names, shapes and dtypes,
`threshold`, `requiredConsecutiveFrames`, `modelFile`, `sha256`, `sizeBytes`,
`metrics`, `dataset` and `trainingRun`.

The app accepts it only if:

- `featureSpec == wake-logmel-v1`;
- `sampleRate == 16000`;
- `windowSamples == 20480`;
- `frameSamples == 1280`;
- `inputShape == [1, 1, 64, 128]`, `outputShape == [1, 1]`;
- `threshold` is in `0..1`;
- `requiredConsecutiveFrames >= 1`;
- the ONNX size and SHA-256 match.

Install it from **Wake Word Studio → Training and model → Install model** (tick
**Replace the installed model** to swap an existing one). The store stages,
verifies and atomically swaps into
`<application support>/walsey_models/wake-walsey/`. A failed check leaves the
old model intact. Restart the app afterwards: `WakeRuntime.resolve()` reads and
verifies the model once at startup.

At runtime `WalseyOnnxScorer` keeps a rolling 20,480-sample window, scores one
window per 1,280-sample hop, uses a CPU session, checks tensor names and a
warm-up inference, and disposes every tensor. `OnnxWakeWordDetector` owns
capture, threshold, consecutive-frame and duplicate policy;
`WakeWordCommandLoop` owns pre-roll, VAD, detector stop and batch decode. No
wake code path sends a BLE frame, and a detection still goes through the normal
parser/registry/executor.

## 7. Reproducing a run

1. Keep the dataset folder (including `metadata/manifest.json`) unchanged.
2. Record the command, seed, `training_report.json` and `model.json`.
3. Compare `dataset.manifestSha256` and the split ids before trusting a
   comparison between runs.
4. Use the same feature spec and the same app-side parity fixture.
5. Re-run `verify` before installing; do not copy an unverified `model.onnx`.

## 8. Tests

```powershell
cd C:\Users\NITRO\Desktop\my_projects\walsey
py -3.13 -m pytest -q tools/wake_word_ml
```

The suite uses synthetic WAVs only. It covers the manifest schema, feature
determinism and shapes, quality measurements, session-aware splits, readiness
and structural validation, duplicate detection, negative import, ONNX
verification and a smoke training/export path. `test_smoke_train.py` and
`test_onnx_verify.py` skip when `torch`/`onnx` are absent; that is why a default
run reports skips.

Dart side:

```powershell
cd walsey_voice_speech
flutter test test/wake_logmel_test.dart
flutter test test/wake_model_store_test.dart
```

## 9. Known limits

- No trained "Walsey" model exists in the repository; no detection rate,
  false-acceptance rate or latency is claimed here.
- The dataset is personal and single-speaker unless other speakers are added.
  Reports say so; the numbers are not speaker-independent.
- Windows and Android ONNX Runtime loading and real wake detection are not yet
  verified against hardware. The scorer is tested against a fake runtime seam,
  and the manifest/store logic is tested with synthetic files.
- The Android foreground service remains compile-only; background listening is
  not verified on a device.
- Vosk's phonetic proxy measured 0/36 positives and 0/60 false activations, so
  it is not a production substitute. The DS-CNN path is the one this tool
  trains.
- Quantization is not implemented. Benchmark before considering it, and re-run
  parity and digest checks if it is ever added.
