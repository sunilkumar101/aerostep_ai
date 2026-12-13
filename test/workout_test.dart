import 'package:aerostep_ai/core/data/aero_database.dart';
import 'package:aerostep_ai/core/data/database_provider.dart';
import 'package:aerostep_ai/core/pedometer/cadence_gate.dart';
import 'package:aerostep_ai/core/pedometer/pedometer_controller.dart';
import 'package:aerostep_ai/core/pedometer/snapshot_builder.dart';
import 'package:aerostep_ai/core/state/app_settings.dart';
import 'package:aerostep_ai/core/workout/workout_session.dart';
import 'package:aerostep_ai/core/workout/workout_type.dart';
import 'package:aerostep_ai/features/home/activity_tracker_view.dart';
import 'package:aerostep_ai/features/home/workout_cards.dart';
import 'package:aerostep_ai/features/live_walk/finish_sheet.dart';
import 'package:aerostep_ai/features/live_walk/workout_pickers.dart';
import 'package:aerostep_ai/core/state/activity_state.dart';
import 'package:aerostep_ai/design_system/design_system.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(ProviderContainer, AeroDatabase)> setUpApp([Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final db = AeroDatabase(NativeDatabase.memory());
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    databaseProvider.overrideWithValue(db),
  ]);
  addTearDown(() async {
    c.dispose();
    await db.close();
  });
  return (c, db);
}

