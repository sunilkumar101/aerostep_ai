import 'package:aerostep_ai/core/data/aero_database.dart';
import 'package:aerostep_ai/core/data/backup.dart';
import 'package:aerostep_ai/core/data/database_provider.dart';
import 'package:aerostep_ai/core/notifications/reminders.dart';
import 'package:aerostep_ai/core/pedometer/cadence_gate.dart';
import 'package:aerostep_ai/core/pedometer/pedometer_controller.dart';
import 'package:aerostep_ai/core/pedometer/snapshot_builder.dart';
import 'package:aerostep_ai/core/state/app_settings.dart';
import 'package:aerostep_ai/core/state/counting_pause.dart';
import 'package:aerostep_ai/design_system/design_system.dart';
import 'package:aerostep_ai/features/home/workout_cards.dart';
import 'package:aerostep_ai/features/settings/settings_screen.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AeroDatabase openDb() {
  final db = AeroDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  return db;
}

Future<SharedPreferences> prefsWith(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

Future<(ProviderContainer, AeroDatabase)> app([Map<String, Object> prefs = const {}]) async {
  final p = await prefsWith(prefs);
  final db = openDb();
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    databaseProvider.overrideWithValue(db),
  ]);
  addTearDown(c.dispose);
  return (c, db);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Backup', () {
    Future<String> sample() async {
      final db = openDb();
      final t = DateTime.utc(2026, 12, 10, 8);
      await db.addPhoneSteps(t, 1200);
      await db.addPhoneSteps(t.add(const Duration(days: 1)), 3400);
      await db.logHydration(250);
      await db.markShielded(['2026-12-09']);
      await db.addWorkout(WorkoutsCompanion.insert(
        type: 'treadmill',
        startUtc: t.millisecondsSinceEpoch,
        offsetMinutes: 300,
        activeSeconds: 1800,
        steps: 3300,
        distanceKm: const Value(2.5),
        kcal: 150,
      ));
      final p = await prefsWith({
        'profile_name': 'Ayesha',
        'weight_kg': 62.0,
        'step_goal': 8000,
        'squad_friends': ['{"a":1}'],
        'engine_last_raw_steps': 99999,
        'ai_consent_v2': true,
      });
      return Backup.export(db, p);
    }

    test('moves history and settings to a new phone, twice without doubling', () async {
      final file = await sample();
      final db = openDb();
      final p = await prefsWith({});
      for (var i = 0; i < 2; i++) {
        final r = await Backup.restore(db, p, file);
        expect((r.days, r.workouts), (2, i == 0 ? 1 : 0));
      }
      final entries = await db.entriesSince(DateTime.utc(2026));
      expect(entries.fold<int>(0, (a, e) => a + e.steps), 4600);
      expect(await db.select(db.hydrationLogs).get(), hasLength(1));
      expect(await db.loadShieldedDays(), {'2026-12-09'});
      final w = (await db.workoutsSince(DateTime.utc(2026))).single;
      expect((w.type, w.distanceKm, w.kcal), ('treadmill', 2.5, 150));
      expect(p.getString('profile_name'), 'Ayesha');
      expect(p.getDouble('weight_kg'), 62.0);
      expect(p.getInt('step_goal'), 8000);
      expect(p.getStringList('squad_friends'), ['{"a":1}']);
    });

    test("never carries over a phone's sensor reading or AI consent", () async {
      final file = await sample();
      expect(file, isNot(contains('engine_last_raw')));
      expect(file, isNot(contains('ai_consent')));
      final p = await prefsWith({});
      await Backup.restore(openDb(), p, file.replaceFirst('"settings":{', '"settings":{"engine_last_raw_steps":5,'));
      expect(p.getInt('engine_last_raw_steps'), isNull);
    });

    test('restoring keeps the larger count for the same time', () async {
      final file = await sample();
      final db = openDb();
      await db.addPhoneSteps(DateTime.utc(2026, 12, 10, 8), 5000);
      await Backup.restore(db, await prefsWith({}), file);
      final e = await db.entriesSince(DateTime.utc(2026));
      expect(e.map((x) => x.steps).toList()..sort(), [3400, 5000]);
    });

    test('a wrong or damaged file changes nothing', () async {
      final file = await sample();
      final db = openDb();
      final p = await prefsWith({});
      for (final bad in ['hello', '[]', '{"format":"other"}', file.replaceFirst('3400', '"x"')]) {
        await expectLater(Backup.restore(db, p, bad), throwsA(isA<BackupException>()));
      }
      expect(await db.entriesSince(DateTime.utc(2026)), isEmpty);
      expect(p.getString('profile_name'), isNull);
    });

    test('spreadsheet export has one row per day and workout', () async {
      final db = openDb();
      await Backup.restore(db, await prefsWith({}), await sample());
      final csv = await Backup.csv(db, strideM: 0.75, weightKg: 70);
      expect(csv.days, contains('date,steps,distance_km_estimate'));
      expect(csv.days, contains(',3400,2.55,136,'));
      expect(csv.workouts, contains('2026-12-10 13:00,treadmill,30.0,3300,2.50,150'));
    });

    test('only a moved installation forgets the sensor baseline', () {
      expect(isMovedInstall(savedInstallMs: null, installMs: 100, updateMs: 900), isFalse); // app update
      expect(isMovedInstall(savedInstallMs: null, installMs: 100, updateMs: 100), isTrue); // fresh, data restored
      expect(isMovedInstall(savedInstallMs: 100, installMs: 100, updateMs: 900), isFalse);
      expect(isMovedInstall(savedInstallMs: 100, installMs: 500, updateMs: 500), isTrue); // other phone
    });
  });

  group('Pause counting', () {
    final t0 = DateTime.utc(2026, 12, 13, 10);
    DateTime at(int min) => t0.add(Duration(minutes: min));

    test('steps reported late for the paused time are left out', () {
      final gate = CadenceGate()
        ..setMode(GateMode.off, at(10))
        ..setMode(GateMode.passive, at(20));
      // 40 minutes in one reading, 10 of them paused.
      expect(gate.acceptBacklog(4000, const Duration(minutes: 40), at(40)), 3000);
      expect(gate.acceptBacklog(1000, const Duration(minutes: 10), at(50)), 1000);
    });

    test('is remembered, shows on Home and does not stop a workout', () async {
      final (c, _) = await app();
      final n = c.read(countingPauseProvider.notifier);
      expect(c.read(countingPauseProvider), isNull);
      n.set(paused: true);
      expect(c.read(countingPauseProvider), isNotNull);
      expect(c.read(sharedPrefsProvider).getInt(PedometerController.pausedAtKey), isNotNull);
      n.set(paused: false);
      expect(c.read(countingPauseProvider), isNull);
      expect(c.read(sharedPrefsProvider).getInt(PedometerController.pausedAtKey), isNull);
      expect(c.read(sharedPrefsProvider).getInt('counting_pause_to'), isNotNull);
    });
  });

  test('steps can be added and removed, never below zero', () async {
    final (c, db) = await app();
    final p = c.read(pedometerControllerProvider);
    expect(await p.adjustSteps(1500), 1500);
    expect(await rawTodaySteps(db), 1500);
    expect(await p.adjustSteps(-400), -400);
    expect(await rawTodaySteps(db), 1100);
    expect(await p.adjustSteps(-9000), -1100);
    expect(await rawTodaySteps(db), 0);
    await p.adjustSteps(700, yesterday: true);
    expect(await rawTodaySteps(db), 0);
    expect((await db.entriesSince(DateTime.now().subtract(const Duration(days: 3)))).fold<int>(0, (a, e) => a + e.steps), 700);
  });

  group('Reminders', () {
    final noon = DateTime(2026, 12, 13, 12);
    test('are off by default', () => expect(planReminders(const ReminderSettings(), now: noon, goalReached: false), isEmpty));

    test('walk reminder waits until tomorrow once the goal is reached', () {
      const s = ReminderSettings(walk: true, walkMinute: 18 * 60 + 30);
      expect(planReminders(s, now: noon, goalReached: false).single.first, DateTime(2026, 12, 13, 18, 30));
      expect(planReminders(s, now: noon, goalReached: true).single.first, DateTime(2026, 12, 14, 18, 30));
      expect(planReminders(s, now: DateTime(2026, 12, 31, 20), goalReached: false).single.first, DateTime(2027, 1, 1, 18, 30));
    });

    test('water reminders use the next time of each slot', () {
      final plan = planReminders(const ReminderSettings(water: true), now: noon, goalReached: true);
      expect(plan.map((r) => (r.first.day, r.first.hour)), [(14, 11), (13, 14), (13, 17), (13, 20)]);
      expect(plan.map((r) => r.id).toSet(), hasLength(4));
    });
  });

  for (final b in Brightness.values) {
    testWidgets('settings fit 360 px (${b.name})', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await prefsWith({
        'remind_walk': true,
        'counting_paused_at': DateTime(2026, 12, 13, 9).millisecondsSinceEpoch,
        'profile_name': 'A very long name of thirty chr',
        'weight_kg': 82.0,
      });
      Widget wrap(Widget child) => ProviderScope(
            overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
            child: MaterialApp(theme: b == Brightness.light ? AeroTheme.light() : AeroTheme.dark(), home: child),
          );
      await tester.pumpWidget(wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Pause counting'), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Export to a spreadsheet'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(wrap(const Scaffold(body: CountingPausedCard())));
      await tester.pump();
      expect(find.text('Counting is paused'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
