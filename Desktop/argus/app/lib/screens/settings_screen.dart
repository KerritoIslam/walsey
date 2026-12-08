import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';

import '../theme.dart';
import '../providers/scan_provider.dart';
import '../services/backend_service.dart';
import '../providers/storage_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _maxEventsCtrl;
  late final TextEditingController _minEventsCtrl;
  late final TextEditingController _maxEventsPerProcessCtrl;
  late final TextEditingController _etwCtrl;
  late final TextEditingController _reportFolderCtrl;
  late final TextEditingController _backendPathCtrl;
  late final TextEditingController _autoScanCtrl;

  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController();
    _maxEventsCtrl = TextEditingController();
    _minEventsCtrl = TextEditingController();
    _maxEventsPerProcessCtrl = TextEditingController();
    _etwCtrl = TextEditingController();
    _reportFolderCtrl = TextEditingController();
    _backendPathCtrl = TextEditingController();
    _autoScanCtrl = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    final storage = await ref.read(storageServiceProvider.future);
    final settings = storage.loadSettings();
    if (!mounted) return;
    setState(() {
      _urlCtrl.text = settings.backendUrl;
      _maxEventsCtrl.text = settings.maxEvents.toString();
      _minEventsCtrl.text = settings.minEvents.toString();
      _maxEventsPerProcessCtrl.text = settings.maxEventsPerProcess.toString();
      _etwCtrl.text = settings.etwCaptureSeconds.toString();
      _reportFolderCtrl.text = settings.reportFolder;
      _backendPathCtrl.text = settings.backendPythonPath ?? '';
      _autoScanCtrl.text = settings.autoScanMinutes.toString();
      _loading = false;
    });
  }

  Future<void> _save() async {
    final settings = ref.read(settingsProvider);
    final updated = settings.copyWith(
      backendUrl: _urlCtrl.text.trim(),
      maxEvents: int.tryParse(_maxEventsCtrl.text) ?? settings.maxEvents,
      minEvents: int.tryParse(_minEventsCtrl.text) ?? settings.minEvents,
      maxEventsPerProcess: int.tryParse(_maxEventsPerProcessCtrl.text) ??
          settings.maxEventsPerProcess,
      etwCaptureSeconds: double.tryParse(_etwCtrl.text) ?? settings.etwCaptureSeconds,
      reportFolder: _reportFolderCtrl.text.trim(),
      backendPythonPath: _backendPathCtrl.text.trim().isEmpty
          ? null
          : _backendPathCtrl.text.trim(),
      autoScanMinutes: int.tryParse(_autoScanCtrl.text) ?? settings.autoScanMinutes,
    );
    ref.read(settingsProvider.notifier).update(updated);
    final storage = await ref.read(storageServiceProvider.future);
    await storage.saveSettings(updated);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Settings saved'),
          backgroundColor: Color(0xFF3A1760),
        ),
      );
    }
  }

  Future<void> _pickReportFolder() async {
    final picked = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select report folder',
      initialDirectory: _reportFolderCtrl.text.isEmpty
          ? null
          : _reportFolderCtrl.text,
    );
    if (picked != null && mounted) {
      setState(() => _reportFolderCtrl.text = picked);
    }
  }

  Future<void> _startBackend() async {
    final path = _backendPathCtrl.text.trim();
    if (path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the path to main.py'),
          backgroundColor: Color(0xFFF59E0B),
        ),
      );
      return;
    }
    final ok = await BackendService.start(path);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? 'Backend starting at $path'
              : 'Failed to start backend'),
          backgroundColor: ok ? const Color(0xFF3A1760) : const Color(0xFFF59E0B),
        ),
      );
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _maxEventsCtrl.dispose();
    _minEventsCtrl.dispose();
    _maxEventsPerProcessCtrl.dispose();
    _etwCtrl.dispose();
    _reportFolderCtrl.dispose();
    _backendPathCtrl.dispose();
    _autoScanCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final settings = ref.watch(settingsProvider);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Settings',
                  style: TextStyle(
                      color: Color(0xFFF2F2F3),
                      fontSize: 24,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 24),
              _section('Backend'),
              const SizedBox(height: 12),
              _textField(_urlCtrl, 'Backend URL',
                  hint: 'http://127.0.0.1:8000'),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _textField(_backendPathCtrl, 'Path to main.py',
                        hint: 'C:\\Argus\\argus\\main.py'),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: _startBackend,
                      child: const Text('Start backend'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Starts python main.py as a detached local process. Requires Windows (Sysmon/ETW).',
                style: const TextStyle(color: Color(0xFF8CA4AC), fontSize: 12),
              ),

              const SizedBox(height: 30),
              _section('Scan parameters'),
              const SizedBox(height: 12),
              _textField(_maxEventsCtrl, 'Max events', hint: '1000',
                  helper: 'Range 10–10000'),
              const SizedBox(height: 12),
              _textField(_minEventsCtrl, 'Min events per process', hint: '3',
                  helper: 'Range 1–100'),
              const SizedBox(height: 12),
              _textField(_maxEventsPerProcessCtrl, 'Max events per process',
                  hint: '2000', helper: 'Range 10–10000'),
              const SizedBox(height: 12),
              _textField(_etwCtrl, 'ETW capture seconds', hint: '2.0',
                  helper: 'Range 0.5–10.0'),

              const SizedBox(height: 30),
              _section('Reporting'),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _textField(_reportFolderCtrl, 'Report folder',
                        hint: 'Documents\\ArgusReports'),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      onPressed: _pickReportFolder,
                      child: const Text('Browse'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 30),
              _section('Behavior'),
              const SizedBox(height: 12),
              _textField(_autoScanCtrl, 'Auto-scan every N minutes',
                  hint: settings.autoScanMinutes.toString(),
                  helper: '0 to disable'),
              const SizedBox(height: 16),
              SwitchListTile(
                title: const Text('Mock mode (offline UI demo)',
                    style: TextStyle(color: Color(0xFFF2F2F3))),
                subtitle: const Text(
                  'Returns synthetic scan data without calling the backend.',
                  style: TextStyle(color: Color(0xFF8CA4AC), fontSize: 12),
                ),
                value: settings.mockMode,
                onChanged: (v) {
                  ref.read(settingsProvider.notifier).update(
                    settings.copyWith(mockMode: v),
                  );
                  ref.read(scanProvider.notifier).setMockMode(v);
                },
                activeThumbColor: ArgusTheme.accent,
              ),

              const SizedBox(height: 30),
              SizedBox(
                width: 180,
                height: 44,
                child: FilledButton(
                  onPressed: _save,
                  child: const Text('Save settings'),
                ),
              ),
              const SizedBox(height: 40),
              const Text('Scores indicate deviation from a learned benign model and support triage; they do not prove malicious behavior.',
                  style: TextStyle(color: Color(0xFF8CA4AC), fontSize: 12, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String title) {
    return Text(title,
        style: const TextStyle(
            color: Color(0xFFB999FF),
            fontSize: 15,
            fontWeight: FontWeight.w600));
  }

  Widget _textField(TextEditingController c, String label,
      {String? hint, String? helper}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 13)),
        const SizedBox(height: 6),
        TextField(
          controller: c,
          style: const TextStyle(color: Color(0xFFF2F2F3)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF8CA4AC)),
            helperText: helper,
            helperStyle: const TextStyle(color: Color(0xFF8CA4AC), fontSize: 11),
            filled: true,
            fillColor: const Color(0xFF3A1760),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        if (helper != null) const SizedBox(height: 2),
      ],
    );
  }
}
