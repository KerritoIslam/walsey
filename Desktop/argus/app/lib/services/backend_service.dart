import 'dart:io';

/// Launches the local Argus backend (`python main.py`) as a detached process.
class BackendService {
  /// Start the backend process. Returns true if the process was spawned.
  /// The process runs detached; output is attached to stdout/stderr so the
  /// user can see server logs in the terminal they launched the app from.
  ///
  /// The working directory is set to the folder containing ``main.py`` so the
  /// backend resolves ``models/best_model.joblib`` and ``.env`` relative to
  /// the Argus backend folder (not the Flutter `app/` folder).
  static Future<bool> start(String pythonPath) async {
    final file = File(pythonPath);
    if (!await file.exists()) return false;

    final workingDir = file.parent.path;

    try {
      final result = await Process.start(
        'python',
        [pythonPath],
        mode: ProcessStartMode.detached,
        workingDirectory: workingDir,
      );
      // Detached processes need their streams consumed or they can block.
      result.stdout.listen((_) {});
      result.stderr.listen((_) {});
      return true;
    } catch (_) {
      return false;
    }
  }
}
