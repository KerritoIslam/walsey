import 'package:flutter/material.dart';
import '../theme.dart';

class ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  final bool showStartBackend;
  const ErrorState({
    super.key,
    required this.message,
    this.onRetry,
    this.showStartBackend = false,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline,
              size: 48, color: ArgusTheme.flagged.withValues(alpha: 0.7)),
          const SizedBox(height: 16),
          Text(message,
              style: ArgusTheme.inter(
                  fontSize: 15, color: ArgusTheme.primary),
              textAlign: TextAlign.center),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              if (onRetry != null)
                FilledButton(
                  onPressed: onRetry,
                  child: const Text('Retry'),
                ),
              if (showStartBackend)
                OutlinedButton(
                  onPressed: () {},
                  child: const Text('Start backend'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
