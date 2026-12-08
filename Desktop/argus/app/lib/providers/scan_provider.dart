import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../services/api_service.dart';
import '../models/scan_response.dart';
import '../models/settings.dart';

/// State of a scan operation.
enum ScanStatus { idle, running, success, error }

class ScanState {
  final ScanStatus status;
  final ScanResponse? scan;
  final String? error;
  final bool backendReachable;
  final bool mockMode;

  ScanState({
    this.status = ScanStatus.idle,
    this.scan,
    this.error,
    this.backendReachable = false,
    this.mockMode = false,
  });

  ScanState copyWith({
    ScanStatus? status,
    ScanResponse? scan,
    String? error,
    bool? backendReachable,
    bool? mockMode,
  }) {
    return ScanState(
      status: status ?? this.status,
      scan: scan ?? this.scan,
      error: error,
      backendReachable: backendReachable ?? this.backendReachable,
      mockMode: mockMode ?? this.mockMode,
    );
  }
}

/// Notifier for scan status.
class ScanNotifier extends StateNotifier<ScanState> {
  final ApiService api;
  Timer? _pollTimer;

  ScanNotifier(this.api) : super(ScanState());

  Future<void> checkReachability() async {
    state = state.copyWith(backendReachable: await api.isReachable());
  }

  Future<void> scan(AppSettings settings) async {
    if (settings.mockMode) {
      _runMockScan(settings);
      return;
    }
    state = state.copyWith(status: ScanStatus.running, error: null);
    try {
      final result = await api.scan();
      state = state.copyWith(
        status: ScanStatus.success,
        scan: result,
        backendReachable: true,
      );
    } catch (e) {
      state = state.copyWith(status: ScanStatus.error, error: e.toString());
    }
  }

  /// Generates a deterministic-but-varied mock scan so the UI works offline.
  void _runMockScan(AppSettings settings) {
    state = state.copyWith(status: ScanStatus.running, error: null);
    final random = DateTime.now().millisecondsSinceEpoch % 97;
    final flaggedCount = (random % 4);
    final total = 12 + (random % 8);
    final processes = <Map<String, dynamic>>[];
    for (var i = 0; i < total; i++) {
      final isFlagged = i < flaggedCount;
      processes.add({
        'pid': 1000 + i * 7,
        'process_name': [
          'svchost.exe', 'lsass.exe', 'spoolsv.exe', 'explorer.exe',
          'chrome.exe', 'python.exe', 'dwm.exe', 'services.exe',
          'searchindexer.exe', 'fontdrvhost.exe', 'conhost.exe', 'taskhostw.exe'
        ][i % 12],
        'process_path': 'C:\\\\Windows\\\\System32\\\\',
        'parent_pid': i == 0 ? null : 500,
        'parent_name': i == 0 ? null : 'services.exe',
        'process_start_time': DateTime.now()
            .subtract(Duration(minutes: i + 1))
            .toIso8601String(),
        'num_events': 50 + (i * 13),
        'sequence_length': 50 + (i * 13),
        'anomaly_score': isFlagged
            ? 0.72 + (i * 0.05)
            : 0.12 + (i * 0.02),
        'prediction': isFlagged ? 1 : 0,
        'verdict': isFlagged ? 'malware' : 'benign',
      });
    }
    final scan = ScanResponse.fromJson({
      'host': {
        'hostname': 'DESKTOP-MOCK',
        'platform': 'Windows-10-10.0.19045',
      },
      'extraction': {'sysmon': 'ok', 'etw': 'ok'},
      'pipeline': {
        'raw_events_read': 1250,
        'normalized_events': 1180,
        'processes_grouped': total,
        'min_events': settings.minEvents,
      },
      'model': {
        'artifact_path': 'models/best_model.joblib',
        'selection_reason': 'Highest held-out F1 (mock)',
        'name': 'SemiSupervised_HMM',
        'threshold': 0.5,
        'benchmark_f1': {'hmm': 0.91, 'dbscan': 0.78},
      },
      'summary': {
        'total_processes': total,
        'anomalous_processes': flaggedCount,
        'benign_processes': total - flaggedCount,
        'any_malware': flaggedCount > 0,
      },
      'processes': processes,
    });
    state = state.copyWith(status: ScanStatus.success, scan: scan);
  }

  void setMockMode(bool value) {
    state = state.copyWith(mockMode: value);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }
}

/// Notifier for app settings.
class SettingsNotifier extends StateNotifier<AppSettings> {
  SettingsNotifier(super.state);

  void update(AppSettings updated) {
    state = updated;
  }
}

// Providers
final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AppSettings>((ref) {
  return SettingsNotifier(AppSettings());
});

final apiServiceProvider = Provider<ApiService>((ref) {
  final settings = ref.watch(settingsProvider);
  return ApiService(client: http.Client(), settings: settings);
});

final scanProvider = StateNotifierProvider<ScanNotifier, ScanState>((ref) {
  return ScanNotifier(ref.read(apiServiceProvider));
});
