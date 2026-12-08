import 'dart:io';
import 'package:http/http.dart' as http;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'theme.dart';
import 'services/storage_service.dart';
import 'services/api_service.dart';
import 'services/backend_service.dart';
import 'providers/storage_provider.dart';
import 'providers/scan_provider.dart';
import 'screens/dashboard_screen.dart';
import 'screens/results_screen.dart';
import 'screens/history_screen.dart';
import 'screens/settings_screen.dart';

enum AppScreen { dashboard, results, history, settings }

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(1100, 700));
    await windowManager.setTitle('Argus — Process Anomaly Detector');
  }

  final storage = await createStorageService();
  final settings = storage.loadSettings();

  runApp(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWith((ref) async => storage),
        settingsProvider.overrideWith(
          (ref) => SettingsNotifier(settings),
        ),
        apiServiceProvider.overrideWith(
          (ref) {
            final s = ref.watch(settingsProvider);
            return ApiService(client: http.Client(), settings: s);
          },
        ),
      ],
      child: const ArgusApp(),
    ),
  );
}

class ArgusApp extends ConsumerWidget {
  const ArgusApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Argus',
      debugShowCheckedModeBanner: false,
      theme: ArgusTheme().theme,
      darkTheme: ArgusTheme().theme,
      home: const Shell(),
    );
  }
}

class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  AppScreen _selected = AppScreen.dashboard;
  bool _backendInitialized = false;

  @override
  void initState() {
    super.initState();
    // Automatically start the local backend and run a scan once the first
    // frame is rendered. The backend is launched with its working directory
    // set to the `argus/` folder so `models/best_model.joblib` and `.env`
    // resolve correctly.
    WidgetsBinding.instance.addPostFrameCallback((_) => _initializeBackend());
  }

  /// Starts the local Argus backend (python main.py) and triggers a scan.
  Future<void> _initializeBackend() async {
    if (!mounted || _backendInitialized) return;
    _backendInitialized = true;

    final settings = ref.read(settingsProvider);

    // Default to the sibling `argus/main.py` when no path is configured.
    final backendPath = (settings.backendPythonPath ?? '').isNotEmpty
        ? settings.backendPythonPath!
        : '../argus/main.py';

    final started = await BackendService.start(backendPath);
    if (!started) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to start the local Argus backend.'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return;
    }

    // Wait for the backend to become reachable before scanning.
    final api = ref.read(apiServiceProvider);
    var reachable = false;
    for (var i = 0; i < 30 && !reachable; i++) {
      reachable = await api.isReachable();
      if (!reachable) {
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }

    if (mounted) {
      ref.read(scanProvider.notifier).scan(settings);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ArgusTheme.background,
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _selected.index,
            labelType: NavigationRailLabelType.all,
            backgroundColor: ArgusTheme.background,
            elevation: null,
            selectedIconTheme: const IconThemeData(color: ArgusTheme.accent),
            unselectedIconTheme: const IconThemeData(color: ArgusTheme.secondary),
            selectedLabelTextStyle: const TextStyle(
              color: ArgusTheme.primary,
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelTextStyle: const TextStyle(
              color: ArgusTheme.secondary,
            ),
            onDestinationSelected: (i) =>
                setState(() => _selected = AppScreen.values[i]),
            destinations: [
              NavigationRailDestination(
                icon: const Icon(Icons.dashboard_outlined),
                selectedIcon: const Icon(Icons.dashboard),
                label: Text('Dashboard'),
              ),
              NavigationRailDestination(
                icon: const Icon(Icons.bar_chart_outlined),
                selectedIcon: const Icon(Icons.bar_chart),
                label: Text('Results'),
              ),
              NavigationRailDestination(
                icon: const Icon(Icons.history_outlined),
                selectedIcon: const Icon(Icons.history),
                label: Text('History'),
              ),
              NavigationRailDestination(
                icon: const Icon(Icons.settings_outlined),
                selectedIcon: const Icon(Icons.settings),
                label: Text('Settings'),
              ),
            ],
          ),
          const VerticalDivider(width: 1, color: ArgusTheme.border),
          Expanded(
            child: _bodyFor(_selected),
          ),
        ],
      ),
    );
  }

  Widget _bodyFor(AppScreen screen) {
    switch (screen) {
      case AppScreen.dashboard:
        return const DashboardScreen();
      case AppScreen.results:
        return const ResultsScreen();
      case AppScreen.history:
        return const HistoryScreen();
      case AppScreen.settings:
        return const SettingsScreen();
    }
  }
}
