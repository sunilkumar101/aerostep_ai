// The coach may only state figures that come from real data.
import 'package:aerostep_ai/core/data/aero_database.dart';
import 'package:aerostep_ai/core/state/activity_state.dart';
import 'package:aerostep_ai/core/state/app_settings.dart';
import 'package:aerostep_ai/core/workout/workout_session.dart';
import 'package:aerostep_ai/core/workout/workout_type.dart';
import 'package:aerostep_ai/design_system/design_system.dart';
import 'package:aerostep_ai/features/coach/ai_coach_hub_screen.dart';
import 'package:aerostep_ai/features/coach/coach_brain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedActivity extends ActivityNotifier {
  _FixedActivity(this.snapshot);
  final ActivitySnapshot snapshot;

  @override
  ActivitySnapshot build() => snapshot;
}

Workout _workout(WorkoutType type, {required int steps, required int seconds}) => Workout(
      id: 0,
      type: type.name,
      startUtc: 0,
      offsetMinutes: 0,
      activeSeconds: seconds,
      steps: steps,
      kcal: 0,
    );

/// Google Fonts cannot load offline in tests; anything else is a failure.
void noLayoutErrors(WidgetTester tester) {
  Object? e;
  while ((e = tester.takeException()) != null) {
    if (!e.toString().toLowerCase().contains(RegExp('google_?fonts|allowruntimefetching'))) fail('$e');
  }
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  final idle = ActivitySnapshot.empty(8000).copyWith(
    steps: 5000,
    distanceKm: 3.6,
    activeMinutes: 50,
    kcal: 211,
    streakDays: 3,
    weeklySteps: const [6000, 7000, 5000, 0, 0, 0, 0],
  );
  final walking = idle.copyWith(cadenceSpm: 107);
  const water = HydrationState(750, 2500);
  final workouts = [
    _workout(WorkoutType.walk, steps: 1000, seconds: 600),
    _workout(WorkoutType.walk, steps: 3600, seconds: 1800),
    _workout(WorkoutType.run, steps: 1600, seconds: 600),
    _workout(WorkoutType.walk, steps: 90, seconds: 20), // false start
    _workout(WorkoutType.elliptical, steps: 5000, seconds: 600),
    _workout(WorkoutType.cycling, steps: 0, seconds: 600),
  ];

  // Words that can only come from a reading the phone cannot take.
  final invented = RegExp(
    r'scan|forefoot|pronat|deg/s|% heel|rearward|shear|telemetry|neural|gyro|accuracy|sodium|isotonic|'
    r'oxidation|fat-burn|deficit|metabolic|level 4|macro|1,420|2,100|164|live sync',
    caseSensitive: false,
  );

  test('average cadence is steps per active minute, per workout type', () {
    expect(averageCadences(workouts), [
      (type: WorkoutType.walk, spm: 115, workouts: 2), // 4,600 steps in 40 min
      (type: WorkoutType.run, spm: 160, workouts: 1),
    ]);
    expect(averageCadences(const []), isEmpty);
  });

  test('no answer contains an invented reading', () {
    const questions = [
      '', 'hello', 'how many steps left', 'water', 'cadence', 'am I tired', 'how is my gait', 'stride angle',
      'is my heel strike bad', 'knee pain', 'calories', 'what should I eat', 'streak', 'distance', 'this week', 'xyz',
    ];
    for (final q in questions) {
      for (final a in [idle, walking, ActivitySnapshot.empty(8000), idle.copyWith(steps: 9000)]) {
        for (final shields in [0, 2]) {
          final r = coachReply(q, a, water, shields: shields, workouts: workouts);
          expect(r, isNot(matches(invented)), reason: '$q -> $r');
        }
      }
    }
  });

  test('gait answers say a phone cannot see the foot and give the real cadence', () {
    final live = coachReply('how is my stride angle', walking, water, workouts: workouts);
    expect(live, contains('cannot measure how your foot lands'));
    expect(live, contains('General tips'));
    expect(live, contains('107 steps per minute'));

    final recent = coachReply('gait', idle, water, workouts: workouts);
    expect(recent, contains('115 for walk, 160 for run'));

    final none = coachReply('gait', idle, water);
    expect(none, isNot(contains('per minute')));
    expect(none, contains('General tips'));
  });

  test('figures match the snapshot', () {
    final steps = coachReply('steps left', idle, water);
    expect(steps, contains('3,000 steps away from your 8k goal (63% done)'));
    expect(steps, contains('about 28 minutes of brisk walking')); // 3000 / 110
    expect(steps, contains('roughly 120 kcal')); // 3000 x 0.04, as the ledger counts
    expect(coachReply('steps left', walking, water), contains('about 29 minutes at your current pace')); // 3000 / 107

    expect(coachReply('water', idle, water), contains('0.75 of 2.5 L. 7 more glasses'));
    expect(coachReply('how far', idle, water), contains('3.6 km'));
    expect(coachReply('steps this week', idle, water), contains('18,000 steps this week'));

    final food = coachReply('calories', idle, water);
    expect(food, contains('211 kcal'));
    expect(food, contains('does not know what you eat'));
  });

  test('cadence and shield answers', () {
    expect(coachReply('cadence', walking, water), contains('107 steps per minute right now'));
    expect(coachReply('cadence', idle, water, workouts: workouts), contains('115 for walk'));
    expect(coachReply('cadence', idle, water), contains('no saved walk'));

    expect(coachReply('rest day', idle, water, shields: 1), contains('1 Streak Shield.'));
    expect(coachReply('rest day', idle, water), contains('no Streak Shields right now'));
  });

  for (final dark in [false, true]) {
    for (final busy in [false, true]) {
      testWidgets('hub shows only real figures at 360x640 (dark: $dark, data: $busy)', (tester) async {
        tester.view.physicalSize = const Size(360, 640) * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            activityProvider.overrideWith(() => _FixedActivity(busy ? walking : ActivitySnapshot.empty(8000))),
            recentWorkoutsProvider.overrideWith((ref) async => busy ? workouts : const []),
          ],
          child: MaterialApp(theme: dark ? AeroTheme.dark() : AeroTheme.light(), home: const AiCoachHubScreen()),
        ));
        await tester.pump(const Duration(milliseconds: 300));
        noLayoutErrors(tester);

        // Scrolls the visible tab to its end and collects every text on it.
        Future<String> readTab() async {
          final seen = <String>{};
          for (var i = 0; i < 8; i++) {
            for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
              seen.add(t.text.toPlainText());
            }
            await tester.drag(find.byType(ListView).hitTestable(), const Offset(0, -250));
            await tester.pump(const Duration(milliseconds: 300));
            noLayoutErrors(tester);
          }
          return seen.join('\n');
        }

        final weight = await readTab();
        expect(weight, isNot(matches(invented)));
        expect(weight, contains('2 rest days available'));
        if (busy) {
          expect(weight, contains('211'));
          expect(weight, contains('5,000 / 8,000'));
        }

        await tester.tap(find.text('Cadence & Drills'));
        await tester.pump(const Duration(milliseconds: 300));
        final cadence = await readTab();
        expect(cadence, isNot(matches(invented)));
        expect(cadence, contains('General advice, not a reading of your walk'));
        expect(cadence, contains(busy ? '107' : 'Not walking'));
        if (busy) {
          expect(cadence, contains('115'));
          expect(cadence, contains('160'));
        } else {
          expect(cadence, contains('No data yet'));
        }
      });
    }
  }

  testWidgets('metronome plays, changes tempo and stops when the tab is left', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        recentWorkoutsProvider.overrideWith((ref) async => const []),
      ],
      child: MaterialApp(theme: AeroTheme.light(), home: const AiCoachHubScreen()),
    ));
    await tester.tap(find.text('Cadence & Drills'));
    await tester.pump(const Duration(milliseconds: 300));
    // 172 bpm x 0.72 m = 2.064 m/s.
    expect(find.textContaining('8:04 per km'), findsOneWidget);
    await tester.tap(find.byTooltip('Faster'));
    await tester.tap(find.byTooltip('Play metronome'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('174'), findsOneWidget);
    expect(find.text('Beat 2 / 4'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Beat 3 / 4'), findsOneWidget);
    // Scrolling the drill out of view must not silence it.
    tester.view.physicalSize = const Size(360, 480);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.drag(find.byType(ListView).hitTestable(), const Offset(0, -2000));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byTooltip('Pause metronome', skipOffstage: false), findsOneWidget);
    await tester.tap(find.text('Weight-Loss & Water'));
    await tester.pump();
    await tester.tap(find.text('Cadence & Drills'));
    await tester.pump();
    expect(find.byTooltip('Play metronome', skipOffstage: false), findsOneWidget);
    noLayoutErrors(tester);
  });
}
