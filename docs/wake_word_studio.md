# Wake Word Studio: local dataset collection

Status: **implemented and dev-only.** The page records a personal "Walsey"
dataset on the device. It does not train, transcribe, upload or install a model
by itself. Training and export are terminal commands (see
[`wake_word_training.md`](wake_word_training.md)); public negative corpora are
covered in [`negative_data.md`](negative_data.md).

The page is hidden unless the app is compiled with
`--dart-define=WALSEY_WAKE_STUDIO=true`. It is not part of normal navigation and
must not be treated as a shipped feature.

## Opening it

```powershell
cd apps/walsey
flutter pub get

# Windows
flutter run -d windows --dart-define=WALSEY_WAKE_STUDIO=true

# Android (use the device id from `flutter devices`)
flutter run -d <android-device-id> --dart-define=WALSEY_WAKE_STUDIO=true
```

With the flag, **Wake Studio** appears in the desktop sidebar and in
**Settings → Developer tools**. Without it, the page is absent and the Settings
row is not rendered. A normal build never exposes the recorder.

The page shows the exact dataset path. On Windows it is under the application
support directory (`%APPDATA%\...`); on Android it is inside the app's private
files area. Do not guess the path from another machine; use the path the page
prints.

## What the page records

- **Positive**: one clear "Walsey", 0.35–2.5 s, no other words.
- **Ordinary speech**: other words, names and near-misses ("wall see", "waltz",
  "while", "Wall Street"). Tag the deliberate confusables with `confusable`.
- **Noise**: room tone, music, TV, fans, traffic. No speech is required.

The label is stored on every row. Positives and negatives never share a folder,
and a rejected take is written to `rejected/`, not silently deleted.

### Capture format

- Mono **PCM16 WAV**, written by the app's existing WAV encoder.
- The WAV keeps the sample rate the microphone delivered (the Studio asks for
  48 kHz). It is **not** resampled, compressed, normalised or trimmed.
- Training resamples to 16 kHz explicitly with the shared polyphase loader, so
  the original recording stays available for re-training and inspection.
- One take = one file + one manifest row + a SHA-256 of the WAV bytes.

### Metadata per recording

`metadata/manifest.json` (schema version 1) stores, for every take:

| Field | Meaning |
|---|---|
| `id` | `positive_0001`, `negative_0001`, `noise_0001`, … (monotonic, never reused) |
| `label` | `positive`, `negative` or `noise` |
| `file` | relative path such as `positive/positive_0001.wav` |
| `accepted` | whether the take passed the quality gate |
| `recordedAtUtc` | UTC timestamp |
| `sessionId` | recording session id; used for session-aware splits |
| `durationSeconds`, `sampleRate`, `channels`, `bitsPerSample`, `frames` | real WAV values |
| `sha256` | SHA-256 of the WAV bytes |
| `rejectionReasons` | empty when accepted |
| `tags` | free-form tags (for example `confusable`) |
| `quality` | peak/RMS dBFS, clipping ratio, silence ratio, DC offset, duration |
| `source`, `licence` | `studio` for app recordings; set by the importer for public corpora |

The manifest is written through a temporary file and renamed, and an existing
WAV path is never overwritten. IDs are allocated from the highest existing
number, so a delete does not make the next take reuse an old id.

### Quality gate

The recorder measures the take after capture. The page shows the real numbers;
it does not round a failure into a pass.

| Check | Positive | Ordinary speech / noise |
|---|---|---|
| Minimum duration | 0.35 s | 0.5 s |
| Maximum duration | 2.5 s | 60 s safety timer |
| Clipping ratio | ≤ 1% | ≤ 1% |
| Silence ratio | ≤ 90% | not applied |
| RMS | −45 … −3 dBFS | not applied |
| Safety timer | 10 s | 60 s |

Rejection reasons are exactly `captureFailed`, `empty`, `clipped`, `tooShort`,
`tooLong`, `tooMuchSilence`, `tooQuiet`, `tooLoud`, `maxDuration`. A take that
hits the safety timer is saved and marked rejected; it is never trimmed to look
valid. Rejected takes stay in the dataset so the collection history is honest,
but they are not counted as training samples.

There is **no arbitrary 50-sample cap**. The page records until you stop; the
readiness policy decides when enough is enough.

### Collection guidance

- Record at least 50 accepted positives across at least **3 sessions** (different
  days, rooms or microphone positions), not 50 takes in one sitting.
- Vary distance, speaking rate, volume and room tone. A model trained on one
  rigid delivery learns that delivery, not the phrase.
- Add ordinary speech and confusables continuously, not only at the end. Aim for
  at least two negative recordings per positive.
- Noise is kept separate from ordinary speech so validation can report both.
- Do not edit or "clean up" a WAV outside the app. The manifest digest will no
  longer match and validation will reject it.

## Dataset directory

Everything is under one persistent, discoverable root:

