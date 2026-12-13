import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/data/aero_database.dart';
import '../../core/pedometer/streak.dart';
import '../../core/state/step_history.dart';

enum BingoStyle { tangerine, cyan, hero }

/// One square of the weekly card. [value] is always counted from saved steps
/// or workouts, never set by a tap.
class BingoTile {
  const BingoTile({
    required this.label,
    required this.icon,
    required this.rule,
    required this.value,
    required this.target,
    required this.progressLabel,
    required this.detail,
    this.opensSaturday = false,
    this.style = BingoStyle.tangerine,
  });

  final String label;
  final IconData icon;

  /// What to do, in one sentence.
  final String rule;
  final double value;
  final double target;

  /// Short form for the square, e.g. `2/3 d`.
  final String progressLabel;

  /// Progress in words for the explanation sheet.
  final String detail;

  /// Weekend square on a weekday: cannot be worked on yet.
  final bool opensSaturday;
  final BingoStyle style;

  bool get done => value + 1e-9 >= target;
  double get progress => (value / target).clamp(0, 1).toDouble();
}

/// Monday of the local week containing [now] (as a UTC-typed date).
DateTime bingoWeekStart(DateTime now) =>
    DateTime.utc(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));

/// The card for the local week (Monday to Sunday) containing [now].
///
/// [todayHours] are today's steps per hour from the live counter, which
/// respects "start today from zero"; earlier days come from [history].
List<BingoTile> weeklyBingo({
  required StepHistory history,
  required DateTime now,
  required int goal,
  required double strideM,
  List<int>? todayHours,
  List<Workout> workouts = const [],
}) {
  final fmt = NumberFormat.decimalPattern('en_US');
  final monday = bingoWeekStart(now);
  final days = [for (var i = 0; i < now.weekday; i++) monday.add(Duration(days: i))];
  final today = dayKey(now);

  final steps = days.map(history.stepsOn).toList();
  int hoursSum(DateTime day, int from, int to) {
    final hours = (dayKey(day) == today ? todayHours : null) ?? history.hoursOf(day);
    return hours.sublist(from, to).fold(0, (a, b) => a + b);
  }

  int best(Iterable<int> values) => values.fold(0, math.max);
  int bestWindow(int from, int to) => best(days.map((d) => hoursSum(d, from, to)));
  int daysWithWindow(int from, int to, int min) => days.where((d) => hoursSum(d, from, to) >= min).length;

  BingoTile bestDay(
    String label,
    IconData icon,
    String rule,
    int value,
    int target, {
    BingoStyle style = BingoStyle.tangerine,
    bool opensSaturday = false,
  }) =>
      BingoTile(
        label: label,
        icon: icon,
        rule: rule,
        value: value.toDouble(),
        target: target.toDouble(),
        progressLabel: opensSaturday ? 'Sat' : fmt.format(value),
        detail: opensSaturday
            ? 'This square opens on Saturday.'
            : 'Best day this week: ${fmt.format(value)} of ${fmt.format(target)} steps.',
        opensSaturday: opensSaturday,
        style: style,
      );

  BingoTile dayCount(
    String label,
    IconData icon,
    String rule,
    int value,
    int target, {
    BingoStyle style = BingoStyle.tangerine,
  }) =>
      BingoTile(
        label: label,
        icon: icon,
        rule: rule,
        value: value.toDouble(),
        target: target.toDouble(),
        progressLabel: '$value/$target d',
        detail: '$value of $target days this week.',
        style: style,
      );

  final bestKm = best(steps) * strideM / 1000;
  final weekKeys = days.map(dayKey).toSet();
  final longest = best(workouts.where((w) {
    final local = DateTime.fromMillisecondsSinceEpoch(w.startUtc, isUtc: true).add(Duration(minutes: w.offsetMinutes));
    return weekKeys.contains(dayKey(local));
  }).map((w) => w.activeSeconds));
  final weekend = [
    for (final (i, s) in steps.indexed)
      if (i >= 5) s,
  ];

  return [
    bestDay(
      '10,000 by noon',
      Icons.alarm_on,
      'Walk 10,000 steps before 12 noon on any one day.',
      bestWindow(0, 12),
      10000,
    ),
    BingoTile(
      label: '3 km in a day',
      icon: Icons.straighten,
      rule: 'Walk 3 km on any one day.',
      value: bestKm,
      target: 3,
      progressLabel: '${_floor1(bestKm)} km',
      detail: 'Best day this week: ${_floor1(bestKm)} km of 3 km.',
      style: BingoStyle.cyan,
    ),
    dayCount(
      'Daily goal, 3 days',
      Icons.flag,
      'Reach your daily goal of ${fmt.format(goal)} steps on 3 days.',
      steps.where((s) => goal > 0 && s >= goal).length,
      3,
    ),
    dayCount(
      'Early walk, 3 days',
      Icons.wb_twilight,
      'Walk 500 steps or more before 8 AM on 3 days.',
      daysWithWindow(0, 8, 500),
      3,
    ),
    BingoTile(
      label: '20 min workout',
      icon: Icons.timer,
      rule: 'Finish and save one workout of 20 minutes or longer.',
      value: longest / 60,
      target: 20,
      progressLabel: '${longest ~/ 60} min',
      detail: longest == 0 ? 'No saved workout this week yet.' : 'Longest this week: ${longest ~/ 60} of 20 minutes.',
      style: BingoStyle.hero,
    ),
    dayCount(
      '5,000 on 5 days',
      Icons.calendar_month,
      'Walk 5,000 steps or more on 5 days.',
      steps.where((s) => s >= 5000).length,
      5,
      style: BingoStyle.cyan,
    ),
    bestDay(
      '2,000 after 6 PM',
      Icons.nights_stay,
      'Walk 2,000 steps after 6 PM on any one day.',
      bestWindow(18, 24),
      2000,
    ),
    dayCount(
      'Lunch walk, 3 days',
      Icons.restaurant,
      'Walk 1,000 steps or more between 12 noon and 2 PM on 3 days.',
      daysWithWindow(12, 14, 1000),
      3,
      style: BingoStyle.cyan,
    ),
    bestDay(
      'Weekend 12,000',
      Icons.weekend,
      'Walk 12,000 steps on Saturday or Sunday.',
      best(weekend),
      12000,
      opensSaturday: now.weekday < DateTime.saturday,
    ),
  ];
}

