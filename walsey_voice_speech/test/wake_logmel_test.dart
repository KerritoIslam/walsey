import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:walsey_voice_speech/walsey_voice_speech.dart';

Float32List _signal() {
  const samples = WakeLogMel.windowSamples;
  const components = <(double, double)>[
    (0.3, 440.0),
    (0.2, 1234.0),
    (0.05, 3000.0),
  ];
  final output = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    final t = i / WakeLogMel.sampleRate;
    var value = 0.0;
    for (final (amplitude, frequency) in components) {
      value += amplitude * math.sin(2 * math.pi * frequency * t);
    }
    output[i] = value;
  }
  return output;
}

Float32List _readGolden() {
  final file = File('test/fixtures/wake_logmel_v1.f32');
  expect(file.existsSync(), isTrue, reason: 'missing golden fixture');
  final bytes = file.readAsBytesSync();
  expect(bytes.length, WakeLogMel.nMels * WakeLogMel.frames * 4);
  return bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.length ~/ 4);
}

void main() {
  test('golden log-Mel matches the Python trainer', () {
    final actual = WakeLogMel.transform(_signal());
    final expected = _readGolden();
    expect(actual.length, expected.length);

    var maxDifference = 0.0;
    var sumDifference = 0.0;
    for (var i = 0; i < actual.length; i++) {
      final difference = (actual[i] - expected[i]).abs();
      if (difference > maxDifference) maxDifference = difference;
      sumDifference += difference;
    }
    final meanDifference = sumDifference / actual.length;
    expect(
      maxDifference,
      lessThan(1e-3),
      reason: 'max |Dart - Python| = $maxDifference',
    );
    expect(meanDifference, lessThan(1e-4));
  });

  test('shape is 64 mel bands by 128 frames', () {
    final features = WakeLogMel.transform(Float32List(20480));
    expect(features.length, 64 * 128);
  });

  test('silence hits the log floor', () {
    final features = WakeLogMel.transform(Float32List(20480));
    final floor = math.log(WakeLogMel.logFloor);
    for (final value in features) {
      expect(value, closeTo(floor, 1e-4));
    }
  });

  test('transform is deterministic', () {
    final signal = _signal();
    final first = WakeLogMel.transform(signal);
    final second = WakeLogMel.transform(signal);
    expect(first, second);
  });

  test('shorter audio is left-padded', () {
    final short = Float32List(1000)..fillRange(0, 1000, 0.1);
    final fitted = WakeLogMel.fitWindow(short);
    expect(fitted.length, WakeLogMel.windowSamples);
    expect(fitted[0], 0.0);
    expect(fitted.last, closeTo(0.1, 1e-6));
  });
}
