# Argus Desktop App

Front end for [Argus](https://github.com/mn2rb/argus) — the process-level behavioral
anomaly detector. A Flutter desktop app (Windows first) that talks to the Python
FastAPI backend, shows scan results, and exports PDF/CSV reports on the PC.

## Architecture

- **Backend (Python, sibling repo `argus/`):** FastAPI server (`main.py`) on
  `http://127.0.0.1:8000`. Reads Sysmon + ETW telemetry, groups events by process
  lifetime, scores each process with an HMM or DBSCAN detector.
  Endpoint: `GET /api/v1/scan`
- **Frontend (this app, Flutter):** Calls the backend, displays predictions,
  supports scan history and report export.

## Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (3.13+)
- Windows desktop build requires a Windows machine with the Flutter Windows tooling
  (`flutter doctor` should show no issues)
- The Python backend must be running for live scans (see below), or enable
  **Mock mode** in Settings to demo the UI offline

## Backend setup (Python)

From the `argus/` (Python backend) directory:

```bash
pip install -r requirements.txt
python main.py
# server starts on http://127.0.0.1:8000
```

For live scanning the backend needs Windows with Sysmon + ETW and an
Administrator terminal (kernel ETW). Training the model happens offline:

```bash
python -m scripts.train   # exports models/best_model.joblib
```

## Run the Flutter app

All commands below run from this directory (`argus_app/` root, alongside `pubspec.yaml`).

### Install dependencies

```bash
flutter pub get
```

### Run on Windows (debug)

```bash
flutter run -d windows
```

### Build a release Windows executable

```bash
flutter build windows
```

Output: `build/windows/x64/Runner/Release/argus_app.exe`

Minimum window size is enforced at 1100 × 700.

### Linux / macOS

The project is configured for Linux and macOS targets too:

```bash
flutter run -d linux      # or -d macos
flutter build linux       # or build macos
```

## Mock mode (no backend required)

Open **Settings** → turn on **Mock mode (offline UI demo)**. The app then returns
synthetic scan data so you can navigate every screen and test export without the
Python backend running. Turn it off and point the **Backend URL** at your running
FastAPI server for real scans.

## Main flow

1. **Dashboard** — press **Scan now**. A progress state shows while the backend
   collects Sysmon + ETW and scores processes.
2. **Results** — process table (flagged first), sortable columns, search by name or
   PID, "flagged only" filter. Tap a row for **Process detail**.
3. **Process detail** — anomaly score vs detector threshold, event-type composition
   bar chart (13 canonical types), first events of the trace.
4. **History** — past scans stored locally; tap one to re-view its results.
5. **Settings** — backend URL, scan parameters
   (`max_events`, `min_events`, `max_events_per_process`, `etw_capture_seconds`),
   report folder, auto-scan interval, mock mode, and a **Start backend** button
   that launches `python main.py` from a configured path.

## Report export

From the **Results** screen, press **Export** and choose **PDF** or **CSV**.

- Default folder: `Documents/ArgusReports` (configurable in Settings and via the
  folder picker in the export dialog)
- File name: `argus_report_YYYY-MM-DD_HH-mm.<ext>`
- Contents: scan timestamp, host & collector info, detector name + threshold,
  event/process counts, full process table, highlighted flagged section, and the
  triage disclaimer:
  > Scores indicate deviation from a learned benign model and support triage;
  > they do not prove malicious behavior.

## Theme

Dark only. Tokens:

| Role | Value |
|------|-------|
| Background | `#2A0D45` |
| Cards | `#3A1760` |
| Borders | `#5B2D8F` |
| Primary text | `#f2f2f3` |
| Secondary text/icons | `#8ca4ac` |
| Accent | `#B999FF` |
| Flagged/alert | `#F59E0B` (amber — never red/green) |

Fonts: Space Grotesk (headings/numbers), Inter (body), monospace (PIDs/symbols).
Fonts are fetched via `google_fonts` and cached at runtime.

## Project structure

```
lib/
  main.dart            # entry point, window sizing, nav shell
  theme.dart           # dark theme + color tokens
  models/              # scan_response, process_result, scan_history, settings
  services/
    api_service.dart   # GET /api/v1/scan client
    report_service.dart# PDF + CSV export
    storage_service.dart# local history (JSON) + settings (shared_prefs)
    backend_service.dart# spawns python main.py
  providers/           # riverpod: scan, settings, history
  screens/             # dashboard, results, process_detail, history, settings
  widgets/             # nav rail, summary card, flagged badge, empty/error states
```

## Notes

- Everything runs locally; no cloud calls or telemetry.
- History is stored as JSON files under the app documents directory.
- Query-parameter ranges match the backend: `max_events` 10–10000, `min_events`
  1–100, `max_events_per_process` 10–10000, `etw_capture_seconds` 0.5–10.0.
- `window_manager` enforces a minimum window of 1100 × 700.
