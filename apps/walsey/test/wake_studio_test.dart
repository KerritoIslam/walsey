import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:walsey_voice_speech/walsey_voice_speech.dart';
import 'package:walsey/design/theme.dart';
import 'package:walsey/features/wake_studio/wake_studio_controller.dart';
import 'package:walsey/features/wake_studio/wake_studio_page.dart';
import 'package:walsey/voice/wake_runtime.dart';

final class FakeCapture implements AudioCapture {
  FakeCapture({this.chunks = const <Uint8List>[], this.permission = true});

  List<Uint8List> chunks;
  bool permission;
  bool disposed = false;
  StreamController<Uint8List>? _controller;

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<Stream<Uint8List>> startStream({required int sampleRate}) async {
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      sync: true,
      onListen: () {
        for (final chunk in chunks) {
          controller.add(chunk);
        }
      },
    );
    _controller = controller;
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) await controller.close();
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await stop();
  }
}

Uint8List pcmSine({
  int sampleRate = 48000,
  double seconds = 1.0,
  double amplitude = 0.2,
  double frequency = 440,
}) {
  final count = (sampleRate * seconds).round();
  final bytes = Uint8List(count * 2);
  final data = ByteData.view(bytes.buffer);
  for (var i = 0; i < count; i++) {
    final value =
        (math.sin(2 * math.pi * frequency * i / sampleRate) *
                amplitude *
                32767)
            .round();
    data.setInt16(i * 2, value, Endian.little);
  }
  return bytes;
}

Map<String, Object?> modelManifest({
  String id = 'walsey-wake-dscnn-v1',
  String featureSpec = 'wake-logmel-v1',
}) => <String, Object?>{
  'schemaVersion': 1,
  'id': id,
  'createdAtUtc': '2026-12-02T00:00:00Z',
  'featureSpec': featureSpec,
  'sampleRate': 16000,
  'frameSamples': 1280,
  'windowSamples': 20480,
  'inputName': 'input',
  'inputShape': <int>[1, 1, 64, 128],
  'outputName': 'prob',
  'outputShape': <int>[1, 1],
  'threshold': 0.8,
  'requiredConsecutiveFrames': 2,
  'modelFile': 'model.onnx',
};

Future<Directory> writeExportedModel(
  Directory datasetRoot, {
  String bytes = 'fake-onnx-bytes',
  Map<String, Object?>? manifest,
}) async {
  final directory = Directory(p.join(datasetRoot.path, 'models', 'exported'));
  await directory.create(recursive: true);
  await File(p.join(directory.path, 'model.onnx')).writeAsString(bytes);
  await File(p.join(directory.path, 'model.json')).writeAsString(
    jsonEncode(manifest ?? modelManifest()),
  );
  return directory;
}

/// Starts a take, lets the fake stream deliver, then stops it.
Future<void> record(
  WakeStudioController controller,
  String label, {
  List<String> tags = const <String>[],
}) async {
  await controller.startTake(label: label, tags: tags);
  await Future<void>.delayed(const Duration(milliseconds: 10));
  await controller.stopTake();
}

