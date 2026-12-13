import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/aero_database.dart';
import '../data/database_provider.dart';
import '../state/activity_state.dart';
import '../state/app_settings.dart';
import 'cadence_gate.dart';
import 'snapshot_builder.dart';
import 'streak.dart';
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
  (GateMode, DateTime)? _wantedMode;
  bool _refreshing = false;

  AeroDatabase get _db => ref.read(databaseProvider);

  Future<void> start() async {
    if (_started || kAeroDemoMode) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);

    if (Platform.isAndroid) {
      await Permission.activityRecognition.request();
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
    );
    // A workout restored after a restart must set its mode before any reading.
    final wanted = _wantedMode;
    if (wanted != null) await engine.setMode(wanted.$1, wanted.$2);
    await engine.start();

    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    await refresh();
  }

  void setAutoPause(bool v) {
    _localEngine?.autoPauseVehicles = v;
  }

  /// Walk/run/machine workouts trust the sensor; cycling counts no steps.
  void setGateMode(GateMode mode, DateTime since) {
    _wantedMode = (mode, since);
    unawaited(_localEngine?.setMode(mode, since));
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
    if (_refreshing) return;
    _refreshing = true;
    try {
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
      unawaited(refresh());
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
