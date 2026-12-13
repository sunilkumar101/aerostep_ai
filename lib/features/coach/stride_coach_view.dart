import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/workout/workout_session.dart';
import '../../design_system/design_system.dart';
import 'coach_brain.dart';

/// "Cadence & Drills" tab of the AI Coach Hub
/// (Stitch `aerostep_ai_stride_ai_coach`). Shows only cadence, the one part of
/// a stride a phone can measure.
class StrideCoachView extends StatelessWidget {
  const StrideCoachView({super.key, required this.active});

  /// False while the tab is hidden; stops the metronome.
  final bool active;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        const _CadenceNowCard(),
        const SizedBox(height: 12),
        const _AverageCadenceCard(),
        const SizedBox(height: 12),
        _CadenceDrillCard(active: active),
        const SizedBox(height: 12),
        const _FormTipsCard(),
        const SizedBox(height: 12),
        const _WaterCard(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Cadence
// ---------------------------------------------------------------------------

class _CadenceNowCard extends ConsumerWidget {
  const _CadenceNowCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The step engine clears the cadence as soon as the steps stop.
    final spm = ref.watch(activityProvider.select((a) => a.cadenceSpm));
    return TangerineCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Your cadence now', style: AeroText.titleMd.copyWith(color: Colors.white)),
              ),
              const Icon(Icons.directions_walk_rounded, color: Colors.white),
            ],
          ),
          const SizedBox(height: 10),
          if (spm > 0)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('$spm', style: AeroText.displayHero.copyWith(color: Colors.white)),
                  const SizedBox(width: 8),
                  Text(
                    'steps per minute',
                    style: AeroText.bodyLg.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            )
          else
            Text('Not walking', style: AeroText.headlineLgMobile.copyWith(color: Colors.white)),
          const SizedBox(height: 6),
          Text(
            spm > 0
                ? 'Counted by the step sensor in your phone.'
                : 'Walk with the phone in your pocket and your steps per minute appear here.',
            style: AeroText.bodyLg.copyWith(color: Colors.white),
          ),
        ],
      ),
    );
  }
}

