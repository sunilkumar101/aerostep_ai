import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/aero_database.dart';
import '../data/database_provider.dart';
import '../pedometer/backlog.dart';
import '../pedometer/cadence_gate.dart';
import '../pedometer/pedometer_controller.dart';
import '../state/app_settings.dart';
import 'workout_type.dart';

/// A running (or paused) workout. Time is kept as wall-clock instants, so it
/// stays right while the screen is off or after Android restarted the app.
class WorkoutSession {
  const WorkoutSession({
    required this.type,
    required this.effort,
    required this.startedAt,
    required this.accumulated,
    required this.runningSince,
    required this.steps,
  });

  final WorkoutType type;
  final Effort effort;
  final DateTime startedAt;

  /// Active time before the current run segment.
  final Duration accumulated;

  /// Null while paused.
  final DateTime? runningSince;
  final int steps;

  bool get paused => runningSince == null;

  Duration elapsed([DateTime? now]) {
    final since = runningSince;
    if (since == null) return accumulated;
    final d = (now ?? DateTime.now()).difference(since);
    return accumulated + (d.isNegative ? Duration.zero : d);
  }

  WorkoutSession copyWith({
    WorkoutType? type,
    Effort? effort,
    Duration? accumulated,
    DateTime? Function()? runningSince,
    int? steps,
  }) =>
      WorkoutSession(
        type: type ?? this.type,
        effort: effort ?? this.effort,
        startedAt: startedAt,
        accumulated: accumulated ?? this.accumulated,
        runningSince: runningSince == null ? this.runningSince : runningSince(),
        steps: steps ?? this.steps,
      );

  String encode() => jsonEncode({
        'type': type.name,
        'effort': effort.name,
        'start': startedAt.millisecondsSinceEpoch,
        'acc': accumulated.inMilliseconds,
        'since': runningSince?.millisecondsSinceEpoch,
        'steps': steps,
      });

  static WorkoutSession? decode(String? s) {
    if (s == null) return null;
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      final since = j['since'] as int?;
      return WorkoutSession(
        type: WorkoutType.parse(j['type'] as String?),
        effort: Effort.values.firstWhere((e) => e.name == j['effort'], orElse: () => Effort.moderate),
        startedAt: DateTime.fromMillisecondsSinceEpoch(j['start'] as int),
        accumulated: Duration(milliseconds: j['acc'] as int),
        runningSince: since == null ? null : DateTime.fromMillisecondsSinceEpoch(since),
        steps: j['steps'] as int,
      );
    } catch (_) {
      return null;
    }
  }
}

/// `34:12`, or `1:02:09` from an hour on.
String formatWorkoutDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// Steps of one sensor reading that belong to a workout segment begun at
/// [since]. A reading can also carry steps from before the start, so the share
/// is capped at what is humanly possible in the segment.
int stepsInSegment(int steps, DateTime at, DateTime since) {
  final secs = at.difference(since).inMilliseconds / 1000;
  if (secs <= 0) return 0;
  final cap = ((secs + 1) * 220 / 60).ceil();
  return steps < cap ? steps : cap;
}

/// The figures of a session, shared by the live screen and the summary.
class WorkoutFigures {
  const WorkoutFigures({required this.distanceKm, required this.kcal});

  /// Null when the phone has no honest way to estimate it.
  final double? distanceKm;
  final int kcal;

  static WorkoutFigures of({
    required WorkoutType type,
    required Effort effort,
    required int steps,
    required Duration active,
    required double strideM,
    required double weightKg,
    double? enteredKm,
  }) {
    final estimated = type.countsSteps && type != WorkoutType.elliptical ? steps * strideM / 1000 : null;
    final km = enteredKm ?? estimated;
    final hours = active.inSeconds / 3600;
    final speed = km == null || hours <= 0 ? 0.0 : km / hours;
    return WorkoutFigures(
      distanceKm: km,
      kcal: kcalFor(type.met(speedKmh: speed, effort: effort), weightKg, active),
    );
  }
}

class WorkoutSessionNotifier extends Notifier<WorkoutSession?> {
  static const _key = 'active_workout';

  @override
  WorkoutSession? build() {
    final s = WorkoutSession.decode(ref.watch(sharedPrefsProvider).getString(_key));
    final controller = ref.watch(pedometerControllerProvider);
    controller.onSteps = _onSteps;
    if (s != null && !s.paused) controller.setGateMode(s.type.gateMode, s.startedAt);
    return s;
  }