void main() {
  late Directory base;
  late WakeDatasetStore store;
  late FakeCapture capture;
  late WakeModelStore modelStore;
  late WakeStudioController controller;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('walsey_studio_test_');
    store = WakeDatasetStore(baseDirectory: () async => base);
    capture = FakeCapture();
    modelStore = WakeModelStore(baseDirectory: () async => base);
    controller = WakeStudioController(
      store: store,
      recorder: WakeSampleRecorder(
        capture: capture,
        store: store,
        captureSampleRate: 48000,
      ),
      modelStore: modelStore,
    );
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      if (await base.exists()) await base.delete(recursive: true);
    } on FileSystemException {
      // A best-effort session write may still be finishing.
    }
  });

  group('WakeStudioController', () {
    test('load creates the layout and opens a session', () async {
      await controller.load();

      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(controller.snapshot, isNotNull);
      expect(controller.acceptedPositives, 0);
      expect(controller.sessionId, isNotNull);
      expect(await store.sessionCount(), 1);
      expect(
        await Directory(p.join(base.path, 'walsey_wakeword', 'positive')).exists(),
        isTrue,
      );
    });

    test('a valid positive take is written as a canonical WAV', () async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine(seconds: 1.0)];

      expect(await controller.startTake(label: 'positive'), isTrue);
      expect(controller.recording, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await controller.stopTake();

      expect(controller.lastResult, isNotNull);
      expect(controller.lastResult!.accepted, isTrue);
      expect(controller.acceptedPositives, 1);

      final root = await store.rootDirectory();
      final file = File(p.join(root.path, 'positive', 'positive_0001.wav'));
      expect(await file.exists(), isTrue);
      final bytes = await file.readAsBytes();
      expect(bytes.length, greaterThan(44));
      expect(bytes[0], 0x52); // 'R'
      expect(bytes[8], 0x57); // 'W'
      final header = ByteData.sublistView(bytes, 0, 44);
      expect(header.getUint32(24, Endian.little), 48000);
      expect(header.getUint16(22, Endian.little), 1);
      expect(header.getUint16(34, Endian.little), 16);
    });

    test('a short positive is saved as rejected, never trimmed', () async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine(seconds: 0.1)];

      await record(controller, 'positive');

      expect(controller.lastResult!.accepted, isFalse);
      expect(controller.lastResult!.reasons, contains('tooShort'));
      expect(controller.acceptedPositives, 0);
      expect(controller.rejectedCount, 1);
      final root = await store.rootDirectory();
      expect(
        await File(p.join(root.path, 'rejected', 'positive_0001.wav')).exists(),
        isTrue,
      );
      expect(
        await File(p.join(root.path, 'positive', 'positive_0001.wav')).exists(),
        isFalse,
      );
    });

    test('a quiet positive is rejected with the measured reason', () async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine(seconds: 1.0, amplitude: 0.0001)];

      await record(controller, 'positive');

      expect(controller.lastResult!.accepted, isFalse);
      expect(controller.lastResult!.reasons, contains('tooQuiet'));
    });

    test('negative speech keeps its label, tags and folder', () async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine(seconds: 1.0, frequency: 220)];

      await record(
        controller,
        'negative',
        tags: const <String>['confusable: wall see'],
      );

      final sample = controller.lastResult!.sample;
      expect(sample.label, 'negative');
      expect(sample.tags, <String>['confusable: wall see']);
      final root = await store.rootDirectory();
      expect(
        await File(p.join(root.path, 'negative', 'negative_0001.wav')).exists(),
        isTrue,
      );
    });

    test('delete removes the file and its manifest row', () async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine()];
      await record(controller, 'positive');
      final root = await store.rootDirectory();
      final file = File(p.join(root.path, 'positive', 'positive_0001.wav'));
      expect(await file.exists(), isTrue);

      await controller.deleteSample('positive_0001');

      expect(await file.exists(), isFalse);
      expect(controller.snapshot!.samples, isEmpty);
    });

    test('export writes a local zip archive', () async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine()];
      await record(controller, 'positive');

      final archive = await controller.exportArchive();

      expect(archive, isNotNull);
      expect(await archive!.exists(), isTrue);
      expect(archive.path, endsWith('.zip'));
      expect(controller.message, contains('Exported'));
    });

    test('install refuses a second model without an explicit replace', () async {
      await controller.load();
      final root = await store.rootDirectory();
      await writeExportedModel(root);

      final first = await controller.installExportedModel();
      expect(first, WakeModelInstallOutcome.installed);
      expect(controller.artifacts.installed, isNotNull);

      final second = await controller.installExportedModel();
      expect(second, WakeModelInstallOutcome.alreadyInstalled);

      final replaced = await controller.installExportedModel(replace: true);
      expect(replaced, WakeModelInstallOutcome.replaced);
    });

    test('a corrupt exported manifest is reported and installs nothing', () async {
      await controller.load();
      final root = await store.rootDirectory();
      await writeExportedModel(
        root,
        manifest: modelManifest(featureSpec: 'wake-logmel-v2'),
      );

      final outcome = await controller.installExportedModel();

      expect(outcome, isNull);
      expect(controller.error, contains('feature spec'));
      expect(controller.artifacts.installed, isNull);
    });

    test('clear recordings keeps an installed model', () async {
      await controller.load();
      final root = await store.rootDirectory();
      await writeExportedModel(root);
      await controller.installExportedModel();
      capture.chunks = <Uint8List>[pcmSine()];
      await record(controller, 'positive');

      await controller.clearRecordings();

      expect(controller.snapshot!.samples, isEmpty);
      expect(controller.artifacts.installed, isNotNull);
    });
  });

  group('WakeRuntime', () {
    test('resolves to null when no model is installed', () async {
      expect(await WakeRuntime.resolve(store: modelStore), isNull);
    });

    test('resolves the verified installed model', () async {
      final source = await Directory(
        p.join(base.path, 'source'),
      ).create(recursive: true);
      await File(p.join(source.path, 'model.onnx')).writeAsString('onnx');
      await File(p.join(source.path, 'model.json')).writeAsString(
        jsonEncode(modelManifest(id: 'walsey-test')),
      );
      await modelStore.installDirectory(source);

      final runtime = await WakeRuntime.resolve(store: modelStore);

      expect(runtime, isNotNull);
      expect(runtime!.model.manifest.id, 'walsey-test');
      expect(runtime.model.manifest.threshold, 0.8);
    });
  });

  testWidgets('studio page shows real counts and the dataset path', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await controller.load();
      capture.chunks = <Uint8List>[pcmSine()];
      await record(controller, 'positive');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildWalseyTheme(),
        home: Scaffold(
          body: WakeStudioPage(compact: false, controller: controller),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Wake Word Studio'), findsOneWidget);
    expect(find.text('RECORD'), findsOneWidget);
    expect(find.text('positive_0001'), findsOneWidget);
    expect(find.textContaining('walsey_wakeword'), findsWidgets);
    expect(find.textContaining('py -3.13 -m walsey_wake validate'), findsOneWidget);
    expect(find.textContaining('py -3.13 -m walsey_wake train'), findsOneWidget);
  });
}
