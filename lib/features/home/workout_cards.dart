import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/pedometer/pedometer_controller.dart';
import '../../core/pedometer/step_access.dart';
import '../../core/pedometer/step_recorder.dart';
import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/state/counting_pause.dart';
import '../../core/workout/workout_session.dart';
import '../../design_system/design_system.dart';
import '../live_walk/workout_pickers.dart';
import 'home_common.dart';

/// Home entry to workouts: the running one, or labelled start shortcuts.
class WorkoutCard extends ConsumerWidget {
  const WorkoutCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.aero;
    final s = kAeroDemoMode ? null : ref.watch(workoutSessionProvider);
    if (s != null) return _RunningCard(s);
    return BentoCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Start a workout', style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(
            'On a machine or a bike? Pick it here for a correct count.',
            style: AeroText.bodyMd.copyWith(color: p.textMuted, fontSize: 14),
          ),
          const SizedBox(height: 12),
          WorkoutTypePicker(onChanged: (t) => context.push(AeroRoutes.liveWalk, extra: t)),
        ],
      ),
    );
  }
}

class _RunningCard extends StatefulWidget {
  const _RunningCard(this.session);
  final WorkoutSession session;

  @override
  State<_RunningCard> createState() => _RunningCardState();
}

class _RunningCardState extends State<_RunningCard> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final s = widget.session;
    return BentoCard(
      padding: const EdgeInsets.all(16),
      onTap: () => context.push(AeroRoutes.liveWalk),
      child: Row(
        children: [
          AeroIconTile(icon: s.type.icon, foreground: p.accentText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.paused ? '${s.type.label} paused' : '${s.type.label} running',
                  style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800),
                ),
                Text(
                  s.type.countsSteps
                      ? '${formatWorkoutDuration(s.elapsed())} • ${fmtInt(s.steps)} steps'
                      : formatWorkoutDuration(s.elapsed()),
                  style: AeroText.numeric(14, color: p.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text('Open', style: AeroText.bodyMd.copyWith(color: p.accentText, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// Shown when the phone does not let AeroStep count, instead of a silent 0.
class StepAccessCard extends ConsumerWidget {
  const StepAccessCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(stepAccessProvider);
    if (access == StepAccess.ok) return const SizedBox.shrink();
    final p = context.aero;
    final (String title, String body, String? action) = switch (access) {
      StepAccess.denied => (
          'Steps are not being counted',
          'AeroStep needs the "Physical activity" permission to read your phone\'s step counter.',
          'Allow step counting',
        ),
      StepAccess.recorderBlocked => (
          'Keep widgets up to date',
          'A sensor permission of Google Play services is off on this phone. Turn it on and AeroStep can put steps on '
              'the right day and update its widgets while the app is closed.',
          'Turn on',
        ),
      _ => (
          'This phone has no step sensor',
          'Connect Health Connect in the Tracker tab to see steps from your watch, or add steps yourself in Settings.',
          null,
        ),
    };
    return BentoCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(body, style: AeroText.bodyMd.copyWith(color: p.textMuted, fontSize: 14)),
          if (action != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AeroPillButton(
                  label: action,
                  onPressed: () => access == StepAccess.denied
                      ? ref.read(pedometerControllerProvider).requestStepAccess()
                      : const StepRecorder().fix(),
                ),
                if (access == StepAccess.recorderBlocked)
                  TextButton(
                    onPressed: () => ref.read(stepAccessProvider.notifier).ignoreRecorder(),
                    child: Text('Not now', style: AeroText.bodyMd.copyWith(color: p.text, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Shown while the user has counting paused, so it is never forgotten.
class CountingPausedCard extends ConsumerWidget {
  const CountingPausedCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final since = ref.watch(countingPauseProvider);
    if (since == null) return const SizedBox.shrink();
    final p = context.aero;
    return BentoCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(Icons.pause_circle_filled_rounded, size: 32, color: p.accentText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Counting is paused', style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800)),
                Text(
                  'Since ${TimeOfDay.fromDateTime(since).format(context)}',
                  style: AeroText.bodyMd.copyWith(color: p.textMuted, fontSize: 14),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AeroPillButton(
            label: 'Resume',
            height: 44,
            onPressed: () => ref.read(countingPauseProvider.notifier).set(paused: false),
          ),
        ],
      ),
    );
  }
}

/// Steps that had a steady rhythm while Android reported a ride. Instead of
/// guessing, ask: a cardio machine looks like cycling to the phone.
class HeldStepsCard extends ConsumerWidget {
  const HeldStepsCard({super.key});

  static const minSteps = 100;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final held = ref.watch(activityProvider.select((a) => a.heldSteps));
    if (held < minSteps) return const SizedBox.shrink();
    final p = context.aero;
    final controller = ref.read(pedometerControllerProvider);
    return BentoCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${fmtInt(held)} steps are waiting for you',
            style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            'Your phone thought you were riding, so they were not counted. What were you doing?',
            style: AeroText.bodyMd.copyWith(color: p.textMuted, fontSize: 14),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AeroPillButton(label: 'Walking, count them', onPressed: () => controller.resolveHeld(count: true)),
              TextButton(
                onPressed: () => controller.resolveHeld(count: false),
                child: Text(
                  'Riding, ignore them',
                  style: AeroText.bodyMd.copyWith(color: p.text, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
