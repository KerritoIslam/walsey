import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:walsey_voice_speech/walsey_voice_speech.dart';

Map<String, Object?> validManifest({
  String featureSpec = 'wake-logmel-v1',
  List<int> inputShape = const <int>[1, 1, 64, 128],
  List<int> outputShape = const <int>[1, 1],
  double threshold = 0.8,
  String? sha256,
  int? sizeBytes,
}) {
  return <String, Object?>{
    'schemaVersion': 1,
    'id': 'walsey-wake-dscnn-v1',
    'createdAtUtc': '2026-12-02T00:00:00Z',
    'featureSpec': featureSpec,
    'sampleRate': 16000,
    'frameSamples': 1280,
    'windowSamples': 20480,
    'inputName': 'input',
    'inputShape': inputShape,
    'inputDtype': 'float32',
    'outputName': 'prob',
    'outputShape': outputShape,
    'outputDtype': 'float32',
    'threshold': threshold,
    'requiredConsecutiveFrames': 2,
    'modelFile': 'model.onnx',
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'metrics': <String, Object?>{'validation': <String, Object?>{}},
    'dataset': <String, Object?>{'positives': 50},
    'trainingRun': 'run-1',
  };
}

Future<({File onnx, File manifest, Uint8List bytes})> writeModel(
  Directory directory, {
  List<int>? bytes,
  Map<String, Object?>? manifest,
}) async {
  await directory.create(recursive: true);
  final data = Uint8List.fromList(bytes ?? List<int>.generate(64, (i) => i));
  final onnx = File(p.join(directory.path, 'model.onnx'));
  await onnx.writeAsBytes(data, flush: true);
  final digest = sha256.convert(data).toString();
  final json = manifest ?? validManifest(sha256: digest, sizeBytes: data.length);
  json['sha256'] ??= digest;
  json['sizeBytes'] ??= data.length;
  final manifestFile = File(p.join(directory.path, 'model.json'));
  await manifestFile.writeAsString(jsonEncode(json), flush: true);
  return (onnx: onnx, manifest: manifestFile, bytes: data);
}

void main() {
  group('WakeModelManifest', () {
    test('accepts the exported contract', () {
      final manifest = WakeModelManifest.fromJson(
        validManifest(sha256: 'a' * 64, sizeBytes: 1024),
      );
      expect(manifest.featureSpec, WakeLogMel.version);
      expect(manifest.frameSamples, WakeLogMel.hopSamples);
      expect(manifest.threshold, 0.8);
    });

    test('rejects a different feature spec', () {
      expect(
        () => WakeModelManifest.fromJson(
          validManifest(featureSpec: 'wake-logmel-v2'),
        ),
        throwsA(isA<WakeModelManifestException>()),
      );
    });

    test('rejects a mismatched input shape', () {
      expect(
        () => WakeModelManifest.fromJson(
          validManifest(inputShape: const <int>[1, 1, 40, 128]),
        ),
        throwsA(isA<WakeModelManifestException>()),
      );
    });

    test('rejects a threshold outside 0..1', () {
      expect(
        () => WakeModelManifest.fromJson(validManifest(threshold: 1.5)),
        throwsA(isA<WakeModelManifestException>()),
      );
    });

    test('rejects a malformed digest', () {
      expect(
        () => WakeModelManifest.fromJson(validManifest(sha256: 'nope')),
        throwsA(isA<WakeModelManifestException>()),
      );
    });
  });

  group('WakeModelStore', () {
    late Directory base;
    late Directory source;
    late WakeModelStore store;

    setUp(() async {
      base = await Directory.systemTemp.createTemp('walsey_wake_store_');
      source = Directory(p.join(base.path, 'exported'));
      store = WakeModelStore(baseDirectory: () async => base);
    });

    tearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    test('installs a verified model into the app support folder', () async {
      final written = await writeModel(source);
      final result = await store.install(
        onnxFile: written.onnx,
        manifestFile: written.manifest,
      );
      expect(result.outcome, WakeModelInstallOutcome.installed);
      expect(await result.model.onnxFile.exists(), isTrue);
      expect(await result.model.manifestFile.exists(), isTrue);

      final installed = await store.installed(verifyDigest: true);
      expect(installed, isNotNull);
      expect(installed!.manifest.id, 'walsey-wake-dscnn-v1');
      expect(installed.onnxPath, endsWith('wake-walsey${p.separator}model.onnx'));
    });

    test('refuses to replace a working model without replace', () async {
      final first = await writeModel(source);
      await store.install(
        onnxFile: first.onnx,
        manifestFile: first.manifest,
      );
      final before = await File(
        p.join((await store.modelDirectory()).path, 'model.onnx'),
      ).readAsBytes();

      final second = await writeModel(
        Directory(p.join(base.path, 'other')),
        bytes: List<int>.generate(32, (i) => 200 - i),
      );
      final result = await store.install(
        onnxFile: second.onnx,
        manifestFile: second.manifest,
      );
      expect(result.outcome, WakeModelInstallOutcome.alreadyInstalled);
      final after = await File(
        p.join((await store.modelDirectory()).path, 'model.onnx'),
      ).readAsBytes();
      expect(after, before);
    });

    test('replaces explicitly and keeps the new bytes', () async {
      final first = await writeModel(source);
      await store.install(onnxFile: first.onnx, manifestFile: first.manifest);

      final replacement = await writeModel(
        Directory(p.join(base.path, 'other')),
        bytes: List<int>.generate(48, (i) => i + 1),
      );
      final result = await store.install(
        onnxFile: replacement.onnx,
        manifestFile: replacement.manifest,
        replace: true,
      );
      expect(result.outcome, WakeModelInstallOutcome.replaced);
      final installed = await store.installed(verifyDigest: true);
      expect(installed, isNotNull);
      expect(
        await installed!.onnxFile.length(),
        replacement.bytes.length,
      );
    });

    test('a digest mismatch fails and leaves the old model intact', () async {
      final first = await writeModel(source);
      await store.install(onnxFile: first.onnx, manifestFile: first.manifest);
      final before = await File(
        p.join((await store.modelDirectory()).path, 'model.onnx'),
      ).readAsBytes();

      final bad = await writeModel(
        Directory(p.join(base.path, 'bad')),
        manifest: validManifest(sha256: '0' * 64, sizeBytes: 64),
      );
      await expectLater(
        store.install(
          onnxFile: bad.onnx,
          manifestFile: bad.manifest,
          replace: true,
        ),
        throwsA(isA<WakeModelException>()),
      );
      final after = await File(
        p.join((await store.modelDirectory()).path, 'model.onnx'),
      ).readAsBytes();
      expect(after, before);
    });

    test('remove deletes the installed model', () async {
      final written = await writeModel(source);
      await store.install(onnxFile: written.onnx, manifestFile: written.manifest);
      await store.remove();
      expect(await store.installed(), isNull);
    });

    test('installed() is null when nothing was installed', () async {
      expect(await store.installed(), isNull);
    });
  });

  group('WalseyOnnxScorer', () {
    test('exposes the manifest hop before load', () {
      final scorer = WalseyOnnxScorer();
      expect(scorer.frameSamples, WakeLogMel.hopSamples);
      expect(scorer.name, 'walsey-onnx');
    });

    test('load of a missing model fails before touching native code', () async {
      final scorer = WalseyOnnxScorer();
      await expectLater(
        scorer.load(p.join(Directory.systemTemp.path, 'nope-not-here')),
        throwsA(isA<WakeModelException>()),
      );
    });
  });
}