Future<int> todaySteps(AeroDatabase db) => rawTodaySteps(db);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Calories (2024 Compendium METs)', () {
    test('brisk treadmill walk: 6 km/h, 70 kg, 1 h is 4.8 MET', () {
      final met = WorkoutType.treadmill.met(speedKmh: 6, effort: Effort.moderate);
      expect(met, closeTo(4.8, 0.01));
      expect(kcalFor(met, 70, const Duration(hours: 1)), 336);
    });

    test('machines follow the chosen effort, not speed', () {
      expect(WorkoutType.elliptical.met(speedKmh: 0, effort: Effort.hard), 9.0);
      expect(WorkoutType.cycling.met(speedKmh: 0, effort: Effort.light), 4.0);
    });

    test('faster walking always burns more', () {
      var last = 0.0;
      for (var v = 1.0; v <= 14; v += 0.5) {
        final m = WorkoutType.run.met(speedKmh: v, effort: Effort.moderate);
        expect(m, greaterThanOrEqualTo(last));
        last = m;
      }
    });
  });

  group('Session steps', () {
    final t0 = DateTime(2026, 12, 13, 10);
    test('steps taken before the start are not added to the workout', () {
      // First reading 2 s after start carries 900 older steps.
      expect(stepsInSegment(900, t0.add(const Duration(seconds: 2)), t0), lessThanOrEqualTo(11));
      expect(stepsInSegment(130, t0.add(const Duration(minutes: 1)), t0), 130);
      expect(stepsInSegment(5, t0, t0.add(const Duration(seconds: 1))), 0);
    });

    test('before-ride steps in a late reading are kept, pedalling is not', () {
      final gate = CadenceGate()..setMode(GateMode.cycling, t0.add(const Duration(minutes: 10)));
      expect(gate.acceptBacklog(1000, const Duration(minutes: 20), t0.add(const Duration(minutes: 20))), 500);
      expect(gate.acceptBacklog(800, const Duration(minutes: 8), t0.add(const Duration(minutes: 30))), 0);
    });
  });

  test('treadmill workout: counted, corrected by the machine, stride learned', () async {
    final (c, db) = await setUpApp({
      'active_workout': WorkoutSession(
        type: WorkoutType.treadmill,
        effort: Effort.moderate,
        startedAt: DateTime.now().subtract(const Duration(minutes: 1)),
        accumulated: const Duration(minutes: 30),
        runningSince: null,
        steps: 0,
      ).encode(),
    });
    final n = c.read(workoutSessionProvider.notifier);
    n.togglePause(); // resume the restored workout
    final s = c.read(workoutSessionProvider)!;
    expect(s.paused, isFalse);
    expect(s.elapsed(), greaterThanOrEqualTo(const Duration(minutes: 30)));

    // The engine credits 2 steps a second later.
    c.read(pedometerControllerProvider).onSteps!(2, DateTime.now().add(const Duration(seconds: 1)));
    expect(c.read(workoutSessionProvider)!.steps, 2);
    await db.addPhoneSteps(DateTime.now(), 2);

    await n.finish(displaySteps: 3500, displayKm: 2.8);
    expect(c.read(workoutSessionProvider), isNull);
    expect(await todaySteps(db), inInclusiveRange(3490, 3500));
    final w = (await db.workoutsSince(DateTime.now().subtract(const Duration(days: 1)))).single;
    expect((w.type, w.steps, w.distanceKm), ('treadmill', 3500, 2.8));
    expect(w.kcal, greaterThan(100));
    expect(n.strideFor(WorkoutType.treadmill), closeTo(0.8, 0.001));
    expect(n.strideFor(WorkoutType.walk), closeTo(0.72, 0.001));
  });

  test('machine shows fewer steps: the extra ones are removed', () async {
    final (c, db) = await setUpApp();
    final n = c.read(workoutSessionProvider.notifier)..start(WorkoutType.elliptical);
    final at = DateTime.now().add(const Duration(minutes: 10));
    c.read(pedometerControllerProvider).onSteps!(1200, at);
    await db.addPhoneSteps(DateTime.now(), 1200);
    await n.finish(displaySteps: 1000);
    expect(await todaySteps(db), 1000);
  });

  test('cycling adds calories and minutes to the day but no steps', () async {
    final (c, db) = await setUpApp();
    final n = c.read(workoutSessionProvider.notifier)..start(WorkoutType.cycling);
    c.read(pedometerControllerProvider).onSteps!(400, DateTime.now().add(const Duration(minutes: 5)));
    expect(c.read(workoutSessionProvider)!.steps, 0);
    n.discard();
    await db.addWorkout(WorkoutsCompanion.insert(
      type: 'cycling',
      startUtc: DateTime.now().toUtc().millisecondsSinceEpoch,
      offsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
      activeSeconds: 1800,
      steps: 0,
      kcal: 210,
    ));
    final snap = await SnapshotBuilder(db).build(
      goal: 10000,
      strideM: 0.72,
      weightKg: 70,
      cadenceSpm: 0,
      vehicle: false,
      shieldsAvailable: 0,
    );
    expect((snap.steps, snap.kcal, snap.activeMinutes), (0, 210, 30));
  });

  test('water logged after midnight does not include yesterday', () async {
    final (c, db) = await setUpApp({'hydration_day': '2020-1-1', 'hydration_ml': 1750});
    final n = c.read(hydrationProvider.notifier);
    expect(c.read(hydrationProvider).ml, 0);
    n.add(250);
    expect(c.read(hydrationProvider).ml, 250);
    // Same running app, next day: only the stored day tells them apart.
    await c.read(sharedPrefsProvider).setString('hydration_day', '2020-1-2');
    n.add(250);
    expect(c.read(hydrationProvider).ml, 250);
    expect(await db.select(db.hydrationLogs).get(), hasLength(2));
  });

  test('a best hour is named only when it stands out', () {
    expect(clearPeak(List.filled(24, 0)), isNull);
    expect(clearPeak([for (var h = 0; h < 24; h++) h < 10 ? 69 : 0]), isNull); // spread overnight
    expect(clearPeak([for (var h = 0; h < 24; h++) h == 18 ? 2400 : 300]), 2400);
  });

  test('weight changes calories; silly values are ignored', () async {
    final (c, _) = await setUpApp();
    final n = c.read(userProfileProvider.notifier);
    expect((n.hasWeight, c.read(userProfileProvider).weightKg), (false, 70));
    n.setWeight(5);
    expect(n.hasWeight, isFalse);
    n.setWeight(84);
    expect((n.hasWeight, c.read(userProfileProvider).weightKg), (true, 84));
  });

  test('held steps are counted only when the user says so', () async {
    final today = DateTime.now();
    final key =
        '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    for (final count in [true, false]) {
      final (c, db) = await setUpApp({'held_steps_day': key, 'held_steps': 640});
      final p = c.read(pedometerControllerProvider);
      expect(p.heldSteps, 640);
      await p.resolveHeld(count: count);
      expect(p.heldSteps, 0);
      expect(await todaySteps(db), count ? 640 : 0);
    }
  });

  test('version 1 databases gain the workouts table and keep their steps', () async {
    final raw = NativeDatabase.memory(setup: (d) {
      d.execute('CREATE TABLE step_buckets (bucket_start_utc INTEGER NOT NULL PRIMARY KEY, '
          'phone_steps INTEGER NOT NULL DEFAULT 0, health_steps INTEGER NOT NULL DEFAULT 0, offset_minutes INTEGER NOT NULL)');
      d.execute('CREATE TABLE hydration_logs (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
          'at_utc INTEGER NOT NULL, offset_minutes INTEGER NOT NULL, ml INTEGER NOT NULL)');
      d.execute('CREATE TABLE shielded_days (day TEXT NOT NULL PRIMARY KEY)');
      d.execute('INSERT INTO step_buckets VALUES (${DateTime.now().toUtc().millisecondsSinceEpoch}, 777, 0, 300)');
      d.execute('PRAGMA user_version = 1');
    });
    final db = AeroDatabase(raw);
    addTearDown(db.close);
    expect(await db.workoutsSince(DateTime(2020)), isEmpty);
    final e = await db.entriesSince(DateTime.now().subtract(const Duration(days: 1)));
    expect(e.single.steps, 777);
  });

  for (final brightness in Brightness.values) {
    testWidgets('workout widgets fit 360 px (${brightness.name})', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      Widget app(Widget child) => ProviderScope(
            overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
            child: MaterialApp(
              theme: brightness == Brightness.light ? AeroTheme.light() : AeroTheme.dark(),
              home: Scaffold(body: SingleChildScrollView(child: child)),
            ),
          );
      for (final t in WorkoutType.values) {
        await tester.pumpWidget(app(Column(children: [
          WorkoutTypePicker(selected: t, onChanged: (_) {}),
          WorkoutTip(t.tip),
          EffortPicker(selected: Effort.hard, onChanged: (_) {}),
          StartWorkoutSheet(type: t, onStart: () {}),
          FinishSheet(type: t, duration: '1:02:09', distanceKm: 12.34, steps: 12345, kcal: 1234, pace: '5:14'),
        ])));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: t.label);
      }
      await tester.pumpWidget(app(const Column(children: [HeldStepsCard(), WorkoutCard()])));
      await tester.pump();
      expect(find.text('Elliptical'), findsOneWidget);
      expect(find.textContaining('waiting for you'), findsNothing);
      final c = ProviderScope.containerOf(tester.element(find.byType(HeldStepsCard)));
      c.read(activityProvider.notifier).publish(ActivitySnapshot.empty(10000).copyWith(heldSteps: 1240));
      await tester.pump();
      expect(find.text('1,240 steps are waiting for you'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