  double strideFor(WorkoutType t) {
    final saved = ref.read(sharedPrefsProvider).getDouble('stride_m_${t.name}');
    if (saved != null) return saved;
    final base = ref.read(userProfileProvider).strideLengthM;
    return t == WorkoutType.run ? base * 1.4 : base;
  }

  void start(WorkoutType type) {
    if (state != null) return;
    final now = DateTime.now();
    final savedEffort = ref.read(sharedPrefsProvider).getString('effort_${type.name}');
    _set(WorkoutSession(
      type: type,
      effort: Effort.values.firstWhere((e) => e.name == savedEffort, orElse: () => Effort.moderate),
      startedAt: now,
      accumulated: Duration.zero,
      runningSince: now,
      steps: 0,
    ));
    _applyMode();
  }

  void setType(WorkoutType type) {
    final s = state;
    if (s == null || s.type == type) return;
    _set(s.copyWith(type: type));
    _applyMode();
  }

  void setEffort(Effort e) {
    final s = state;
    if (s == null) return;
    ref.read(sharedPrefsProvider).setString('effort_${s.type.name}', e.name);
    _set(s.copyWith(effort: e));
  }

  void togglePause() {
    final s = state;
    if (s == null) return;
    final now = DateTime.now();
    _set(s.paused
        ? s.copyWith(runningSince: () => now)
        : s.copyWith(accumulated: s.elapsed(now), runningSince: () => null));
    _applyMode();
  }

  void discard() {
    _set(null);
    _applyMode();
  }

  /// Saves the workout. [displaySteps] / [displayKm] come from the machine.
  Future<void> finish({int? displaySteps, double? displayKm}) async {
    final s = state;
    if (s == null) return;
    final now = DateTime.now();
    final active = s.elapsed(now);
    final db = ref.read(databaseProvider);
    final steps = s.type.countsSteps ? (displaySteps ?? s.steps) : 0;
    final figures = WorkoutFigures.of(
      type: s.type,
      effort: s.effort,
      steps: steps,
      active: active,
      strideM: strideFor(s.type),
      weightKg: ref.read(userProfileProvider).weightKg,
      enteredKm: displayKm,
    );
    if (s.type == WorkoutType.treadmill && displayKm != null && steps >= 1000) {
      // The belt knows the distance: learn the real stride for next time.
      final stride = displayKm * 1000 / steps;
      if (stride >= 0.4 && stride <= 2.0) await ref.read(sharedPrefsProvider).setDouble('stride_m_${s.type.name}', stride);
    }
    final diff = steps - s.steps;
    if (s.type.countsSteps && diff > 0) {
      for (final (t, n) in spreadBacklog(diff, s.startedAt, now)) {
        await db.addPhoneSteps(t, n);
      }
    } else if (s.type.countsSteps && diff < 0) {
      await db.removePhoneSteps(s.startedAt, now, -diff);
    }
    await db.addWorkout(WorkoutsCompanion.insert(
      type: s.type.name,
      startUtc: s.startedAt.toUtc().millisecondsSinceEpoch,
      offsetMinutes: now.timeZoneOffset.inMinutes,
      activeSeconds: active.inSeconds,
      steps: steps,
      distanceKm: Value(figures.distanceKm),
      kcal: figures.kcal,
    ));
    discard();
    ref.invalidate(recentWorkoutsProvider);
    await ref.read(pedometerControllerProvider).refresh();
  }

  void _onSteps(int steps, DateTime at) {
    final s = state;
    final since = s?.runningSince;
    if (s == null || since == null || !s.type.countsSteps) return;
    final n = stepsInSegment(steps, at, since);
    if (n > 0) _set(s.copyWith(steps: s.steps + n));
  }

  void _applyMode() {
    final s = state;
    final mode = s == null || s.paused ? GateMode.passive : s.type.gateMode;
    ref.read(pedometerControllerProvider).setGateMode(mode, DateTime.now());
  }

  void _set(WorkoutSession? s) {
    state = s;
    final p = ref.read(sharedPrefsProvider);
    if (s == null) {
      p.remove(_key);
    } else {
      p.setString(_key, s.encode());
    }
  }
}

final workoutSessionProvider =
    NotifierProvider<WorkoutSessionNotifier, WorkoutSession?>(WorkoutSessionNotifier.new);

/// Finished workouts of the last 30 days, newest first.
final recentWorkoutsProvider = FutureProvider<List<Workout>>((ref) async {
  if (kAeroDemoMode) return const [];
  return ref.watch(databaseProvider).workoutsSince(DateTime.now().subtract(const Duration(days: 30)));
});
