import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/shell_state.dart';
import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/state/step_history.dart';
import '../../core/workout/workout_session.dart';
import '../../design_system/design_system.dart';
import 'bingo.dart';

/// Weekly 3x3 step bingo. Squares fill themselves from saved steps and
/// workouts; tapping one explains it.
class BingoSection extends ConsumerStatefulWidget {
  const BingoSection({super.key, @visibleForTesting this.now});

  /// Fixed clock for tests.
  final DateTime? now;

  @override
  ConsumerState<BingoSection> createState() => _BingoSectionState();
}

class _BingoSectionState extends ConsumerState<BingoSection> {
  static const _celebratedKey = 'bingo_celebrated';
  static const _squadsTab = 3;

  int _burstTick = 0;
  List<int> _winTiles = const [];
  Timer? _winTimer;

  @override
  void dispose() {
    _winTimer?.cancel();
    super.dispose();
  }

  /// Plays the BINGO animation once per finished line and week.
  void _celebrate(List<BingoTile> tiles, DateTime weekStart) {
    if (!mounted) return;
    final prefs = ref.read(sharedPrefsProvider);
    final lines = completedLines(tiles);
    final fresh = uncelebrated(lines, prefs.getString(_celebratedKey), weekStart);
    if (fresh.isEmpty) return;
    prefs.setString(_celebratedKey, encodeCelebrated(lines, weekStart));
    HapticFeedback.heavyImpact();
    _winTimer?.cancel();
    setState(() {
      _burstTick++;
      _winTiles = {for (final l in fresh) ...l.$2}.toList();
    });
    _winTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _winTiles = const []);
    });
  }

  void _explain(BingoTile tile) {
    HapticFeedback.selectionClick();
    final p = context.aero;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: p.isDark ? AeroColors.espressoCard : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => _TileSheet(tile: tile),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final historyAsync = ref.watch(stepHistoryProvider);
    final history = historyAsync.value;
    final activity = ref.watch(activityProvider);
    final strideM = ref.watch(userProfileProvider.select((u) => u.strideLengthM));
    final workouts = ref.watch(recentWorkoutsProvider).value ?? const [];
    final visible = ref.watch(dockIndexProvider) == _squadsTab;

    final now = widget.now ?? DateTime.now();
    final weekStart = bingoWeekStart(now);
    final tiles = history == null
        ? null
        : weeklyBingo(
            history: history,
            now: now,
            goal: activity.goal,
            strideM: strideM,
            todayHours: activity.hourlySteps,
            workouts: workouts,
          );
    final lines = tiles == null ? const <(String, List<int>)>[] : completedLines(tiles);

    // Screenshot builds stay still.
    if (tiles != null && lines.isNotEmpty && visible && !kAeroDemoMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _celebrate(tiles, weekStart));
    }

    final day = DateFormat('d MMM');
    final week = '${day.format(weekStart)} to ${day.format(weekStart.add(const Duration(days: 6)))}';
    final doneCount = tiles?.where((t) => t.done).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.auto_awesome, size: 20, color: p.accent),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text('Kinetic Step Bingo', style: AeroText.headlineMd.copyWith(color: p.text)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$week. Squares fill in from your own steps and saved workouts.',
                    style: AeroText.caption.copyWith(color: p.textMuted),
                  ),
                ],
              ),
            ),
            if (doneCount != null) ...[
              const SizedBox(width: 8),
              AeroBadge(
                '$doneCount / 9 done',
                caps: false,
                background: p.isDark ? AeroColors.cyanDeep.withValues(alpha: 0.5) : AeroColors.cyanFixed,
                foreground: p.isDark ? AeroColors.cyanFixed : AeroColors.cyanDeep,
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (tiles == null)
          BentoCard(
            child: Text(
              historyAsync.hasError
                  ? "Couldn't read your steps. Reopen the app to try again."
                  : 'Loading your steps...',
              style: AeroText.bodyMd.copyWith(color: p.textMuted),
            ),
          )
        else ...[
          Stack(
            clipBehavior: Clip.none,
            children: [
              GridView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: tiles.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.92,
                ),
                itemBuilder: (_, i) => _BingoTileView(
                  tile: tiles[i],
                  winning: _winTiles.contains(i),
                  onTap: () => _explain(tiles[i]),
                ),
              ),
              if (_burstTick > 0) Positioned.fill(child: _BingoBurst(key: ValueKey(_burstTick))),
            ],
          ),
          const SizedBox(height: 12),
          BentoCard(
            radius: 22,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(lines.isEmpty ? Icons.grid_3x3 : Icons.emoji_events, size: 20, color: p.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _summary(doneCount!, lines),
                    style: AeroText.bodyMd.copyWith(color: p.text, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _summary(int done, List<(String, List<int>)> lines) {
    if (done == 9) return 'Full card! All 9 squares done this week.';
    if (lines.isEmpty) return 'Fill a row, column or diagonal for a bingo. A new card starts every Monday.';
    if (lines.length == 1) return 'Bingo! ${lines.single.$1} is complete.';
    return '${lines.length} bingos this week: ${lines.map((l) => l.$1).join(', ')}.';
  }
}

/// Says what a square needs and how far the user is.
class _TileSheet extends StatelessWidget {
  const _TileSheet({required this.tile});
  final BingoTile tile;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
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
                AeroIconTile(icon: tile.icon),
                const SizedBox(width: 12),
                Expanded(child: Text(tile.label, style: AeroText.titleMd.copyWith(color: p.text))),
                if (tile.done) const Icon(Icons.check_circle, color: AeroColors.success),
              ],
            ),
            const SizedBox(height: 12),
            Text(tile.rule, style: AeroText.bodyLg.copyWith(color: p.text)),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: tile.progress,
                minHeight: 8,
                backgroundColor: p.track,
                color: AeroColors.tangerine,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tile.done ? 'Done. ${tile.detail}' : tile.detail,
              style: AeroText.numeric(14, weight: FontWeight.w600, color: p.textMuted).copyWith(height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

class _BingoTileView extends StatelessWidget {
  const _BingoTileView({required this.tile, required this.winning, required this.onTap});
  final BingoTile tile;
  final bool winning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final done = tile.done;
    final locked = tile.opensSaturday;

    final Color fg;
    Color? color;
    Gradient? gradient;
    if (done) {
      switch (tile.style) {
        case BingoStyle.tangerine:
          color = AeroColors.tangerine;
          fg = Colors.white;
        case BingoStyle.cyan:
          color = AeroColors.skyCyan;
          fg = AeroColors.onCyanFixed;
        case BingoStyle.hero:
          gradient = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AeroColors.tangerine, Color(0xFFB08C78), AeroColors.telemetryCyan],
          );
          fg = Colors.white;
      }
    } else if (locked) {
      color = p.chip;
      fg = p.textMuted;
    } else {
      color = p.card;
      fg = p.text;
    }

    final br = BorderRadius.circular(22);
    return Semantics(
      button: true,
      label: '${tile.label}, ${done ? 'done' : tile.detail}',
      excludeSemantics: true,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: gradient == null ? color : null,
          gradient: gradient,
          borderRadius: br,
          border: Border.all(
            color: winning ? Colors.white : (done ? Colors.transparent : p.cardBorder),
            width: winning ? 2.5 : 1,
          ),
          boxShadow: winning
              ? const [BoxShadow(color: Color(0x99FF7A2F), blurRadius: 18, spreadRadius: 1)]
              : (done
                    ? const [BoxShadow(color: Color(0x26FF7A2F), blurRadius: 12, offset: Offset(0, 6))]
                    : p.cardShadow),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: br,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(tile.icon, size: 18, color: done || locked ? fg : p.accentText),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 260),
                            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                            child: done
                                ? Container(
                                    key: const ValueKey('check'),
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.9),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.check,
                                      size: 14,
                                      color: tile.style == BingoStyle.cyan ? AeroColors.cyanDeep : AeroColors.tangerine,
                                    ),
                                  )
                                : Text(
                                    tile.progressLabel,
                                    key: const ValueKey('label'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AeroText.numeric(11, color: locked ? fg : p.accentText),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    tile.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AeroText.caption.copyWith(color: fg, fontWeight: FontWeight.w800, fontSize: 14, height: 1.2),
                  ),
                  const SizedBox(height: 4),
                  if (!done)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: tile.progress,
                        minHeight: 5,
                        backgroundColor: p.track,
                        color: tile.style == BingoStyle.cyan ? AeroColors.skyCyan : AeroColors.tangerine,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One-shot "BINGO!" celebration drawn over the grid.
class _BingoBurst extends StatelessWidget {
  const _BingoBurst({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1600),
        builder: (_, t, _) {
          if (t >= 1) return const SizedBox.shrink();
          final opacity = t < 0.12 ? t / 0.12 : (t > 0.75 ? (1 - t) / 0.25 : 1.0);
          final scale = Curves.elasticOut.transform((t * 1.8).clamp(0.0, 1.0));
          return Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: CustomPaint(
              painter: _ConfettiPainter(t),
              child: Center(
                child: Transform.scale(
                  scale: 0.4 + 0.6 * scale,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                    decoration: BoxDecoration(
                      color: AeroColors.charcoal,
                      borderRadius: BorderRadius.circular(99),
                      boxShadow: const [BoxShadow(color: Color(0x80FF7A2F), blurRadius: 28)],
                    ),
                    child: ShaderMask(
                      shaderCallback: (r) => const LinearGradient(
                        colors: [AeroColors.tangerine, AeroColors.peachFixed, AeroColors.skyCyan],
                      ).createShader(r),
                      child: Text('BINGO!', style: AeroText.numeric(36, color: Colors.white)),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  const _ConfettiPainter(this.t);
  final double t;

  static const _colors = [AeroColors.tangerine, AeroColors.skyCyan, AeroColors.peachFixed, Colors.white];

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final maxR = size.shortestSide * 0.62;
    final eased = Curves.easeOutCubic.transform(t);
    for (var i = 0; i < 24; i++) {
      final a = i / 24 * math.pi * 2 + (i.isEven ? 0.12 : -0.08);
      final r = maxR * eased * (0.6 + 0.4 * ((i * 37) % 10) / 10);
      final pos = c + Offset(math.cos(a) * r, math.sin(a) * r + 40 * t * t);
      final paint = Paint()..color = _colors[i % _colors.length];
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(a + t * 6);
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-4, -2, 8, 4), const Radius.circular(2)), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}
