import 'package:flutter/material.dart';
import '../theme.dart';

/// Reusable metric card used on the Dashboard.
class SummaryCard extends StatelessWidget {
  final String label;
  final String value;
  final Color? accent;

  const SummaryCard({
    super.key,
    required this.label,
    required this.value,
    this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: ArgusTheme.inter(
                    fontSize: 12, color: ArgusTheme.secondary)),
            const SizedBox(height: 6),
            Text(value,
                style: ArgusTheme.spaceGrotesk(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: accent ?? ArgusTheme.accent,
                )),
          ],
        ),
      ),
    );
  }
}
