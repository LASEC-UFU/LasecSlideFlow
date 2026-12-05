import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Colours of drag groups (Moodle colours drag items and their drop zones
/// by group).
const dragGroupColors = <Color>[
  AppTheme.primary,
  AppTheme.accent,
  AppTheme.warning,
  AppTheme.success,
  Colors.pinkAccent,
  Colors.tealAccent,
  Colors.orangeAccent,
  Colors.lightBlueAccent,
];

Color dragGroupColor(int group) =>
    dragGroupColors[(group < 1 ? 0 : group - 1) % dragGroupColors.length];

/// The Moodle app's notice on drag and drop questions
/// (core.question.howtodraganddrop).
class TapToDropHint extends StatelessWidget {
  const TapToDropHint({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.4)),
      ),
      child: const Row(
        children: [
          Icon(Icons.info_outline_rounded, color: AppTheme.accent, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Toque para selecionar e depois toque para soltar.',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
