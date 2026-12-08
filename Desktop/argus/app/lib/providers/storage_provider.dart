import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage_service.dart';

/// Provides a StorageService (resolves app documents dir + shared prefs).
final storageServiceProvider = FutureProvider<StorageService>((ref) async {
  return createStorageService();
});
