import 'package:aerostep_ai/core/data/aero_database.dart';
import 'package:aerostep_ai/core/pedometer/streak.dart';
import 'package:aerostep_ai/core/state/activity_state.dart';
import 'package:aerostep_ai/core/state/app_settings.dart';
import 'package:aerostep_ai/core/state/step_history.dart';
import 'package:aerostep_ai/core/workout/workout_session.dart';
import 'package:aerostep_ai/design_system/design_system.dart';
import 'package:aerostep_ai/features/analysis/analysis_calories_view.dart';
import 'package:aerostep_ai/features/analysis/analysis_data.dart';
import 'package:aerostep_ai/features/analysis/trends_analytics_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Wednesday 16 December 2026, 15:20.
final _now = DateTime(2026, 12, 16, 15, 20);
final _today = DateTime.utc(2026, 12, 16);

/// [steps] at [hour]:00, [daysAgo] days before [_now].
LedgerEntry _walk(int daysAgo, int steps, {int hour = 9}) => LedgerEntry(
      utc: _today.subtract(Duration(days: daysAgo)).add(Duration(hours: hour)),
      offsetMinutes: 0,
      steps: steps,
    );

StepHistory _history(List<LedgerEntry> entries, {int? today}) =>
    StepHistory(entries: entries, now: _now, todaySteps: today);

/// 8,000 steps a day for [days] days before today.
List<LedgerEntry> _steady(int days) => [for (var d = 1; d <= days; d++) _walk(d, 8000)];

List<int> _hoursWith(Map<int, int> steps) => [for (var h = 0; h < 24; h++) steps[h] ?? 0];

TrendSeries _series(TrendPeriod p, StepHistory h, {int today = 0, List<int>? hours, int goal = 8000}) =>
    trendSeries(p, history: h, todaySteps: today, todayHours: hours ?? _hoursWith({}), goal: goal);

Workout _workout(int daysAgo, {required int steps, required int kcal}) => Workout(
      id: 1,
      type: 'cycling',
      startUtc: _today.subtract(Duration(days: daysAgo)).add(const Duration(hours: 10)).millisecondsSinceEpoch,
      offsetMinutes: 0,
      activeSeconds: 1800,
      steps: steps,
      kcal: kcal,
    );

