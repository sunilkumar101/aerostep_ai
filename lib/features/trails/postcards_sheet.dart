import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import 'trail_progress.dart';

/// Opens the postcard gallery. [unlocked] says how many cards of a trail the
/// user has really reached.
Future<void> showPostcardsSheet(BuildContext context, {required int Function(Trail) unlocked}) {
  final p = context.aero;
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: p.isDark ? AeroColors.espressoCard : Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (_) => _PostcardsSheet({for (final t in kTrails) t: unlocked(t)}),
  );
}

/// Dark enough for white text.
List<Color> _cardColors(TrailScene scene) => switch (scene) {
      TrailScene.inca => const [Color(0xFF3E5230), Color(0xFF5B7345)],
      TrailScene.fuji => const [Color(0xFF434F6B), Color(0xFF5E6C8A)],
      TrailScene.amalfi => const [AeroColors.cyanDeep, Color(0xFF1B7C95)],
      TrailScene.milford => const [Color(0xFF1F4A3C), Color(0xFF2E6E59)],
      TrailScene.ocean => const [Color(0xFF7A4516), Color(0xFF934B13)],
      TrailScene.highland => const [Color(0xFF5C3A57), Color(0xFF7A4F74)],
    };

class _PostcardsSheet extends StatelessWidget {
  const _PostcardsSheet(this.unlocked);
  final Map<Trail, int> unlocked;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final collected = unlocked.values.fold(0, (a, b) => a + b);
    final total = kTrails.fold(0, (a, t) => a + t.postcards.length);
    final mq = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: mq.size.height * 0.86),
      child: SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: p.track, borderRadius: BorderRadius.circular(99)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const AeroIconTile(icon: Icons.loyalty),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Postcards', style: AeroText.titleMd.copyWith(color: p.text)),
                      Text(
                        'One for each quarter of a trail you walk',
                        style: AeroText.caption.copyWith(color: p.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text('$collected / $total', style: AeroText.metricSm.copyWith(color: p.accentText)),
              ],
            ),
            for (final MapEntry(key: trail, value: count) in unlocked.entries) ...[
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      trail.name,
                      style: AeroText.bodyLg.copyWith(color: p.text, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text('$count / ${trail.postcards.length}', style: AeroText.numeric(14, color: p.textMuted)),
                ],
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < trail.postcards.length; i += 2) ...[
                if (i > 0) const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: _PostcardTile(trail: trail, index: i, locked: i >= count)),
                    const SizedBox(width: 10),
                    Expanded(child: _PostcardTile(trail: trail, index: i + 1, locked: i + 1 >= count)),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _PostcardTile extends StatelessWidget {
  const _PostcardTile({required this.trail, required this.index, required this.locked});
  final Trail trail;
  final int index;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final fg = locked ? p.textMuted : Colors.white;
    final name = trail.postcards[index];
    return Semantics(
      label: locked ? '$name postcard, locked' : '$name postcard, collected',
      child: Container(
        height: 92,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: locked ? p.chip : null,
          gradient: locked
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: _cardColors(trail.scene),
                ),
          border: locked ? Border.all(color: p.cardBorder) : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(locked ? Icons.lock : Icons.landscape, size: 18, color: fg),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    locked ? 'at ${trail.postcardKm(index).toStringAsFixed(1)} km' : 'Collected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: AeroText.numeric(12, weight: FontWeight.w600, color: fg),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AeroText.bodyMd.copyWith(color: fg, fontWeight: FontWeight.w800, height: 1.2),
            ),
          ],
        ),
      ),
    );
  }
}
