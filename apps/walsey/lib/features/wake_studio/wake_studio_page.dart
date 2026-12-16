import 'dart:async';

import 'package:flutter/material.dart';
import 'package:walsey_voice_speech/walsey_voice_speech.dart';

import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'wake_studio_controller.dart';

/// Temporary developer page for collecting a personal "Walsey" wake dataset.
///
/// It records locally, shows the real manifest/validation/training artifacts,
/// and installs a verified exported model. It never trains, uploads, downloads
/// or fabricates a metric.
class WakeStudioPage extends StatefulWidget {
  const WakeStudioPage({super.key, required this.compact, this.controller});

  final bool compact;

  /// Injected by tests; production builds the platform controller.
  final WakeStudioController? controller;

  @override
  State<WakeStudioPage> createState() => _WakeStudioPageState();
}

class _WakeStudioPageState extends State<WakeStudioPage> {
  static const List<({String value, String label, String hint})> _labels = [
    (
      value: 'positive',
      label: 'Positive',
      hint: 'Say "Walsey" once, clearly, 0.35–2.5 s. Vary distance, speed, '
          'volume and room across takes.',
    ),
    (
      value: 'negative',
      label: 'Ordinary speech',
      hint: 'Ordinary words, other names and near-misses. Tag confusables '
          '(for example "wall see", "waltz") with "confusable". 0.5 s or more.',
    ),
    (
      value: 'noise',
      label: 'Noise',
      hint: 'Room tone, music, TV, fans, traffic. No speech needed; 0.5 s or '
          'more. Kept separate from ordinary speech.',
    ),
  ];

