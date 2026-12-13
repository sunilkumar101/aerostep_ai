import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database_provider.dart';
import '../pedometer/streak.dart';
import 'activity_state.dart';
import 'app_settings.dart';

/// Everything the app really knows about past steps, from the on-device
/// ledger. Screens must take comparisons, totals and progress from here (or
/// from [ActivitySnapshot]) and show "no data yet" instead of inventing one.
class StepHistory {
  StepHistory({required this.entries, required this.now, int? todaySteps}) {
    for (final e in entries) {
      final day = e.localDay;
      daily[day] = (daily[day] ?? 0) + e.steps;
      final hour = e.utc.add(Duration(minutes: e.offsetMinutes)).hour;
      (_hourly[day] ??= List<int>.filled(24, 0))[hour] += e.steps;
    }
    // The snapshot honours "start today from zero"; the raw ledger does not.
    if (todaySteps != null) daily[dayKey(now)] = todaySteps;
  }

  final List<LedgerEntry> entries;

  /// Local wall-clock "now".
  final DateTime now;

  /// yyyy-mm-dd (local) -> steps.
  final Map<String, int> daily = {};
  final Map<String, List<int>> _hourly = {};

  DateTime get _today => DateTime.utc(now.year, now.month, now.day);

  int stepsOn(DateTime day) => daily[dayKey(day)] ?? 0;

  /// 24 local-hour totals of [day].
  List<int> hoursOf(DateTime day) => _hourly[dayKey(day)] ?? List<int>.filled(24, 0);

  /// First local day with any steps, or null for a new user.
  DateTime? get firstDay {
    final days = daily.entries.where((e) => e.value > 0).map((e) => e.key).toList()..sort();
    return days.isEmpty ? null : parseDayKey(days.first);
  }

  /// Days that really have steps.
  int get activeDays => daily.values.where((v) => v > 0).length;

  int get total => daily.values.fold(0, (a, b) => a + b);

  /// The [count] days ending [endingDaysAgo] days ago, oldest first.
  List<int> lastDays(int count, {int endingDaysAgo = 0}) => [
        for (var i = count - 1; i >= 0; i--) stepsOn(_today.subtract(Duration(days: i + endingDaysAgo))),
      ];

  int sumLastDays(int count, {int endingDaysAgo = 0}) =>
      lastDays(count, endingDaysAgo: endingDaysAgo).fold(0, (a, b) => a + b);

  /// The local days of this week, Monday first (always 7).
  List<DateTime> get weekDays {
    final monday = _today.subtract(Duration(days: _today.weekday - 1));
    return [for (var i = 0; i < 7; i++) monday.add(Duration(days: i))];
  }

  /// This week so far compared with last week up to the same weekday and time,
  /// as a fraction (0.12 = 12% more). Null when last week has nothing to
  /// compare, or when history started in the middle of it.
  double? get weekChange {
    final first = firstDay;
    if (first == null || first.isAfter(weekDays.first.subtract(const Duration(days: 7)))) return null;
    final n = _today.weekday;
    final sameDay = hoursOf(_today.subtract(const Duration(days: 7)));
    final soFar = sameDay.take(now.hour).fold<int>(0, (a, b) => a + b) + (sameDay[now.hour] * now.minute / 60).round();
    final before = (n > 1 ? sumLastDays(n - 1, endingDaysAgo: 8) : 0) + soFar;
    return _change(sumLastDays(n), before);
  }

  /// Last [days] days compared with the [days] before them. Null when the
  /// earlier period is not fully covered by history.
  double? changeOver(int days) {
    final first = firstDay;
    if (first == null || _today.difference(first).inDays < 2 * days - 1) return null;
    return _change(sumLastDays(days), sumLastDays(days, endingDaysAgo: days));
  }

  static double? _change(int now, int before) => before <= 0 ? null : (now - before) / before;

  /// Totals of the last [months] calendar months, oldest first, with the first
  /// day of each month.
  List<(DateTime, int)> monthTotals([int months = 12]) => [
        for (var i = months - 1; i >= 0; i--)
          () {
            final m = DateTime.utc(_today.year, _today.month - i);
            final prefix = dayKey(m).substring(0, 7);
            final sum = daily.entries.where((e) => e.key.startsWith(prefix)).fold<int>(0, (a, e) => a + e.value);
            return (m, sum);
          }(),
      ];

  /// Ledger steps recorded at or after [from] (a UTC or local instant).
  int stepsSince(DateTime from) {
    final utc = from.toUtc();
    return entries.where((e) => !e.utc.isBefore(utc)).fold(0, (a, e) => a + e.steps);
  }

  /// Sample year for screenshots and tests (AERO_DEMO builds only).
  static StepHistory demo(int todaySteps) {
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    return StepHistory(
      now: now,
      todaySteps: todaySteps,
      entries: [
        for (var d = 1; d <= 364; d++)
          for (final (h, f) in const [(7, 0.25), (12, 0.2), (17, 0.35), (19, 0.2)])
            LedgerEntry(
              utc: today.subtract(Duration(days: d)).add(Duration(hours: h)),
              offsetMinutes: 0,
              steps: ((7200 + (d * 7919) % 4200) * f).round(),
            ),
      ],
    );
  }
}

/// `+12%`, `-4%`, or null when there is nothing honest to compare with.
String? formatChange(double? change) {
  if (change == null) return null;
  final pct = (change * 100).round();
  return '${pct >= 0 ? '+' : ''}$pct%';
}

/// Last 400 days of the ledger. Null only while the first load is running.
final stepHistoryProvider = FutureProvider<StepHistory>((ref) async {
  // weeklyTotal also changes when a health sync fills in an earlier day.
  final (today, _) = ref.watch(activityProvider.select((a) => (a.steps, a.weeklyTotal)));
  if (kAeroDemoMode) return StepHistory.demo(today);
  final now = DateTime.now();
  final entries = await ref.watch(databaseProvider).entriesSince(now.toUtc().subtract(const Duration(days: 400)));
  return StepHistory(entries: entries, now: now, todaySteps: today);
});
