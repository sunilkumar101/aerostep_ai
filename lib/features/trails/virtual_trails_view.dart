import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/routes.dart';
import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/state/step_history.dart';
import '../../design_system/design_system.dart';
import 'postcards_sheet.dart';
import 'trail_painters.dart';
import 'trail_progress.dart';

final _steps = NumberFormat.decimalPattern('en_US');
final _day = DateFormat('d MMM');

String _km(double km) => km.toStringAsFixed(1);

/// Trails tab body: walk real routes with the user's own counted steps.
class VirtualTrailsView extends ConsumerStatefulWidget {
  const VirtualTrailsView({super.key});

  @override
  ConsumerState<VirtualTrailsView> createState() => _VirtualTrailsViewState();
}

class _VirtualTrailsViewState extends ConsumerState<VirtualTrailsView> {
  static const _filterIcons = {
    TrailFilter.all: Icons.public,
    TrailFilter.started: Icons.directions_walk,
    TrailFilter.finished: Icons.task_alt,
    TrailFilter.short: Icons.straighten,
    TrailFilter.coastal: Icons.waves,
  };
  TrailFilter _filter = TrailFilter.all;
  bool _starting = false;

  void _toast(String message, {IconData icon = Icons.check_circle}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, AeroFloatingBottomDock.clearance + 12),
          content: Row(
            children: [
              Icon(icon, color: AeroColors.tangerine, size: 18),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      );
  }

  bool get _passActive {
    final pass = ref.read(trailPassProvider);
    return pass != null && pass.isAfter(DateTime.now().toUtc());
  }

  /// A trail already under way never needs a new pass.
  bool _canWalk(Trail t, TrailsState s) => t.free || s.runOf(t.id) != null || _passActive;

  Future<void> _start(Trail trail) async {
    final before = ref.read(trailsProvider);
    if (!_canWalk(trail, before)) {
      context.push(AeroRoutes.unlock);
      return;
    }
    if (_starting || before.active?.trailId == trail.id) return;
    _starting = true;
    try {
      await ref.read(trailsProvider.notifier).start(trail.id);
      if (!mounted) return;
      final left = before.active == null ? null : trailById(before.active!.trailId);
      final verb = before.paused.containsKey(trail.id) ? 'Resumed' : 'Started';
      _toast(
        left == null
            ? '$verb: ${trail.name}. Your steps count from now.'
            : '$verb: ${trail.name}. ${left.name} is paused and keeps its distance.',
        icon: Icons.flag,
      );
    } catch (_) {
      if (mounted) _toast("Couldn't read your steps. Please try again.", icon: Icons.error_outline);
    } finally {
      _starting = false;
    }
  }

