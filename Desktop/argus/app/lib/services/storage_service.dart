import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/scan_history.dart';
import '../models/settings.dart';

const kSettingsKey = 'argus_settings';
const kHistoryDirName = 'argus_history';

/// Persists settings (shared_preferences) and scan history (JSON files).
class StorageService {
  final SharedPreferences _prefs;
  final Directory _historyDir;

  StorageService(this._prefs, this._historyDir);

  /// Load settings, returning defaults if none stored.
  AppSettings loadSettings() {
    final raw = _prefs.getString(kSettingsKey);
    if (raw == null || raw.isEmpty) return AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return AppSettings();
    }
  }

  /// Save settings.
  Future<void> saveSettings(AppSettings settings) async {
    await _prefs.setString(kSettingsKey, jsonEncode(settings.toJson()));
  }

  /// Ensure the history directory exists.
  Future<void> ensureHistoryDir() async {
    if (!await _historyDir.exists()) {
      await _historyDir.create(recursive: true);
    }
  }

  /// Save a scan history entry as a JSON file named by timestamp id.
  Future<void> saveEntry(ScanHistoryEntry entry) async {
    await ensureHistoryDir();
    final file = File('${_historyDir.path}/${entry.id}.json');
    await file.writeAsString(jsonEncode(entry.toJson()));
  }

  /// Load all history entries, newest first.
  Future<List<ScanHistoryEntry>> loadHistory() async {
    await ensureHistoryDir();
    final entities = _historyDir.listSync().whereType<File>();
    final entries = <ScanHistoryEntry>[];
    for (final file in entities) {
      try {
        final raw = await file.readAsString();
        final json = jsonDecode(raw) as Map<String, dynamic>;
        entries.add(ScanHistoryEntry.fromJson(json));
      } catch (_) {
        // skip corrupt files
      }
    }
    entries.sort((a, b) => b.scannedAt.compareTo(a.scannedAt));
    return entries;
  }

  /// Delete a history entry by id.
  Future<void> deleteEntry(String id) async {
    final file = File('${_historyDir.path}/$id.json');
    if (await file.exists()) await file.delete();
  }

  /// Clear all history.
  Future<void> clearHistory() async {
    await ensureHistoryDir();
    for (final file in _historyDir.listSync().whereType<File>()) {
      await file.delete();
    }
  }
}

/// Factory that locates the app documents dir and opens shared preferences.
Future<StorageService> createStorageService() async {
  final docs = await getApplicationDocumentsDirectory();
  final historyDir = Directory('${docs.path}/$kHistoryDirName');
  final prefs = await SharedPreferences.getInstance();
  return StorageService(prefs, historyDir);
}
