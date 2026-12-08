import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/scan_history.dart';
import 'storage_provider.dart';

/// Async list of local scan history entries, newest first.
final historyProvider = FutureProvider<List<ScanHistoryEntry>>((ref) async {
  final storage = await ref.read(storageServiceProvider.future);
  return storage.loadHistory();
});

/// Save a scan result to local history.
final historySaverProvider = Provider((ref) {
  return HistorySaver(ref);
});

class HistorySaver {
  final Ref ref;
  HistorySaver(this.ref);

  Future<void> save(ScanHistoryEntry entry) async {
    final storage = await ref.read(storageServiceProvider.future);
    await storage.saveEntry(entry);
    ref.invalidate(historyProvider);
  }

  Future<void> delete(String id) async {
    final storage = await ref.read(storageServiceProvider.future);
    await storage.deleteEntry(id);
    ref.invalidate(historyProvider);
  }

  Future<void> clear() async {
    final storage = await ref.read(storageServiceProvider.future);
    await storage.clearHistory();
    ref.invalidate(historyProvider);
  }
}