```text
<application support>/walsey_wakeword/
  metadata/
    manifest.json          # schemaVersion 1, datasetId, capture, samples[]
    sessions.json          # session ids, started/ended timestamps
  positive/                # accepted positives
  negative/                # accepted ordinary speech
  noise/                   # accepted noise
  rejected/                # every rejected take, with its reasons in the manifest
  validation/              # reserved for validation artifacts
  training/                # Python training runs (`runs/<run-id>/`)
  models/
    exported/              # model.onnx + model.json from the Python exporter
    production/            # reserved
  reports/                 # validation_report.{json,txt}, training_readiness.json
  exports/                 # local backup zips
```

The layout is created on first open. A restart reuses the same folder, the same
manifest and the same session history; collection resumes instead of starting a
new dataset.

### Sessions

`WakeDatasetStore.beginSession()` writes `session_<UTC timestamp>` to
`sessions.json` and stamps every take with it. The Python splitter groups whole
sessions, so one session's microphone/room/mood cannot leak across
train/validation/test. Deleting the app data folder discards the session history
and the dataset together.

### Backup and export

**Export backup** writes
`exports/walsey_wakeword_<UTC timestamp>.zip` locally. It contains the accepted
and rejected WAVs, the manifest and sessions, validation reports and
`models/exported`. It is never uploaded and it is not encrypted. Move it
somewhere safe if you want a second copy.

### Deletion

- **Delete one recording** removes its WAV and manifest row. The id is not
  reused.
- **Delete all recordings** removes `positive/`, `negative/`, `noise/`,
  `rejected/`, `metadata/`, `validation/` and `reports/`, then writes a fresh
  manifest and empty session list. Training runs, `models/exported`, the
  installed model and backup zips are **kept**.
- Removing the installed model is a separate action; it never deletes recordings
  or exported models.

Both destructive actions require an explicit confirmation dialog.

## Validation and readiness states

The page only displays what a real report says. If
`reports/training_readiness.json` (or `validation_report.json`) is absent, it says
**Not validated**. It never invents a status.

The Python validator distinguishes four independent states:

1. **Collection complete** — at least 50 accepted positives.
2. **Structurally valid** — every WAV header, digest, channel count, sample rate
   and duration agrees with the manifest, and no accepted sample fails a quality
   check.
3. **Sufficiently diverse** — at least 3 sessions, a positive-duration p10–p90
   spread of 0.1 s, an RMS spread of 3 dB and no more than 5% near-duplicates.
4. **Training ready** — all of the above, plus 600 s of accepted negative audio,
   5 confusable negatives, and a held-out test set that would contain at least
   5 positives and 30 s of negatives.

Those are dataset states, not model results. **Training completed** means a run
directory with `training_report.json` exists; **evaluated** means the held-out
test metrics were computed; **approved** is a human decision that is never
inferred from a number. The page shows the latest run's test detection rate,
false-acceptance rate and false activations per hour, and labels them as
single-speaker measurements.

Run validation from a terminal:

```powershell
py -3.13 -m walsey_wake validate `
  --dataset "<dataset shown in Wake Word Studio>" `
  --out "<dataset>\reports"
```

`validate` exits with code `2` when the dataset is not training-ready, so it can
gate a script. The JSON report is the source of truth; the text report is a
convenience.

## Model installation

The training command writes `model.onnx` and `model.json` to
`<dataset>\models\exported`. **Install model** copies them into
`<application support>/walsey_models/wake-walsey/`:

1. copy both files into a staging directory;
2. parse the manifest and refuse a different feature spec, sample rate, window,
   hop, tensor shape or threshold outside `0..1`;
3. verify the model's size and SHA-256;
4. atomically swap the directory, keeping the old model until the new one is in
   place.

If a complete model is already installed, **Install model** reports
`alreadyInstalled` and changes nothing. Tick **Replace the installed model** to
allow a swap. A failed digest check leaves the working model intact. There is no
silent overwrite and no fallback to an unverified file.

Hands-free listening resolves the installed model **once at app startup**
(`WakeRuntime.resolve()`), verifies the digest and builds a fresh pipeline per
Assistant page. After installing or replacing a model, restart Walsey; the
Studio says so instead of pretending the running process picked it up.

## Privacy and honesty rules

- Personal recordings stay in the app-support folder. There is no upload,
  cloud transcription, telemetry or background transfer.
- The Studio never opens the microphone on page load. Capture starts only from
  **Record**, and a take is saved only from **Stop and save**.
- The page never runs Python, never trains, never downloads a model and never
  fabricates a metric.
- A visible "Listening" state is not part of this page. Hands-free listening
  remains opt-in on the Assistant, with its own consent switch and explicit
  Start button.
- A BLE write is still reported as a write, never as a confirmed LED change.

## Tests

`apps/walsey/test/wake_studio_test.dart` uses a fake `AudioCapture` and a
temporary directory. It covers: layout/session creation, canonical WAV writing,
short/quiet rejection, label and tag preservation, delete, export, install /
refuse-second-install / explicit replace, corrupt manifest refusal, clear-keeps-
model, `WakeRuntime` resolution and a page smoke test. It does not need a
microphone, a model or the internet.

```powershell
cd apps/walsey
flutter analyze
flutter test test/wake_studio_test.dart
```

The recorder/store/quality layer is also covered from
`walsey_voice_speech/test/wake_model_store_test.dart` and the Python side by
`tools/wake_word_ml/tests/`.