  Future<void> _share(String text) async {
    try {
      await SharePlus.instance.share(ShareParams(subject: 'My AeroStep AI trail', text: text));
    } catch (_) {
      if (mounted) _toast("Couldn't open the share sheet", icon: Icons.error_outline);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final pass = ref.watch(trailPassProvider);
    final trails = ref.watch(trailsProvider);
    final historyAsync = ref.watch(stepHistoryProvider);
    final history = historyAsync.value;
    final strideM = ref.watch(userProfileProvider.select((u) => u.strideLengthM));
    final todaySteps = ref.watch(activityProvider.select((a) => a.steps));
    final shareText = trailShareText(state: trails, history: history, strideM: strideM, todaySteps: todaySteps);

    ref.listen(trailsProvider, (before, now) {
      final run = before?.active;
      if (run == null || now.active != null || !now.completed.containsKey(run.trailId)) return;
      _toast('You finished the ${trailById(run.trailId)!.name}!', icon: Icons.emoji_events);
    });

    int postcards(Trail t) => trails.postcardsOn(t, history, strideM);
    final shown = kTrails.where((t) => trails.matches(t, _filter)).toList();

    return AeroScrollPage(
      children: [
        _Header(palette: p),
        _HeroTrailCard(
          trails: trails,
          history: history,
          failed: historyAsync.hasError && history == null,
          strideM: strideM,
          onStart: _start,
          onWalk: () => context.push(AeroRoutes.liveWalk),
        ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _PostcardsCard(
                  collected: kTrails.fold(0, (a, t) => a + postcards(t)),
                  total: kTrails.fold(0, (a, t) => a + t.postcards.length),
                  onTap: () => showPostcardsSheet(context, unlocked: postcards),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: _ShareCard(onShare: shareText == null ? null : () => _share(shareText))),
            ],
          ),
        ),
        const SizedBox(height: 4),
        AeroSectionTitle(
          'Choose a trail',
          subtitle: _passActive
              ? 'Trail Pass active, ${_timeLeft(pass!)} left'
              : 'The Inca Trail is free. A Trail Pass opens the others.',
        ),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: TrailFilter.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final f = TrailFilter.values[i];
              return AeroCategoryChip(
                label: f.label,
                icon: _filterIcons[f]!,
                selected: f == _filter,
                onTap: () => setState(() => _filter = f),
              );
            },
          ),
        ),
        for (final t in shown)
          _TrailTile(
            key: ValueKey(t.id),
            trail: t,
            state: trails,
            km: trails.kmOn(t, history, strideM),
            loading: history == null,
            unlocked: _canWalk(t, trails),
            onAction: () => _start(t),
          ),
        if (shown.isEmpty)
          BentoCard(
            child: Text(
              _filter == TrailFilter.finished
                  ? 'No finished trails yet. They appear here with the date you complete them.'
                  : 'No trail started yet. Pick one under "All trails".',
              style: AeroText.bodyMd.copyWith(color: p.textMuted),
            ),
          ),
        _HowItWorks(palette: p, strideM: strideM),
      ],
    );
  }

  static String _timeLeft(DateTime expiryUtc) {
    final left = expiryUtc.difference(DateTime.now().toUtc());
    return left.inHours >= 1 ? '${left.inHours} h' : '${left.inMinutes.clamp(1, 59)} min';
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.palette});
  final AeroPalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AeroBadge(
          'Virtual trails',
          icon: Icons.public,
          background: p.isDark ? const Color(0xFF3A2416) : AeroColors.peachFixed,
          foreground: p.accentText,
        ),
        const SizedBox(height: 12),
        Text('Explore World Trails', style: AeroText.headlineLgMobile.copyWith(color: p.text)),
        const SizedBox(height: 4),
        Text(
          'Walk famous routes from anywhere. Every step you take moves you along.',
          style: AeroText.bodyMd.copyWith(color: p.textMuted),
        ),
      ],
    );
  }
}

class _HeroTrailCard extends StatefulWidget {
  const _HeroTrailCard({
    required this.trails,
    required this.history,
    required this.failed,
    required this.strideM,
    required this.onStart,
    required this.onWalk,
  });
  final TrailsState trails;

  /// Null while steps are loading, or when they could not be read ([failed]).
  final StepHistory? history;
  final bool failed;
  final double strideM;
  final ValueChanged<Trail> onStart;
  final VoidCallback onWalk;

  @override
  State<_HeroTrailCard> createState() => _HeroTrailCardState();
}

