import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../../core/data/aero_database.dart';
import '../../core/pedometer/streak.dart';
import '../../core/state/step_history.dart';

/// Pure calculations behind the Analysis and Trends views. Everything here
/// comes from recorded steps or saved workouts; a missing value is null, never
/// a guess.

enum TrendPeriod { day, week, month, year }

/// One chart of the Trends view with the figures printed around it.
class TrendSeries {
  const TrendSeries({
    required this.labels,
    required this.values,
    required this.total,
    required this.activeDays,
    required this.goalDays,
    required this.spanDays,
    required this.change,
  });

  final List<String> labels;
  final List<int> values;
  final int total;

  /// Days in the period that have steps.
  final int activeDays;

  /// Days in the period at or above the current goal.
  final int goalDays;

  /// Calendar days of the period that have started.
  final int spanDays;

  /// Fraction against the earlier period, null when that cannot be compared.
  final double? change;

  /// Average over the days that have steps.
  int get dailyAverage => activeDays == 0 ? 0 : (total / activeDays).round();
}

DateTime _dayOf(DateTime now) => DateTime.utc(now.year, now.month, now.day);

/// The local days of the week that contains [now], Monday first.
List<DateTime> weekDaysOf(DateTime now) {
  final today = _dayOf(now);
  return [for (var i = 0; i < 7; i++) today.add(Duration(days: i + 1 - today.weekday))];
}

TrendSeries trendSeries(
  TrendPeriod period, {
  required StepHistory history,
  required int todaySteps,
  required List<int> todayHours,
  required int goal,
}) {
  final today = _dayOf(history.now);
  switch (period) {
    case TrendPeriod.day:
      return TrendSeries(
        labels: const ['12a', '3a', '6a', '9a', '12p', '3p', '6p', '9p'],
        values: [for (var b = 0; b < 8; b++) _sum(todayHours.skip(b * 3).take(3))],
        total: todaySteps,
        activeDays: todaySteps > 0 ? 1 : 0,
        goalDays: todaySteps >= goal ? 1 : 0,
        spanDays: 1,
        change: changeSinceYesterday(history, todayHours),
      );
    case TrendPeriod.week:
      final values = history.weekDays.map(history.stepsOn).toList();
      return _fromDays(
        labels: const ['M', 'T', 'W', 'T', 'F', 'S', 'S'],
        values: values,
        days: values.take(today.weekday),
        goal: goal,
        change: weekChangeIfCovered(history),
      );
    case TrendPeriod.month:
      final days = history.lastDays(28);
      return _fromDays(
        labels: [
          for (var w = 3; w >= 0; w--) DateFormat('MMM d').format(today.subtract(Duration(days: w * 7 + 6))),
        ],
        values: [for (var w = 0; w < 4; w++) _sum(days.skip(w * 7).take(7))],
        days: days,
        goal: goal,
        change: history.changeOver(28),
      );
    case TrendPeriod.year:
      final months = history.monthTotals();
      return _fromDays(
        labels: [for (final (m, _) in months) DateFormat('MMM').format(m)[0]],
        values: [for (final (_, steps) in months) steps],
        days: history.lastDays(today.difference(months.first.$1).inDays + 1),
        goal: goal,
        // 400 days are kept, so two full years can never be compared.
        change: history.changeOver(90),
      );
  }
}

TrendSeries _fromDays({
  required List<String> labels,
  required List<int> values,
  required Iterable<int> days,
  required int goal,
  required double? change,
}) =>
    TrendSeries(
      labels: labels,
      values: values,
      total: _sum(values),
      activeDays: days.where((v) => v > 0).length,
      goalDays: goalDaysIn(days, goal),
      spanDays: days.length,
      change: change,
    );

int _sum(Iterable<int> v) => v.fold(0, (a, b) => a + b);

int goalDaysIn(Iterable<int> days, int goal) => days.where((v) => v > 0 && v >= goal).length;

/// Today against yesterday, both counted up to the last full hour, so an
/// unfinished day is not compared with a finished one. Null when yesterday had
/// fewer than 500 steps by then: the percentage would say nothing.
double? changeSinceYesterday(StepHistory history, List<int> todayHours) {
  final hours = history.now.hour;
  final before = _sum(history.hoursOf(_dayOf(history.now).subtract(const Duration(days: 1))).take(hours));
  if (before < 500) return null;
  return (_sum(todayHours.take(hours)) - before) / before;
}

