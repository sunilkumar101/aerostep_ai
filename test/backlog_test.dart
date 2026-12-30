import 'package:aerostep_ai/core/data/aero_database.dart';
import 'package:aerostep_ai/core/pedometer/backlog.dart';
import 'package:aerostep_ai/core/pedometer/health_dedup.dart';
import 'package:aerostep_ai/core/pedometer/step_engine.dart';
import 'package:aerostep_ai/core/pedometer/step_recorder.dart';
import 'package:aerostep_ai/core/pedometer/streak.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

int sum(Iterable<(DateTime, int)> parts) => parts.fold(0, (a, p) => a + p.$2);
Map<int, int> byDay(Iterable<(DateTime, int)> parts) {
  final out = <int, int>{};
  for (final p in parts) {
    final d = p.$1.toLocal().day;
    out[d] = (out[d] ?? 0) + p.$2;
  }
  return out;
}

class FakeRecorder extends StepRecorder {
  FakeRecorder({this.samples, this.since, this.boot});
  final List<StepSample>? samples;
  final DateTime? since;
  final int? boot;

  @override
  Future<bool> subscribe() async => true;
  @override
  Future<int?> bootCount() async => boot;
  @override
  Future<DateTime?> recordedSince() async => since;
  @override
  Future<List<StepSample>?> read(DateTime from, DateTime to) async => samples;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Local times: "today" is the day the user sees.
  final from = DateTime(2026, 11, 15, 21);
  final to = DateTime(2026, 11, 17, 20);
  StepSample walk(DateTime at, int steps) => StepSample(at, at.add(const Duration(minutes: 10)), steps);

  group('Two days closed, with recorded steps', () {
    final recorded = [
      walk(DateTime(2026, 11, 16, 8), 3000),
      walk(DateTime(2026, 11, 16, 18), 5000),
      walk(DateTime(2026, 11, 17, 9), 200),
    ];

    test('every step lands on the day it was walked', () {
      final parts = placeBacklog(8200, from, to, recorded: recorded, recordedSince: from);
      expect(byDay(parts), {16: 8000, 17: 200});
    });

    test('the recorder being slightly off keeps the sensor total', () {
      final parts = placeBacklog(8100, from, to, recorded: recorded, recordedSince: from);
      expect(sum(parts), 8100);
      expect(byDay(parts)[17], closeTo(200, 5));
    });

    test('a walk that is not recorded yet counts as the last minutes', () {
      final parts = placeBacklog(8200 + 900, from, to, recorded: recorded, recordedSince: from);
      expect(byDay(parts), {16: 8000, 17: 1100});
      final late = parts.where((p) => p.$1.isAfter(to.subtract(recorderLag)));
      expect(sum(late), 900);
    });

    test('steps from before recording started go to that time', () {
      final since = DateTime(2026, 11, 16, 22);
      final parts = placeBacklog(8200, from, to, recorded: [recorded.last], recordedSince: since);
      expect(byDay(parts)[17], 200);
      expect(sum(parts), 8200);
    });

    test('steps outside the gap are ignored', () {
      final before = walk(from.subtract(const Duration(hours: 2)), 4000);
      final parts = placeBacklog(8200, from, to, recorded: [before, ...recorded], recordedSince: from);
      expect(byDay(parts), {16: 8000, 17: 200});
    });
  });

  group('Without a recording', () {
    test('short gap stays in one slice', () {
      final end = DateTime(2026, 11, 17, 10, 10);
      expect(spreadBacklog(500, end.subtract(const Duration(minutes: 10)), end), [(end, 500)]);
    });

    test('daytime gap is split evenly and sums exactly', () {
      final parts = spreadBacklog(1001, DateTime(2026, 11, 17, 8), DateTime(2026, 11, 17, 10));
      expect(parts.length, 8);
      expect(sum(parts), 1001);
      expect(parts.every((p) => p.$2 >= 125 && p.$2 <= 126), isTrue);
    });

    test('a gap inside the night still credits both days', () {
      final parts = spreadBacklog(4000, DateTime(2026, 11, 16, 23), DateTime(2026, 11, 17, 1));
      expect(byDay(parts), {16: 2000, 17: 2000});
    });

    test('hardly any steps while the user slept', () {
      final parts = spreadBacklog(5000, DateTime(2026, 11, 16, 21), DateTime(2026, 11, 17, 9));
      final night = parts.where((p) => p.$1.toLocal().hour < 7 || p.$1.toLocal().hour >= 23);
      expect(sum(parts), 5000);
      expect(sum(night), lessThan(250));
    });
  });

  group('Engine', () {
    Future<Map<String, int>> open({
      required int lastRaw,
      required int raw,
      required Duration closedFor,
      required FakeRecorder recorder,
      int? savedBoot,
    }) async {
      final last = DateTime.now().subtract(closedFor);
      SharedPreferences.setMockInitialValues({
        'engine_last_raw_steps': lastRaw,
        'engine_last_raw_at_ms': last.millisecondsSinceEpoch,
        'engine_boot_count': ?savedBoot,
      });
      final db = AeroDatabase(NativeDatabase.memory());
      final e = StepEngine(
        db: db,
        prefs: await SharedPreferences.getInstance(),
        onChanged: (_) {},
        recorder: recorder,
        counter: () => Stream.value((raw, DateTime.now())),
      );
      await e.start();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await e.stop();
      final totals = dailyTotals(await db.entriesSince(last.subtract(const Duration(days: 2))));
      await db.close();
      return totals;
    }

    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 12);

    test('opening after two days does not show old steps as today', () async {
      final totals = await open(
        lastRaw: 1000,
        raw: 9000,
        closedFor: const Duration(hours: 50),
        recorder: FakeRecorder(
          samples: [walk(yesterday, 8000)],
          since: now.subtract(const Duration(days: 9)),
          boot: 5,
        ),
        savedBoot: 5,
      );
      expect(totals, {dayKey(yesterday): 8000});
    });

    test('a restart is noticed even when the counter is already higher', () async {
      final totals = await open(
        lastRaw: 1000,
        raw: 1500,
        closedFor: const Duration(hours: 50),
        recorder: FakeRecorder(boot: 6),
        savedBoot: 5,
      );
      expect(totals.values.fold<int>(0, (a, b) => a + b), 1500);
    });

    test('steps walked before a restart come back from the recording', () async {
      final totals = await open(
        lastRaw: 7000,
        raw: 40,
        closedFor: const Duration(hours: 50),
        recorder: FakeRecorder(
          samples: [walk(yesterday, 6000)],
          since: now.subtract(const Duration(days: 9)),
          boot: 6,
        ),
        savedBoot: 5,
      );
      expect(totals, {dayKey(yesterday): 6000});
    });
  });
}
