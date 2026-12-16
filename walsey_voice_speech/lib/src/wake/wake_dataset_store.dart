import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// One recording and the real values measured when it was written.
final class WakeSample {
  const WakeSample({
    required this.id,
    required this.label,
    required this.file,
    required this.accepted,
    required this.recordedAtUtc,
    required this.durationSeconds,
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.frames,
    required this.sha256,
    this.sessionId,
    this.rejectionReasons = const <String>[],
    this.tags = const <String>[],
    this.quality = const <String, double?>{},
    this.source = 'studio',
    this.licence,
  });

  final String id;
  final String label;
  final String file;
  final bool accepted;
  final String recordedAtUtc;
  final String? sessionId;
  final double durationSeconds;
  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final int frames;
  final String sha256;
  final List<String> rejectionReasons;
  final List<String> tags;
  final Map<String, double?> quality;
  final String source;
  final String? licence;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'label': label,
    'file': file,
    'accepted': accepted,
    'recordedAtUtc': recordedAtUtc,
    'sessionId': sessionId,
    'durationSeconds': durationSeconds,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitsPerSample': bitsPerSample,
    'frames': frames,
    'sha256': sha256,
    'rejectionReasons': rejectionReasons,
    'tags': tags,
    'quality': quality,
    'source': source,
    'licence': licence,
  };

  factory WakeSample.fromJson(Map<String, Object?> json) => WakeSample(
    id: json['id']! as String,
    label: json['label']! as String,
    file: json['file']! as String,
    accepted: json['accepted']! as bool,
    recordedAtUtc: json['recordedAtUtc']! as String,
    sessionId: json['sessionId'] as String?,
    durationSeconds: (json['durationSeconds']! as num).toDouble(),
    sampleRate: (json['sampleRate']! as num).toInt(),
    channels: (json['channels']! as num).toInt(),
    bitsPerSample: (json['bitsPerSample']! as num).toInt(),
    frames: (json['frames']! as num).toInt(),
    sha256: json['sha256']! as String,
    rejectionReasons: (json['rejectionReasons'] as List<Object?>? ?? const [])
        .cast<String>(),
    tags: (json['tags'] as List<Object?>? ?? const []).cast<String>(),
    quality: (json['quality'] as Map<String, Object?>? ?? const {})
        .map((key, value) => MapEntry(key, (value as num?)?.toDouble())),
    source: json['source'] as String? ?? 'studio',
    licence: json['licence'] as String?,
  );
}

/// A consistent view of the manifest.
final class WakeDatasetSnapshot {
  const WakeDatasetSnapshot({
    required this.rootPath,
    required this.datasetId,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    required this.captureSampleRate,
    required this.samples,
  });

  final String rootPath;
  final String datasetId;
  final String createdAtUtc;
  final String updatedAtUtc;
  final int captureSampleRate;
  final List<WakeSample> samples;

  List<WakeSample> get accepted =>
      samples.where((sample) => sample.accepted).toList(growable: false);

  List<WakeSample> get acceptedPositives => accepted
      .where((sample) => sample.label == 'positive')
      .toList(growable: false);

  List<WakeSample> get acceptedNegatives => accepted
      .where((sample) => sample.label == 'negative' || sample.label == 'noise')
      .toList(growable: false);

  List<WakeSample> get rejected =>
      samples.where((sample) => !sample.accepted).toList(growable: false);

  List<WakeSample> get rejectedPositives => rejected
      .where((sample) => sample.label == 'positive')
      .toList(growable: false);

  int get acceptedPositiveCount => acceptedPositives.length;

  WakeSample? latestAccepted() {
    final list = accepted;
    if (list.isEmpty) return null;
    return list.last;
  }
}

/// Persistent, versioned dataset root under the app-support directory.
///
/// Layout (relative to [rootDirectory]):
/// `positive/`, `negative/`, `noise/`, `rejected/`, `metadata/{manifest,sessions}.json`,
/// `validation/`, `training/`, `models/exported|production/`, `reports/`, `exports/`.
final class WakeDatasetStore {
  WakeDatasetStore({
    Future<Directory> Function()? baseDirectory,
    this.folderName = 'walsey_wakeword',
    this.captureSampleRate = 48000,
  }) : _baseDirectory = baseDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDirectory;
  final String folderName;
  final int captureSampleRate;

  static const int manifestSchemaVersion = 1;
  static const String manifestRelativePath = 'metadata/manifest.json';

