import 'package:aerostep_ai/core/pedometer/streak.dart';
import 'package:aerostep_ai/core/state/step_history.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Wednesday.
  final now = DateTime(2026, 12, 16, 15);
  LedgerEntry on(int month, int day, int steps, {int hour = 9, int year = 2026}) =>
      LedgerEntry(utc: DateTime.utc(year, month, day, hour), offsetMinutes: 0, steps: steps);

  test('a new user has no history and no comparisons', () {
    final h = StepHistory(entries: const [], now: now, todaySteps: 0);
    expect(h.firstDay, isNull);
    expect(h.weekChange, isNull);
    expect(h.changeOver(28), isNull);
    expect(h.total, 0);
    expect(h.monthTotals().every((m) => m.$2 == 0), isTrue);
  });

  test('week change compares the same weekdays', () {
    final h = StepHistory(now: now, entries: [
      on(12, 7, 1000), on(12, 8, 1000), on(12, 9, 1000), on(12, 12, 9000), // last Mon, Tue, Wed, Sat
      on(12, 14, 1500), on(12, 15, 1500), on(12, 16, 600),
    ]);
    expect(h.weekChange, closeTo(0.2, 1e-9)); // 3,600 vs 3,000; Saturday ignored
    expect(formatChange(h.weekChange), '+20%');
    expect(formatChange(-0.04), '-4%');
  });

  test('a Monday morning is not compared with a whole Monday', () {
    final monday = DateTime(2026, 12, 14, 9);
    final h = StepHistory(now: monday, entries: [
      on(12, 1, 10), // history covers last week
      on(12, 7, 400, hour: 7), on(12, 7, 9000, hour: 18),
      on(12, 14, 500, hour: 8),
    ]);
    expect(h.weekChange, closeTo(0.25, 1e-9)); // 500 vs 400 by 9 AM
    final fresh = StepHistory(now: monday, entries: [on(12, 9, 5000), on(12, 14, 500)]);
    expect(fresh.weekChange, isNull);
  });

  test('longer comparisons need full history', () {
    final short = StepHistory(now: now, entries: [on(12, 1, 500), on(12, 16, 500)]);
    expect(short.changeOver(28), isNull);
    final long = StepHistory(now: now, entries: [on(10, 1, 100), on(11, 1, 1000), on(12, 10, 1100)]);
    expect(long.changeOver(28), closeTo(0.1, 1e-9));
  });

  test('months, hours, reset and steps since', () {
    final h = StepHistory(now: now, todaySteps: 50, entries: [
      on(1, 5, 700), on(12, 1, 200, hour: 6), on(12, 16, 900),
    ]);
    final months = h.monthTotals();
    expect(months.length, 12);
    expect((months.first.$1.month, months.first.$2), (1, 700));
    expect(months.last.$2, 250); // today shows the reset count, not 900
    expect(h.hoursOf(DateTime(2026, 12, 1))[6], 200);
    expect(h.stepsSince(DateTime.utc(2026, 12, 2)), 900);
    expect(h.firstDay, DateTime.utc(2026, 1, 5));
  });
}
