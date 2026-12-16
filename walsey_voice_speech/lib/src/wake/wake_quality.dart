import 'dart:math' as math;
import 'dart:typed_data';

/// Objective measurements for one PCM16 recording.
final class WakeQuality {
  const WakeQuality({
    required this.peakDbfs,
    required this.rmsDbfs,
    required this.clippingRatio,
    required this.silenceRatio,
    required this.dcOffset,
    required this.durationSeconds,
  });

  final double peakDbfs;
  final double rmsDbfs;
  final double clippingRatio;
  final double silenceRatio;
  final double dcOffset;
  final double durationSeconds;

  Map<String, double> toJson() => <String, double>{
    'peakDbfs': peakDbfs,
    'rmsDbfs': rmsDbfs,
    'clippingRatio': clippingRatio,
    'silenceRatio': silenceRatio,
    'dcOffset': dcOffset,
    'durationSeconds': durationSeconds,
  };

  String get summary =>
      '${durationSeconds.toStringAsFixed(2)} s · '
      'peak ${peakDbfs.toStringAsFixed(1)} dBFS · '
      'RMS ${rmsDbfs.toStringAsFixed(1)} dBFS · '
      'clip ${(clippingRatio * 100).toStringAsFixed(1)}%';
}

const double _silenceDbfs = -50.0;
const double _clipLevel = 0.99;
const double _dbfsFloor = -120.0;

double _dbfs(double value) {
  if (value <= 0.0) return _dbfsFloor;
  return math.max(_dbfsFloor, 20.0 * math.log(value) / math.ln10);
}

WakeQuality measureWakePcm16(
  Uint8List pcm, {
  required int sampleRate,
  int channels = 1,
}) {
  if (sampleRate <= 0 || channels <= 0) {
    throw ArgumentError('sample rate and channels must be positive');
  }
  if (pcm.length < 2) {
    throw ArgumentError.value(pcm, 'pcm', 'contains no complete sample');
  }
  final samples = Int16List.view(
    pcm.buffer,
    pcm.offsetInBytes,
    pcm.length ~/ 2,
  );
  final frameCount = samples.length ~/ channels;
  if (frameCount == 0) {
    throw ArgumentError.value(pcm, 'pcm', 'contains no complete frame');
  }

  var peak = 0.0;
  var sumSquares = 0.0;
  var sum = 0.0;
  var clipped = 0;
  for (var frame = 0; frame < frameCount; frame++) {
    var mixed = 0.0;
    for (var channel = 0; channel < channels; channel++) {
      mixed += samples[frame * channels + channel] / 32768.0;
    }
    mixed /= channels;
    final absolute = mixed.abs();
    if (absolute > peak) peak = absolute;
    if (absolute >= _clipLevel) clipped++;
    sumSquares += mixed * mixed;
    sum += mixed;
  }
  final mean = sum / frameCount;
  final rms = math.sqrt(sumSquares / frameCount);

  final frameSamples = math.max(1, (sampleRate * 0.020).round());
  var silentFrames = 0;
  var analysedFrames = 0;
  for (var start = 0; start + frameSamples <= frameCount; start += frameSamples) {
    var energy = 0.0;
    for (var index = start; index < start + frameSamples; index++) {
      var mixed = 0.0;
      for (var channel = 0; channel < channels; channel++) {
        mixed += samples[index * channels + channel] / 32768.0;
      }
      mixed /= channels;
      energy += mixed * mixed;
    }
    final frameRms = math.sqrt(energy / frameSamples);
    final db = frameRms <= 0.0
        ? _dbfsFloor
        : 20.0 * math.log(frameRms) / math.ln10;
    if (db < _silenceDbfs) silentFrames++;
    analysedFrames++;
  }

  return WakeQuality(
    peakDbfs: double.parse(_dbfs(peak).toStringAsFixed(3)),
    rmsDbfs: double.parse(_dbfs(rms).toStringAsFixed(3)),
    clippingRatio: double.parse((clipped / frameCount).toStringAsFixed(6)),
    silenceRatio: analysedFrames == 0
        ? 1.0
        : double.parse((silentFrames / analysedFrames).toStringAsFixed(6)),
    dcOffset: double.parse(mean.toStringAsFixed(6)),
    durationSeconds: double.parse(
      (frameCount / sampleRate).toStringAsFixed(4),
    ),
  );
}
