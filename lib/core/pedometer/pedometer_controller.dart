import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/aero_database.dart';
import '../data/backup.dart';
import '../data/database_provider.dart';
import '../state/activity_state.dart';
import '../state/app_settings.dart';
import 'cadence_gate.dart';
import 'snapshot_builder.dart';
import 'streak.dart';
import 'step_access.dart';
import 'step_engine.dart';

/// Main-isolate coordinator: runs the [StepEngine] while the app is alive and
/// republishes the ledger into [activityProvider] whenever it changes.
///
/// No foreground service: the hardware step counter keeps counting on its
/// own while the app is closed, and the engine credits that backlog (spread
/// over the elapsed time) the next time the app starts or resumes.
class PedometerController with WidgetsBindingObserver {
  PedometerController(this.ref);
  final Ref ref;

  StepEngine? _localEngine;
  EngineStatus _status = const EngineStatus(cadenceSpm: 0, vehicle: false, walking: false);
  Timer? _refreshTimer;
  bool _started = false;

  /// Receives steps as they are added to the ledger (running workout).
  void Function(int steps, DateTime at)? onSteps;
  (GateMode, DateTime)? _workoutMode;
  bool _refreshing = false;
  bool _refreshAgain = false;
  String? _day;

  AeroDatabase get _db => ref.read(databaseProvider);

  Future<void> start() async {
    if (_started || kAeroDemoMode) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);

    if (Platform.isAndroid) {
      await Permission.activityRecognition.request();
      await ref.read(stepAccessProvider.notifier).check();
      await _forgetOtherPhonesCounter();
    }

