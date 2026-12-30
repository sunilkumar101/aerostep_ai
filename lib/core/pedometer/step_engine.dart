import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_activity_recognition/flutter_activity_recognition.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/aero_database.dart';
import 'accel_cadence.dart';
import 'backlog.dart';
import 'cadence_gate.dart';
import 'health_dedup.dart';
import 'health_sync.dart';
import 'step_recorder.dart';
import 'streak.dart';

/// Live status published after every ledger change.
class EngineStatus {
  const EngineStatus({required this.cadenceSpm, required this.vehicle, required this.walking});
  final int cadenceSpm;
  final bool vehicle;
  final bool walking;

  Map<String, Object> toJson() => {'cadence': cadenceSpm, 'vehicle': vehicle, 'walking': walking};

  static EngineStatus fromJson(Map data) => EngineStatus(
        cadenceSpm: (data['cadence'] as num?)?.toInt() ?? 0,
        vehicle: data['vehicle'] == true,
        walking: data['walking'] == true,
      );
}

/// Zero-GPS step engine (runs while the app is alive; no foreground service).
///
/// * Hardware step counter (`TYPE_STEP_COUNTER` / `CMPedometer`) is the only
///   always-on sensor, so idle battery cost is negligible.
/// * Raw deltas pass through the [CadenceGate] (60–220 SPM for > 6 s).
/// * The accelerometer (~120 Hz) is switched on only while a new bout is being
///   validated, as a shake veto, and switched off again once walking is proven.
/// * Activity recognition (`IN_VEHICLE`, `ON_BICYCLE`) pauses counting.
/// * Health Connect / HealthKit are merged every 15 minutes.
class StepEngine {
  StepEngine({
    required this.db,
    required this.prefs,
    required this.onChanged,
    this.onSteps,
    this.autoPauseVehicles = true,
    this.recorder = const StepRecorder(),
    this.onSensorMissing,
    Stream<(int, DateTime)> Function()? counter,
  }) : _counter = counter ?? _phoneCounter;

  static Stream<(int, DateTime)> _phoneCounter() =>
      Pedometer.stepCountStream.map((e) => (e.steps, e.timeStamp));

  final AeroDatabase db;
  final SharedPreferences prefs;
  final void Function(EngineStatus status) onChanged;

  /// Steps just added to the ledger, with the time of the reading.
  final void Function(int steps, DateTime at)? onSteps;
  bool autoPauseVehicles;

  /// Real times of steps taken while the app was closed.
  final StepRecorder recorder;
  final void Function()? onSensorMissing;
  final Stream<(int, DateTime)> Function() _counter;

  final CadenceGate gate = CadenceGate();
  final AccelCadenceEstimator _accel = AccelCadenceEstimator();
  late final HealthSync health = HealthSync(db);

  StreamSubscription<(int, DateTime)>? _stepSub;
  StreamSubscription<Activity>? _activitySub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  Timer? _tick;
  Timer? _healthTimer;
  DateTime? _walkingSince;
  bool _running = false;

  static const _lastRawKey = 'engine_last_raw_steps';
  static const _lastRawAtKey = 'engine_last_raw_at_ms';
  static const _bootKey = 'engine_boot_count';

