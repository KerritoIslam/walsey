import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:walsey_voice_speech/walsey_voice_speech.dart';

/// A verified, installed "Walsey" wake model plus the factory that builds the
/// real hands-free pipeline from it.
///
/// The app resolves this once at startup. Every Assistant page then asks for a
/// fresh [WakeCommandSource]: the session controller owns (and disposes) the
/// pipeline it is given, so a page must never share one loop with another page.
///
/// `null` from [resolve] means no complete, digest-verified model is installed.
/// The Assistant card then reports "not installed" instead of offering a fake
/// listening control.
final class WakeRuntime {
  WakeRuntime._(this.model);

  final WakeInstalledModel model;

  /// Reads `<app support>/walsey_models/wake-walsey/` and verifies the model
  /// digest. A missing or corrupt model resolves to `null`; it never throws at
  /// startup and never falls back to an unverified file.
  static Future<WakeRuntime?> resolve({WakeModelStore? store}) async {
    try {
      final installed = await (store ?? WakeModelStore()).installed(
        verifyDigest: true,
      );
      return installed == null ? null : WakeRuntime._(installed);
    } on Object {
      return null;
    }
  }

  /// Builds one hands-free pipeline over the installed model.
  ///
  /// The detector scores the real ONNX graph on the CPU, the recognizer decodes
  /// the captured command with the same Whisper binding as push-to-talk, and
  /// the command loop keeps a pre-roll buffer and runs the VAD. Nothing here
  /// opens the microphone; only the explicit "Start listening" action does.
  WakeCommandSource createCommandLoop({AudioCapture? capture}) {
    final manifest = model.manifest;
    final detector = OnnxWakeWordDetector(
      scorer: WalseyOnnxScorer(manifest: manifest),
      capture: capture ?? RecordAudioCapture(),
      modelPath: model.directoryPath,
      threshold: manifest.threshold,
      requiredConsecutiveFrames: manifest.requiredConsecutiveFrames,
      platformSupported: !kIsWeb,
    );
    final recognizer = BufferedSpeechRecognizer(
      binding: WhisperSpeechRecognizer.engineBinding(),
    );
    return WakeWordCommandLoop(detector: detector, recognizer: recognizer);
  }
}