void main() {
  group('trendSeries', () {
    test('day uses three-hour blocks of today and the shown total', () {
      final s = _series(TrendPeriod.day, _history([], today: 900), today: 900, hours: _hoursWith({6: 100, 8: 200, 14: 600}));
      expect(s.values, [0, 0, 300, 0, 600, 0, 0, 0]);
      expect(s.total, 900);
      expect(s.change, isNull);
    });

    test('week runs Monday to Sunday and averages only days with steps', () {
      final s = _series(TrendPeriod.week, _history([_walk(2, 9000)], today: 5000), today: 5000);
      expect(s.values, [9000, 0, 5000, 0, 0, 0, 0]);
      expect(s.activeDays, 2);
      expect(s.dailyAverage, 7000);
      expect((s.goalDays, s.spanDays), (1, 3));
    });

    test('month is four blocks of seven days ending today', () {
      final s = _series(TrendPeriod.month, _history([_walk(27, 100), _walk(28, 999), _walk(7, 20)], today: 3));
      expect(s.values, [100, 0, 20, 3]);
      expect(s.labels, ['Nov 19', 'Nov 26', 'Dec 3', 'Dec 10']);
      expect(s.spanDays, 28);
    });

    test('year has real month letters ending with this month', () {
      final s = _series(TrendPeriod.year, _history([_walk(16, 700)], today: 50));
      expect(s.labels.join(), 'JFMAMJJASOND');
      expect(s.values.sublist(10), [700, 50]);
      expect(s.spanDays, 350);
      expect(s.activeDays, 2);
    });

    test('month and year changes need the earlier period in full', () {
      expect(_series(TrendPeriod.month, _history(_steady(54), today: 8000)).change, isNull);
      expect(_series(TrendPeriod.month, _history(_steady(55), today: 8000)).change, 0);
      expect(_series(TrendPeriod.year, _history(_steady(178), today: 8000)).change, isNull);
      expect(_series(TrendPeriod.year, _history(_steady(179), today: 8000)).change, 0);
    });

    test('empty history gives zeros and no comparison', () {
      for (final p in TrendPeriod.values) {
        final s = _series(p, _history([]));
        expect((s.total, s.dailyAverage, s.goalDays, s.change), (0, 0, 0, null), reason: p.name);
      }
    });
  });

  group('comparisons', () {
    test('today is compared with yesterday up to the last full hour', () {
      final h = _history([_walk(1, 1000), _walk(1, 5000, hour: 18)]);
      expect(changeSinceYesterday(h, _hoursWith({10: 1500, 15: 400})), 0.5);
    });

    test('no day comparison when yesterday was nearly empty', () {
      expect(changeSinceYesterday(_history([_walk(1, 40)]), _hoursWith({10: 900})), isNull);
    });

    test('no week comparison when last week began halfway', () {
      // Today is Wednesday: last Monday is 9 days ago.
      expect(weekChangeIfCovered(_history(_steady(8), today: 8000)), isNull);
      expect(weekChangeIfCovered(_history(_steady(9), today: 8000)), 0);
    });
  });

  test('bestDay finds the top day, latest on a tie, null when empty', () {
    expect(bestDay(_history([])), isNull);
    expect(bestDay(_history([_walk(5, 900), _walk(3, 900), _walk(2, 100)])), (DateTime.utc(2026, 12, 13), 900));
  });

  test('HourPattern reports a peak only when one stands out', () {
    expect(HourPattern.of(_history([])).peakHour, isNull);
    final flat = _history([for (var h = 0; h < 24; h++) _walk(1, 100, hour: h)]);
    expect(HourPattern.of(flat).peakHour, isNull);
    final evening = HourPattern.of(_history([_walk(1, 300), _walk(2, 700, hour: 18), _walk(40, 9000, hour: 3)]));
    expect(evening.peakHour, 18);
    expect(evening.peakShare, 0.7);
  });

  test('hourRangeLabel', () {
    expect([0, 11, 12, 17, 23].map(hourRangeLabel), ['12–1 AM', '11 AM–12 PM', '12–1 PM', '5–6 PM', '11 PM–12 AM']);
  });

  test('goalDaysThisMonth counts from the first of the month', () {
    final h = _history([_walk(15, 8000), _walk(16, 8000), _walk(3, 7999)], today: 8001);
    expect(goalDaysThisMonth(h, 8000), (2, 16));
  });

  test('dailyKcal follows weight and adds only workout energy beyond steps', () {
    expect(walkingKcal(10000, 70), 400);
    expect(walkingKcal(10000, 35), 200);
    final days = weekDaysOf(_now);
    expect(days.first, DateTime.utc(2026, 12, 14));
    expect(
      dailyKcal(
        days: days,
        steps: const [1000, 0, 2000, 0, 0, 0, 0],
        workouts: [_workout(1, steps: 0, kcal: 250), _workout(0, steps: 2000, kcal: 60), _workout(9, steps: 0, kcal: 99)],
        weightKg: 70,
      ),
      [40, 250, 80, 0, 0, 0, 0],
    );
  });

  test('averageOfActive and nextStreakMilestone', () {
    expect(averageOfActive([0, 10, 20, 0]), 15);
    expect(averageOfActive([0, 0]), 0);
    expect([0, 3, 12, 99, 100, 230].map(nextStreakMilestone), [3, 7, 14, 100, 200, 300]);
  });

  group('views at 360x640', () {
    GoogleFonts.config.allowRuntimeFetching = false;

    /// Google Fonts can't load offline in tests; those errors are expected.
    void expectNoLayoutErrors(WidgetTester tester) {
      Object? e;
      while ((e = tester.takeException()) != null) {
        if (!'$e'.contains('google_fonts') && !'$e'.contains('GoogleFonts')) fail('Unexpected exception: $e');
      }
    }

    Future<void> pump(WidgetTester tester, Widget view, StepHistory history, ActivitySnapshot a, bool dark) async {
      tester.view.physicalSize = const Size(360, 640) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          activityProvider.overrideWithBuild((_, _) => a),
          stepHistoryProvider.overrideWith((_) async => history),
          recentWorkoutsProvider.overrideWith((_) async => const []),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [dark ? AeroPalette.dark : AeroPalette.light]),
          home: Scaffold(body: view),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expectNoLayoutErrors(tester);
    }

    Future<void> scrollThrough(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
        await tester.pump(const Duration(milliseconds: 400));
        expectNoLayoutErrors(tester);
      }
    }

    final empty = ActivitySnapshot.empty(10000);
    final big = empty.copyWith(
      steps: 23456,
      distanceKm: 16.9,
      kcal: 1938,
      cadenceSpm: 118,
      streakDays: 365,
      hourlySteps: _hoursWith({7: 20000, 14: 3456}),
    );
    final bigHistory = _history([for (var d = 1; d < 400; d++) _walk(d, 18000 + d * 13 % 4000, hour: 7 + d % 12)], today: 23456);

    for (final dark in [false, true]) {
      final mode = dark ? 'dark' : 'light';

      testWidgets('new user sees the empty state and no figures ($mode)', (tester) async {
        for (final view in const [TrendsAnalyticsView(), AnalysisCaloriesView()]) {
          await pump(tester, view, _history([], today: 0), empty, dark);
          expect(find.text('Your chart starts with your first steps'), findsOneWidget);
          expect(find.textContaining('%', findRichText: true), findsNothing);
          await scrollThrough(tester);
        }
      });

      testWidgets('first day: no comparison is shown ($mode)', (tester) async {
        final a = empty.copyWith(steps: 1200, kcal: 48, distanceKm: 0.9, hourlySteps: _hoursWith({9: 1200}));
        final h = _history([_walk(0, 1200)], today: 1200);
        await pump(tester, const AnalysisCaloriesView(), h, a, dark);
        expect(find.textContaining('%', findRichText: true), findsNothing);
        await scrollThrough(tester);
        await pump(tester, const TrendsAnalyticsView(), h, a, dark);
        for (final p in ['Day', 'Week', 'Month', 'Year']) {
          await tester.tap(find.text(p));
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.textContaining('%', findRichText: true), findsNothing, reason: p);
        }
        await scrollThrough(tester);
      });

      testWidgets('a year of large numbers fits ($mode)', (tester) async {
        await pump(tester, const TrendsAnalyticsView(), bigHistory, big, dark);
        for (final p in ['Day', 'Month', 'Year', 'Week']) {
          await tester.tap(find.text(p));
          await tester.pump(const Duration(milliseconds: 400));
          expectNoLayoutErrors(tester);
        }
        await scrollThrough(tester);
        await pump(tester, const AnalysisCaloriesView(), bigHistory, big, dark);
        await scrollThrough(tester);
      });
    }
  });
}