/// [StepHistory.weekChange], but only when last week was recorded from its
/// Monday on. A week that began halfway would show a huge made-up rise.
double? weekChangeIfCovered(StepHistory history) {
  final first = history.firstDay;
  if (first == null || first.isAfter(history.weekDays.first.subtract(const Duration(days: 7)))) return null;
  return history.weekChange;
}

/// The day with the most steps (the latest one on a tie), or null.
(DateTime, int)? bestDay(StepHistory history) {
  (String, int)? best;
  for (final e in history.daily.entries) {
    if (e.value <= 0) continue;
    if (best == null || e.value > best.$2 || (e.value == best.$2 && e.key.compareTo(best.$1) > 0)) {
      best = (e.key, e.value);
    }
  }
  return best == null ? null : (parseDayKey(best.$1), best.$2);
}

/// Steps per local hour over the last [days] days, with the busiest hour.
class HourPattern {
  const HourPattern(this.totals);
  final List<int> totals;

  factory HourPattern.of(StepHistory history, {int days = 28}) {
    final totals = List<int>.filled(24, 0);
    final today = _dayOf(history.now);
    for (var d = 0; d < days; d++) {
      final hours = history.hoursOf(today.subtract(Duration(days: d)));
      for (var h = 0; h < 24; h++) {
        totals[h] += hours[h];
      }
    }
    return HourPattern(totals);
  }

  int get total => _sum(totals);

  /// Share (0..1) of all steps that fall in the busiest hour.
  double get peakShare => total == 0 ? 0 : totals.reduce(math.max) / total;

  /// Null without a clear peak. Steps taken while the app was closed are
  /// spread evenly over that time, which flattens the hours (1/24 is 4%).
  int? get peakHour => peakShare < 0.08 ? null : totals.indexOf(totals.reduce(math.max));
}

/// `17` -> `5–6 PM`, `11` -> `11 AM–12 PM`.
String hourRangeLabel(int hour) {
  String half(int h) => h % 24 < 12 ? 'AM' : 'PM';
  int clock(int h) => h % 12 == 0 ? 12 : h % 12;
  final end = hour + 1;
  final start = half(hour) == half(end) ? '${clock(hour)}' : '${clock(hour)} ${half(hour)}';
  return '$start–${clock(end)} ${half(end)}';
}

/// Days of the current calendar month at or above [goal], and the number of
/// days that have started.
(int, int) goalDaysThisMonth(StepHistory history, int goal) =>
    (goalDaysIn(history.lastDays(history.now.day), goal), history.now.day);

/// Estimated kcal of walking [steps]; the same formula as today's figure.
int walkingKcal(int steps, double weightKg) => (steps * 0.04 * weightKg / 70).round();

/// Estimated kcal per day: walking, plus what saved workouts burned beyond
/// their steps (cycling, machines). Matches how today's figure is built.
List<int> dailyKcal({
  required List<DateTime> days,
  required List<int> steps,
  required List<Workout> workouts,
  required double weightKg,
}) {
  final extra = <String, int>{};
  for (final w in workouts) {
    final local = DateTime.fromMillisecondsSinceEpoch(w.startUtc, isUtc: true).add(Duration(minutes: w.offsetMinutes));
    final more = math.max(0, w.kcal - walkingKcal(w.steps, weightKg));
    extra.update(dayKey(local), (v) => v + more, ifAbsent: () => more);
  }
  return [
    for (final (i, d) in days.indexed) walkingKcal(steps[i], weightKg) + (extra[dayKey(d)] ?? 0),
  ];
}

/// Mean of the values above zero, rounded; 0 when there are none.
int averageOfActive(Iterable<int> values) {
  final active = values.where((v) => v > 0);
  return active.isEmpty ? 0 : (_sum(active) / active.length).round();
}

const _streakMilestones = [3, 7, 14, 30, 60, 100];

/// The next streak length worth celebrating; every 100 days after 100.
int nextStreakMilestone(int days) =>
    _streakMilestones.firstWhere((m) => m > days, orElse: () => (days ~/ 100 + 1) * 100);
