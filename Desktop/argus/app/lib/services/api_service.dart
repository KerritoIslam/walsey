import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/scan_response.dart';
import '../models/settings.dart';

/// Thin client over the Argus FastAPI backend (GET /api/v1/scan).
class ApiService {
  final http.Client client;
  final AppSettings settings;

  ApiService({required this.client, required this.settings});

  Uri _scanUri() {
    return Uri.parse(
        '${settings.backendUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1/scan')
        .replace(queryParameters: {
      'max_events': settings.maxEvents.toString(),
      'min_events': settings.minEvents.toString(),
      'max_events_per_process': settings.maxEventsPerProcess.toString(),
      'etw_capture_seconds': settings.etwCaptureSeconds.toString(),
    });
  }

  /// Perform a scan and return the parsed response.
  /// Throws [SocketException] if the backend is unreachable,
  /// [FormatException] if the response is not valid JSON,
  /// and [Exception] for non-200 status codes.
  Future<ScanResponse> scan({Duration? timeout}) async {
    final uri = _scanUri();
    final response = await client.get(uri).timeout(timeout ?? const Duration(seconds: 30));

    if (response.statusCode != 200) {
      throw Exception('Backend returned status ${response.statusCode}: ${response.body}');
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return ScanResponse.fromJson(decoded);
  }

  /// Ping the backend to check connectivity. Returns true if reachable.
  Future<bool> isReachable({Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final base = settings.backendUrl.replaceAll(RegExp(r'/+$'), '');
      await client.get(Uri.parse('$base/api/v1/scan'), headers: {'Connection': 'close'})
          .timeout(timeout);
      // Even a 405/404 means the server is up; we just care about connectivity.
      return true;
    } catch (_) {
      return false;
    }
  }
}
