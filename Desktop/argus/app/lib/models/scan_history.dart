import 'scan_response.dart';

class ScanHistoryEntry {
  final String id;
  final DateTime scannedAt;
  final ScanResponse response;

  ScanHistoryEntry({
    required this.id,
    required this.scannedAt,
    required this.response,
  });

  factory ScanHistoryEntry.fromJson(Map<String, dynamic> json) =>
      ScanHistoryEntry(
        id: json['id'] as String,
        scannedAt: DateTime.parse(json['scanned_at'] as String),
        response: ScanResponse.fromJson(
          (json['response'] as Map).cast<String, dynamic>(),
        ),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'scanned_at': scannedAt.toIso8601String(),
        'response': response.toJson(),
      };
}
