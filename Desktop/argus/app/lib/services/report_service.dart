import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:intl/intl.dart';

import '../models/scan_response.dart';

const kDisclaimer =
    'Scores indicate deviation from a learned benign model and support triage; '
    'they do not prove malicious behavior.';

/// Builds and saves PDF / CSV reports for a scan result.
class ReportService {
  /// Export a scan as PDF bytes.
  static Future<Uint8List> buildPdf(ScanResponse scan) async {
    final pdf = pw.Document();

    final headerStyle = pw.TextStyle(
      fontSize: 20,
      fontWeight: pw.FontWeight.bold,
      color: PdfColor.fromInt(0xFFF2F2F3),
    );
    final sectionStyle = pw.TextStyle(
      fontSize: 14,
      fontWeight: pw.FontWeight.bold,
      color: PdfColor.fromInt(0xFFB999FF),
    );
    final bodyStyle = pw.TextStyle(fontSize: 10, color: PdfColor.fromInt(0xFFF2F2F3));
    final mutedStyle = pw.TextStyle(fontSize: 9, color: PdfColor.fromInt(0xFF8CA4AC));

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Argus Scan Report', style: headerStyle),
              pw.SizedBox(height: 8),
              pw.Text(
                'Generated ${DateFormat('yyyy-MM-dd HH:mm').format(scan.scannedAt)}',
                style: mutedStyle,
              ),
              pw.SizedBox(height: 24),

              // Host & collector
              pw.Text('Host & Collector', style: sectionStyle),
              pw.SizedBox(height: 6),
              pw.Text(
                'Hostname: ${scan.host.hostname}  ·  Platform: ${scan.host.platform}',
                style: bodyStyle,
              ),
              pw.Text(
                'Sysmon: ${scan.extraction.sysmon}  ·  ETW: ${scan.extraction.etw}',
                style: bodyStyle,
              ),
              pw.SizedBox(height: 16),

              // Detector
              pw.Text('Detector', style: sectionStyle),
              pw.SizedBox(height: 6),
              pw.Text(
                '${scan.model.detectorName}  ·  ${scan.model.selectionReason}',
                style: bodyStyle,
              ),
              if (scan.model.threshold != null)
                pw.Text('Threshold: ${scan.model.threshold!.toStringAsFixed(4)}', style: bodyStyle),
              if (scan.model.eps != null)
                pw.Text('Eps: ${scan.model.eps!.toStringAsFixed(4)}', style: bodyStyle),
              pw.SizedBox(height: 16),

              // Summary
              pw.Text('Summary', style: sectionStyle),
              pw.SizedBox(height: 6),
              pw.Text(
                'Processes scored: ${scan.summary.totalProcesses}  ·  '
                'Flagged: ${scan.summary.anomalousProcesses}  ·  '
                'Events read: ${scan.pipeline.rawEventsRead}  ·  '
                'Normalized: ${scan.pipeline.normalizedEvents}',
                style: bodyStyle,
              ),
              pw.SizedBox(height: 24),

              // Process table
              pw.Text('Process Results', style: sectionStyle),
              pw.SizedBox(height: 6),
              _processTable(scan),
              pw.SizedBox(height: 24),

              // Disclaimer
              pw.Container(
                padding: const pw.EdgeInsets.all(12),
                color: PdfColor.fromInt(0xFF3A1760),
                child: pw.Text(
                  kDisclaimer,
                  style: pw.TextStyle(fontSize: 9, color: PdfColor.fromInt(0xFF8CA4AC)),
                ),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  static pw.Widget _processTable(ScanResponse scan) {
    final rows = <pw.Widget>[
      pw.Row(
        children: [
          _tableCell('PID', 50, bold: true),
          _tableCell('Name', 130, bold: true),
          _tableCell('Start Identity', 130, bold: true),
          _tableCell('Score', 80, bold: true),
          _tableCell('Verdict', 90, bold: true),
        ],
      ),
    ];
    for (final p in scan.processes) {
      rows.add(pw.Divider(height: 1, color: PdfColor.fromInt(0xFF5B2D8F)));
      rows.add(
        pw.Row(
          children: [
            _tableCell('${p.pid}', 50),
            _tableCell(p.processName, 130),
            _tableCell(
              p.processStartTime != null
                  ? DateFormat('MM-dd HH:mm').format(DateTime.parse(p.processStartTime!))
                  : '—',
              130,
            ),
            _tableCell(p.anomalyScore.toStringAsFixed(4), 80),
            _tableCell(
              p.verdict,
              90,
              color: p.isFlagged ? PdfColor.fromInt(0xFFF59E0B) : null,
              bold: p.isFlagged,
            ),
          ],
        ),
      );
    }
    return pw.Column(children: rows);
  }

  static pw.Widget _tableCell(
    String text,
    double width, {
    bool bold = false,
    PdfColor? color,
  }) {
    return pw.Container(
      width: width,
      padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      child: pw.Text(
        text,
        overflow: pw.TextOverflow.clip,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color ?? PdfColor.fromInt(0xFFF2F2F3),
        ),
      ),
    );
  }

  /// Export a scan as CSV bytes.
  static Uint8List buildCsv(ScanResponse scan) {
    final buffer = StringBuffer();
    buffer.writeln('pid,process_name,process_path,parent_pid,parent_name,'
        'process_start_time,num_events,sequence_length,anomaly_score,prediction,verdict');
    for (final p in scan.processes) {
      buffer.writeln([
        p.pid,
        _csv(p.processName),
        _csv(p.processPath ?? ''),
        p.parentPid ?? '',
        _csv(p.parentName ?? ''),
        _csv(p.processStartTime ?? ''),
        p.numEvents,
        p.sequenceLength,
        p.anomalyScore.toStringAsFixed(4),
        p.prediction,
        _csv(p.verdict),
      ].join(','));
    }
    return Uint8List.fromList(utf8.encode(buffer.toString()));
  }

  static String _csv(String v) {
    final needsQuote = v.contains(',') || v.contains('"') || v.contains('\n');
    if (!needsQuote) return v;
    return '"${v.replaceAll('"', '""')}"';
  }

  /// Suggested filename: argus_report_YYYY-MM-DD_HH-mm
  static String fileName(String extension) {
    final now = DateTime.now();
    return 'argus_report_${DateFormat('yyyy-MM-dd_HH-mm').format(now)}.$extension';
  }

  /// Default reports folder: Documents/ArgusReports
  static Future<Directory> defaultReportsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/ArgusReports');
  }
}
