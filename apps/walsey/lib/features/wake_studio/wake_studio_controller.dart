import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:walsey_voice_speech/walsey_voice_speech.dart';

/// The validation report the Python tool writes into `<dataset>/reports`.
///
/// Only real fields are copied. A missing report leaves [exists] false; the
/// page then says "not validated yet" instead of inventing a status.
final class WakeStudioValidation {
  const WakeStudioValidation({
    required this.exists,
    this.generatedAtUtc,
    this.collectionComplete = false,
    this.structurallyValid = false,
    this.sufficientlyDiverse = false,
    this.trainingReady = false,
    this.blockingReasons = const <String>[],
    this.positiveAccepted,
    this.negativeSeconds,
    this.confusableNegatives,
    this.sessions,
  });

  static const WakeStudioValidation missing = WakeStudioValidation(
    exists: false,
  );

  final bool exists;
  final String? generatedAtUtc;
  final bool collectionComplete;
  final bool structurallyValid;
  final bool sufficientlyDiverse;
  final bool trainingReady;
  final List<String> blockingReasons;
  final int? positiveAccepted;
  final double? negativeSeconds;
  final int? confusableNegatives;
  final int? sessions;
}

/// Local training/export artifacts discovered on disk.
final class WakeStudioArtifacts {
  const WakeStudioArtifacts({
    this.validation = WakeStudioValidation.missing,
    this.exportedModelPresent = false,
    this.latestRunId,
    this.latestTrainingReport,
    this.installed,
  });

  final WakeStudioValidation validation;
  final bool exportedModelPresent;
  final String? latestRunId;
  final Map<String, Object?>? latestTrainingReport;
  final WakeInstalledModel? installed;

  bool get hasTrainingRun => latestRunId != null;
  bool get hasInstalledModel => installed != null;

  double? get testDetectionRate {
    final test = latestTrainingReport?['test'];
    if (test is! Map<String, Object?>) return null;
    return (test['detectionRate'] as num?)?.toDouble();
  }

  double? get testFalseAcceptanceRate {
    final test = latestTrainingReport?['test'];
    if (test is! Map<String, Object?>) return null;
    return (test['falseAcceptanceRate'] as num?)?.toDouble();
  }

  double? get falseActivationsPerHour =>
      (latestTrainingReport?['falseActivationsPerHour'] as num?)?.toDouble();
}

/// Owns the Wake Word Studio's dataset, recorder and model installation.
///
/// It performs no training and no upload. The Python tool is run from a
/// terminal; this controller only reads its reports and models from disk.
final class WakeStudioController extends ChangeNotifier {
  WakeStudioController({
    required this.store,
    required this.recorder,
    required this.modelStore,
  });

  /// Platform-backed controller: 48 kHz canonical WAVs, app-support dataset.
  factory WakeStudioController.platform() {
    final store = WakeDatasetStore();
    return WakeStudioController(
      store: store,
      recorder: WakeSampleRecorder(
        capture: RecordAudioCapture(),
        store: store,
        captureSampleRate: store.captureSampleRate,
      ),
      modelStore: WakeModelStore(),
    );
  }

  final WakeDatasetStore store;
  final WakeSampleRecorder recorder;
  final WakeModelStore modelStore;

  WakeDatasetSnapshot? _snapshot;
  WakeStudioArtifacts _artifacts = const WakeStudioArtifacts();
  String? _sessionId;
  String? _error;
  String? _message;
  WakeRecordingResult? _lastResult;
  bool _loading = true;
  bool _recording = false;
  bool _busy = false;
  bool _disposed = false;

  WakeDatasetSnapshot? get snapshot => _snapshot;
  WakeStudioArtifacts get artifacts => _artifacts;
  String? get error => _error;
  String? get message => _message;
  WakeRecordingResult? get lastResult => _lastResult;
  bool get loading => _loading;
  bool get recording => _recording;
  bool get busy => _busy;
  String? get sessionId => _sessionId;

