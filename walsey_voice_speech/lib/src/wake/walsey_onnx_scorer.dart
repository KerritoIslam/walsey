import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;

import 'features/wake_logmel.dart';
import 'onnx_wake_word_detector.dart';
import 'wake_model_manifest.dart';
import 'wake_model_store.dart';

/// Real ONNX Runtime backend for [OnnxWakeWordDetector].
///
/// One fixed 1.28 s log-Mel window is scored per 80 ms hop. The scorer keeps the
/// rolling window itself, so the detector can keep feeding 1,280-sample frames.
/// The graph is validated on load (tensor names plus a warm-up inference) and
/// every intermediate tensor is disposed.
final class WalseyOnnxScorer implements WakeWordScorer {
  WalseyOnnxScorer({
    OnnxRuntime? runtime,
    WakeModelManifest? manifest,
    int intraOpThreads = 1,
  }) : _runtime = runtime ?? OnnxRuntime(),
       _explicitManifest = manifest,
       _intraOpThreads = intraOpThreads;

  final OnnxRuntime _runtime;
  final WakeModelManifest? _explicitManifest;
  final int _intraOpThreads;

  final Float32List _window = Float32List(WakeLogMel.windowSamples);
  OrtSession? _session;
  WakeModelManifest? _manifest;
  bool _disposed = false;

  WakeModelManifest? get manifest => _manifest;

  @override
  String get name => _manifest?.id ?? 'walsey-onnx';

  @override
  int get frameSamples => _manifest?.frameSamples ?? WakeLogMel.hopSamples;

  @override
  Future<void> load(String modelPath) async {
    if (_disposed) {
      throw StateError('the wake scorer was disposed');
    }
    if (_session != null) return;

    final (onnxPath, manifest) = _resolve(modelPath);
    _manifest = manifest;
    final session = await _runtime.createSession(
      onnxPath,
      options: OrtSessionOptions(
        intraOpNumThreads: _intraOpThreads,
        interOpNumThreads: 1,
        providers: const <OrtProvider>[OrtProvider.CPU],
        useArena: true,
      ),
    );
    try {
      if (!session.inputNames.contains(manifest.inputName)) {
        throw WakeModelException(
          'model inputs ${session.inputNames} do not include '
          '${manifest.inputName}',
        );
      }
      if (!session.outputNames.contains(manifest.outputName)) {
        throw WakeModelException(
          'model outputs ${session.outputNames} do not include '
          '${manifest.outputName}',
        );
      }
      _session = session;
      reset();
      await _warmUp();
    } on Object {
      _session = null;
      await session.close();
      rethrow;
    }
  }

  @override
  Future<double> score(Int16List frame) async {
    if (_disposed) {
      throw StateError('the wake scorer was disposed');
    }
    if (_session == null) {
      throw StateError('call load() before score()');
    }
    _append(frame);
    return _run(WakeLogMel.transform(_window));
  }

  @override
  Future<void> reset() async {
    _window.fillRange(0, _window.length, 0.0);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final session = _session;
    _session = null;
    if (session != null) {
      await session.close();
    }
  }

  Future<void> _warmUp() async {
    final probe = Float32List(WakeLogMel.nMels * WakeLogMel.frames);
    final value = await _run(probe);
    if (!value.isFinite || value < 0.0 || value > 1.0) {
      throw WakeModelException(
        'warm-up inference returned $value, expected a probability in 0..1',
      );
    }
  }

  Future<double> _run(Float32List features) async {
    final session = _session;
    final manifest = _manifest;
    if (session == null || manifest == null) {
      throw StateError('the wake scorer is not loaded');
    }
    OrtValue? input;
    Map<String, OrtValue>? outputs;
    try {
      input = await OrtValue.fromList(features, manifest.inputShape);
      outputs = await session.run(<String, OrtValue>{
        manifest.inputName: input,
      });
      final output = outputs[manifest.outputName];
      if (output == null) {
        throw WakeModelException(
          'inference produced ${outputs.keys.toList()} but not '
          '${manifest.outputName}',
        );
      }
      final flat = await output.asFlattenedList();
      if (flat.isEmpty) {
        throw WakeModelException('inference returned an empty tensor');
      }
      final value = flat.first;
      if (value is! num || !value.isFinite) {
        throw WakeModelException('inference returned a non-finite score');
      }
      return value.toDouble().clamp(0.0, 1.0);
    } finally {
      if (outputs != null) {
        for (final tensor in outputs.values) {
          await tensor.dispose();
        }
      }
      await input?.dispose();
    }
  }

  /// Shifts the rolling window left and appends one frame of PCM.
  void _append(Int16List frame) {
    const size = WakeLogMel.windowSamples;
    final count = frame.length;
    if (count <= 0) return;
    if (count >= size) {
      for (var i = 0; i < size; i++) {
        _window[i] = frame[count - size + i] / 32768.0;
      }
      return;
    }
    // setRange copies as if the source were snapshotted first, so the
    // overlapping shift is safe.
    _window.setRange(0, size - count, _window, count);
    final offset = size - count;
    for (var i = 0; i < count; i++) {
      _window[offset + i] = frame[i] / 32768.0;
    }
  }

  (String, WakeModelManifest) _resolve(String modelPath) {
    final explicit = _explicitManifest;
    if (explicit != null) {
      final onnx = File(modelPath).path.toLowerCase().endsWith('.onnx')
          ? File(modelPath)
          : File(p.join(modelPath, WakeModelStore.onnxFileName));
      return (onnx.path, explicit);
    }
    final directory = Directory(modelPath);
    if (directory.existsSync()) {
      final manifest = WakeModelManifest.read(
        File(p.join(modelPath, WakeModelStore.manifestFileName)),
      );
      return (p.join(modelPath, WakeModelStore.onnxFileName), manifest);
    }
    final file = File(modelPath);
    if (!file.existsSync()) {
      throw WakeModelException('no wake model at $modelPath');
    }
    final manifest = WakeModelManifest.read(
      File(p.join(p.dirname(modelPath), WakeModelStore.manifestFileName)),
    );
    return (file.path, manifest);
  }
}
