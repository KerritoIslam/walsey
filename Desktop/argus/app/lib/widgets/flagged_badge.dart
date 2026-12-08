import 'package:flutter/material.dart';
import '../theme.dart';

/// Amber badge for flagged processes; muted badge for benign. Never red/green.
class FlaggedBadge extends StatelessWidget {
  final bool flagged;
  const FlaggedBadge({super.key, required this.flagged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: flagged
            ? ArgusTheme.flagged.withValues(alpha: 0.15)
            : const Color(0xFF4A1E70),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: flagged
              ? ArgusTheme.flagged.withValues(alpha: 0.5)
              : ArgusTheme.border,
        ),
      ),
      child: Text(
        flagged ? 'FLAGGED' : 'benign',
        style: TextStyle(
          color: flagged ? ArgusTheme.flagged : ArgusTheme.secondary,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
