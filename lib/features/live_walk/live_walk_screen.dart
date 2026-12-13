import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/workout/workout_session.dart';
import '../../core/workout/workout_type.dart';
import '../../design_system/design_system.dart';
import 'finish_sheet.dart';
import 'recent_workouts_card.dart';
import 'widgets/route_map.dart';
import 'workout_pickers.dart';

final NumberFormat _grouped = NumberFormat.decimalPattern('en_US');

/// Planned loop length drawn on the vector map (1 km / 2 km pins at thirds).
const double _routeKm = 3.0;

/// Live workout: `aerostep_ai_live_walk_pace_coach`.
///
/// The user says what they are doing (walk, run, treadmill, elliptical,
/// cycling), which decides how the step sensor is read. The session itself
/// lives in [workoutSessionProvider], so it survives leaving this screen.
class LiveWalkScreen extends ConsumerStatefulWidget {
  const LiveWalkScreen({super.key, this.initialType});
  final WorkoutType? initialType;

  @override
  ConsumerState<LiveWalkScreen> createState() => _LiveWalkScreenState();
}

class _LiveWalkScreenState extends ConsumerState<LiveWalkScreen> {
  Timer? _ticker;

  /// Type picked before the workout starts.
  late WorkoutType _picked = widget.initialType ?? WorkoutType.walk;
  bool _locked = false;

  /// Demo / screenshot builds have no sensor: the Stitch mockup's numbers.
  WorkoutSession? _demo;
  double _demoCarry = 0;

  /// Briefly highlights the lock caption when a locked control is touched
  /// (inline instead of a SnackBar, which would cover the control sheet).
  bool _hint = false;
  Timer? _hintTimer;

  /// Rolling (elapsedSeconds, sessionSteps) samples for live cadence.
  final List<(int, int)> _samples = [];

  WorkoutSession? get _session => kAeroDemoMode ? _demo : ref.read(workoutSessionProvider);
  WorkoutSessionNotifier get _notifier => ref.read(workoutSessionProvider.notifier);