class _AverageCadenceCard extends ConsumerWidget {
  const _AverageCadenceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.aero;
    final workouts = ref.watch(recentWorkoutsProvider).value;
    final averages = averageCadences(workouts ?? const []);
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(
            icon: Icons.history_rounded,
            title: 'Average cadence',
            subtitle: 'Steps per active minute in workouts of the last 30 days',
          ),
          const SizedBox(height: 12),
          if (averages.isEmpty)
            Text(
              workouts == null
                  ? 'Reading your saved workouts…'
                  : 'No data yet. Record a walk, run or treadmill workout and your average appears here.',
              style: AeroText.bodyMd.copyWith(color: p.textMuted),
            ),
          for (final c in averages)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(c.type.icon, size: 20, color: p.accentText),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.type.label,
                          style: AeroText.bodyMd.copyWith(color: p.text, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${c.workouts} ${c.workouts == 1 ? 'workout' : 'workouts'}',
                          style: AeroText.numeric(12, weight: FontWeight.w500, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${c.spm}', style: AeroText.metricLg.copyWith(color: p.text)),
                  const SizedBox(width: 4),
                  Text('/ min', style: AeroText.caption.copyWith(color: p.textMuted)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle({required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AeroIconTile(icon: icon),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AeroText.titleMd.copyWith(color: p.text)),
              Text(subtitle, style: AeroText.caption.copyWith(color: p.textMuted)),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Interval Cadence Drill (metronome)
// ---------------------------------------------------------------------------

class _CadenceDrillCard extends ConsumerStatefulWidget {
  const _CadenceDrillCard({required this.active});
  final bool active;

  @override
  ConsumerState<_CadenceDrillCard> createState() => _CadenceDrillCardState();
}

class _CadenceDrillCardState extends ConsumerState<_CadenceDrillCard>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// Keeps clicking when the card is scrolled off screen.
  @override
  bool get wantKeepAlive => true;

  static const _minBpm = 100;
  static const _maxBpm = 200;

  int _bpm = 172;
  bool _playing = false;
  int _beat = 0;
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220));

  @override
  void initState() {
    super.initState();
    // Stop the metronome when the app is backgrounded.
    _lifecycle = AppLifecycleListener(onHide: _stop);
  }

  @override
  void didUpdateWidget(_CadenceDrillCard old) {
    super.didUpdateWidget(old);
    if (!widget.active && _playing) _stop();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Duration get _interval => Duration(microseconds: (60000000 / _bpm).round());

  void _tick() {
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.lightImpact();
    if (!mounted) return;
    setState(() => _beat++);
    _pulse.forward(from: 0);
  }

  void _start() {
    _timer?.cancel();
    _tick();
    _timer = Timer.periodic(_interval, (_) => _tick());
    setState(() => _playing = true);
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    if (mounted && _playing) setState(() => _playing = false);
  }

  void _setBpm(int bpm) {
    final v = bpm.clamp(_minBpm, _maxBpm);
    if (v == _bpm) return;
    setState(() => _bpm = v);
    if (_playing) {
      _timer?.cancel();
      _timer = Timer.periodic(_interval, (_) => _tick());
    }
  }

  /// Pace at one step of [stepM] metres per beat.
  String _pace(double stepM) {
    final secPerKm = (1000 / (_bpm * stepM / 60)).round();
    return '${secPerKm ~/ 60}:${(secPerKm % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    super.build(context);
    final stepM = ref.watch(userProfileProvider.select((u) => u.strideLengthM));
    final playBg = _playing ? (p.isDark ? AeroColors.skyCyan : AeroColors.cyanDeep) : AeroColors.tangerine;
    final playFg = _playing && p.isDark ? AeroColors.onCyanFixed : Colors.white;
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AeroIconTile(
                icon: Icons.graphic_eq_rounded,
                background: p.isDark ? const Color(0xFF103542) : AeroColors.cyanFixed,
                foreground: p.cyan,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Interval Cadence Drill', style: AeroText.titleMd.copyWith(color: p.text)),
                    Text(
                      'Metronome: one click per step',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AeroText.caption.copyWith(color: p.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AeroCircleButton(
                icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                tooltip: _playing ? 'Pause metronome' : 'Play metronome',
                onPressed: _playing ? _stop : _start,
                size: 48,
                background: playBg,
                foreground: playFg,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: p.isDark ? Colors.white.withValues(alpha: 0.04) : AeroColors.surfaceLow,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, _) => _BeatBars(
                        beat: _playing ? _beat % 4 : null,
                        pulse: 1 - Curves.easeOut.transform(_pulse.value),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text('$_bpm', style: AeroText.numeric(24, color: p.text)),
                        const SizedBox(width: 3),
                        Text('BPM', style: AeroText.labelCaps.copyWith(color: p.accentText)),
                      ],
                    ),
                    Text(
                      _playing ? 'Beat ${_beat % 4 + 1} / 4' : 'Press play',
                      style: AeroText.caption.copyWith(color: p.textMuted),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              AeroCircleButton(
                icon: Icons.remove_rounded,
                tooltip: 'Slower',
                size: 40,
                background: p.chip,
                foreground: p.text,
                onPressed: _bpm > _minBpm ? () => _setBpm(_bpm - 2) : null,
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: AeroColors.tangerine,
                    inactiveTrackColor: p.track,
                    thumbColor: AeroColors.tangerine,
                    overlayColor: AeroColors.tangerine.withValues(alpha: 0.15),
                    trackHeight: 4,
                  ),
                  child: Slider(
                    value: _bpm.toDouble(),
                    min: _minBpm.toDouble(),
                    max: _maxBpm.toDouble(),
                    divisions: (_maxBpm - _minBpm) ~/ 2,
                    label: '$_bpm BPM',
                    onChanged: (v) => _setBpm(v.round()),
                  ),
                ),
              ),
              AeroCircleButton(
                icon: Icons.add_rounded,
                tooltip: 'Faster',
                size: 40,
                background: p.chip,
                foreground: p.text,
                onPressed: _bpm < _maxBpm ? () => _setBpm(_bpm + 2) : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'With steps of ${stepM.toStringAsFixed(2)} m this is a pace of ${_pace(stepM)} per km.',
            style: AeroText.numeric(12, weight: FontWeight.w600, color: p.cyan),
          ),
        ],
      ),
    );
  }
}

/// The four beats of the metronome bar; the current one jumps on the click.
class _BeatBars extends StatelessWidget {
  const _BeatBars({required this.beat, required this.pulse});

  /// 0..3, or null while stopped.
  final int? beat;
  final double pulse;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Row(
      children: [
        for (var i = 0; i < 4; i++)
          Expanded(
            child: Container(
              height: 12 + (i == beat ? 28 * pulse : 0),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: i == beat ? AeroColors.tangerine : p.textMuted.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Walking form tips (general advice)
// ---------------------------------------------------------------------------

class _FormTipsCard extends StatelessWidget {
  const _FormTipsCard();

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardTitle(
            icon: Icons.lightbulb_outline_rounded,
            title: 'Walking form tips',
            subtitle: 'General advice, not a reading of your walk',
          ),
          const SizedBox(height: 8),
          for (final tip in kWalkingFormTips)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_rounded, size: 18, color: p.accentText),
                  const SizedBox(width: 8),
                  Expanded(child: Text(tip, style: AeroText.bodyMd.copyWith(color: p.text))),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'A phone cannot measure how your foot lands. For that, ask a physiotherapist or a running shop.',
            style: AeroText.caption.copyWith(color: p.textMuted),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Water log
// ---------------------------------------------------------------------------

class _WaterCard extends ConsumerWidget {
  const _WaterCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.aero;
    final h = ref.watch(hydrationProvider);
    return BentoCard(
      child: Row(
        children: [
          AeroIconTile(
            icon: Icons.water_drop_outlined,
            size: 46,
            background: p.isDark ? const Color(0xFF103542) : AeroColors.cyanFixed,
            foreground: p.cyan,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Water today', style: AeroText.titleMd.copyWith(color: p.text)),
                const SizedBox(height: 2),
                Text(
                  '${h.litres} / ${(h.goalMl / 1000).toStringAsFixed(1)} L',
                  style: AeroText.numeric(14, weight: FontWeight.w500, color: p.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: p.chip,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => ref.read(hydrationProvider.notifier).add(250),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Text('+250 ml', style: AeroText.numeric(14, color: p.text)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
