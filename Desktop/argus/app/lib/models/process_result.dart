/// A single scored process from a scan response.
class ProcessResult {
  final int pid;
  final String processName;
  final String? processPath;
  final int? parentPid;
  final String? parentName;
  final String? processStartTime;
  final int numEvents;
  final int sequenceLength;
  final double anomalyScore;
  final int prediction; // 1 = flagged/anomalous, 0 = benign
  final String verdict;
  /// Optional event-type composition (event_type -> count) for the bar chart.
  final Map<String, int>? eventComposition;
  /// Optional first events of the trace.
  final List<String>? firstEvents;

  ProcessResult({
    required this.pid,
    required this.processName,
    this.processPath,
    this.parentPid,
    this.parentName,
    this.processStartTime,
    required this.numEvents,
    required this.sequenceLength,
    required this.anomalyScore,
    required this.prediction,
    required this.verdict,
    this.eventComposition,
    this.firstEvents,
  });

  bool get isFlagged => prediction == 1 || verdict.toLowerCase() == 'malware';

  factory ProcessResult.fromJson(Map<String, dynamic> json) => ProcessResult(
        pid: (json['pid'] as num? ?? 0).toInt(),
        processName: json['process_name'] as String? ?? 'unknown',
        processPath: json['process_path'] as String?,
        parentPid: (json['parent_pid'] as num?)?.toInt(),
        parentName: json['parent_name'] as String?,
        processStartTime: json['process_start_time'] as String?,
        numEvents: (json['num_events'] as num? ?? 0).toInt(),
        sequenceLength: (json['sequence_length'] as num? ?? 0).toInt(),
        anomalyScore: (json['anomaly_score'] as num? ?? 0).toDouble(),
        prediction: (json['prediction'] as num? ?? 0).toInt(),
        verdict: json['verdict'] as String? ?? 'unknown',
        eventComposition: (json['event_composition'] as Map?)
            ?.map((k, v) => MapEntry(k as String, (v as num).toInt())),
        firstEvents: (json['first_events'] as List?)
            ?.map((e) => e as String)
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'pid': pid,
        'process_name': processName,
        'process_path': processPath,
        'parent_pid': parentPid,
        'parent_name': parentName,
        'process_start_time': processStartTime,
        'num_events': numEvents,
        'sequence_length': sequenceLength,
        'anomaly_score': anomalyScore,
        'prediction': prediction,
        'verdict': verdict,
        if (eventComposition != null) 'event_composition': eventComposition,
        if (firstEvents != null) 'first_events': firstEvents,
      };
}