  @override
  void initState() {
    super.initState();
    if (kAeroDemoMode) {
      final now = DateTime.now();
      _demo = WorkoutSession(
        type: WorkoutType.walk,
        effort: Effort.moderate,
        startedAt: now,
        accumulated: const Duration(minutes: 34, seconds: 12),
        runningSince: now,
        steps: 4097, // 2.95 km at 0.72 m stride
      );
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _hintTimer?.cancel();
    super.dispose();
  }

  void _tick() {
    final s = _session;
    if (!mounted || s == null || s.paused) return;
    setState(() {
      if (kAeroDemoMode) {
        _demoCarry += 118 / 60;
        final whole = _demoCarry.floor();
        _demoCarry -= whole;
        _demo = s.copyWith(steps: s.steps + whole);
      }
      final sec = s.elapsed().inSeconds;
      _samples.add((sec, _session!.steps));
      _samples.removeWhere((e) => sec - e.$1 > 30);
    });
  }

  int _cadence(ActivitySnapshot a, WorkoutSession s) {
    if (s.paused || !s.type.countsSteps) return 0;
    if (_samples.length >= 2) {
      final span = _samples.last.$1 - _samples.first.$1;
      if (span >= 10) return ((_samples.last.$2 - _samples.first.$2) * 60 / span).round();
    }
    return kAeroDemoMode ? 118 : a.cadenceSpm;
  }

  WorkoutFigures _figures(WorkoutSession s) => WorkoutFigures.of(
        type: s.type,
        effort: s.effort,
        steps: s.steps,
        active: s.elapsed(),
        strideM: _notifier.strideFor(s.type),
        weightKg: ref.read(userProfileProvider).weightKg,
      );

  static String _paceLabel(double? km, Duration active) {
    if (kAeroDemoMode) return '5:14';
    if (km == null || km < 0.02) return '--:--';
    final secPerKm = (active.inSeconds / km).round();
    if (secPerKm >= 60 * 60) return '--:--';
    return '${secPerKm ~/ 60}:${(secPerKm % 60).toString().padLeft(2, '0')}';
  }

  // --- Controls -------------------------------------------------------------

  void _lockedHint() {
    HapticFeedback.selectionClick();
    _hintTimer?.cancel();
    setState(() => _hint = true);
    _hintTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  void _toggleLock() {
    if (_locked) return _lockedHint();
    HapticFeedback.mediumImpact();
    setState(() => _locked = true);
  }

  void _unlock() {
    if (!_locked) return;
    HapticFeedback.heavyImpact();
    setState(() => _locked = false);
  }

  void _start() {
    HapticFeedback.mediumImpact();
    _samples.clear();
    _notifier.start(_picked);
  }

  void _togglePause() {
    if (_locked) return _lockedHint();
    HapticFeedback.lightImpact();
    _samples.clear();
    if (kAeroDemoMode) {
      final s = _demo!;
      setState(() => _demo = s.paused
          ? s.copyWith(runningSince: DateTime.now)
          : s.copyWith(accumulated: s.elapsed(), runningSince: () => null));
    } else {
      _notifier.togglePause();
    }
  }

  void _setType(WorkoutType t) {
    if (_locked) return _lockedHint();
    HapticFeedback.selectionClick();
    setState(() {
      _picked = t;
      _samples.clear();
      if (kAeroDemoMode) _demo = _demo?.copyWith(type: t);
    });
    if (!kAeroDemoMode) _notifier.setType(t);
  }

  void _setEffort(Effort e) {
    if (_locked) return _lockedHint();
    if (kAeroDemoMode) {
      setState(() => _demo = _demo?.copyWith(effort: e));
    } else {
      _notifier.setEffort(e);
    }
  }

  Future<void> _finish() async {
    if (_locked) return _lockedHint();
    final s = _session;
    if (s == null) return;
    final wasPaused = s.paused;
    if (!wasPaused) _togglePause();
    final paused = _session!;
    final f = _figures(paused);
    final result = await showModalBottomSheet<FinishResult>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => FinishSheet(
        type: paused.type,
        duration: formatWorkoutDuration(paused.elapsed()),
        distanceKm: f.distanceKm,
        steps: paused.steps,
        kcal: f.kcal,
        pace: _paceLabel(f.distanceKm, paused.elapsed()),
      ),
    );
    if (!mounted) return;
    if (result == null) {
      if (!wasPaused) _togglePause();
      return;
    }
    if (!kAeroDemoMode) {
      if (result.discard) {
        _notifier.discard();
      } else {
        await _notifier.finish(displaySteps: result.steps, displayKm: result.km);
      }
    }
    if (mounted) context.pop();
  }

  // --- Build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(activityProvider);
    if (!kAeroDemoMode) ref.watch(workoutSessionProvider);
    final s = _session;
    final type = s?.type ?? _picked;
    final p = context.aero;

    return PopScope(
      canPop: !_locked,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _lockedHint();
      },
      child: Scaffold(
        backgroundColor: p.canvas.first,
        body: AeroCanvas(
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                _Header(
                  type: type,
                  ready: s == null,
                  paused: s?.paused ?? false,
                  onBack: _locked ? _lockedHint : () => context.pop(),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    children: [
                      WorkoutTypePicker(selected: type, onChanged: _setType),
                      const SizedBox(height: 10),
                      WorkoutTip(type.tip),
                      const SizedBox(height: 12),
                      if (s == null) const RecentWorkoutsCard() else ..._live(context, a, s),
                    ],
                  ),
                ),
                if (s == null)
                  StartWorkoutSheet(type: type, onStart: _start)
                else
                  _ControlSheet(
                    paused: s.paused,
                    locked: _locked,
                    hint: _hint,
                    status: s.type.countsSteps ? 'Counting every step the sensor feels' : 'Pedalling is not counted as steps',
                    icon: s.type.icon,
                    onLock: _toggleLock,
                    onUnlock: _unlock,
                    onPause: _togglePause,
                    onFinish: _finish,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _live(BuildContext context, ActivitySnapshot a, WorkoutSession s) {
    final p = context.aero;
    final f = _figures(s);
    final active = s.elapsed();
    final km = f.distanceKm;
    final onFoot = s.type == WorkoutType.walk || s.type == WorkoutType.run;
    final hours = active.inSeconds / 3600;
    return [
      if (onFoot) ...[
        SizedBox(
          height: 240,
          child: RouteMapCard(
            progress: ((km ?? 0) / _routeKm).clamp(0.0, 1.0),
            pace: _paceLabel(km, active),
            tag: 'STEP SENSOR • NO GPS',
            live: !s.paused,
          ),
        ),
        const SizedBox(height: 12),
      ],
      _CadenceHud(
        cadence: _cadence(a, s),
        kcal: s.type.countsSteps ? null : f.kcal,
        paused: s.paused,
        tick: active.inSeconds,
      ),
      const SizedBox(height: 12),
      if (s.type.usesEffort) ...[
        Text('How hard is it?', style: AeroText.bodyMd.copyWith(color: p.text, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        EffortPicker(selected: s.effort, onChanged: _setEffort),
        const SizedBox(height: 12),
      ],
      Row(
        children: [
          Expanded(
            child: _MiniStatCard(
              label: 'Duration',
              value: formatWorkoutDuration(active),
              caption: s.paused ? 'Paused' : 'Active time',
              icon: Icons.timer_outlined,
              capsule: p.isDark ? AeroColors.skyCyan.withValues(alpha: 0.18) : AeroColors.cyanFixed,
              iconColor: p.cyan,
              dot: p.cyan,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: km == null && s.type.countsSteps
                ? _MiniStatCard(
                    label: 'Steps (est.)',
                    value: _grouped.format(s.steps),
                    caption: 'Add km at the end',
                    icon: s.type.icon,
                    capsule: AeroColors.charcoal,
                    iconColor: Colors.white,
                    dot: AeroColors.tangerine,
                  )
                : _MiniStatCard(
                    label: 'Distance',
                    value: km?.toStringAsFixed(2) ?? '--',
                    unit: 'km',
                    caption: km == null ? 'Add it at the end' : '${_grouped.format(s.steps)} steps',
                    icon: Icons.pin_drop_outlined,
                    capsule: AeroColors.charcoal,
                    iconColor: Colors.white,
                    dot: AeroColors.tangerine,
                  ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _DiagnosticsStrip(items: [
        ('Calories', '${f.kcal} kcal', Icons.local_fire_department_outlined),
        if (km != null) ...[
          ('Speed', '${(hours <= 0 ? 0 : km / hours).toStringAsFixed(1)} km/h', Icons.speed_rounded),
          ('Stride', '${(_notifier.strideFor(s.type) * 100).round()} cm', Icons.straighten_rounded),
        ] else
          ('Effort', s.effort.label, Icons.fitness_center_rounded),
      ]),
    ];
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _Header extends StatelessWidget {
  const _Header({required this.type, required this.ready, required this.paused, required this.onBack});
  final WorkoutType type;
  final bool ready;
  final bool paused;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          AeroCircleButton(
            icon: Icons.arrow_back_ios_new_rounded,
            size: 44,
            foreground: p.text,
            tooltip: 'Back',
            onPressed: onBack,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (ready)
                        const SizedBox.shrink()
                      else if (paused)
                        const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.pause_circle_filled_rounded, size: 14, color: AeroColors.tangerine),
                        )
                      else
                        const PulsingDot(color: AeroColors.tangerine, size: 8),
                      const SizedBox(width: 2),
                      Text(ready ? 'Start a workout' : type.label, style: AeroText.headlineMd.copyWith(color: p.text)),
                    ],
                  ),
                ),
                Text(
                  ready ? 'Choose what you are doing' : (paused ? 'Paused' : 'Workout running'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.caption.copyWith(color: p.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const SizedBox(width: 44),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tangerine cadence HUD
// ---------------------------------------------------------------------------

class _CadenceHud extends StatelessWidget {
  const _CadenceHud({required this.cadence, required this.paused, required this.tick, this.kcal});
  final int cadence;

  /// Set for cycling, where the headline is calories instead of cadence.
  final int? kcal;
  final bool paused;
  final int tick;

  (String, String) get _zone {
    if (paused) return ('PAUSED', 'Session paused — hydrate, breathe, and resume when ready.');
    if (kcal != null) return ('CYCLING', 'Keep your knees in line with your feet and sip water often.');
    if (cadence == 0) return ('WAITING', 'Start moving. The first steps show after a few seconds.');
    if (cadence < 100) return ('EASY PACE', 'Relax your shoulders and find a steady rhythm.');
    if (cadence < 130) return ('BRISK PACE', 'Nice rhythm. Keep your steps short and your back straight.');
    return ('VERY FAST', 'Strong tempo. Keep strides short and quick.');
  }

  @override
  Widget build(BuildContext context) {
    final (zone, quote) = _zone;
    final white20 = Colors.white.withValues(alpha: 0.2);
    const eq = [0.5, 0.75, 1.0, 0.875, 0.625];
    return TangerineCard(
      radius: 26,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          Positioned(
            right: -30,
            bottom: -40,
            child: Icon(Icons.flare_rounded, size: 170, color: Colors.white.withValues(alpha: 0.13)),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: white20, borderRadius: BorderRadius.circular(99)),
                        child: Text(
                          kcal == null ? 'REAL-TIME CADENCE' : 'CALORIES BURNED',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AeroText.labelCaps.copyWith(color: Colors.white, fontSize: 10),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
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
                            Text(
                              kcal != null ? '$kcal' : (cadence > 0 ? '$cadence' : '--'),
                              style: AeroText.displayHeroMobile.copyWith(color: Colors.white, fontSize: 56, height: 1),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              kcal == null ? 'SPM' : 'KCAL',
                              style: AeroText.titleMd.copyWith(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        AeroBadge(zone, background: AeroColors.cyanFixed, foreground: AeroColors.onCyanFixed),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 16,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (var i = 0; i < eq.length; i++) ...[
                                if (i > 0) const SizedBox(width: 4),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 450),
                                  width: 4,
                                  height: 16 * (paused ? 0.25 : eq[(i + tick) % eq.length]),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.45 + 0.11 * i),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: white20, borderRadius: BorderRadius.circular(16)),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: const Icon(Icons.smart_toy_outlined, size: 17, color: AeroColors.tangerine),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '“$quote”',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AeroText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Duration / Distance bento cards & diagnostics strip
// ---------------------------------------------------------------------------

class _MiniStatCard extends StatelessWidget {
  const _MiniStatCard({
    required this.label,
    required this.value,
    required this.caption,
    required this.icon,
    required this.capsule,
    required this.iconColor,
    required this.dot,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;
  final String caption;
  final IconData icon;
  final Color capsule;
  final Color iconColor;
  final Color dot;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return BentoCard(
      radius: 22,
      padding: const EdgeInsets.all(12),
      color: p.isDark ? p.card : Colors.white.withValues(alpha: 0.92),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 62,
            decoration: BoxDecoration(
              color: capsule,
              borderRadius: BorderRadius.circular(99),
              border: p.isDark && capsule == AeroColors.charcoal
                  ? Border.all(color: Colors.white.withValues(alpha: 0.1))
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 19, color: iconColor),
                const SizedBox(height: 5),
                Container(width: 6, height: 6, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.labelCaps.copyWith(color: p.textMuted, fontSize: 10),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(value, style: AeroText.numeric(22, color: p.text)),
                      if (unit != null) ...[
                        const SizedBox(width: 2),
                        Text(unit!, style: AeroText.caption.copyWith(color: p.textMuted)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.caption.copyWith(color: p.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagnosticsStrip extends StatelessWidget {
  const _DiagnosticsStrip({required this.items});
  final List<(String label, String value, IconData icon)> items;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: p.isDark ? p.chip : AeroColors.surfaceLow.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          for (final (i, (label, value, icon)) in items.indexed) ...[
            if (i > 0)
              Container(
                width: 1,
                height: 26,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: p.textMuted.withValues(alpha: 0.2),
              ),
            Expanded(child: _DiagItem(icon: icon, label: label, value: value)),
          ],
        ],
      ),
    );
  }
}

class _DiagItem extends StatelessWidget {
  const _DiagItem({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: p.isDark ? p.track : AeroColors.surfaceHighest,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 16, color: p.textMuted),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AeroText.caption.copyWith(color: p.textMuted, fontSize: 10.5),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: AeroText.numeric(15, color: p.text)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// #141416 bottom control sheet
// ---------------------------------------------------------------------------

class _ControlSheet extends StatelessWidget {
  const _ControlSheet({
    required this.paused,
    required this.locked,
    required this.hint,
    required this.status,
    required this.icon,
    required this.onLock,
    required this.onUnlock,
    required this.onPause,
    required this.onFinish,
  });

  final bool paused;
  final bool locked;
  final bool hint;
  final String status;
  final IconData icon;
  final VoidCallback onLock;
  final VoidCallback onUnlock;
  final VoidCallback onPause;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      margin: EdgeInsets.fromLTRB(8, 0, 8, 8 + bottom),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: AeroColors.charcoal,
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 30, offset: Offset(0, 12))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Row(
              children: [
                Icon(icon, size: 16, color: AeroColors.cyanFixed),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AeroText.labelCaps.copyWith(color: Colors.white, fontSize: 10),
                  ),
                ),
                const SizedBox(width: 6),
                PulsingDot(color: paused ? AeroColors.tangerine : AeroColors.skyCyan, size: 7),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Tooltip(
                message: locked ? 'Long-press to unlock' : 'Lock controls',
                child: Material(
                  color: locked ? AeroColors.tangerine : Colors.white.withValues(alpha: 0.1),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onLock,
                    onLongPress: onUnlock,
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: Icon(
                        locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                        size: 22,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: locked ? 0.4 : 1,
                  child: AeroPillButton(
                    label: paused ? 'Resume' : 'Pause',
                    icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    tone: AeroButtonTone.cyan,
                    height: 56,
                    expand: true,
                    onPressed: onPause,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: locked ? 0.4 : 1,
                  child: AeroPillButton(
                    label: 'Finish',
                    trailingIcon: Icons.check_circle_outline_rounded,
                    height: 56,
                    expand: true,
                    onPressed: onFinish,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                locked ? Icons.touch_app_outlined : Icons.shield_outlined,
                size: 13,
                color: hint ? AeroColors.peachFixed : Colors.white.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  locked
                      ? 'Controls locked • long-press the lock to unlock'
                      : 'Keeps running if you leave this screen • No GPS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.caption.copyWith(
                    color: hint ? AeroColors.peachFixed : Colors.white.withValues(alpha: 0.6),
                    fontWeight: hint ? FontWeight.w700 : FontWeight.w500,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