    final engine = _localEngine = StepEngine(
      db: _db,
      prefs: ref.read(sharedPrefsProvider),
      autoPauseVehicles: ref.read(userProfileProvider).autoPauseVehicles,
      onChanged: (s) {
        _status = s;
        unawaited(refresh());
      },
      onSteps: (n, at) => onSteps?.call(n, at),
      onSensorMissing: () => ref.read(stepAccessProvider.notifier).sensorMissing(),
    );
    // A workout restored after a restart must set its mode before any reading.
    final prefs = ref.read(sharedPrefsProvider);
    final from = prefs.getInt(_pauseFromKey), to = prefs.getInt(_pauseToKey);
    if (from != null && to != null) {
      engine.gate.setOffInterval(
          DateTime.fromMillisecondsSinceEpoch(from), DateTime.fromMillisecondsSinceEpoch(to));
    }
    final (mode, at) = _mode(DateTime.now());
    await engine.setMode(mode, at);
    await engine.start();

    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    await refresh();
  }

  void setAutoPause(bool v) {
    _localEngine?.autoPauseVehicles = v;
  }

  /// Walk/run/machine workouts trust the sensor; cycling counts no steps.
  void setGateMode(GateMode mode, DateTime since) {
    _workoutMode = (mode, since);
    _applyMode(since);
  }

  static const pausedAtKey = 'counting_paused_at';
  static const _pauseFromKey = 'counting_pause_from';
  static const _pauseToKey = 'counting_pause_to';

  /// The user's own pause. A running workout still counts.
  void setCountingPaused(bool paused, DateTime now) {
    final prefs = ref.read(sharedPrefsProvider);
    if (paused) {
      prefs.setInt(pausedAtKey, now.millisecondsSinceEpoch);
    } else {
      final from = prefs.getInt(pausedAtKey);
      if (from != null) {
        prefs
          ..setInt(_pauseFromKey, from)
          ..setInt(_pauseToKey, now.millisecondsSinceEpoch);
      }
      prefs.remove(pausedAtKey);
    }
    _applyMode(now);
  }

  /// Workout mode if there is one, else off while paused, else passive.
  (GateMode, DateTime) _mode(DateTime since) {
    final (mode, at) = _workoutMode ?? (GateMode.passive, since);
    if (mode != GateMode.passive) return (mode, at);
    final pausedAt = ref.read(sharedPrefsProvider).getInt(pausedAtKey);
    return pausedAt == null
        ? (GateMode.passive, since)
        : (GateMode.off, DateTime.fromMillisecondsSinceEpoch(pausedAt));
  }

  void _applyMode(DateTime since) {
    final (mode, at) = _mode(since);
    unawaited(_localEngine?.setMode(mode, at));
  }

  /// Asks for the physical-activity permission, or opens the app's settings
  /// when Android no longer shows the question.
  Future<void> requestStepAccess() async {
    final s = await Permission.activityRecognition.request();
    if (s.isPermanentlyDenied) await openAppSettings();
    await ref.read(stepAccessProvider.notifier).check();
    if (s.isGranted) await _localEngine?.resync();
  }

  /// Adds ([delta] > 0) or removes steps by hand. Returns what was changed.
  Future<int> adjustSteps(int delta, {bool yesterday = false}) async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day - (yesterday ? 1 : 0));
    if (delta > 0) {
      await _db.addPhoneSteps(yesterday ? day.add(const Duration(hours: 12)) : now, delta);
    } else {
      final end = yesterday ? DateTime(day.year, day.month, day.day, 23, 59) : now;
      final before = await _db.stepsBetween(day, end);
      delta = delta < -before ? -before : delta;
      await _db.removePhoneSteps(day, end, -delta);
    }
    await refresh();
    return delta;
  }

  /// Android can move app data to a new phone. Its step counter is a different
  /// one, so the saved reading must not be compared with it.
  Future<void> _forgetOtherPhonesCounter() async {
    const key = 'install_at_ms';
    try {
      final info = await PackageInfo.fromPlatform();
      final install = info.installTime?.millisecondsSinceEpoch;
      final update = info.updateTime?.millisecondsSinceEpoch;
      if (install == null || update == null) return;
      final prefs = ref.read(sharedPrefsProvider);
      if (isMovedInstall(savedInstallMs: prefs.getInt(key), installMs: install, updateMs: update)) {
        await StepEngine.forgetBaseline(prefs);
      }
      await prefs.setInt(key, install);
    } catch (e) {
      debugPrint('install check: $e');
    }
  }

  /// Steady steps not counted today because they looked like a ride.
  int get heldSteps {
    final prefs = ref.read(sharedPrefsProvider);
    if (prefs.getString(StepEngine.heldDayKey) != dayKey(DateTime.now())) return 0;
    return prefs.getInt(StepEngine.heldStepsKey) ?? 0;
  }

  /// The user's answer about [heldSteps]: walking (count) or a ride (drop).
  Future<void> resolveHeld({required bool count}) async {
    final n = heldSteps;
    await ref.read(sharedPrefsProvider).remove(StepEngine.heldStepsKey);
    if (count && n > 0) await _db.addPhoneSteps(DateTime.now(), n);
    await refresh();
  }

  Future<bool> requestHealthAccess() async {
    final engine = _localEngine ?? StepEngine(db: _db, prefs: ref.read(sharedPrefsProvider), onChanged: (_) {});
    final ok = await engine.health.requestPermission();
    if (ok) {
      await engine.health.sync(lookback: const Duration(days: 7));
      await refresh();
    }
    return ok;
  }

  Future<void> refresh() async {
    // A change that arrives while the ledger is being read must not be missed.
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      // The app can stay open past midnight: water starts at 0 again too.
      final day = dayKey(DateTime.now());
      if (_day != null && _day != day) ref.invalidate(hydrationProvider);
      _day = day;
      final profile = ref.read(userProfileProvider);
      final prefs = ref.read(sharedPrefsProvider);
      final snap = await SnapshotBuilder(_db).build(
        resetDay: prefs.getString(_resetDayKey),
        resetBase: prefs.getInt(_resetBaseKey) ?? 0,
        goal: profile.stepGoal,
        strideM: profile.strideLengthM,
        weightKg: profile.weightKg,
        cadenceSpm: _status.cadenceSpm,
        vehicle: _status.vehicle,
        heldSteps: heldSteps,
        shieldsAvailable: ref.read(streakShieldProvider),
        onShieldsUsed: (n) {
          for (var i = 0; i < n; i++) {
            ref.read(streakShieldProvider.notifier).consume();
          }
        },
      );
      ref.read(activityProvider.notifier).publish(snap);
    } catch (e) {
      debugPrint('PedometerController.refresh: $e');
    } finally {
      _refreshing = false;
      if (_refreshAgain) {
        _refreshAgain = false;
        unawaited(refresh());
      }
    }
  }

  static const _resetDayKey = 'today_reset_day';
  static const _resetBaseKey = 'today_reset_base';

  /// "Start from zero": today's counter shows only steps taken after now.
  /// Earlier steps stay in the ledger (history is not deleted) and the reset
  /// expires automatically at midnight.
  Future<void> resetToday() async {
    final prefs = ref.read(sharedPrefsProvider);
    await prefs.setString(_resetDayKey, dayKey(DateTime.now()));
    await prefs.setInt(_resetBaseKey, await rawTodaySteps(_db));
    await refresh();
  }

  /// Brings back the steps hidden by [resetToday].
  Future<void> undoResetToday() async {
    final prefs = ref.read(sharedPrefsProvider);
    await prefs.remove(_resetDayKey);
    await prefs.remove(_resetBaseKey);
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The home-screen widget may have logged water from a background isolate.
      unawaited(_syncWidgetHydration());
      // Show today's date first, then add what was walked in the meantime.
      unawaited(refresh());
      unawaited(ref.read(stepAccessProvider.notifier).check());
      unawaited(_localEngine?.resync());
      unawaited(_localEngine?.syncHealth());
    }
  }

  /// Water logged from a home-screen widget (Android background isolate or the
  /// iOS App Intent) lands outside this isolate; fold it back in on resume.
  Future<void> _syncWidgetHydration() async {
    final prefs = ref.read(sharedPrefsProvider);
    await prefs.reload();
    if (Platform.isIOS) {
      final fromWidget = await HomeWidget.getWidgetData<int>('hydration_ml');
      if (fromWidget != null && fromWidget > (prefs.getInt('hydration_ml') ?? 0)) {
        await prefs.setInt('hydration_ml', fromWidget);
      }
    }
    ref.invalidate(hydrationProvider);
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    unawaited(_localEngine?.stop());
  }
}

final pedometerControllerProvider = Provider<PedometerController>((ref) {
  final c = PedometerController(ref);
  ref.onDispose(c.dispose);
  return c;
});
