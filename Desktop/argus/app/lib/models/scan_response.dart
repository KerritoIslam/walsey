import 'process_result.dart';

class ScanResponse {
  final HostInfo host;
  final ExtractionInfo extraction;
  final PipelineInfo pipeline;
  final ModelInfo model;
  final ScanSummary summary;
  final List<ProcessResult> processes;
  final DateTime scannedAt;

  ScanResponse({
    required this.host,
    required this.extraction,
    required this.pipeline,
    required this.model,
    required this.summary,
    required this.processes,
    required this.scannedAt,
  });

  factory ScanResponse.fromJson(Map<String, dynamic> json) {
    final modelJson = (json['model'] ?? <String, dynamic>{}) as Map;
    final summaryJson = (json['summary'] ?? <String, dynamic>{}) as Map;
    final hostJson = (json['host'] ?? <String, dynamic>{}) as Map;
    final extractionJson = (json['extraction'] ?? <String, dynamic>{}) as Map;
    final pipelineJson = (json['pipeline'] ?? <String, dynamic>{}) as Map;

    final processesJson = (json['processes'] ?? <dynamic>[]) as List;
    final processes = processesJson
        .map((p) => ProcessResult.fromJson(p as Map<String, dynamic>))
        .toList();

    processes.sort((a, b) {
      final aFlagged = a.isFlagged ? 0 : 1;
      final bFlagged = b.isFlagged ? 0 : 1;
      if (aFlagged != bFlagged) return aFlagged - bFlagged;
      return b.anomalyScore.compareTo(a.anomalyScore);
    });

    return ScanResponse(
      host: HostInfo.fromJson(hostJson.cast<String, dynamic>()),
      extraction: ExtractionInfo.fromJson(extractionJson.cast<String, dynamic>()),
      pipeline: PipelineInfo.fromJson(pipelineJson.cast<String, dynamic>()),
      model: ModelInfo.fromJson(modelJson.cast<String, dynamic>()),
      summary: ScanSummary.fromJson(summaryJson.cast<String, dynamic>()),
      processes: processes,
      scannedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'host': host.toJson(),
        'extraction': extraction.toJson(),
        'pipeline': pipeline.toJson(),
        'model': model.toJson(),
        'summary': summary.toJson(),
        'processes': processes.map((p) => p.toJson()).toList(),
        'scannedAt': scannedAt.toIso8601String(),
      };
}

class HostInfo {
  final String hostname;
  final String platform;
  HostInfo({required this.hostname, required this.platform});
  factory HostInfo.fromJson(Map<String, dynamic> json) => HostInfo(
        hostname: json['hostname'] as String? ?? 'unknown',
        platform: json['platform'] as String? ?? 'unknown',
      );
  Map<String, dynamic> toJson() => {'hostname': hostname, 'platform': platform};
}

class ExtractionInfo {
  final String sysmon;
  final String etw;
  ExtractionInfo({required this.sysmon, required this.etw});
  factory ExtractionInfo.fromJson(Map<String, dynamic> json) => ExtractionInfo(
        sysmon: json['sysmon'] as String? ?? 'unknown',
        etw: json['etw'] as String? ?? 'unknown',
      );
  Map<String, dynamic> toJson() => {'sysmon': sysmon, 'etw': etw};
}

class PipelineInfo {
  final int rawEventsRead;
  final int normalizedEvents;
  final int processesGrouped;
  final int minEvents;
  PipelineInfo({
    required this.rawEventsRead,
    required this.normalizedEvents,
    required this.processesGrouped,
    required this.minEvents,
  });
  factory PipelineInfo.fromJson(Map<String, dynamic> json) => PipelineInfo(
        rawEventsRead: (json['raw_events_read'] as num? ?? 0).toInt(),
        normalizedEvents: (json['normalized_events'] as num? ?? 0).toInt(),
        processesGrouped: (json['processes_grouped'] as num? ?? 0).toInt(),
        minEvents: (json['min_events'] as num? ?? 0).toInt(),
      );
  Map<String, dynamic> toJson() => {
        'raw_events_read': rawEventsRead,
        'normalized_events': normalizedEvents,
        'processes_grouped': processesGrouped,
        'min_events': minEvents,
      };
}

class ModelInfo {
  final String artifactPath;
  final String selectionReason;
  final String detectorName;
  final double? threshold;
  final double? eps;
  final int? minSamples;
  final Map<String, double>? benchmarkF1;
  ModelInfo({
    required this.artifactPath,
    required this.selectionReason,
    required this.detectorName,
    this.threshold,
    this.eps,
    this.minSamples,
    this.benchmarkF1,
  });
  factory ModelInfo.fromJson(Map<String, dynamic> json) => ModelInfo(
        artifactPath: json['artifact_path'] as String? ?? '',
        selectionReason: json['selection_reason'] as String? ?? '',
        detectorName: json['name'] as String? ?? 'unknown',
        threshold: (json['threshold'] as num?)?.toDouble(),
        eps: (json['eps'] as num?)?.toDouble(),
        minSamples: (json['min_samples'] as num?)?.toInt(),
        benchmarkF1: (json['benchmark_f1'] as Map?)
            ?.map((k, v) => MapEntry(k as String, (v as num).toDouble())),
      );
  Map<String, dynamic> toJson() => {
        'artifact_path': artifactPath,
        'selection_reason': selectionReason,
        'name': detectorName,
        if (threshold != null) 'threshold': threshold,
        if (eps != null) 'eps': eps,
        if (minSamples != null) 'min_samples': minSamples,
        if (benchmarkF1 != null) 'benchmark_f1': benchmarkF1,
      };
}

class ScanSummary {
  final int totalProcesses;
  final int anomalousProcesses;
  final int benignProcesses;
  final bool anyMalware;
  ScanSummary({
    required this.totalProcesses,
    required this.anomalousProcesses,
    required this.benignProcesses,
    required this.anyMalware,
  });
  factory ScanSummary.fromJson(Map<String, dynamic> json) => ScanSummary(
        totalProcesses: (json['total_processes'] as num? ?? 0).toInt(),
        anomalousProcesses: (json['anomalous_processes'] as num? ?? 0).toInt(),
        benignProcesses: (json['benign_processes'] as num? ?? 0).toInt(),
        anyMalware: json['any_malware'] as bool? ?? false,
      );
  Map<String, dynamic> toJson() => {
        'total_processes': totalProcesses,
        'anomalous_processes': anomalousProcesses,
        'benign_processes': benignProcesses,
        'any_malware': anyMalware,
      };
}
