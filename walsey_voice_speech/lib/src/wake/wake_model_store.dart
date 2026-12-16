import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'wake_model_manifest.dart';

/// Thrown when a wake model cannot be installed or replaced.
final class WakeModelException implements Exception {
  WakeModelException(this.message);

  final String message;

  @override
  String toString() => 'WakeModelException: $message';
}

/// An installed wake model and its parsed manifest.
final class WakeInstalledModel {
  const WakeInstalledModel({
    required this.directory,
    required this.onnxFile,
    required this.manifestFile,
    required this.manifest,
  });

  final Directory directory;
  final File onnxFile;
  final File manifestFile;
  final WakeModelManifest manifest;

  String get directoryPath => directory.path;
  String get onnxPath => onnxFile.path;
  String get manifestPath => manifestFile.path;
}

enum WakeModelInstallOutcome { installed, replaced, alreadyInstalled }

final class WakeModelInstallResult {
  const WakeModelInstallResult({
    required this.outcome,
    required this.model,
  });

  final WakeModelInstallOutcome outcome;
  final WakeInstalledModel model;
}

/// Manages the installed "Walsey" wake model under
/// `<app support>/walsey_models/wake-walsey/`.
///
/// Two files make a complete installation: `model.onnx` and `model.json`. An
/// install copies into a sibling staging directory, validates the manifest and
/// the model digest, then swaps directories. A working model is never replaced
/// unless the caller explicitly passes `replace: true`.
final class WakeModelStore {
  WakeModelStore({
    Future<Directory> Function()? baseDirectory,
    this.folderName = 'walsey_models',
    this.modelFolder = 'wake-walsey',
  }) : _baseDirectory = baseDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDirectory;
  final String folderName;
  final String modelFolder;

  static const String onnxFileName = 'model.onnx';
  static const String manifestFileName = 'model.json';

  Future<Directory> modelsDirectory() async {
    final base = await _baseDirectory();
    final directory = Directory(p.join(base.path, folderName));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<Directory> modelDirectory() async {
    final root = await modelsDirectory();
    return Directory(p.join(root.path, modelFolder));
  }

  /// Returns the installed model, or `null` when nothing complete is installed.
  ///
  /// With [verifyDigest] the ONNX size/SHA-256 is re-checked, which is what the
  /// runtime should do before trusting a model it did not install this session.
  Future<WakeInstalledModel?> installed({bool verifyDigest = false}) async {
    final directory = await modelDirectory();
    final onnx = File(p.join(directory.path, onnxFileName));
    final manifestFile = File(p.join(directory.path, manifestFileName));
    if (!await onnx.exists() || !await manifestFile.exists()) {
      return null;
    }
    final manifest = WakeModelManifest.read(manifestFile);
    if (verifyDigest) {
      await _verify(onnx, manifest);
    }
    return WakeInstalledModel(
      directory: directory,
      onnxFile: onnx,
      manifestFile: manifestFile,
      manifest: manifest,
    );
  }

  /// Installs a model from an exported directory containing `model.onnx` and
  /// `model.json` (for example `<dataset>/models/exported`).
  Future<WakeModelInstallResult> installDirectory(
    Directory source, {
    bool replace = false,
    bool verifyDigest = true,
  }) {
    return install(
      onnxFile: File(p.join(source.path, onnxFileName)),
      manifestFile: File(p.join(source.path, manifestFileName)),
      replace: replace,
      verifyDigest: verifyDigest,
    );
  }

  /// Copies, validates and atomically swaps in a model.
  ///
  /// If a complete model is already installed and [replace] is false, this
  /// returns [WakeModelInstallOutcome.alreadyInstalled] and changes nothing.
  Future<WakeModelInstallResult> install({
    required File onnxFile,
    required File manifestFile,
    bool replace = false,
    bool verifyDigest = true,
  }) async {
    if (!await onnxFile.exists()) {
      throw WakeModelException('no model file at ${onnxFile.path}');
    }
    if (!await manifestFile.exists()) {
      throw WakeModelException('no manifest at ${manifestFile.path}');
    }
    final manifest = WakeModelManifest.read(manifestFile);

    final existing = await installed();
    if (existing != null && !replace) {
      return WakeModelInstallResult(
        outcome: WakeModelInstallOutcome.alreadyInstalled,
        model: existing,
      );
    }

    final root = await modelsDirectory();
    final stamp = _stamp();
    final staging = Directory(p.join(root.path, '.$modelFolder-staging-$stamp'));
    final target = Directory(p.join(root.path, modelFolder));
    final backup = Directory(p.join(root.path, '.$modelFolder-backup-$stamp'));

    await staging.create(recursive: true);
    try {
      final stagedOnnx = File(p.join(staging.path, onnxFileName));
      final stagedManifest = File(p.join(staging.path, manifestFileName));
      await onnxFile.copy(stagedOnnx.path);
      await manifestFile.copy(stagedManifest.path);
      if (verifyDigest) {
        await _verify(stagedOnnx, manifest);
      }

      var movedAside = false;
      if (await target.exists()) {
        if (!replace) {
          throw WakeModelException(
            'a wake model is already installed at ${target.path}',
          );
        }
        if (await backup.exists()) {
          await backup.delete(recursive: true);
        }
        await target.rename(backup.path);
        movedAside = true;
      }
      try {
        await staging.rename(target.path);
      } on Object {
        if (movedAside && !await target.exists() && await backup.exists()) {
          await backup.rename(target.path);
        }
        rethrow;
      }
      if (movedAside && await backup.exists()) {
        await backup.delete(recursive: true);
      }

      return WakeModelInstallResult(
        outcome: existing == null
            ? WakeModelInstallOutcome.installed
            : WakeModelInstallOutcome.replaced,
        model: WakeInstalledModel(
          directory: target,
          onnxFile: File(p.join(target.path, onnxFileName)),
          manifestFile: File(p.join(target.path, manifestFileName)),
          manifest: manifest,
        ),
      );
    } finally {
      if (await staging.exists()) {
        await staging.delete(recursive: true);
      }
    }
  }

  /// Removes the installed model. A missing model is not an error.
  Future<void> remove() async {
    final directory = await modelDirectory();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }

  Future<void> _verify(File onnx, WakeModelManifest manifest) async {
    final length = await onnx.length();
    if (length <= 0) {
      throw WakeModelException('${onnx.path} is empty');
    }
    if (manifest.sizeBytes != null && manifest.sizeBytes != length) {
      throw WakeModelException(
        'model is $length bytes but the manifest says ${manifest.sizeBytes}',
      );
    }
    if (manifest.sha256 != null) {
      final digest = await sha256.bind(onnx.openRead()).first;
      if (digest.toString() != manifest.sha256) {
        throw WakeModelException(
          'model SHA-256 $digest does not match the manifest '
          '${manifest.sha256}',
        );
      }
    }
  }
}

String _stamp() => DateTime.now()
    .toUtc()
    .toIso8601String()
    .replaceAll(RegExp(r'[^0-9]'), '')
    .substring(0, 14);
