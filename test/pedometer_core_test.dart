import 'dart:math' as math;

import 'package:aerostep_ai/core/pedometer/accel_cadence.dart';
import 'package:aerostep_ai/core/pedometer/cadence_gate.dart';
import 'package:aerostep_ai/core/pedometer/snapshot_builder.dart';
import 'package:aerostep_ai/core/pedometer/health_dedup.dart';
import 'package:aerostep_ai/core/pedometer/streak.dart';
import 'package:flutter_test/flutter_test.dart';

/// Feeds [count] single-step events spaced for [spm] into [gate]; returns committed total.
int walk(CadenceGate gate, DateTime start, {required double spm, required int count}) {
  final gapMs = (60000 / spm).round();
  var committed = 0;
  for (var i = 0; i < count; i++) {
    committed += gate.addSteps(1, start.add(Duration(milliseconds: gapMs * i))).committed;
  }
  return committed;
}

void main() {
  final t0 = DateTime.utc(2026, 11, 17, 8);

  group('Anti-shake cadence gate', () {
    test('real 50-step walk at 110 SPM is fully counted once validated', () {
      final gate = CadenceGate();
      final committed = walk(gate, t0, spm: 110, count: 50);
      expect(committed, 50);
      expect(gate.isWalking, isTrue);
      expect(gate.cadenceSpm, closeTo(110, 3));
    });

    test('short burst under 6 s (picking phone up) is never committed', () {
      final gate = CadenceGate();
      final committed = walk(gate, t0, spm: 120, count: 8); // ~3.5 s
      expect(committed, 0);
      final d = gate.tick(t0.add(const Duration(seconds: 20)));
      expect(d.rejected, 8);
      expect(gate.pendingSteps, 0);
    });

    test('15 s rapid hand shake (~360 SPM) is rejected', () {
      final gate = CadenceGate();
      final committed = walk(gate, t0, spm: 360, count: 90);
      expect(committed, 0);
    });

    test('shake detected by accelerometer veto even at plausible step rate', () {
      final gate = CadenceGate()..updateAccelCadence(400);
      expect(walk(gate, t0, spm: 120, count: 30), 0);
    });

    test('vehicle context drops pending and blocks steps', () {
      final gate = CadenceGate();
      walk(gate, t0, spm: 100, count: 5);
      final d = gate.updateContext(MotionContext.vehicle);
      expect(d.rejected, 5);
      expect(walk(gate, t0.add(const Duration(seconds: 5)), spm: 100, count: 40), 0);
      gate.updateContext(MotionContext.walking);
      expect(walk(gate, t0.add(const Duration(minutes: 2)), spm: 100, count: 40), 40);
    });

    test('too-slow bumps (30 SPM) never validate', () {
      final gate = CadenceGate(maxGap: const Duration(seconds: 5));
      expect(walk(gate, t0, spm: 30, count: 20), 0);
    });

    test('walking bout ends after a long pause and must re-validate', () {
      final gate = CadenceGate();
      expect(walk(gate, t0, spm: 110, count: 30), 30);
      final later = t0.add(const Duration(minutes: 1));
      expect(gate.addSteps(1, later).committed, 0);
      expect(gate.isWalking, isFalse);
    });

    test('hardware batch deltas (several steps per event) are handled', () {
      final gate = CadenceGate();
      var committed = 0;
      for (var i = 0; i < 10; i++) {
        committed += gate.addSteps(4, t0.add(Duration(seconds: 2 * i))).committed; // 120 SPM
      }
      expect(committed, 40);
    });
  });

  group('Screen-off backlog (batched step counter delivery)', () {
    test('5-minute locked walk delivered in one burst is credited', () {
      final gate = CadenceGate();
      expect(gate.acceptBacklog(520, const Duration(minutes: 5)), 520); // 104 SPM
    });

    test('impossible backlog (2,000 steps in 5 min) is rejected', () {
      expect(CadenceGate().acceptBacklog(2000, const Duration(minutes: 5)), 0);
    });

    test('backlog while in a vehicle is rejected', () {
      final gate = CadenceGate()..updateContext(MotionContext.vehicle);
      expect(gate.acceptBacklog(300, const Duration(minutes: 10)), 0);
    });

    test('burst over too short an interval is not treated as backlog', () {
      expect(CadenceGate().acceptBacklog(10, const Duration(seconds: 2)), 0);
    });
  });

  group('Cardio machines and cycling', () {
    /// Steps at [spm] for [seconds], delivered every [every] s like the real
    /// sensor, with the engine's 1 s tick in between. Returns (real, counted).
    (int, int) session(CadenceGate gate, {required double spm, required double every, int seconds = 600, DateTime? from}) {
      final start = from ?? t0;
      var counted = 0, lastRaw = 0, last = start;
      for (var s = every; s <= seconds; s += every) {
        final at = start.add(Duration(milliseconds: (s * 1000).round()));
        for (var k = last.add(const Duration(seconds: 1)); k.isBefore(at); k = k.add(const Duration(seconds: 1))) {
          gate.tick(k);
        }
        final raw = (spm / 60 * s).floor();
        final delta = raw - lastRaw;
        lastRaw = raw;
        final since = at.difference(last);
        last = at;
        if (delta <= 0) continue;
        counted += delta >= 4 && since >= gate.validationWindow
            ? gate.acceptBacklog(delta, since, at)
            : gate.addSteps(delta, at).committed;
      }
      return (lastRaw, counted);
    }

    test('fast walking is counted whatever the sensor delivery delay', () {
      for (final spm in [100.0, 120.0, 135.0, 150.0, 170.0]) {
        for (final every in [0.5, 1.0, 2.0, 3.5, 4.0, 5.0, 5.9, 8.0, 10.0]) {
          final (real, counted) = session(CadenceGate(), spm: spm, every: every);
          expect(counted, greaterThanOrEqualTo((real * 0.98).floor()), reason: '$spm spm delivered every $every s');
          expect(counted, lessThanOrEqualTo(real));
        }
      }
    });

    test('machine walk misread as cycling or driving is still counted', () {
      for (final ctx in [MotionContext.bicycle, MotionContext.vehicle]) {
        for (final every in [1.0, 4.0, 10.0]) {
          final gate = CadenceGate()..updateContext(ctx, t0);
          final (real, counted) = session(gate, spm: 130, every: every);
          expect(counted, greaterThanOrEqualTo((real * 0.95).floor()), reason: '$ctx every $every s');
        }
      }
    });

    test('a wrong cycling report mid-walk loses nothing', () {
      final gate = CadenceGate();
      final (r1, c1) = session(gate, spm: 132, every: 1, seconds: 60);
      gate.updateContext(MotionContext.bicycle, t0.add(const Duration(seconds: 60)));
      final (r2, c2) = session(gate, spm: 132, every: 1, seconds: 60, from: t0.add(const Duration(seconds: 60)));
      expect(c1 + c2, closeTo(r1 + r2, 3));
    });

    test('pedalling and road bumps stay uncounted in passive mode', () {
      for (final spm in [40.0, 70.0, 97.0, 108.0]) {
        final gate = CadenceGate()..updateContext(MotionContext.bicycle, t0);
        expect(session(gate, spm: spm, every: 1).$2, 0, reason: '$spm rpm');
      }
      // Uneven bursts in a bus: 9 steps in 4 s, then a quiet stretch.
      final bus = CadenceGate()..updateContext(MotionContext.vehicle, t0);
      var counted = 0;
      for (var i = 0; i < 40; i++) {
        for (var k = 0; k < 9; k++) {
          counted += bus.addSteps(1, t0.add(Duration(milliseconds: i * 15000 + k * 450))).committed;
        }
      }
      expect(counted, 0);
    });

    test('slower steps during a cycling report are held for the user, not lost', () {
      final gate = CadenceGate()..updateContext(MotionContext.bicycle, t0);
      final (real, counted) = session(gate, spm: 110, every: 1);
      expect(counted, 0);
      expect(gate.takeHeld(), greaterThan((real * 0.9).floor()));
      expect(gate.takeHeld(), 0);
    });

    test('a tilted phone (one false walking report a minute) does not count pedalling', () {
      final gate = CadenceGate()..updateContext(MotionContext.bicycle, t0);
      var counted = 0;
      for (var s = 1; s <= 600; s++) {
        final at = t0.add(Duration(seconds: s));
        if (s % 60 == 30) gate.updateContext(MotionContext.walking, at);
        if (s % 60 == 40) gate.updateContext(MotionContext.bicycle, at);
        gate.tick(at);
        counted += gate.addSteps(s.isEven ? 2 : 1, at).committed; // 90 a minute
      }
      expect(counted, 0);
    });

    test('running with violent motion is counted, a short fast shake is not', () {
      final run = CadenceGate()..updateAccelCadence(999);
      final (real, counted) = session(run, spm: 165, every: 1);
      expect(counted, greaterThanOrEqualTo((real * 0.97).floor()));
      final shake = CadenceGate()..updateAccelCadence(999);
      expect(session(shake, spm: 165, every: 1, seconds: 15).$2, 0);
    });

    test('workout mode trusts the sensor even with a cycling report', () {
      final gate = CadenceGate()
        ..updateContext(MotionContext.bicycle, t0)
        ..updateAccelCadence(999)
        ..mode = GateMode.workout;
      final (real, counted) = session(gate, spm: 55, every: 1); // slow warm-up too
      expect(counted, real);
      expect(gate.vehicleDetected, isFalse);
    });

    test('cycling mode never adds steps', () {
      final gate = CadenceGate()..mode = GateMode.cycling;
      expect(session(gate, spm: 120, every: 1).$2, 0);
      expect(session(gate, spm: 120, every: 10).$2, 0);
    });

    test('steps walked before a ride survive a late reading', () {
      final gate = CadenceGate()..updateContext(MotionContext.vehicle, t0.add(const Duration(minutes: 15)));
      // 1,200 steps over 20 min, ride started after 15 min.
      expect(gate.acceptBacklog(1200, const Duration(minutes: 20), t0.add(const Duration(minutes: 20))), 900);
    });
  });

  group('Accelerometer cadence estimator', () {
    double? run(double hz, {double amp = 3}) {
      final e = AccelCadenceEstimator();
      for (var i = 0; i < 300; i++) {
        final t = i / 100; // 100 Hz for 3 s
        e.add(t0.add(Duration(milliseconds: i * 10)), 0, 0, 9.81 + amp * math.sin(2 * math.pi * hz * t));
      }
      return e.cadence;
    }

    test('walking (~1.9 Hz) reads ~114 cycles/min', () => expect(run(1.9), closeTo(114, 25)));
    test('shaking (~6 Hz) reads > 260 cycles/min', () => expect(run(6)!, greaterThan(260)));
    test('still device reads 0', () => expect(run(2, amp: 0.05), 0));
  });

  group('15-minute UTC health deduplication', () {
    test('bucket start is aligned to 15 min UTC', () {
      final b = bucketStart(DateTime.utc(2026, 11, 17, 8, 22, 41));
      expect(b, DateTime.utc(2026, 11, 17, 8, 15));
    });

    test('watch + phone steps for the same walk are not double-counted', () {
      final phone = bucketize([StepSample(t0, t0.add(const Duration(minutes: 15)), 1500)]);
      final watch = bucketize([StepSample(t0, t0.add(const Duration(minutes: 15)), 1620)]);
      final merged = mergeDedup(phone, watch);
      expect(merged.values.fold<int>(0, (a, b) => a + b), 1620);
    });

    test('watch and phone counter inside the health store are not added up', () {
      final end = t0.add(const Duration(minutes: 15));
      final m = bucketizeBySource([
        StepSample(t0, end, 1000, source: 'watch'),
        StepSample(t0, t0.add(const Duration(minutes: 7)), 500, source: 'phone'),
        StepSample(t0.add(const Duration(minutes: 7)), end, 480, source: 'phone'),
      ]);
      expect(m, {bucketStartMs(t0): 1000});
    });

    test('steps only one source saw are still credited', () {
      final phone = {bucketStartMs(t0): 900};
      final watch = {bucketStartMs(t0.add(const Duration(hours: 1))): 700};
      final merged = mergeDedup(phone, watch);
      expect(merged.values.fold<int>(0, (a, b) => a + b), 1600);
    });

    test('a sample spanning two buckets is split proportionally', () {
      final m = bucketize([StepSample(t0.add(const Duration(minutes: 10)), t0.add(const Duration(minutes: 20)), 1000)]);
      expect(m[bucketStartMs(t0)], 500);
      expect(m[bucketStartMs(t0.add(const Duration(minutes: 15)))], 500);
    });
  });

  group('UTC ledger & Streak Shield', () {
    test('local day uses the offset recorded at the time (travel-proof)', () {
      // 23:30 in Karachi (+5) is 18:30 UTC same day.
      final karachi = LedgerEntry(utc: DateTime.utc(2026, 11, 16, 18, 30), offsetMinutes: 300, steps: 100);
      // 01:00 next day UTC, recorded while in New York (-5) => 20:00 on the 16th.
      final ny = LedgerEntry(utc: DateTime.utc(2026, 11, 17, 1), offsetMinutes: -300, steps: 50);
      expect(karachi.localDay, '2026-11-16');
      expect(ny.localDay, '2026-11-16');
      expect(dailyTotals([karachi, ny]), {'2026-11-16': 150});
    });

    test('consecutive goal days build a streak; today in progress does not break it', () {
      final r = computeStreak(
        totals: {'2026-11-14': 10000, '2026-11-15': 12000, '2026-11-16': 10500, '2026-11-17': 2000},
        goal: 10000,
        today: '2026-11-17',
      );
      expect(r.days, 3);
      expect(r.shieldsUsed, 0);
    });

    test('a rest day auto-deploys a Streak Shield', () {
      final r = computeStreak(
        totals: {'2026-11-13': 11000, '2026-11-14': 10000, '2026-11-15': 3000, '2026-11-16': 10500},
        goal: 10000,
        today: '2026-11-17',
        shieldsAvailable: 2,
      );
      expect(r.days, 4);
      expect(r.shieldsUsed, 1);
      expect(r.shieldedDays, contains('2026-11-15'));
    });

    test('already-shielded days are not charged twice', () {
      final r = computeStreak(
        totals: {'2026-11-14': 10000, '2026-11-15': 3000, '2026-11-16': 10500},
        goal: 10000,
        today: '2026-11-17',
        shieldsAvailable: 0,
        alreadyShielded: {'2026-11-15'},
      );
      expect(r.days, 3);
      expect(r.shieldsUsed, 0);
    });

    test('streak breaks with no shields', () {
      final r = computeStreak(
        totals: {'2026-11-14': 10000, '2026-11-15': 3000, '2026-11-16': 10500},
        goal: 10000,
        today: '2026-11-17',
      );
      expect(r.days, 1);
    });
  });

  group('Backlog spreading (app closed, no foreground service)', () {
    test('short gap stays in one slice', () {
      final to = DateTime.utc(2026, 11, 17, 10, 10);
      expect(spreadBacklog(500, to.subtract(const Duration(minutes: 10)), to), [(to, 500)]);
    });

    test('long gap is split evenly and sums exactly', () {
      final from = DateTime.utc(2026, 11, 17, 8, 0);
      final to = DateTime.utc(2026, 11, 17, 10, 0);
      final parts = spreadBacklog(1001, from, to);
      expect(parts.length, 8);
      expect(parts.fold<int>(0, (a, p) => a + p.$2), 1001);
      expect(parts.every((p) => p.$2 >= 125 && p.$2 <= 126), isTrue);
    });

    test('gap across midnight credits both days', () {
      final from = DateTime.utc(2026, 11, 16, 23, 0);
      final to = DateTime.utc(2026, 11, 17, 1, 0);
      final parts = spreadBacklog(4000, from, to);
      final day16 = parts.where((p) => p.$1.day == 16).fold<int>(0, (a, p) => a + p.$2);
      final day17 = parts.where((p) => p.$1.day == 17).fold<int>(0, (a, p) => a + p.$2);
      expect(day16, 2000);
      expect(day17, 2000);
    });
  });

  group('Start today from zero', () {
    test('subtracts the base from the total and the earliest hours', () {
      final hourly = List<int>.filled(24, 0)
        ..[7] = 300
        ..[9] = 500
        ..[15] = 200;
      final steps = applyTodayReset(1000, 600, hourly);
      expect(steps, 400);
      expect(hourly[7], 0);
      expect(hourly[9], 200);
      expect(hourly[15], 200);
      expect(hourly.fold<int>(0, (a, b) => a + b), 400);
    });

    test('never goes negative', () {
      expect(applyTodayReset(100, 250, List<int>.filled(24, 0)), 0);
    });
  });
}
