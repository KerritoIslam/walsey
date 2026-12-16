import 'dart:async';
import 'dart:typed_data';

import '../audio/audio_capture_port.dart';
import '../diagnostics/wav.dart';
import 'wake_dataset_store.dart';
import 'wake_quality.dart';

/// Result of one finished take, accepted or rejected.
final class WakeRecordingResult {
  const WakeRecordingResult({
    required this.sample,
    required this.quality,
    required this.accepted,
    required this.reasons,
  });

  final WakeSample sample;
  final WakeQuality quality;
  final bool accepted;
  final List<String> reasons;

  String get message => accepted
      ? 'Saved ${sample.id}.'
      : 'Rejected ${sample.id}: ${reasons.join(', ')}.';
}

/// Captures one take, validates it, and writes a canonical WAV + metadata.
///
/// The recorder never compresses, resamples or normalizes: the WAV keeps the
/// rate the microphone delivered. Training resamples explicitly.
final class WakeSampleRecorder {
  WakeSampleRecorder({
    required AudioCapture capture,
    required WakeDatasetStore store,
    this.captureSampleRate = 48000,
    this.positiveMaxSeconds = 10.0,
    this.otherMaxSeconds = 60.0,
  }) : _capture = capture,
       _store = store;

  final AudioCapture _capture;
  final WakeDatasetStore _store;
  final int captureSampleRate;
  final double positiveMaxSeconds;
  final double otherMaxSeconds;

  StreamSubscription<Uint8List>? _subscription;
  final BytesBuilder _bytes = BytesBuilder(copy: false);
  String? _label;
  String? _sessionId;
  List<String> _tags = const <String>[];
  Object? _error;
  Timer? _guard;
  bool _recording = false;
  bool _maxReached = false;

  /// Called when the safety timer stops capture. The page should call [stop].
  void Function()? onMaxDuration;

  bool get isRecording => _recording;

  Future<bool> hasPermission() async {
    try {
      return await _capture.hasPermission();
    } on Object {
      return false;
    }
  }

  Future<void> start({
    required String label,
    required String sessionId,
    List<String> tags = const <String>[],
  }) async {
    if (_recording) throw StateError('a take is already in progress');
    if (!await hasPermission()) {
      throw StateError('microphone permission is required');
    }
    _bytes.clear();
    _error = null;
    _maxReached = false;
    _label = label;
    _sessionId = sessionId;
    _tags = List<String>.unmodifiable(tags);
    final stream = await _capture.startStream(sampleRate: captureSampleRate);
    _recording = true;
    _subscription = stream.listen(
      (chunk) {
        if (_recording) _bytes.add(chunk);
      },
      onError: (Object error) {
        _error = error;
      },
      onDone: () {
        if (_recording) _error = 'microphone stream ended unexpectedly';
      },
    );
    final maximum = label == 'positive'
        ? positiveMaxSeconds
        : otherMaxSeconds;
    _guard = Timer(Duration(milliseconds: (maximum * 1000).round()), () {
      if (_recording) {
        _maxReached = true;
        onMaxDuration?.call();
      }
    });
  }

  Future<WakeRecordingResult> stop() async {
    if (!_recording) throw StateError('no take is in progress');
    _recording = false;
    _guard?.cancel();
    _guard = null;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    try {
      await _capture.stop();
    } on Object {
      // A closed microphone must not hide the captured audio.
    }
    final raw = _bytes.takeBytes();
    _bytes.clear();
    final label = _label ?? 'positive';
    final sessionId = _sessionId ?? 'session_unknown';

    final even = raw.length - (raw.length % 2);
    final pcm = Uint8List.sublistView(raw, 0, even);
    final frames = pcm.length ~/ 2;
    final quality = frames == 0
        ? const WakeQuality(
            peakDbfs: -120,
            rmsDbfs: -120,
            clippingRatio: 0,
            silenceRatio: 1,
            dcOffset: 0,
            durationSeconds: 0,
          )
        : measureWakePcm16(pcm, sampleRate: captureSampleRate);
    final reasons = <String>[];
    if (_error != null) reasons.add('captureFailed');
    if (frames == 0) {
      reasons.add('empty');
    } else {
      if (quality.clippingRatio > 0.01) reasons.add('clipped');
      if (label == 'positive') {
        if (quality.durationSeconds < 0.35) reasons.add('tooShort');
        if (quality.durationSeconds > 2.5) reasons.add('tooLong');
        if (quality.silenceRatio > 0.9) reasons.add('tooMuchSilence');
        if (quality.rmsDbfs < -45.0) reasons.add('tooQuiet');
        if (quality.rmsDbfs > -3.0) reasons.add('tooLoud');
      } else if (quality.durationSeconds < 0.5) {
        reasons.add('tooShort');
      }
      if (_maxReached) reasons.add('maxDuration');
    }

    final wav = frames == 0
        ? Uint8List(0)
        : encodePcm16Wav(pcm, sampleRate: captureSampleRate);
    final sample = await _store.addRecording(
      label: label,
      wavBytes: wav,
      sampleRate: captureSampleRate,
      channels: 1,
      frames: frames,
      quality: quality.toJson(),
      accepted: reasons.isEmpty,
      rejectionReasons: reasons,
      sessionId: sessionId,
      tags: _tags,
    );
    return WakeRecordingResult(
      sample: sample,
      quality: quality,
      accepted: reasons.isEmpty,
      reasons: List<String>.unmodifiable(reasons),
    );
  }

  Future<void> cancel() async {
    _recording = false;
    _guard?.cancel();
    _guard = null;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    try {
      await _capture.stop();
    } on Object {
      // Best effort.
    }
    _bytes.clear();
    _error = null;
  }

  Future<void> dispose() async {
    await cancel();
    await _capture.dispose();
  }
}
