import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../design_system/design_system.dart';

/// Shown in place of charts while there is nothing recorded to draw.
class AnalysisStatusCard extends StatelessWidget {
  /// A new user without any steps yet.
  const AnalysisStatusCard.empty({super.key})
      : icon = Icons.directions_walk_rounded,
        title = 'Your chart starts with your first steps',
        body = 'Keep your phone with you and go for a walk. Your steps appear here the same day. '
            'Comparisons appear once there is an earlier period to compare with.',
        showWalkButton = true;

  const AnalysisStatusCard.loading({super.key})
      : icon = Icons.hourglass_empty_rounded,
        title = 'Loading your steps',
        body = 'Reading the history saved on this phone.',
        showWalkButton = false;

  const AnalysisStatusCard.error({super.key})
      : icon = Icons.error_outline_rounded,
        title = 'Your history could not be read',
        body = 'Close the app and open it again. Today\'s steps are still being counted.',
        showWalkButton = false;

  final IconData icon;
  final String title;
  final String body;
  final bool showWalkButton;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return BentoCard(
      color: p.isDark ? p.card : Colors.white.withValues(alpha: 0.92),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AeroIconTile(icon: icon, size: 48),
          const SizedBox(height: 16),
          Text(title, style: AeroText.headlineMd.copyWith(color: p.text)),
          const SizedBox(height: 6),
          Text(body, style: AeroText.bodyMd.copyWith(color: p.textMuted)),
          if (showWalkButton) ...[
            const SizedBox(height: 18),
            AeroPillButton(
              label: 'Start a walk',
              icon: Icons.play_arrow_rounded,
              tone: AeroButtonTone.charcoal,
              onPressed: () => context.push(AeroRoutes.liveWalk),
            ),
          ],
        ],
      ),
    );
  }
}