  Future<Directory> rootDirectory() async {
    final base = await _baseDirectory();
    return Directory(p.join(base.path, folderName));
  }

  Future<File> manifestFile() async =>
      File(p.join((await rootDirectory()).path, manifestRelativePath));

  Future<File> sessionsFile() async =>
      File(p.join((await rootDirectory()).path, 'metadata', 'sessions.json'));

  Future<void> ensureLayout() async {
    final root = await rootDirectory();
    for (final folder in <String>[
      'metadata',
      'positive',
      'negative',
      'noise',
      'rejected',
      'validation',
      'training',
      'models/exported',
      'models/production',
      'reports',
      'exports',
    ]) {
      await Directory(p.join(root.path, folder)).create(recursive: true);
    }
  }

  Future<WakeDatasetSnapshot> load() async {
    await ensureLayout();
    final root = await rootDirectory();
    final file = await manifestFile();
    if (!await file.exists()) {
      final manifest = _newManifest();
      await _writeManifest(manifest);
      return _snapshotFrom(manifest, root.path);
    }
    final raw = await file.readAsString();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('manifest.json must contain an object');
    }
    final version = decoded['schemaVersion'];
    if (version != manifestSchemaVersion) {
      throw FormatException('unsupported manifest schemaVersion $version');
    }
    return _snapshotFrom(decoded, root.path);
  }

  Future<WakeSample> addRecording({
    required String label,
    required Uint8List wavBytes,
    required int sampleRate,
    required int channels,
    required int frames,
    required Map<String, double?> quality,
    required bool accepted,
    required List<String> rejectionReasons,
    required String sessionId,
    List<String> tags = const <String>[],
    String? source,
    String? licence,
  }) async {
    if (label != 'positive' && label != 'negative' && label != 'noise') {
      throw ArgumentError.value(label, 'label', 'unsupported label');
    }
    await ensureLayout();
    final snapshot = await load();
    final id = _nextId(snapshot, label);
    final folder = accepted ? label : 'rejected';
    final relative = p.posix.join(folder, '$id.wav');
    final root = await rootDirectory();
    final target = File(p.join(root.path, folder, '$id.wav'));
    if (await target.exists()) {
      throw StateError('refusing to overwrite $relative');
    }
    final temporary = File('${target.path}.tmp');
    await temporary.writeAsBytes(wavBytes, flush: true);
    await temporary.rename(target.path);

    final sample = WakeSample(
      id: id,
      label: label,
      file: relative,
      accepted: accepted,
      recordedAtUtc: _utcNow(),
      sessionId: sessionId,
      durationSeconds: frames / sampleRate,
      sampleRate: sampleRate,
      channels: channels,
      bitsPerSample: 16,
      frames: frames,
      sha256: sha256.convert(wavBytes).toString(),
      rejectionReasons: List<String>.unmodifiable(rejectionReasons),
      tags: List<String>.unmodifiable(tags),
      quality: Map<String, double?>.unmodifiable(quality),
      source: source ?? 'studio',
      licence: licence,
    );
    final manifest = await _readManifest();
    final samples = (manifest['samples'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>()
        .toList();
    samples.add(sample.toJson());
    manifest['samples'] = samples;
    manifest['updatedAtUtc'] = _utcNow();
    await _writeManifest(manifest);
    return sample;
  }

  Future<void> deleteSample(String id) async {
    final manifest = await _readManifest();
    final samples = (manifest['samples'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>()
        .toList();
    final index = samples.indexWhere((sample) => sample['id'] == id);
    if (index < 0) return;
    final relative = samples[index]['file']! as String;
    final root = await rootDirectory();
    final file = File(p.join(root.path, relative));
    if (await file.exists()) await file.delete();
    samples.removeAt(index);
    manifest['samples'] = samples;
    manifest['updatedAtUtc'] = _utcNow();
    await _writeManifest(manifest);
  }

  /// Deletes recordings and their metadata. Trained models are kept.
  Future<void> clearRecordings() async {
    final root = await rootDirectory();
    for (final folder in <String>[
      'positive',
      'negative',
      'noise',
      'rejected',
      'metadata',
      'validation',
      'reports',
    ]) {
      final directory = Directory(p.join(root.path, folder));
      if (await directory.exists()) await directory.delete(recursive: true);
    }
    await ensureLayout();
    await _writeManifest(_newManifest());
    await _writeSessions(<String, Object?>{
      'schemaVersion': 1,
      'sessions': <Object?>[],
    });
  }

  Future<String> beginSession() async {
    await ensureLayout();
    final id = 'session_${_stamp()}';
    final data = await _readSessions();
    final sessions = (data['sessions'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>()
        .toList();
    sessions.add(<String, Object?>{
      'id': id,
      'startedAtUtc': _utcNow(),
      'endedAtUtc': null,
    });
    data['sessions'] = sessions;
    await _writeSessions(data);
    return id;
  }

  Future<void> endSession(String id) async {
    final data = await _readSessions();
    final sessions = (data['sessions'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>()
        .toList();
    for (final session in sessions) {
      if (session['id'] == id) session['endedAtUtc'] = _utcNow();
    }
    data['sessions'] = sessions;
    await _writeSessions(data);
  }

  Future<int> sessionCount() async {
    final data = await _readSessions();
    return (data['sessions'] as List<Object?>? ?? const []).length;
  }

  /// Writes a local zip archive. Nothing is uploaded.
  Future<File> exportArchive() async {
    await ensureLayout();
    final root = await rootDirectory();
    final exports = Directory(p.join(root.path, 'exports'));
    final target = File(
      p.join(exports.path, 'walsey_wakeword_${_stamp()}.zip'),
    );
    final encoder = ZipFileEncoder();
    encoder.create(target.path);
    try {
      for (final folder in <String>[
        'positive',
        'negative',
        'noise',
        'rejected',
        'metadata',
        'validation',
        'reports',
        'models/exported',
      ]) {
        final directory = Directory(p.join(root.path, folder));
        if (!await directory.exists()) continue;
        await for (final entity in directory.list(recursive: true)) {
          if (entity is File) {
            final relative = p.relative(entity.path, from: root.path);
            await encoder.addFile(entity, p.posix.joinAll(p.split(relative)));
          }
        }
      }
    } finally {
      await encoder.close();
    }
    return target;
  }

  Future<Map<String, Object?>> _readManifest() async {
    final file = await manifestFile();
    if (!await file.exists()) return _newManifest();
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('manifest.json must contain an object');
    }
    return decoded;
  }

  Future<void> _writeManifest(Map<String, Object?> manifest) async {
    final file = await manifestFile();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<Map<String, Object?>> _readSessions() async {
    final file = await sessionsFile();
    if (!await file.exists()) {
      return <String, Object?>{'schemaVersion': 1, 'sessions': <Object?>[]};
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('sessions.json must contain an object');
    }
    return decoded;
  }

  Future<void> _writeSessions(Map<String, Object?> data) async {
    final file = await sessionsFile();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(data)}\n',
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Map<String, Object?> _newManifest() {
    final now = _utcNow();
    return <String, Object?>{
      'schemaVersion': manifestSchemaVersion,
      'datasetId': 'walsey-personal-${_stamp()}',
      'createdAtUtc': now,
      'updatedAtUtc': now,
      'capture': <String, Object?>{
        'sampleRate': captureSampleRate,
        'channels': 1,
        'format': 'pcm16-wav',
      },
      'samples': <Object?>[],
    };
  }

  WakeDatasetSnapshot _snapshotFrom(
    Map<String, Object?> manifest,
    String rootPath,
  ) {
    final capture = manifest['capture'] as Map<String, Object?>? ?? const {};
    final samples = (manifest['samples'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>()
        .map(WakeSample.fromJson)
        .toList(growable: false);
    return WakeDatasetSnapshot(
      rootPath: rootPath,
      datasetId: manifest['datasetId'] as String? ?? '',
      createdAtUtc: manifest['createdAtUtc'] as String? ?? '',
      updatedAtUtc: manifest['updatedAtUtc'] as String? ?? '',
      captureSampleRate: (capture['sampleRate'] as num?)?.toInt() ?? 0,
      samples: samples,
    );
  }

  String _nextId(WakeDatasetSnapshot snapshot, String label) {
    final pattern = RegExp('^${RegExp.escape(label)}_(\\d+)\$');
    var maximum = 0;
    for (final sample in snapshot.samples) {
      final match = pattern.firstMatch(sample.id);
      if (match != null) {
        final value = int.tryParse(match.group(1)!) ?? 0;
        if (value > maximum) maximum = value;
      }
    }
    return '${label}_${(maximum + 1).toString().padLeft(4, '0')}';
  }
}

String _utcNow() => DateTime.now().toUtc().toIso8601String();

String _stamp() => DateTime.now()
    .toUtc()
    .toIso8601String()
    .replaceAll(RegExp(r'[^0-9]'), '')
    .substring(0, 14);
