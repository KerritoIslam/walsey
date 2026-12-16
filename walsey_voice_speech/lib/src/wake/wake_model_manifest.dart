import 'dart:convert';
import 'dart:io';

import 'features/wake_logmel.dart';

/// Thrown when a `model.json` is missing, malformed or incompatible with the
/// runtime feature contract.
final class WakeModelManifestException implements Exception {
  WakeModelManifestException(this.message);

  final String message;

  @override
  String toString() => 'WakeModelManifestException: $message';
}

/// The runtime contract written next to an exported `model.onnx`.
///
/// This mirrors `tools/wake_word_ml/src/walsey_wake/export_onnx.py`. The
/// runtime refuses a model whose feature spec or tensor shapes disagree with
/// [WakeLogMel], so a model trained with different preprocessing can never be
/// silently scored by this app.
final class WakeModelManifest {
  const WakeModelManifest({
    required this.schemaVersion,
    required this.id,
    required this.featureSpec,
    required this.sampleRate,
    required this.frameSamples,
    required this.windowSamples,
    required this.inputName,
    required this.inputShape,
    required this.outputName,
    required this.outputShape,
    required this.threshold,
    required this.requiredConsecutiveFrames,
    required this.modelFile,
    this.createdAtUtc,
    this.sha256,
    this.sizeBytes,
    this.metrics = const <String, Object?>{},
    this.dataset = const <String, Object?>{},
    this.trainingRun,
  });

  final int schemaVersion;
  final String id;
  final String featureSpec;
  final int sampleRate;
  final int frameSamples;
  final int windowSamples;
  final String inputName;
  final List<int> inputShape;
  final String outputName;
  final List<int> outputShape;
  final double threshold;
  final int requiredConsecutiveFrames;
  final String modelFile;
  final String? createdAtUtc;
  final String? sha256;
  final int? sizeBytes;
  final Map<String, Object?> metrics;
  final Map<String, Object?> dataset;
  final String? trainingRun;

  static const int supportedSchemaVersion = 1;

  /// Parses and validates a manifest, throwing
  /// [WakeModelManifestException] with a human-readable reason.
  factory WakeModelManifest.fromJson(Map<String, Object?> json) {
    int positiveInt(String key) {
      final value = json[key];
      if (value is bool || value is! num || value <= 0) {
        throw WakeModelManifestException('$key must be a positive number');
      }
      return value.toInt();
    }

    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.isEmpty) {
        throw WakeModelManifestException('$key must be a non-empty string');
      }
      return value;
    }

    List<int> intList(String key) {
      final value = json[key];
      if (value is! List || value.isEmpty) {
        throw WakeModelManifestException('$key must be a non-empty list');
      }
      return value.map((item) {
        if (item is bool || item is! num || item <= 0) {
          throw WakeModelManifestException('$key must contain positive ints');
        }
        return item.toInt();
      }).toList(growable: false);
    }

    final schemaVersion = json['schemaVersion'];
    if (schemaVersion != supportedSchemaVersion) {
      throw WakeModelManifestException(
        'unsupported schemaVersion $schemaVersion '
        '(expected $supportedSchemaVersion)',
      );
    }

    final featureSpec = requiredString('featureSpec');
    if (featureSpec != WakeLogMel.version) {
      throw WakeModelManifestException(
        'model was trained with feature spec $featureSpec, but this app '
        'implements ${WakeLogMel.version}',
      );
    }

    final sampleRate = positiveInt('sampleRate');
    if (sampleRate != WakeLogMel.sampleRate) {
      throw WakeModelManifestException(
        'sampleRate $sampleRate does not match ${WakeLogMel.sampleRate}',
      );
    }
    final windowSamples = positiveInt('windowSamples');
    if (windowSamples != WakeLogMel.windowSamples) {
      throw WakeModelManifestException(
        'windowSamples $windowSamples does not match '
        '${WakeLogMel.windowSamples}',
      );
    }
    final frameSamples = positiveInt('frameSamples');
    if (frameSamples != WakeLogMel.hopSamples) {
      throw WakeModelManifestException(
        'frameSamples $frameSamples does not match ${WakeLogMel.hopSamples}',
      );
    }

    final inputShape = intList('inputShape');
    const expectedInputShape = <int>[1, 1, WakeLogMel.nMels, WakeLogMel.frames];
    if (!_sameShape(inputShape, expectedInputShape)) {
      throw WakeModelManifestException(
        'inputShape $inputShape does not match $expectedInputShape',
      );
    }
    final outputShape = intList('outputShape');
    if (!_sameShape(outputShape, const <int>[1, 1])) {
      throw WakeModelManifestException(
        'outputShape $outputShape does not match [1, 1]',
      );
    }

    final thresholdValue = json['threshold'];
    if (thresholdValue is! num || thresholdValue < 0 || thresholdValue > 1) {
      throw WakeModelManifestException('threshold must be a number in 0..1');
    }

    final sha = json['sha256'];
    if (sha != null && (sha is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha))) {
      throw WakeModelManifestException('sha256 must be 64 lowercase hex digits');
    }

    final size = json['sizeBytes'];
    if (size != null && (size is! num || size <= 0)) {
      throw WakeModelManifestException('sizeBytes must be a positive number');
    }

    final metrics = json['metrics'];
    final dataset = json['dataset'];
    final required = json['requiredConsecutiveFrames'] ?? 2;
    if (required is! num || required < 1) {
      throw WakeModelManifestException(
        'requiredConsecutiveFrames must be at least 1',
      );
    }

    return WakeModelManifest(
      schemaVersion: supportedSchemaVersion,
      id: requiredString('id'),
      featureSpec: featureSpec,
      sampleRate: sampleRate,
      frameSamples: frameSamples,
      windowSamples: windowSamples,
      inputName: requiredString('inputName'),
      inputShape: inputShape,
      outputName: requiredString('outputName'),
      outputShape: outputShape,
      threshold: thresholdValue.toDouble(),
      requiredConsecutiveFrames: required.toInt(),
      modelFile: requiredString('modelFile'),
      createdAtUtc: json['createdAtUtc'] as String?,
      sha256: sha as String?,
      sizeBytes: (size as num?)?.toInt(),
      metrics: metrics is Map<String, Object?> ? metrics : const {},
      dataset: dataset is Map<String, Object?> ? dataset : const {},
      trainingRun: json['trainingRun'] as String?,
    );
  }

  static bool _sameShape(List<int> actual, List<int> expected) {
    if (actual.length != expected.length) return false;
    for (var i = 0; i < actual.length; i++) {
      if (actual[i] != expected[i]) return false;
    }
    return true;
  }

  static WakeModelManifest read(File file) {
    if (!file.existsSync()) {
      throw WakeModelManifestException('no model manifest at ${file.path}');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(file.readAsStringSync());
    } on FormatException catch (error) {
      throw WakeModelManifestException(
        '${file.path} is not valid JSON (${error.message})',
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw WakeModelManifestException('${file.path} must contain an object');
    }
    return WakeModelManifest.fromJson(decoded);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'id': id,
    'createdAtUtc': createdAtUtc,
    'featureSpec': featureSpec,
    'sampleRate': sampleRate,
    'frameSamples': frameSamples,
    'windowSamples': windowSamples,
    'inputName': inputName,
    'inputShape': inputShape,
    'outputName': outputName,
    'outputShape': outputShape,
    'threshold': threshold,
    'requiredConsecutiveFrames': requiredConsecutiveFrames,
    'modelFile': modelFile,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'metrics': metrics,
    'dataset': dataset,
    'trainingRun': trainingRun,
  };
}
