/// Persisted application settings.
class AppSettings {
  static const String _defaultBackendUrl = 'http://127.0.0.1:8000';
  static const String _defaultReportFolder = ''; // resolved to Documents/ArgusReports

  String backendUrl;
  int maxEvents;
  int minEvents;
  int maxEventsPerProcess;
  double etwCaptureSeconds;
  String reportFolder;
  bool autoScan;
  int autoScanMinutes;
  String? backendPythonPath; // path to `main.py` for "start backend"
  bool mockMode;

  AppSettings({
    this.backendUrl = _defaultBackendUrl,
    this.maxEvents = 1000,
    this.minEvents = 3,
    this.maxEventsPerProcess = 2000,
    this.etwCaptureSeconds = 2.0,
    this.reportFolder = _defaultReportFolder,
    this.autoScan = false,
    this.autoScanMinutes = 15,
    this.backendPythonPath,
    this.mockMode = false,
  });

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        backendUrl: json['backend_url'] as String? ?? _defaultBackendUrl,
        maxEvents: (json['max_events'] as num? ?? 1000).toInt(),
        minEvents: (json['min_events'] as num? ?? 3).toInt(),
        maxEventsPerProcess: (json['max_events_per_process'] as num? ?? 2000).toInt(),
        etwCaptureSeconds: (json['etw_capture_seconds'] as num? ?? 2.0).toDouble(),
        reportFolder: json['report_folder'] as String? ?? _defaultReportFolder,
        autoScan: json['auto_scan'] as bool? ?? false,
        autoScanMinutes: (json['auto_scan_minutes'] as num? ?? 15).toInt(),
        backendPythonPath: json['backend_python_path'] as String?,
        mockMode: json['mock_mode'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'backend_url': backendUrl,
        'max_events': maxEvents,
        'min_events': minEvents,
        'max_events_per_process': maxEventsPerProcess,
        'etw_capture_seconds': etwCaptureSeconds,
        'report_folder': reportFolder,
        'auto_scan': autoScan,
        'auto_scan_minutes': autoScanMinutes,
        'backend_python_path': backendPythonPath,
        'mock_mode': mockMode,
      };

  AppSettings copyWith({
    String? backendUrl,
    int? maxEvents,
    int? minEvents,
    int? maxEventsPerProcess,
    double? etwCaptureSeconds,
    String? reportFolder,
    bool? autoScan,
    int? autoScanMinutes,
    String? backendPythonPath,
    bool? mockMode,
  }) {
    return AppSettings(
      backendUrl: backendUrl ?? this.backendUrl,
      maxEvents: maxEvents ?? this.maxEvents,
      minEvents: minEvents ?? this.minEvents,
      maxEventsPerProcess: maxEventsPerProcess ?? this.maxEventsPerProcess,
      etwCaptureSeconds: etwCaptureSeconds ?? this.etwCaptureSeconds,
      reportFolder: reportFolder ?? this.reportFolder,
      autoScan: autoScan ?? this.autoScan,
      autoScanMinutes: autoScanMinutes ?? this.autoScanMinutes,
      backendPythonPath: backendPythonPath ?? this.backendPythonPath,
      mockMode: mockMode ?? this.mockMode,
    );
  }
}