  /// The ledger holds every step up to this moment.
  static DateTime? countedUntil(SharedPreferences prefs) {
    final ms = prefs.getInt(_lastRawAtKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static const _healthSyncedKey = 'health_synced_at_ms';
  int? _boot;

  /// Today's steady steps that looked like a ride; the user decides about them.
  static const heldDayKey = 'held_steps_day';
  static const heldStepsKey = 'held_steps';

  /// The next reading becomes the new starting point.
  static Future<void> forgetBaseline(SharedPreferences prefs) async {
    await prefs.remove(_lastRawKey);
    await prefs.remove(_lastRawAtKey);
    await prefs.remove(_bootKey);
  }

  final _rawQueue = <(int, DateTime)>[];
  Timer? _flushTimer;
  Future<void> _flushing = Future.value();

  /// Passive all-day counting, or the mode of the running workout.
  GateMode get mode => gate.mode;

  /// Readings already queued are judged by the old mode before switching.
  Future<void> setMode(GateMode m, DateTime since) async {
    if (m == gate.mode) return;
    _flushTimer?.cancel();
    _flushTimer = null;
    await (_flushing = _flushing.then((_) => _flushRaw()));
    gate.setMode(m, since);
    if (m != GateMode.passive) await _stopAccel();
    onChanged(status);
  }

  /// Accelerometer RMS (m/s²) above which motion is treated as shaking.
  static const violentRms = 8.0;

  bool get running => _running;

  EngineStatus get status => EngineStatus(
        cadenceSpm: gate.cadenceSpm.round(),
        vehicle: gate.vehicleDetected,
        walking: gate.isWalking,
      );

  Future<void> start() async {
    if (_running) return;
    _running = true;

    // One phone start per process: a restart also ends the app.
    _boot = await recorder.bootCount();
    _listenToCounter();
    unawaited(recorder.subscribe());
    await _listenToActivity();

    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    _healthTimer = Timer.periodic(const Duration(minutes: 15), (_) => syncHealth());
    unawaited(syncHealth());
  }

  void _listenToCounter() {
    _stepSub = _counter().listen(
      (e) => _onRawCount(e.$1, e.$2),
      onError: (Object e) {
        debugPrint('StepEngine step stream error: $e');
        onSensorMissing?.call();
      },
      cancelOnError: false,
    );
  }

  /// Reads the counter again. Android sends no sensor events to an app in the
  /// background, so after a long pause the last known count is old until the
  /// next step; registering again delivers the current count straight away.
  Future<void> resync() => _resyncing ??= _resync().whenComplete(() => _resyncing = null);
  Future<void>? _resyncing;

  Future<void> _resync() async {
    if (!_running) return;
    await _stepSub?.cancel();
    if (!_running) return;
    _listenToCounter();
    unawaited(recorder.subscribe());
    if (_activitySub == null) await _listenToActivity();
  }

  Future<void> _listenToActivity() async {
    try {
      // The plugin's permission calls need an Activity, which the background
      // service isolate doesn't have; its event stream only needs a Context.
      // The main isolate requests the permission, so here we only check it.
      if (await Permission.activityRecognition.isGranted) {
        _activitySub = FlutterActivityRecognition.instance.activityStream
            .listen(_onActivity, onError: (Object e) => debugPrint('activity: $e'));
      }
    } catch (e) {
      debugPrint('StepEngine activity recognition unavailable: $e');
    }
  }

  Future<void> stop() async {
    _running = false;
    await _stepSub?.cancel();
    await _activitySub?.cancel();
    await _stopAccel();
    _tick?.cancel();
    _healthTimer?.cancel();
    _flushTimer?.cancel();
  }

  Future<void> syncHealth() async {
    // After a longer break, also fetch the days since the last sync.
    final now = DateTime.now();
    final lastMs = prefs.getInt(_healthSyncedKey);
    var lookback = const Duration(days: 2);
    if (lastMs != null) {
      final gap = now.difference(DateTime.fromMillisecondsSinceEpoch(lastMs)) + const Duration(days: 1);
      if (gap > lookback) lookback = gap < const Duration(days: 30) ? gap : const Duration(days: 30);
    }
    final n = await health.sync(lookback: lookback);
    if (n > 0) await prefs.setInt(_healthSyncedKey, now.millisecondsSinceEpoch);
    if (n > 0) onChanged(status);
  }

  /// Raw counter readings are coalesced briefly: when the screen is off the
  /// OS queues step events and later delivers them in one burst, all stamped
  /// with the delivery time.
  void _onRawCount(int raw, DateTime at) {
    _rawQueue.add((raw, at));
    // Throttle, not debounce: at running cadence events come faster than the
    // delay, and restarting the timer each time would hold them back forever.
    _flushTimer ??= Timer(const Duration(milliseconds: 350), () {
      _flushTimer = null;
      _flushing = _flushing.then((_) => _flushRaw());
    });
  }

  Future<void> _flushRaw() async {
    if (_rawQueue.isEmpty) return;
    final batch = List.of(_rawQueue);
    _rawQueue.clear();
    final (raw, at) = batch.last;
    final last = prefs.getInt(_lastRawKey);
    final lastAtMs = prefs.getInt(_lastRawAtKey);
    await prefs.setInt(_lastRawKey, raw);
    await prefs.setInt(_lastRawAtKey, at.millisecondsSinceEpoch);
    final savedBoot = prefs.getInt(_bootKey);
    final boot = _boot;
    if (boot != null) await prefs.setInt(_bootKey, boot);
    if (last == null) return; // first reading establishes the baseline
    final lastAt = lastAtMs == null ? at : DateTime.fromMillisecondsSinceEpoch(lastAtMs);
    final since = at.difference(lastAt);
    // The counter starts again at 0 when the phone restarts. It may already be
    // past the old value, so the restart itself has to be noticed too.
    final restarted = raw < last || (boot != null && savedBoot != null && boot != savedBoot);
    var delta = restarted ? raw : raw - last;

    List<StepSample>? recorded;
    DateTime? recordedSince;
    if (since > const Duration(minutes: bucketMinutes) && (restarted || delta > 0)) {
      recordedSince = await recorder.recordedSince();
      if (recordedSince != null) recorded = await recorder.read(lastAt, at);
      if (restarted && recorded != null) {
        // Steps between the last reading and the restart are gone from the
        // counter, but not from the recording.
        delta = math.max(delta, recordedIn(recorded, lastAt, at).round());
      }
    }
    if (delta <= 0) return;

    final burst = batch.length >= 3 || delta >= 4;
    final backlog = burst && since >= gate.validationWindow;
    final GateDecision d;
    if (backlog) {
      // Backlog flush: judge by the whole interval, not by delivery times.
      final ok = gate.acceptBacklog(delta, since, at);
      d = GateDecision(ok, delta - ok);
      _walkingSince = null;
    } else {
      if (!gate.isWalking && gate.mode == GateMode.passive) _startAccel();
      d = gate.addSteps(delta, at);
      if (gate.isWalking) {
        _walkingSince ??= at;
        // Rhythm proven for 30 s: drop the accelerometer to save battery.
        if (at.difference(_walkingSince!) > const Duration(seconds: 30)) unawaited(_stopAccel());
      } else {
        _walkingSince = null;
      }
    }

    if (kDebugMode) {
      debugPrint('AERO_GATE d=$delta n=${batch.length} since=${since.inSeconds}s backlog=$backlog '
          '+${d.committed} -${d.rejected} walking=${gate.isWalking} cad=${gate.cadenceSpm.toStringAsFixed(0)} '
          'accelCad=${_accel.cadence?.toStringAsFixed(0)} rms=${_accel.rms?.toStringAsFixed(2)} ctx=${gate.context.name}');
    }
    final held = gate.takeHeld();
    if (held > 0) {
      final day = dayKey(at.toLocal());
      final sameDay = prefs.getString(heldDayKey) == day;
      await prefs.setString(heldDayKey, day);
      await prefs.setInt(heldStepsKey, held + (sameDay ? prefs.getInt(heldStepsKey) ?? 0 : 0));
      onChanged(status);
    }
    if (d.committed > 0) {
      if (backlog && lastAtMs != null) {
        // Steps counted while the app was closed go where they were walked.
        for (final (t, n) in placeBacklog(d.committed, lastAt, at, recorded: recorded, recordedSince: recordedSince)) {
          await db.addPhoneSteps(t, n);
        }
      } else {
        await db.addPhoneSteps(at, d.committed);
      }
      onSteps?.call(d.committed, at);
      onChanged(status);
    }
  }

  void _onActivity(Activity a) {
    final ctx = switch (a.type) {
      // A weak guess must not stop the counter: cardio machines are often
      // reported as cycling with low or medium confidence.
      ActivityType.IN_VEHICLE when a.confidence != ActivityConfidence.LOW => MotionContext.vehicle,
      ActivityType.ON_BICYCLE when a.confidence == ActivityConfidence.HIGH => MotionContext.bicycle,
      ActivityType.WALKING => MotionContext.walking,
      ActivityType.RUNNING => MotionContext.running,
      ActivityType.STILL => MotionContext.still,
      _ => MotionContext.unknown,
    };
    if (!autoPauseVehicles && (ctx == MotionContext.vehicle || ctx == MotionContext.bicycle)) {
      gate.updateContext(MotionContext.unknown);
    } else {
      gate.updateContext(ctx, DateTime.now());
    }
    onChanged(status);
  }

  void _onTick() {
    final wasWalking = gate.isWalking;
    final d = gate.tick(DateTime.now());
    if (wasWalking && !gate.isWalking) onChanged(status); // clear the live cadence
    if (d.rejected > 0 || (!gate.isWalking && _accelSub != null && gate.pendingSteps == 0)) {
      unawaited(_stopAccel());
      _walkingSince = null;
    }
  }

  void _startAccel() {
    if (_accelSub != null) return;
    _accel.reset();
    try {
      _accelSub = accelerometerEventStream(samplingPeriod: const Duration(microseconds: 8333)).listen(
        (e) {
          _accel.add(e.timestamp, e.x, e.y, e.z);
          // Veto only on violent motion (hand shaking). The accelerometer's
          // zero-crossing cadence counts ~2 peaks per real step (heel strike +
          // push-off), so it must not be compared against the step band.
          // Field data (Oppo CPH1937): walking RMS 1.4–3.6 m/s².
          final violent = (_accel.rms ?? 0) > violentRms;
          gate.updateAccelCadence(violent ? 999 : null);
        },
        onError: (Object e) => debugPrint('accelerometer: $e'),
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('StepEngine accelerometer unavailable: $e');
    }
  }

  Future<void> _stopAccel() async {
    await _accelSub?.cancel();
    _accelSub = null;
    gate.updateAccelCadence(null);
  }
}
