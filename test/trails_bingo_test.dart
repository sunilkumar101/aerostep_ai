import 'package:aerostep_ai/app/shell_state.dart';
import 'package:aerostep_ai/core/data/aero_database.dart';
import 'package:aerostep_ai/core/pedometer/streak.dart';
import 'package:aerostep_ai/core/state/app_settings.dart';
import 'package:aerostep_ai/core/state/step_history.dart';
import 'package:aerostep_ai/core/workout/workout_session.dart';
import 'package:aerostep_ai/design_system/design_system.dart';
import 'package:aerostep_ai/features/squads/bingo.dart';
import 'package:aerostep_ai/features/squads/bingo_section.dart';
import 'package:aerostep_ai/features/squads/squads_view.dart';
import 'package:aerostep_ai/features/trails/trail_progress.dart';
import 'package:aerostep_ai/features/trails/virtual_trails_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ledger row at a UTC instant, in a zero-offset timezone.
LedgerEntry at(DateTime utc, int steps) => LedgerEntry(utc: utc, offsetMinutes: 0, steps: steps);

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  const stride = 1.0; // 1,000 steps = 1 km keeps the sums readable.
  final inca = trailById('inca')!;
  final fuji = trailById('fuji')!;
  final t0 = DateTime.utc(2026, 12, 10, 10, 7); // inside the 10:00 quarter hour
  StepHistory ledger(List<LedgerEntry> e, {DateTime? now}) =>
      StepHistory(entries: e, now: now ?? DateTime.utc(2026, 12, 16, 15));

  group('trails', () {
    test('a new user has no trail, no postcards and nothing to share', () {
      const s = TrailsState();
      final h = ledger([at(DateTime.utc(2026, 12, 1), 90000)]);
      for (final t in kTrails) {
        expect(s.kmOn(t, h, stride), 0);
        expect(s.postcardsOn(t, h, stride), 0);
        expect(s.matches(t, TrailFilter.started), isFalse);
        expect(s.matches(t, TrailFilter.finished), isFalse);
      }
      expect(trailShareText(state: s, history: h, strideM: stride, todaySteps: 5000), isNull);
    });

    test('starts at 0 and counts only later steps, even in the same quarter hour', () {
      final before = [at(DateTime.utc(2026, 12, 10, 9), 8000), at(DateTime.utc(2026, 12, 10, 10), 500)];
      final s = const TrailsState().start('inca', t0, ledger(before));
      expect(s.kmOn(inca, ledger(before), stride), 0);
      expect(trailPercent(inca, 0), 0);
      final later = ledger([before.first, at(DateTime.utc(2026, 12, 10, 10), 1700), at(DateTime.utc(2026, 12, 11), 800)]);
      expect(s.kmOn(inca, later, stride), closeTo(2.0, 1e-9)); // 1,200 + 800
    });

    test('distance is capped and completion keeps the day it happened', () {
      final s = const TrailsState().start('fuji', t0, ledger(const []));
      final short = ledger([at(DateTime.utc(2026, 12, 11, 9), 6799)]);
      expect(s.settle(short, stride), same(s));
      expect(trailPercent(fuji, s.kmOn(fuji, short, stride)), 99);

      final enough = ledger([
        at(DateTime.utc(2026, 12, 14, 9), 5000), // out of order on purpose
        at(DateTime.utc(2026, 12, 11, 9), 5000),
        at(DateTime.utc(2026, 12, 12, 9), 1800),
      ]);
      expect(s.kmOn(fuji, enough, stride), fuji.km);
      final done = s.settle(enough, stride);
      expect(done.active, isNull);
      expect(done.completed, {'fuji': '2026-12-12'});
      expect(done.postcardsOn(fuji, enough, stride), 4);
      expect(done.settle(enough, stride), same(done));
      expect(done.matches(fuji, TrailFilter.finished), isTrue);
    });

    test('postcards unlock at each quarter', () {
      expect(postcardsAt(inca, 0), 0);
      expect(postcardsAt(inca, 10.49), 0);
      expect(postcardsAt(inca, 10.5), 1);
      expect(postcardsAt(inca, 21), 2);
      expect(postcardsAt(inca, 41.9), 3);
      expect(postcardsAt(inca, 42), 4);
      expect(trailPercent(inca, 41.99), 99);
      expect(trailPercent(inca, 42), 100);
      expect(kTrails.every((t) => t.postcards.length == 4), isTrue);
    });

    test('switching pauses the old trail and resuming keeps its distance', () {
      var h = ledger(const []);
      var s = const TrailsState().start('inca', t0, h);
      h = ledger([at(DateTime.utc(2026, 12, 11, 9), 3000)]);
      s = s.start('fuji', DateTime.utc(2026, 12, 11, 12), h);
      h = ledger([at(DateTime.utc(2026, 12, 11, 9), 3000), at(DateTime.utc(2026, 12, 11, 13), 1000)]);
      expect(s.kmOn(inca, h, stride), 3);
      expect(s.kmOn(fuji, h, stride), 1);
      s = s.start('inca', DateTime.utc(2026, 12, 11, 14), h);
      expect(s.kmOn(inca, h, stride), 3);
      expect(s.kmOn(fuji, h, stride), 1);
      expect(s.active!.startedAt, t0);
    });

    test('saved state survives a restart and bad data is ignored', () {
      final s = const TrailsState(completed: {'amalfi': '2026-12-01'})
          .start('inca', t0, ledger(const []))
          .start('fuji', t0, ledger(const []));
      final back = TrailsState.decode(s.encode());
      expect(back.active!.trailId, 'fuji');
      expect(back.active!.since.toUtc(), t0);
      expect(back.paused.keys, ['inca']);
      expect(back.finishedOn('amalfi'), DateTime.utc(2026, 12, 1));
      expect(TrailsState.decode('not json').active, isNull);
    });

    test('share text states the real progress', () {
      final s = const TrailsState().start('inca', t0, ledger(const []));
      final h = ledger([at(DateTime.utc(2026, 12, 11, 9), 4200)]);
      final text = trailShareText(state: s, history: h, strideM: stride, todaySteps: 0)!;
      expect(text, contains('4.2 of about 42 km, 10% done'));
      expect(text, isNot(contains('Today')));
    });

    test('the free trail and the filters', () {
      expect(kTrails.where((t) => t.free).map((t) => t.id), ['inca']);
      List<String> ids(TrailFilter f) => kTrails.where((t) => const TrailsState().matches(t, f)).map((t) => t.id).toList();
      expect(ids(TrailFilter.all).length, kTrails.length);
      expect(ids(TrailFilter.short), ['fuji', 'amalfi']);
      expect(ids(TrailFilter.coastal), ['amalfi', 'great_ocean']);
    });
  });

  group('bingo', () {
    // Monday 14 to Sunday 20 December 2026.
    DateTime d(int day, [int hour = 10]) => DateTime.utc(2026, 12, day, hour);
    List<BingoTile> card(List<LedgerEntry> e, {DateTime? now, List<Workout> workouts = const [], int goal = 6000}) {
      final n = now ?? DateTime(2026, 12, 20, 21);
      return weeklyBingo(history: StepHistory(entries: e, now: n), now: n, goal: goal, strideM: 0.75, workouts: workouts);
    }

    Workout workout(DateTime start, int seconds) => Workout(
        id: 1, type: 'walk', startUtc: start.millisecondsSinceEpoch, offsetMinutes: 0, activeSeconds: seconds, steps: 0, kcal: 0);

    test('a new user has nothing done and no progress', () {
      final tiles = card(const []);
      expect(tiles.length, 9);
      expect(tiles.every((t) => !t.done && t.value == 0), isTrue);
      expect(completedLines(tiles), isEmpty);
    });

    test('step thresholds: one short is not done, exact is done', () {
      BingoTile tile(int i, List<LedgerEntry> e) => card(e)[i];
      expect(tile(0, [at(d(15, 11), 9999)]).done, isFalse);
      expect(tile(0, [at(d(15, 11), 10000)]).done, isTrue);
      expect(tile(0, [at(d(15, 12), 10000)]).done, isFalse); // noon is too late
      expect(tile(0, [at(d(15, 9), 5000), at(d(16, 9), 5000)]).done, isFalse); // two days do not add up
      expect(tile(1, [at(d(15), 3999)]).done, isFalse);
      expect(tile(1, [at(d(15), 3999)]).progressLabel, '2.9 km');
      expect(tile(1, [at(d(15), 4000)]).done, isTrue);
      expect(tile(6, [at(d(15, 17), 2000)]).done, isFalse);
      expect(tile(6, [at(d(15, 18), 2000)]).done, isTrue);
      expect(tile(8, [at(d(18), 12000)]).done, isFalse); // Friday
      expect(tile(8, [at(d(19), 11999)]).done, isFalse);
      expect(tile(8, [at(d(19), 12000)]).done, isTrue);
    });

    test('day counts', () {
      final tiles = card([
        for (final day in [14, 15, 16]) ...[at(d(day, 7), 500), at(d(day, 13), 1000), at(d(day, 15), 4500)],
        at(d(17, 8), 5000), // 8 AM is not early
        at(d(18, 7), 499),
      ]);
      expect(tiles[2].done, isTrue); // 6,000 on three days
      expect(tiles[3].done, isTrue);
      expect(tiles[7].done, isTrue);
      expect(tiles[5].progressLabel, '4/5 d');
      expect(tiles[5].done, isFalse);
    });

    test('workouts need 20 saved minutes in this week', () {
      expect(card(const [], workouts: [workout(d(15), 1199)])[4].done, isFalse);
      expect(card(const [], workouts: [workout(d(15), 1199)])[4].progressLabel, '19 min');
      expect(card(const [], workouts: [workout(d(15), 1200)])[4].done, isTrue);
      expect(card(const [], workouts: [workout(d(13), 3600)])[4].done, isFalse); // last Sunday
    });

    test('a new card starts on Monday', () {
      final busy = [for (var day = 14; day <= 20; day++) ...[at(d(day, 7), 12000), at(d(day, 13), 1000), at(d(day, 19), 2000)]];
      final sunday = card(busy, workouts: [workout(d(15), 1800)]);
      expect(sunday.every((t) => t.done), isTrue);
      expect(completedLines(sunday).length, 8);
      final monday = card(busy, now: DateTime(2026, 12, 21, 0, 5), workouts: [workout(d(15), 1800)]);
      expect(monday.every((t) => t.value == 0), isTrue);
      expect(monday[8].opensSaturday, isTrue);
      expect(card(busy, now: DateTime(2026, 12, 19, 8))[8].opensSaturday, isFalse);
    });

    test('today uses the live hours, which respect a reset', () {
      final now = DateTime(2026, 12, 16, 15);
      final h = StepHistory(entries: [at(d(16, 9), 12000)], now: now, todaySteps: 0);
      final tiles = weeklyBingo(history: h, now: now, goal: 6000, strideM: 0.75, todayHours: List.filled(24, 0));
      expect(tiles.every((t) => t.value == 0), isTrue);
    });

    test('each line is celebrated once per week', () {
      final week = bingoWeekStart(DateTime(2026, 12, 16));
      final row = [bingoLines.first];
      expect(uncelebrated(row, null, week), row);
      final saved = encodeCelebrated(row, week);
      expect(uncelebrated(row, saved, week), isEmpty);
      expect(uncelebrated(bingoLines.take(2).toList(), saved, week).single.$1, 'Row 2');
      expect(uncelebrated(row, saved, week.add(const Duration(days: 7))), row);
    });
  });

  group('screens', () {
    Future<ProviderContainer> pump(
      WidgetTester tester,
      Widget view, {
      required bool dark,
      List<LedgerEntry> entries = const [],
      int today = 0,
    }) async {
      tester.view.physicalSize = const Size(360, 640) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        stepHistoryProvider.overrideWith((ref) async => StepHistory(entries: entries, now: DateTime.now(), todaySteps: today)),
        recentWorkoutsProvider.overrideWith((ref) async => const []),
      ]);
      addTearDown(c.dispose);
      c.read(dockIndexProvider.notifier).set(3);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: dark ? AeroTheme.dark() : AeroTheme.light(),
          home: Scaffold(body: view),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      return c;
    }

    void expectClean(WidgetTester tester) {
      Object? e;
      while ((e = tester.takeException()) != null) {
        if (!'$e'.contains('GoogleFonts') && !'$e'.contains('google_fonts') && !'$e'.contains('allowRuntimeFetching')) {
          fail('$e');
        }
      }
    }

    for (final dark in [false, true]) {
      testWidgets('new user chooses a trail, then sees 0% (dark: $dark)', (tester) async {
        final c = await pump(tester, const VirtualTrailsView(), dark: dark);
        expectClean(tester);
        expect(find.text('Choose a trail to start'), findsOneWidget);
        expect(find.textContaining('% DONE'), findsNothing);
        await tester.tap(find.text('Start the Inca Trail, free'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(c.read(trailsProvider).active?.trailId, 'inca');
        expect(find.text('0% DONE'), findsOneWidget);
        expect(c.read(sharedPrefsProvider).getString(TrailsNotifier.prefsKey), contains('inca'));
        for (var i = 0; i < 8; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
          await tester.pump(const Duration(milliseconds: 300));
          expectClean(tester);
        }
        await tester.pump(const Duration(seconds: 5));
      });

      testWidgets('bingo tiles explain themselves and do not tick on tap (dark: $dark)', (tester) async {
        await pump(tester, const SquadsView(), dark: dark);
        await tester.scrollUntilVisible(find.textContaining('Fill a row'), 200, scrollable: find.byType(Scrollable).first);
        await tester.pump();
        expectClean(tester);
        expect(find.text('0 / 9 done'), findsOneWidget);
        await tester.tap(find.text('20 min workout'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expectClean(tester);
        expect(find.textContaining('Finish and save one workout'), findsOneWidget);
        expect(find.text('No saved workout this week yet.'), findsOneWidget);
        expect(find.text('0 / 9 done'), findsOneWidget);
      });
    }

    testWidgets('a filled line is celebrated once, with no reward claim', (tester) async {
      // Column 3 (goal, 5,000 on 5 days, weekend) is filled on this Sunday.
      final sunday = DateTime(2026, 12, 20, 21);
      final entries = [for (var day = 14; day <= 20; day++) at(DateTime.utc(2026, 12, day, 15), 12000)];
      final view = SingleChildScrollView(child: BingoSection(now: sunday));
      final c = await pump(tester, view, dark: false, entries: entries);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('BINGO!'), findsOneWidget);
      expect(find.text('Bingo! Column 3 is complete.'), findsOneWidget);
      expect(c.read(sharedPrefsProvider).getString('bingo_celebrated'), '2026-12-14|Column 3');
      expect(find.textContaining('CLAIM'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('BINGO!'), findsNothing);
      expectClean(tester);
    });
  });
}
