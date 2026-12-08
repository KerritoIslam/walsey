import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme.dart';
import '../providers/scan_provider.dart';
import '../models/settings.dart';
import '../models/scan_response.dart';
import '../widgets/error_state.dart';
import '../widgets/empty_state.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  Timer? _reachabilityTimer;

  @override
  void initState() {
    super.initState();
    ref.read(scanProvider.notifier).checkReachability();
    _reachabilityTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      ref.read(scanProvider.notifier).checkReachability();
    });
  }

  @override
  void dispose() {
    _reachabilityTimer?.cancel();
    super.dispose();
  }

  void _scan() {
    final settings = ref.read(settingsProvider);
    ref.read(scanProvider.notifier).scan(settings);
  }

  @override
  Widget build(BuildContext context) {
    final scanState = ref.watch(scanProvider);
    final settings = ref.read(settingsProvider);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Column(
          children: [
            const SizedBox(height: 32),
            Text('Argus', style: ArgusTheme.spaceGrotesk(fontSize: 40, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(
              'Process-level behavioral anomaly detection',
              style: ArgusTheme.inter(fontSize: 15, color: ArgusTheme.secondary),
            ),
            const SizedBox(height: 36),

            // Backend status bar
            _statusBar(scanState, settings),

            const SizedBox(height: 28),

            // Scan button
            SizedBox(
              width: 220,
              height: 52,
              child: FilledButton(
                onPressed: scanState.status == ScanStatus.running ? null : _scan,
                child: scanState.status == ScanStatus.running
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Scan now'),
              ),
            ),

            const SizedBox(height: 36),

            // Summary cards
            if (scanState.scan != null) ...[
              _summaryRow(scanState.scan!),
              const SizedBox(height: 24),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Last scan results',
                  style: TextStyle(color: Color(0xFF8CA4AC), fontSize: 13),
                ),
              ),
              const SizedBox(height: 10),
              _lastScanPreview(scanState.scan!),
            ] else if (scanState.status == ScanStatus.error) ...[
              ErrorState(
                message: scanState.error ?? 'Scan failed',
                onRetry: _scan,
                showStartBackend: true,
              ),
            ] else ...[
              const EmptyState(
                message: 'No scan results yet. Press "Scan now" to start.',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusBar(ScanState state, AppSettings settings) {
    final reachable = state.backendReachable;
    final mode = settings.mockMode ? ' (mock mode)' : '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: ArgusTheme.card,
        border: Border.all(color: ArgusTheme.border),
        borderRadius: ArgusTheme.smallRadius,
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: reachable ? const Color(0xFF22C55E) : ArgusTheme.flagged,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Backend ${reachable ? 'connected' : 'not reachable'}$mode  ·  '
              '${settings.backendUrl}',
              style: ArgusTheme.inter(fontSize: 13, color: ArgusTheme.secondary),
            ),
          ),
          if (!reachable)
            OutlinedButton(
              onPressed: () => ref.read(scanProvider.notifier).checkReachability(),
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }

  Widget _summaryRow(ScanResponse scan) {
    return Row(
      children: [
        Expanded(child: _summaryCard('Processes scored', '${scan.summary.totalProcesses}')),
        const SizedBox(width: 12),
        Expanded(
          child: _summaryCard('Flagged', '${scan.summary.anomalousProcesses}',
              accent: ArgusTheme.flagged),
        ),
        const SizedBox(width: 12),
        Expanded(child: _summaryCard('Events read', '${scan.pipeline.rawEventsRead}')),
        const SizedBox(width: 12),
        Expanded(
          child: _summaryCard('Detector', scan.model.detectorName),
        ),
      ],
    );
  }

  Widget _summaryCard(String label, String value, {Color? accent}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: ArgusTheme.inter(fontSize: 12, color: ArgusTheme.secondary)),
            const SizedBox(height: 6),
            Text(
              value,
              style: ArgusTheme.spaceGrotesk(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: accent ?? ArgusTheme.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lastScanPreview(ScanResponse scan) {
    final flagged = scan.processes.where((p) => p.isFlagged).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '${scan.processes.length} processes',
                  style: ArgusTheme.inter(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  'Scanned ${_fmt(scan.scannedAt)}',
                  style: ArgusTheme.inter(fontSize: 13, color: ArgusTheme.secondary),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: flagged
                  .take(6)
                  .map((p) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: ArgusTheme.flagged.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ArgusTheme.flagged.withValues(alpha: 0.4)),
                        ),
                        child: Text(
                          '${p.processName} (PID ${p.pid})',
                          style: ArgusTheme.inter(
                            fontSize: 12,
                            color: ArgusTheme.flagged,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ))
                  .toList(),
            ),
            if (flagged.isEmpty)
              Text(
                'No flagged processes.',
                style: ArgusTheme.inter(fontSize: 13, color: ArgusTheme.secondary),
              ),
          ],
        ),
      ),
    );
  }

  String _fmt(DateTime d) {
    return '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
