import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../theme.dart';
import '../providers/history_provider.dart';
import '../models/scan_history.dart';
import '../models/process_result.dart';
import 'process_detail_screen.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(historyProvider);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 24),
            Row(
              children: [
                const Text('Scan History',
                    style: TextStyle(
                        color: Color(0xFFF2F2F3),
                        fontSize: 24,
                        fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF8CA4AC)),
                  label: const Text('Clear all',
                      style: TextStyle(color: Color(0xFF8CA4AC), fontSize: 13)),
                  onPressed: () async {
                    await ref.read(historySaverProvider).clear();
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: historyAsync.when(
                data: (entries) {
                  if (entries.isEmpty) {
                    return const Center(
                      child: Text('No past scans.',
                          style: TextStyle(color: Color(0xFF8CA4AC))),
                    );
                  }
                  return ListView.separated(
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const Divider(
                        height: 1, color: Color(0xFF5B2D8F)),
                    itemBuilder: (context, i) {
                      final e = entries[i];
                      return _entryTile(context, ref, e);
                    },
                  );
                },
                loading: () => const Center(
                  child: CircularProgressIndicator(),
                ),
                error: (e, _) => Center(
                  child: Text('Error loading history: $e',
                      style: const TextStyle(color: Color(0xFFF59E0B))),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entryTile(BuildContext context, WidgetRef ref, ScanHistoryEntry e) {
    final scan = e.response;
    final flagged = scan.summary.anomalousProcesses;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      title: Text(
        '${scan.processes.length} processes · $flagged flagged',
        style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 14),
      ),
      subtitle: Text(
        DateFormat('yyyy-MM-dd HH:mm').format(e.scannedAt),
        style: const TextStyle(color: Color(0xFF8CA4AC), fontSize: 12),
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: flagged > 0
              ? ArgusTheme.flagged.withValues(alpha: 0.15)
              : const Color(0xFF4A1E70),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: flagged > 0
                  ? ArgusTheme.flagged.withValues(alpha: 0.5)
                  : ArgusTheme.border),
        ),
        child: Text(
          flagged > 0 ? 'FLAGGED' : 'OK',
          style: TextStyle(
            color: flagged > 0 ? ArgusTheme.flagged : const Color(0xFF22C55E),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      onTap: () {
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ProcessDetailScreen(
            process: scan.processes.isNotEmpty ? scan.processes.first : _blank(),
            scan: scan,
          ),
        ));
      },
    );
  }

  ProcessResult _blank() {
    return ProcessResult(
      pid: 0,
      processName: '(no process data)',
      numEvents: 0,
      sequenceLength: 0,
      anomalyScore: 0,
      prediction: 0,
      verdict: 'unknown',
    );
  }
}