class _HeroTrailCardState extends State<_HeroTrailCard> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))
    ..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.trails.active;
    final trail = run == null ? null : trailById(run.trailId);
    final km = trail == null ? 0.0 : widget.trails.kmOn(trail, widget.history, widget.strideM);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 28, offset: Offset(0, 14))],
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (_, _) => CustomPaint(
                  painter: TopoTrailPainter(progress: trail == null ? 0 : km / trail.km, pulse: _pulse.value),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: run == null || trail == null ? _choose() : _walking(run, trail, km),
          ),
        ],
      ),
    );
  }

  Widget _choose() {
    const white = Colors.white;
    final inca = kTrails.firstWhere((t) => t.free);
    final paused = widget.trails.paused.containsKey(inca.id);
    final finished = widget.trails.completed.containsKey(inca.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 130),
        Text(
          widget.trails.completed.isEmpty ? 'Choose a trail to start' : 'Choose your next trail',
          style: AeroText.headlineMd.copyWith(color: white, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'You start at 0 km. From then on, every step the app counts moves you along the route.',
          style: AeroText.bodyMd.copyWith(color: white.withValues(alpha: 0.9)),
        ),
        const SizedBox(height: 16),
        if (paused || !finished)
          AeroPillButton(
            label: paused ? 'Resume the ${inca.name}' : 'Start the ${inca.name}, free',
            icon: Icons.play_arrow_rounded,
            expand: true,
            onPressed: () => widget.onStart(inca),
          )
        else
          Text(
            'Pick one from the list below.',
            style: AeroText.bodyMd.copyWith(color: white, fontWeight: FontWeight.w700),
          ),
      ],
    );
  }

  Widget _walking(TrailRun run, Trail trail, double km) {
    const white = Colors.white;
    final history = widget.history;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: _GlassChip(icon: Icons.flag, label: 'Started ${_day.format(run.startedAt.toLocal())}'),
              ),
            ),
            if (history != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: white, borderRadius: BorderRadius.circular(99)),
                child: Text(
                  '${trailPercent(trail, km)}% DONE',
                  style: AeroText.labelCaps.copyWith(color: AeroColors.tangerineDeep),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 110),
        Text(trail.region.toUpperCase(), style: AeroText.labelCaps.copyWith(color: AeroColors.peachFixed)),
        const SizedBox(height: 4),
        Text(
          trail.name,
          style: AeroText.headlineMd.copyWith(color: white, fontWeight: FontWeight.w800),
        ),
        Text(trail.route, style: AeroText.caption.copyWith(color: white.withValues(alpha: 0.85))),
        const SizedBox(height: 12),
        if (history == null)
          Text(
            widget.failed ? "Couldn't read your steps. Reopen the app to try again." : 'Loading your steps...',
            style: AeroText.bodyMd.copyWith(color: white),
          )
        else
          _TrailStatsPanel(trail: trail, km: km, steps: run.stepsIn(history)),
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: _GlassChip(icon: Icons.battery_charging_full, label: 'No GPS needed'),
              ),
            ),
            const SizedBox(width: 10),
            Tooltip(
              message: 'Start a walk',
              child: Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                child: Ink(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: AeroColors.tangerineGradient,
                    boxShadow: [BoxShadow(color: Color(0x66FF7A2F), blurRadius: 16, offset: Offset(0, 6))],
                  ),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: widget.onWalk,
                    child: const Icon(Icons.directions_walk, color: white, size: 24),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TrailStatsPanel extends StatelessWidget {
  const _TrailStatsPanel({required this.trail, required this.km, required this.steps});
  final Trail trail;
  final double km;
  final int steps;

  @override
  Widget build(BuildContext context) {
    const white = Colors.white;
    final next = postcardsAt(trail, km);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AeroColors.charcoal.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: white.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(_km(km), style: AeroText.metricLg.copyWith(color: white)),
                      const SizedBox(width: 6),
                      Text(
                        'of ${trail.lengthText}',
                        style: AeroText.numeric(13, weight: FontWeight.w600, color: white.withValues(alpha: 0.85)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${_km(trail.km - km)} km left',
                  style: AeroText.numeric(13, weight: FontWeight.w700, color: AeroColors.skyCyan),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: SizedBox(
              height: 8,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: white.withValues(alpha: 0.18))),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: km / trail.km),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, _) => FractionallySizedBox(
                      widthFactor: v,
                      heightFactor: 1,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [AeroColors.tangerine, AeroColors.skyCyan]),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '${_steps.format(steps)} steps on this trail',
            style: AeroText.numeric(13, weight: FontWeight.w600, color: white.withValues(alpha: 0.9)),
          ),
          if (next < trail.postcards.length) ...[
            const SizedBox(height: 4),
            Text(
              'Next postcard at ${_km(trail.postcardKm(next))} km: ${trail.postcards[next]}',
              style: AeroText.numeric(13, weight: FontWeight.w500, color: white.withValues(alpha: 0.9))
                  .copyWith(height: 1.3),
            ),
          ],
        ],
      ),
    );
  }
}

class _GlassChip extends StatelessWidget {
  const _GlassChip({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.32),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AeroText.numeric(12, weight: FontWeight.w600, color: Colors.white),
          ),
        ),
      ],
    ),
  );
}