  int get acceptedPositives => _snapshot?.acceptedPositiveCount ?? 0;
  int get acceptedNegatives =>
      _snapshot?.acceptedNegatives.length ?? 0;
  int get rejectedCount => _snapshot?.rejected.length ?? 0;

  /// Loads the manifest, opens a recording session and reads local artifacts.
  Future<void> load() async {
    _loading = true;
    _notify();
    try {
      _snapshot = await store.load();
      _sessionId ??= await store.beginSession();
      _artifacts = await _readArtifacts();
      _error = null;
    } on Object catch (error) {
      _error = 'Could not open the dataset: $error';
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// Re-reads the manifest and artifacts without opening a new session.
  Future<void> refresh() async {
    try {
      _snapshot = await store.load();
      _artifacts = await _readArtifacts();
      _error = null;
    } on Object catch (error) {
      _error = 'Could not refresh the dataset: $error';
    }
    _notify();
  }

  Future<bool> startTake({
    required String label,
    List<String> tags = const <String>[],
  }) async {
    if (_recording || _busy) return false;
    _error = null;
    _message = null;
    _lastResult = null;
    try {
      final session = _sessionId ??= await store.beginSession();
      await recorder.start(label: label, sessionId: session, tags: tags);
      _recording = true;
      _notify();
      return true;
    } on Object catch (error) {
      _error = 'Could not start the microphone: $error';
      _notify();
      return false;
    }
  }

  Future<void> stopTake() async {
    if (!_recording) return;
    _recording = false;
    _busy = true;
    _notify();
    try {
      final result = await recorder.stop();
      _lastResult = result;
      _message = result.message;
      _snapshot = await store.load();
      _artifacts = await _readArtifacts();
      _error = null;
    } on Object catch (error) {
      _error = 'Could not save the take: $error';
    } finally {
      _busy = false;
      _recording = false;
      _notify();
    }
  }

  Future<void> cancelTake() async {
    if (!_recording) return;
    _recording = false;
    try {
      await recorder.cancel();
      _message = 'Take cancelled; nothing was saved.';
    } on Object catch (error) {
      _error = 'Could not close the microphone: $error';
    }
    _notify();
  }

  Future<void> deleteSample(String id) async {
    _busy = true;
    _notify();
    try {
      await store.deleteSample(id);
      _snapshot = await store.load();
      _message = 'Deleted $id.';
      _error = null;
    } on Object catch (error) {
      _error = 'Could not delete $id: $error';
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> clearRecordings() async {
    _busy = true;
    _notify();
    try {
      await store.clearRecordings();
      _snapshot = await store.load();
      _sessionId = await store.beginSession();
      _lastResult = null;
      _message =
          'All recordings and reports were deleted. Training runs, models and '
          'backups were kept.';
      _error = null;
    } on Object catch (error) {
      _error = 'Could not clear recordings: $error';
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<File?> exportArchive() async {
    _busy = true;
    _notify();
    try {
      final file = await store.exportArchive();
      _message = 'Exported a local backup to ${file.path}';
      _error = null;
      return file;
    } on Object catch (error) {
      _error = 'Could not export the dataset: $error';
      return null;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Installs `<dataset>/models/exported` into the app-support model folder.
  ///
  /// A working model is never replaced unless [replace] is true; the store then
  /// stages, verifies and atomically swaps it.
  Future<WakeModelInstallOutcome?> installExportedModel({
    bool replace = false,
  }) async {
    _busy = true;
    _notify();
    try {
      final root = await store.rootDirectory();
      final exported = Directory(p.join(root.path, 'models', 'exported'));
      final result = await modelStore.installDirectory(
        exported,
        replace: replace,
      );
      _message = switch (result.outcome) {
        WakeModelInstallOutcome.installed =>
          'Installed ${result.model.manifest.id}. Restart Walsey to load it '
              'into hands-free listening.',
        WakeModelInstallOutcome.replaced =>
          'Replaced the installed model with ${result.model.manifest.id}. '
              'Restart Walsey to load it.',
        WakeModelInstallOutcome.alreadyInstalled =>
          'A verified model is already installed. Tick "replace" to swap it.',
      };
      _artifacts = await _readArtifacts();
      _error = null;
      return result.outcome;
    } on Object catch (error) {
      _error = 'Could not install the model: $error';
      return null;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> removeInstalledModel() async {
    _busy = true;
    _notify();
    try {
      await modelStore.remove();
      _artifacts = await _readArtifacts();
      _message = 'Removed the installed wake model.';
      _error = null;
    } on Object catch (error) {
      _error = 'Could not remove the installed model: $error';
    } finally {
      _busy = false;
      _notify();
    }
  }

  void clearMessage() {
    if (_message == null && _error == null) return;
    _message = null;
    _error = null;
    _notify();
  }

  Future<WakeStudioArtifacts> _readArtifacts() async {
    final root = await store.rootDirectory();
    final validation = await _readValidation(root);
    final exported = Directory(p.join(root.path, 'models', 'exported'));
    final exportedModelPresent =
        await File(p.join(exported.path, 'model.onnx')).exists() &&
        await File(p.join(exported.path, 'model.json')).exists();

    String? latestRunId;
    Map<String, Object?>? latestReport;
    final runs = Directory(p.join(root.path, 'training', 'runs'));
    if (await runs.exists()) {
      final ids = await runs
          .list()
          .where((entity) => entity is Directory)
          .map((entity) => p.basename(entity.path))
          .toList();
      ids.sort();
      if (ids.isNotEmpty) {
        latestRunId = ids.last;
        final reportFile = File(
          p.join(runs.path, latestRunId, 'training_report.json'),
        );
        latestReport = await _readJsonObject(reportFile);
      }
    }

    WakeInstalledModel? installed;
    try {
      installed = await modelStore.installed();
    } on Object {
      installed = null;
    }

    return WakeStudioArtifacts(
      validation: validation,
      exportedModelPresent: exportedModelPresent,
      latestRunId: latestRunId,
      latestTrainingReport: latestReport,
      installed: installed,
    );
  }

  Future<WakeStudioValidation> _readValidation(Directory root) async {
    final readiness = await _readJsonObject(
      File(p.join(root.path, 'reports', 'training_readiness.json')),
    );
    final report = readiness ??
        await _readJsonObject(
          File(p.join(root.path, 'reports', 'validation_report.json')),
        );
    if (report == null) return WakeStudioValidation.missing;

    final status = report['status'];
    final counts = report['counts'];
    final reasons = report['blockingReasons'];
    bool flag(String key) =>
        status is Map<String, Object?> && status[key] == true;
    int? count(String key) =>
        counts is Map<String, Object?> ? (counts[key] as num?)?.toInt() : null;
    double? seconds(String key) => counts is Map<String, Object?>
        ? (counts[key] as num?)?.toDouble()
        : null;

    return WakeStudioValidation(
      exists: true,
      generatedAtUtc: report['generatedAtUtc'] as String?,
      collectionComplete: flag('collectionComplete'),
      structurallyValid: flag('structurallyValid'),
      sufficientlyDiverse: flag('sufficientlyDiverse'),
      trainingReady: flag('trainingReady'),
      blockingReasons: (reasons as List<Object?>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
      positiveAccepted: count('positiveAccepted'),
      negativeSeconds: seconds('negativeSeconds'),
      confusableNegatives: count('confusableNegatives'),
      sessions: count('sessions'),
    );
  }

  Future<Map<String, Object?>?> _readJsonObject(File file) async {
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, Object?> ? decoded : null;
    } on Object {
      return null;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final session = _sessionId;
    if (session != null) unawaited(store.endSession(session));
    unawaited(recorder.dispose());
    super.dispose();
  }
}
