import 'package:flutter/material.dart';

import '../theme.dart';
import '../models/scan_response.dart';
import '../models/process_result.dart';

/// 13 canonical event types used by Argus (event_type IDs 1..13).
const kEventTypes = {
  '1': 'Process Create',
  '2': 'Process Exit',
  '3': 'Network Connect',
  '4': 'File Create',
  '5': 'File Write',
  '6': 'Registry Set',
  '7': 'Registry Delete',
  '8': 'Image Load',
  '9': 'Pipe Created',
  '10': 'Wmi Event',
  '11': 'Dns Query',
  '12': 'Thread Create',
  '13': 'Module Load',
};

class ProcessDetailScreen extends StatelessWidget {
  final ProcessResult process;
  final ScanResponse scan;

  const ProcessDetailScreen({super.key, required this.process, required this.scan});

  double get threshold => scan.model.threshold ?? 0.5;

  @override
  Widget build(BuildContext context) {
    final flagged = process.isFlagged;
    return Scaffold(
      backgroundColor: ArgusTheme.background,
      appBar: AppBar(
        backgroundColor: ArgusTheme.background,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFFF2F2F3)),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Process ${process.pid}',
          style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 18),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                process.processName,
                style: ArgusTheme.spaceGrotesk(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'PID ${process.pid}  ·  ${process.processPath ?? 'path unknown'}',
                style: ArgusTheme.inter(fontSize: 13, color: ArgusTheme.secondary),
              ),
              const SizedBox(height: 24),

              // Score vs threshold
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('Anomaly score',
                              style: TextStyle(
                                  color: Color(0xFF8CA4AC), fontSize: 13)),
                          const Spacer(),
                          Text(
                            process.anomalyScore.toStringAsFixed(4),
                            style: ArgusTheme.spaceGrotesk(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              color: flagged ? ArgusTheme.flagged : ArgusTheme.accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Detector threshold: ${threshold.toStringAsFixed(4)}',
                        style: const TextStyle(color: Color(0xFF8CA4AC), fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: (process.anomalyScore / (threshold * 2)).clamp(0.0, 1.0),
                          backgroundColor: const Color(0xFF4A1E70),
                          color: flagged ? ArgusTheme.flagged : ArgusTheme.accent,
                          minHeight: 10,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: flagged
                                  ? ArgusTheme.flagged.withValues(alpha: 0.15)
                                  : const Color(0xFF4A1E70),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: flagged
                                      ? ArgusTheme.flagged.withValues(alpha: 0.5)
                                      : ArgusTheme.border),
                            ),
                            child: Text(
                              flagged ? 'FLAGGED — anomalous' : 'Within baseline',
                              style: TextStyle(
                                color: flagged ? ArgusTheme.flagged : ArgusTheme.accent,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Event-type composition bar chart
              if (process.eventComposition != null &&
                  process.eventComposition!.isNotEmpty) ...[
                const Text('Event-type composition',
                    style: TextStyle(
                        color: Color(0xFFF2F2F3),
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                SizedBox(
                  height: 220,
                  child: _eventBarChart(process.eventComposition!),
                ),
                const SizedBox(height: 24),
              ],

              // Trace info
              _infoRow('Events in trace', '${process.numEvents}'),
              _infoRow('Sequence length', '${process.sequenceLength}'),
              _infoRow('Verdict', process.verdict,
                  valueColor: flagged ? ArgusTheme.flagged : ArgusTheme.accent),
              _infoRow('Prediction',
                  process.prediction == 1 ? 'anomalous (1)' : 'benign (0)'),
              _infoRow('Parent PID', '${process.parentPid ?? '—'}'),
              _infoRow('Parent name', process.parentName ?? '—'),
              if (process.processStartTime != null)
                _infoRow('Start time', process.processStartTime!),

              const SizedBox(height: 24),

              // First events
              if (process.firstEvents != null && process.firstEvents!.isNotEmpty) ...[
                const Text('First events',
                    style: TextStyle(
                        color: Color(0xFFF2F2F3),
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A1760),
                    border: Border.all(color: ArgusTheme.border),
                    borderRadius: ArgusTheme.smallRadius,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: process.firstEvents!
                        .take(10)
                        .map((e) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                '•  $e',
                                style: const TextStyle(
                                    color: Color(0xFFF2F2F3),
                                    fontSize: 12,
                                    fontFamily: 'monospace',
                                    height: 1.5),
                              ),
                            ))
                        .toList(),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _eventBarChart(Map<String, int> composition) {
    final entries = composition.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final max = entries.isEmpty ? 1 : entries.first.value.toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: entries.map((e) {
              final label = kEventTypes[e.key] ?? 'Type ${e.key}';
              final pct = max == 0 ? 0.0 : e.value / max;
              return Expanded(
                flex: 1,
                child: Column(
                  children: [
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF4A1E70),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: pct.clamp(0.0, 1.0),
                            color: ArgusTheme.accent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    RotatedBox(
                      quarterTurns: 3,
                      child: Text(
                        label,
                        style: const TextStyle(
                          color: Color(0xFF8CA4AC),
                          fontSize: 9,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${e.value}',
                      style: const TextStyle(
                        color: Color(0xFFF2F2F3),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _infoRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF8CA4AC), fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: valueColor ?? Color(0xFFF2F2F3),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