class _PostcardsCard extends StatelessWidget {
  const _PostcardsCard({required this.collected, required this.total, required this.onTap});
  final int collected;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const white = Colors.white;
    return TangerineCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -26,
            bottom: -30,
            child: Icon(Icons.emergency, size: 110, color: white.withValues(alpha: 0.16)),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AeroIconTile(icon: Icons.loyalty, background: white.withValues(alpha: 0.22), foreground: white),
              const SizedBox(height: 18),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text('$collected', style: AeroText.displayHeroMobile.copyWith(color: white)),
                    const SizedBox(width: 6),
                    Text('of $total', style: AeroText.numeric(16, color: white)),
                  ],
                ),
              ),
              Text(
                'Postcards',
                style: AeroText.titleMd.copyWith(color: white, fontWeight: FontWeight.w800, height: 1.15),
              ),
              const SizedBox(height: 6),
              Text(
                collected == 0
                    ? 'Walk a quarter of a trail to collect the first one.'
                    : 'Collected from the trails you walk.',
                style: AeroText.bodyMd.copyWith(color: white, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Open gallery',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AeroText.bodyMd.copyWith(color: white, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.arrow_forward, size: 16, color: white),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.onShare});

  /// Null while there is no real progress to share.
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final cyanSoft = p.isDark ? AeroColors.cyanDeep.withValues(alpha: 0.45) : AeroColors.cyanFixed;
    final cyanFg = p.isDark ? AeroColors.skyCyan : AeroColors.cyanDeep;
    return BentoCard(
      onTap: onShare,
      padding: const EdgeInsets.all(16),
      gradient: LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [
          Color.alphaBlend(AeroColors.skyCyan.withValues(alpha: p.isDark ? 0.14 : 0.16), p.card),
          p.card,
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AeroIconTile(icon: Icons.share, background: cyanSoft, foreground: cyanFg),
          const SizedBox(height: 18),
          Text('Share progress', style: AeroText.titleMd.copyWith(color: p.text)),
          const SizedBox(height: 6),
          Text(
            onShare == null
                ? 'Start a trail first. Then you can send friends how far you are.'
                : 'Send friends how far you have walked on your trail.',
            style: AeroText.bodyMd.copyWith(color: p.textMuted),
          ),
          const Spacer(),
          const SizedBox(height: 12),
          AeroPillButton(
            label: 'Share',
            icon: Icons.ios_share,
            tone: AeroButtonTone.cyan,
            height: 40,
            expand: true,
            onPressed: onShare,
          ),
        ],
      ),
    );
  }
}

class _TrailTile extends StatelessWidget {
  const _TrailTile({
    super.key,
    required this.trail,
    required this.state,
    required this.km,
    required this.loading,
    required this.unlocked,
    required this.onAction,
  });

  final Trail trail;
  final TrailsState state;
  final double km;
  final bool loading;
  final bool unlocked;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final active = state.active?.trailId == trail.id;
    final paused = state.paused.containsKey(trail.id);
    final finishedOn = state.finishedOn(trail.id);

    final String status;
    if (active) {
      status = loading ? 'Walking now' : 'Walking now, ${trailPercent(trail, km)}%';
    } else if (paused) {
      status = 'Paused at ${_km(km)} km';
    } else if (finishedOn != null) {
      status = 'Finished ${_day.format(finishedOn)}';
    } else {
      status = trail.free ? 'Free' : 'Trail Pass';
    }

    return BentoCard(
      padding: const EdgeInsets.all(12),
      radius: 24,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(
              width: 84,
              height: 96,
              child: CustomPaint(painter: TrailThumbPainter(trail.scene)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${trail.region}, ${trail.lengthText}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.numeric(12, color: p.accentText),
                ),
                const SizedBox(height: 2),
                Text(
                  trail.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.bodyLg.copyWith(color: p.text, fontWeight: FontWeight.w700),
                ),
                Text(
                  trail.route,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.caption.copyWith(color: p.textMuted),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AeroText.numeric(12, weight: FontWeight.w600, color: p.text).copyWith(height: 1.25),
                      ),
                    ),
                    if (!active) ...[
                      const SizedBox(width: 8),
                      AeroPillButton(
                        label: !unlocked
                            ? 'Unlock'
                            : paused
                            ? 'Resume'
                            : finishedOn != null
                            ? 'Again'
                            : 'Start',
                        icon: unlocked ? Icons.play_arrow_rounded : Icons.lock_open,
                        tone: AeroButtonTone.charcoal,
                        height: 40,
                        onPressed: onAction,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({required this.palette, required this.strideM});
  final AeroPalette palette;
  final double strideM;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.isDark ? AeroColors.tangerine.withValues(alpha: 0.12) : AeroColors.peachFixed.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          const AeroIconTile(icon: Icons.hiking, background: AeroColors.tangerine, foreground: Colors.white),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Distance is your counted steps times your step length (${strideM.toStringAsFixed(2)} m). '
              'You walk one trail at a time; switching pauses the other.',
              style: AeroText.numeric(13, weight: FontWeight.w500, color: p.text).copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
