import 'dart:math' as math;
import 'dart:typed_data';

/// `wake-logmel-v1`, the exact transform the Python trainer uses.
///
/// 16 kHz mono, 1.28 s window (20,480 samples), 64 HTK mel bands, 128 frames
/// (10 ms hop), periodic Hann window of 400 samples, 512-point real FFT,
/// sum-normalized filters and `log(max(power, 1e-10))`.
///
/// The framing is explicit so it can be mirrored by the trainer:
/// frame `i` starts at `i * 160`; the 400-sample frame is zero-padded to 512.
/// The output is row-major `[mel][frame]`, 8,192 float32 values.
final class WakeLogMel {
  WakeLogMel._();

  static const int sampleRate = 16000;
  static const int windowSamples = 20480;
  static const int hopSamples = 1280;
  static const int frames = 128;
  static const int nFft = 512;
  static const int winLength = 400;
  static const int hopLength = 160;
  static const int nMels = 64;
  static const double fMinHz = 0.0;
  static const double fMaxHz = 8000.0;
  static const double logFloor = 1e-10;
  static const String version = 'wake-logmel-v1';

  static final Float32List _window = _periodicHann(winLength);
  static final Float64List _mel = _buildMelFilterbank();
  static final _Fft512 _fft = _Fft512();
  static final double _windowSum = _window.fold<double>(
    0.0,
    (sum, value) => sum + value,
  );

  /// Returns exactly [windowSamples], left-padding a shorter clip with zeros
  /// and keeping the newest samples of a longer one.
  static Float32List fitWindow(Float32List samples) {
    if (samples.isEmpty) {
      throw ArgumentError.value(samples, 'samples', 'must not be empty');
    }
    final output = Float32List(windowSamples);
    if (samples.length >= windowSamples) {
      output.setRange(0, windowSamples, samples, samples.length - windowSamples);
      return output;
    }
    final offset = windowSamples - samples.length;
    output.setRange(offset, windowSamples, samples);
    return output;
  }

  /// Computes the `[64, 128]` feature matrix for one window.
  static Float32List transform(Float32List samples) {
    final window = samples.length == windowSamples
        ? samples
        : fitWindow(samples);
    final output = Float32List(nMels * frames);
    final real = Float64List(nFft);
    final imaginary = Float64List(nFft);
    final power = Float64List(nFft ~/ 2 + 1);

    for (var frame = 0; frame < frames; frame++) {
      final start = frame * hopLength;
      for (var i = 0; i < winLength; i++) {
        final index = start + i;
        real[i] = index < windowSamples ? window[index] * _window[i] : 0.0;
        imaginary[i] = 0.0;
      }
      for (var i = winLength; i < nFft; i++) {
        real[i] = 0.0;
        imaginary[i] = 0.0;
      }
      _fft.forward(real, imaginary);
      final scale = 1.0 / (_windowSum * _windowSum);
      for (var bin = 0; bin <= nFft ~/ 2; bin++) {
        power[bin] =
            (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]) * scale;
      }
      for (var mel = 0; mel < nMels; mel++) {
        final row = mel * (nFft ~/ 2 + 1);
        var energy = 0.0;
        for (var bin = 0; bin <= nFft ~/ 2; bin++) {
          energy += _mel[row + bin] * power[bin];
        }
        output[mel * frames + frame] = math.log(
          math.max(energy, logFloor),
        );
      }
    }
    return output;
  }

  static Float32List _periodicHann(int length) {
    final window = Float32List(length);
    for (var i = 0; i < length; i++) {
      window[i] = 0.5 - 0.5 * math.cos(2.0 * math.pi * i / length);
    }
    return window;
  }

  static Float64List _buildMelFilterbank() {
    double hzToMel(double hz) => 2595.0 * math.log(1.0 + hz / 700.0) / math.ln10;
    double melToHz(double mel) =>
        700.0 * (math.pow(10.0, mel / 2595.0) - 1.0).toDouble();

    final edges = Float64List(nMels + 2);
    final low = hzToMel(fMinHz);
    final high = hzToMel(fMaxHz);
    for (var i = 0; i < edges.length; i++) {
      edges[i] = melToHz(low + (high - low) * i / (edges.length - 1));
    }

    final bins = nFft ~/ 2 + 1;
    final filters = Float64List(nMels * bins);
    final frequencies = Float64List(bins);
    for (var bin = 0; bin < bins; bin++) {
      frequencies[bin] = bin * sampleRate / nFft;
    }
    for (var band = 0; band < nMels; band++) {
      final left = edges[band];
      final center = edges[band + 1];
      final right = edges[band + 2];
      var total = 0.0;
      for (var bin = 0; bin < bins; bin++) {
        final frequency = frequencies[bin];
        final rising = (frequency - left) / (center - left);
        final falling = (right - frequency) / (right - center);
        final value = math.max(0.0, math.min(rising, falling));
        filters[band * bins + bin] = value;
        total += value;
      }
      if (total == 0.0) {
        throw StateError('empty mel band $band; the spec is inconsistent');
      }
      for (var bin = 0; bin < bins; bin++) {
        filters[band * bins + bin] /= total;
      }
    }
    return filters;
  }
}

/// Iterative radix-2 complex FFT for the fixed 512-point transform.
final class _Fft512 {
  static const int _n = 512;
  static const int _bits = 9;

  final Uint16List _reversed = Uint16List(_n);
  final Float64List _cos = Float64List(_n ~/ 2);
  final Float64List _sin = Float64List(_n ~/ 2);

  _Fft512() {
    for (var i = 0; i < _n; i++) {
      var value = i;
      var reversed = 0;
      for (var bit = 0; bit < _bits; bit++) {
        reversed = (reversed << 1) | (value & 1);
        value >>= 1;
      }
      _reversed[i] = reversed;
    }
    for (var i = 0; i < _n ~/ 2; i++) {
      final angle = 2.0 * math.pi * i / _n;
      _cos[i] = math.cos(angle);
      _sin[i] = math.sin(angle);
    }
  }

  void forward(Float64List real, Float64List imaginary) {
    for (var i = 0; i < _n; i++) {
      final j = _reversed[i];
      if (j > i) {
        final realValue = real[i];
        real[i] = real[j];
        real[j] = realValue;
        final imaginaryValue = imaginary[i];
        imaginary[i] = imaginary[j];
        imaginary[j] = imaginaryValue;
      }
    }

    for (var length = 2; length <= _n; length <<= 1) {
      final half = length >> 1;
      final step = _n ~/ length;
      for (var start = 0; start < _n; start += length) {
        for (var offset = 0; offset < half; offset++) {
          final twiddle = offset * step;
          final wr = _cos[twiddle];
          final wi = -_sin[twiddle];
          final even = start + offset;
          final odd = even + half;
          final oddReal = real[odd] * wr - imaginary[odd] * wi;
          final oddImaginary = real[odd] * wi + imaginary[odd] * wr;
          real[odd] = real[even] - oddReal;
          imaginary[odd] = imaginary[even] - oddImaginary;
          real[even] += oddReal;
          imaginary[even] += oddImaginary;
        }
      }
    }
  }
}