/// One decimal, rounded down so 2.99 km never reads as 3.0.
String _floor1(double v) => ((v * 10 + 1e-6).floor() / 10).toStringAsFixed(1);

/// All 8 winning lines of a 3x3 card with display names.
const bingoLines = <(String, List<int>)>[
  ('Row 1', [0, 1, 2]),
  ('Row 2', [3, 4, 5]),
  ('Row 3', [6, 7, 8]),
  ('Column 1', [0, 3, 6]),
  ('Column 2', [1, 4, 7]),
  ('Column 3', [2, 5, 8]),
  ('Diagonal 1', [0, 4, 8]),
  ('Diagonal 2', [2, 4, 6]),
];

List<(String, List<int>)> completedLines(List<BingoTile> tiles) =>
    bingoLines.where((l) => l.$2.every((i) => tiles[i].done)).toList();

/// The lines of [lines] not yet celebrated this week, given what was stored by
/// [encodeCelebrated].
List<(String, List<int>)> uncelebrated(List<(String, List<int>)> lines, String? stored, DateTime weekStart) {
  final parts = (stored ?? '').split('|');
  final seen = parts.first == dayKey(weekStart) ? parts.skip(1).toSet() : const <String>{};
  return lines.where((l) => !seen.contains(l.$1)).toList();
}

String encodeCelebrated(List<(String, List<int>)> lines, DateTime weekStart) =>
    [dayKey(weekStart), for (final l in lines) l.$1].join('|');