  late final WakeStudioController _controller =
      widget.controller ?? WakeStudioController.platform();
  late final bool _ownsController = widget.controller == null;
  final TextEditingController _tags = TextEditingController();
  String _label = 'positive';
  bool _replaceModel = false;
  bool _showAllSamples = false;
  bool _disposed = false;
  DateTime? _startedAt;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _controller.recorder.onMaxDuration = _onMaxDuration;
    _controller.addListener(_onChanged);
    if (_controller.snapshot == null) unawaited(_controller.load());
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _controller.recorder.onMaxDuration = null;
    _controller.removeListener(_onChanged);
    if (_ownsController) _controller.dispose();
    _tags.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (!_disposed) setState(() {});
  }

  void _onMaxDuration() {
    // The safety timer fired. Ask the recorder to save what it has; the result
    // is rejected with `maxDuration`, never silently trimmed or accepted.
    unawaited(_controller.stopTake());
  }

  Future<void> _start() async {
    final started = await _controller.startTake(
      label: _label,
      tags: _parsedTags(),
    );
    if (!started || !mounted) return;
    _startedAt = DateTime.now();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _stop() async {
    _ticker?.cancel();
    _ticker = null;
    _startedAt = null;
    await _controller.stopTake();
  }

  Future<void> _cancel() async {
    _ticker?.cancel();
    _ticker = null;
    _startedAt = null;
    await _controller.cancelTake();
  }

  List<String> _parsedTags() {
    if (_label == 'positive') return const <String>[];
    return _tags.text
        .split(',')
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList(growable: false);
  }

  String get _recordHint =>
      _labels.firstWhere((item) => item.value == _label).hint;

  @override
  Widget build(BuildContext context) {
    final snapshot = _controller.snapshot;
    final artifacts = _controller.artifacts;
    final path = snapshot?.rootPath ?? 'Loading…';

    return WPageBody(
      compact: widget.compact,
      children: [
        WPageHeader(
          title: 'Wake Word Studio',
          caption:
              'Temporary developer page. Personal recordings stay on this '
              'device; nothing is uploaded.',
          compact: widget.compact,
          actions: [
            const WBadge(label: 'Dev only', tone: WBadgeTone.planned),
            IconButton(
              onPressed: _controller.loading || _controller.recording
                  ? null
                  : () => _controller.refresh(),
              tooltip: 'Refresh dataset and artifacts',
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ],
        ),
        if (_controller.error != null)
          WInfoBanner(
            tone: WInfoTone.error,
            title: 'Action failed',
            message: _controller.error!,
          ),
        if (_controller.error == null && _controller.message != null)
          WInfoBanner(
            tone: _controller.lastResult != null && !_controller.lastResult!.accepted
                ? WInfoTone.warning
                : WInfoTone.success,
            title: 'Studio',
            message: _controller.message!,
          ),
        if (_controller.recording)
          const WInfoBanner(
            tone: WInfoTone.warning,
            title: 'Recording',
            message:
                'The microphone is open. Stop to save, or cancel to discard. '
                'A take is never uploaded or transcribed here.',
          ),
        WResponsiveGrid(
          minChildWidth: 340,
          children: [
            _datasetCard(snapshot, path),
            _recordCard(),
            _readinessCard(artifacts, path),
            _trainingCard(artifacts, path),
          ],
        ),
        _samplesCard(),
        _dataCard(path),
      ],
    );
  }

  Widget _datasetCard(WakeDatasetSnapshot? snapshot, String path) => WCard(
    label: 'Dataset',
    trailing: WBadge(
      label: snapshot == null ? 'Loading' : 'Local',
      tone: WBadgeTone.online,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _statRow('Accepted positives', '${_controller.acceptedPositives}'),
        _statRow('Speech + noise', '${_controller.acceptedNegatives}'),
        _statRow('Rejected takes', '${_controller.rejectedCount}'),
        _statRow(
          'Capture',
          snapshot == null
              ? '—'
              : '${snapshot.captureSampleRate} Hz · mono PCM16 WAV',
        ),
        _statRow('Dataset id', snapshot?.datasetId ?? '—'),
        const SizedBox(height: WalseySpacing.md),
        const WSectionLabel('Folder'),
        const SizedBox(height: WalseySpacing.xs),
        SelectableText(path, style: WalseyType.caption),
        const SizedBox(height: WalseySpacing.md),
        Wrap(
          spacing: WalseySpacing.sm,
          runSpacing: WalseySpacing.sm,
          children: [
            OutlinedButton.icon(
              onPressed: _controller.busy ? null : () => _controller.refresh(),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Refresh'),
            ),
            OutlinedButton.icon(
              onPressed: _controller.busy
                  ? null
                  : () => _controller.exportArchive(),
              icon: const Icon(Icons.archive_outlined, size: 18),
              label: const Text('Export backup'),
            ),
          ],
        ),
        const SizedBox(height: WalseySpacing.xs),
        const Text(
          'The backup is a local zip under exports/. It is never uploaded. '
          'Recording sessions resume from the same folder after a restart.',
          style: WalseyType.caption,
        ),
      ],
    ),
  );

  Widget _recordCard() => WCard(
    label: 'Record',
    trailing: _controller.recording
        ? const WBadge(label: 'Recording', tone: WBadgeTone.error)
        : null,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: WalseySpacing.sm,
          runSpacing: WalseySpacing.sm,
          children: [
            for (final item in _labels)
              ChoiceChip(
                label: Text(item.label),
                selected: _label == item.value,
                onSelected: _controller.recording || _controller.busy
                    ? null
                    : (_) => setState(() => _label = item.value),
              ),
          ],
        ),
        const SizedBox(height: WalseySpacing.sm),
        Text(_recordHint, style: WalseyType.caption),
        if (_label != 'positive') ...[
          const SizedBox(height: WalseySpacing.md),
          TextField(
            controller: _tags,
            enabled: !_controller.recording && !_controller.busy,
            decoration: const InputDecoration(
              labelText: 'Tags (optional, comma separated)',
              hintText: 'confusable: wall see, waltz',
            ),
          ),
        ],
        const SizedBox(height: WalseySpacing.md),
        Wrap(
          spacing: WalseySpacing.sm,
          runSpacing: WalseySpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!_controller.recording)
              FilledButton.icon(
                onPressed: _controller.busy || _controller.loading
                    ? null
                    : _start,
                icon: const Icon(Icons.fiber_manual_record, size: 18),
                label: Text(
                  'Record ${_labels.firstWhere((item) => item.value == _label).label.toLowerCase()}',
                ),
              )
            else ...[
              FilledButton.icon(
                onPressed: _stop,
                icon: const Icon(Icons.stop, size: 18),
                label: const Text('Stop and save'),
              ),
              OutlinedButton(
                onPressed: _cancel,
                child: const Text('Cancel take'),
              ),
            ],
            if (_controller.recording)
              Text(_elapsedLabel(), style: WalseyType.caption),
          ],
        ),
        const SizedBox(height: WalseySpacing.sm),
        Text(
          _label == 'positive'
              ? 'Safety limit ${_controller.recorder.positiveMaxSeconds.toStringAsFixed(0)} s. '
                    'A take longer than 2.5 s is saved as rejected, not trimmed.'
              : 'Safety limit ${_controller.recorder.otherMaxSeconds.toStringAsFixed(0)} s. '
                    'A take shorter than 0.5 s is saved as rejected.',
          style: WalseyType.caption,
        ),
        if (_controller.lastResult != null) ...[
          const SizedBox(height: WalseySpacing.md),
          WInfoBanner(
            tone: _controller.lastResult!.accepted
                ? WInfoTone.success
                : WInfoTone.warning,
            title: _controller.lastResult!.accepted
                ? 'Saved'
                : 'Saved as rejected',
            message:
                '${_controller.lastResult!.sample.id} · '
                '${_controller.lastResult!.quality.summary}'
                '${_controller.lastResult!.reasons.isEmpty ? '' : '\nReasons: ${_controller.lastResult!.reasons.join(', ')}'}',
          ),
        ],
      ],
    ),
  );

  Widget _readinessCard(WakeStudioArtifacts artifacts, String path) {
    final validation = artifacts.validation;
    final command =
        'py -3.13 -m walsey_wake validate --dataset "$path" --out "$path\\reports"';
    return WCard(
      label: 'Validation',
      trailing: WBadge(
        label: validation.exists
            ? (validation.trainingReady ? 'Training ready' : 'Blocked')
            : 'Not validated',
        tone: validation.exists
            ? (validation.trainingReady
                  ? WBadgeTone.online
                  : WBadgeTone.unsupported)
            : WBadgeTone.planned,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!validation.exists)
            const Text(
              'No validation report yet. Collect positives, ordinary speech '
              'and noise, then run the local validator in a terminal. The app '
              'does not run Python and never invents a readiness status.',
              style: WalseyType.caption,
            )
          else ...[
            _statusRow('Collection complete', validation.collectionComplete),
            _statusRow('Structurally valid', validation.structurallyValid),
            _statusRow('Sufficiently diverse', validation.sufficientlyDiverse),
            _statusRow('Training ready', validation.trainingReady),
            const SizedBox(height: WalseySpacing.md),
            _statRow(
              'Accepted positives',
              '${validation.positiveAccepted ?? '—'} / 50',
            ),
            _statRow(
              'Negative audio',
              validation.negativeSeconds == null
                  ? '—'
                  : '${validation.negativeSeconds!.toStringAsFixed(0)} s / 600 s',
            ),
            _statRow(
              'Confusable negatives',
              '${validation.confusableNegatives ?? '—'} / 5',
            ),
            _statRow('Sessions', '${validation.sessions ?? '—'} / 3'),
            if (validation.blockingReasons.isNotEmpty) ...[
              const SizedBox(height: WalseySpacing.md),
              const WSectionLabel('Blocking reasons'),
              const SizedBox(height: WalseySpacing.xs),
              for (final reason in validation.blockingReasons)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• $reason', style: WalseyType.caption),
                ),
            ],
          ],
          const SizedBox(height: WalseySpacing.md),
          const WSectionLabel('Run in a terminal'),
          const SizedBox(height: WalseySpacing.xs),
          SelectableText(command, style: WalseyType.caption),
        ],
      ),
    );
  }

  Widget _trainingCard(WakeStudioArtifacts artifacts, String path) {
    final installed = artifacts.installed;
    final report = artifacts.latestTrainingReport;
    final command =
        'py -3.13 -m walsey_wake train --dataset "$path" --out "$path\\training"';
    return WCard(
      label: 'Training and model',
      trailing: WBadge(
        label: installed != null
            ? 'Installed'
            : (artifacts.exportedModelPresent ? 'Exported' : 'No model'),
        tone: installed != null
            ? WBadgeTone.online
            : (artifacts.exportedModelPresent
                  ? WBadgeTone.connecting
                  : WBadgeTone.offline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (report == null)
            const Text(
              'No training run found. Training is started from a terminal; the '
              'page only detects the run report, the exported ONNX model and '
              'the installed model.',
              style: WalseyType.caption,
            )
          else ...[
            _statRow('Latest run', artifacts.latestRunId ?? '—'),
            _statRow(
              'Held-out detection rate',
              _percent(artifacts.testDetectionRate),
            ),
            _statRow(
              'Held-out false acceptance',
              _percent(artifacts.testFalseAcceptanceRate),
            ),
            _statRow(
              'False activations / hour',
              artifacts.falseActivationsPerHour == null
                  ? '—'
                  : artifacts.falseActivationsPerHour!.toStringAsFixed(2),
            ),
            const SizedBox(height: WalseySpacing.xs),
            const Text(
              'Metrics come from sessions held out before training. They are '
              'single-speaker numbers, not a speaker-independent claim.',
              style: WalseyType.caption,
            ),
          ],
          const SizedBox(height: WalseySpacing.md),
          const WSectionLabel('Run in a terminal'),
          const SizedBox(height: WalseySpacing.xs),
          SelectableText(command, style: WalseyType.caption),
          const SizedBox(height: WalseySpacing.md),
          if (!artifacts.exportedModelPresent)
            const Text(
              'No verified export at models/exported. Export writes model.onnx '
              'plus model.json; both are required before install.',
              style: WalseyType.caption,
            )
          else ...[
            if (installed != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _replaceModel,
                onChanged: _controller.busy
                    ? null
                    : (value) =>
                          setState(() => _replaceModel = value ?? false),
                title: const Text(
                  'Replace the installed model',
                  style: WalseyType.rowTitle,
                ),
                subtitle: const Text(
                  'Off by default. A working model is never overwritten '
                  'silently; a failed digest check leaves it intact.',
                  style: WalseyType.caption,
                ),
              ),
            Wrap(
              spacing: WalseySpacing.sm,
              runSpacing: WalseySpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _controller.busy
                      ? null
                      : () => _controller.installExportedModel(
                          replace: _replaceModel,
                        ),
                  icon: const Icon(Icons.download_done, size: 18),
                  label: Text(
                    installed == null ? 'Install model' : 'Install replacement',
                  ),
                ),
                if (installed != null)
                  TextButton(
                    onPressed: _controller.busy
                        ? null
                        : _confirmRemoveModel,
                    child: const Text('Remove installed'),
                  ),
              ],
            ),
            const SizedBox(height: WalseySpacing.xs),
            const Text(
              'Restart Walsey after installing: hands-free listening resolves '
              'the verified model once at startup.',
              style: WalseyType.caption,
            ),
          ],
          if (installed != null) ...[
            const SizedBox(height: WalseySpacing.md),
            const Divider(height: 1),
            const SizedBox(height: WalseySpacing.md),
            const WSectionLabel('Installed model'),
            const SizedBox(height: WalseySpacing.xs),
            _statRow('Id', installed.manifest.id),
            _statRow(
              'Threshold',
              installed.manifest.threshold.toStringAsFixed(2),
            ),
            _statRow(
              'Consecutive frames',
              '${installed.manifest.requiredConsecutiveFrames}',
            ),
            _statRow(
              'Size',
              installed.manifest.sizeBytes == null
                  ? '—'
                  : _bytes(installed.manifest.sizeBytes!),
            ),
            _statRow(
              'SHA-256',
              installed.manifest.sha256 == null
                  ? '—'
                  : '${installed.manifest.sha256!.substring(0, 16)}…',
            ),
            SelectableText(installed.directoryPath, style: WalseyType.caption),
          ],
        ],
      ),
    );
  }

  Widget _samplesCard() {
    final snapshot = _controller.snapshot;
    final samples = snapshot?.samples ?? const <WakeSample>[];
    final visible = _showAllSamples ? samples : samples.take(30).toList();
    return WCard(
      label: 'Recordings',
      trailing: Text('${samples.length} total', style: WalseyType.caption),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (samples.isEmpty)
            const Text(
              'No recordings yet. Start with a positive take, then add ordinary '
              'speech and noise in the same session.',
              style: WalseyType.caption,
            )
          else ...[
            for (final sample in visible)
              WListRow(
                title: sample.id,
                caption: _sampleCaption(sample),
                leading: WBadge(
                  label: sample.accepted ? sample.label : 'rejected',
                  tone: sample.accepted
                      ? (sample.label == 'positive'
                            ? WBadgeTone.online
                            : WBadgeTone.connecting)
                      : WBadgeTone.error,
                ),
                trailing: IconButton(
                  onPressed: _controller.busy
                      ? null
                      : () => _confirmDelete(sample),
                  tooltip: 'Delete ${sample.id}',
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
              ),
            if (samples.length > visible.length)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _showAllSamples = true),
                  child: Text(
                    'Show all ${samples.length} recordings',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _dataCard(String path) => WCard(
    label: 'Data management',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Deleting recordings removes their WAVs, manifest, sessions and '
          'validation reports. Training runs, exported models, installed '
          'models and backup zips are kept. A backup zip is the only copy '
          'unless you move it somewhere else.',
          style: WalseyType.caption,
        ),
        const SizedBox(height: WalseySpacing.md),
        Wrap(
          spacing: WalseySpacing.sm,
          runSpacing: WalseySpacing.sm,
          children: [
            OutlinedButton.icon(
              onPressed: _controller.busy ? null : () => _controller.exportArchive(),
              icon: const Icon(Icons.archive_outlined, size: 18),
              label: const Text('Export backup'),
            ),
            TextButton.icon(
              onPressed: _controller.busy ? null : _confirmClear,
              icon: const Icon(Icons.delete_forever_outlined, size: 18),
              label: const Text('Delete all recordings'),
            ),
          ],
        ),
        const SizedBox(height: WalseySpacing.sm),
        SelectableText(path, style: WalseyType.caption),
      ],
    ),
  );

  Future<void> _confirmDelete(WakeSample sample) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${sample.id}?'),
        content: const Text(
          'The WAV file and its manifest row are removed. This cannot be '
          'undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _controller.deleteSample(sample.id);
  }

  Future<void> _confirmRemoveModel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove the installed wake model?'),
        content: const Text(
          'Hands-free listening stops working until another verified model is '
          'installed. Recordings and exported models are not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _controller.removeInstalledModel();
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all recordings?'),
        content: const Text(
          'Every WAV, the manifest, sessions and validation reports are '
          'deleted. Training runs, exported models, the installed model and '
          'backup zips are kept. Export a backup first if you want to keep '
          'this dataset.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete everything'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _controller.clearRecordings();
  }

  Widget _statRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: WalseySpacing.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: WalseyType.caption)),
        const SizedBox(width: WalseySpacing.md),
        Expanded(
          child: Text(
            value,
            style: WalseyType.caption.copyWith(
              color: WalseyColors.text,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.right,
          ),
        ),
      ],
    ),
  );

  Widget _statusRow(String label, bool value) => Padding(
    padding: const EdgeInsets.only(bottom: WalseySpacing.xs),
    child: Row(
      children: [
        Icon(
          value ? Icons.check_circle_outline : Icons.cancel_outlined,
          size: 16,
          color: value ? WalseyColors.successText : WalseyColors.errorText,
        ),
        const SizedBox(width: WalseySpacing.sm),
        Expanded(child: Text(label, style: WalseyType.caption)),
        Text(
          value ? 'Yes' : 'No',
          style: WalseyType.caption.copyWith(
            color: value ? WalseyColors.successText : WalseyColors.errorText,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  String _sampleCaption(WakeSample sample) {
    final duration = '${sample.durationSeconds.toStringAsFixed(2)} s';
    final rate = '${sample.sampleRate} Hz';
    if (!sample.accepted) {
      return '$duration · $rate · ${sample.rejectionReasons.join(', ')}';
    }
    final rms = sample.quality['rmsDbfs'];
    final tags = sample.tags.isEmpty ? '' : ' · ${sample.tags.join(', ')}';
    return '$duration · $rate · RMS ${rms?.toStringAsFixed(1) ?? '—'} dBFS$tags';
  }

  String _elapsedLabel() {
    final started = _startedAt;
    if (started == null) return '';
    final elapsed = DateTime.now().difference(started);
    return '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
  }

  String _percent(double? value) =>
      value == null ? '—' : '${(value * 100).toStringAsFixed(1)}%';

  String _bytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
