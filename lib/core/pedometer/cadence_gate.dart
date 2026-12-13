/// Anti-shake and vehicle filter for raw hardware step events.
///
/// Steps reported by the OS step counter are held in a pending buffer until a
/// valid walking rhythm is proven: cadence 60–220 SPM sustained for more than
/// [validationWindow] (6 s). Bursts that never reach that bar (hand shakes,
/// bumps, picking the phone up) are discarded. While the activity recogniser
/// reports `IN_VEHICLE` / `ON_BICYCLE`, or the accelerometer shows a shake
/// frequency far above human walking, nothing is committed. A steady walking
/// rhythm overrides a wrong vehicle / bicycle report (cardio machines).
library;

enum MotionContext { unknown, still, walking, running, vehicle, bicycle }

/// How the gate treats step-counter readings.
enum GateMode {
  /// All-day counting: rhythm check, shake veto and vehicle filter.
  passive,

  /// The user started a walk / run / treadmill / elliptical workout. They told
  /// us what they are doing, so the activity recogniser (which often reports a
  /// cardio machine as cycling) and the shake veto are ignored.
  workout,

  /// Nothing is counted: a cycling workout, or the user paused counting.
  off,
}

class GateDecision {
  const GateDecision(this.committed, this.rejected);

  /// Steps accepted into the ledger by this event.
  final int committed;

  /// Steps thrown away by this event.
  final int rejected;

  static const none = GateDecision(0, 0);
}

class _Pending {
  _Pending(this.at, this.steps);
  final DateTime at;
  final int steps;
}

class CadenceGate {
  CadenceGate({
    this.minSpm = 60,
    this.maxSpm = 220,
    this.validationWindow = const Duration(seconds: 6),
    this.maxGap = const Duration(seconds: 3),
    this.maxDeliveryGap = const Duration(seconds: 12),
    this.shakeSpm = 260,
    this.vehicleOverrideSpm = 105,
    this.bicycleOverrideSpm = 125,
    this.overrideWindow = const Duration(seconds: 20),
    this.releaseDelay = const Duration(seconds: 15),
    this.runningSpm = 140,
    this.contextTtl = const Duration(minutes: 10),
  });

  final double minSpm;
  final double maxSpm;
  final Duration validationWindow;

  /// A pause longer than this ends the current walking bout.
  final Duration maxGap;

  /// Android may hold step-counter events for up to ~10 s before delivering
  /// them. A gap up to this long is a delivery delay, not a pause, as long as
  /// the steps it carries add up to a walking rhythm.
  final Duration maxDeliveryGap;

  /// Accelerometer cadence above this is treated as shaking, not walking.
  final double shakeSpm;

  /// A rhythm at least this fast, held for [overrideWindow], proves the user is
  /// on their feet even if the recogniser says vehicle / bicycle. The bicycle
  /// bar is higher because a thigh pocket sees ~90-100 false steps/min while
  /// pedalling (PLoS One 2017, 10.1371/journal.pone.0169616). Slower steady
  /// rhythms are not guessed at: they go to [takeHeld] so the user can decide.
  final double vehicleOverrideSpm;
  final double bicycleOverrideSpm;
  final Duration overrideWindow;

  /// How long another activity must last before a vehicle / bicycle block is
  /// lifted. The recogniser plugin reports a tilted phone as "walking".
  final Duration releaseDelay;

  /// Violent motion is normal at running cadence, so above this rhythm the
  /// shake veto only asks for a longer proof ([overrideWindow]).
  final double runningSpm;

  /// A vehicle / bicycle report older than this says nothing about steps the
  /// counter collected while the app was closed.
  final Duration contextTtl;

  final List<_Pending> _pending = [];
  final List<_Pending> _recent = [];
  bool _walking = false;
  DateTime? _lastEvent;
  MotionContext _context = MotionContext.unknown;
  DateTime? _blockedSince;
  DateTime? _releaseAt;
  int _held = 0;
  double? _accelSpm;
  GateMode _mode = GateMode.passive;

  /// Steps seen while the recogniser blocks counting, kept until the rhythm
  /// proves walking or the bout ends.
  final List<_Pending> _blocked = [];
  bool _override = false;

  double get _overrideSpm => _context == MotionContext.bicycle ? bicycleOverrideSpm : vehicleOverrideSpm;

  /// Steady steps (>= [minSpm]) that were not counted because the recogniser
  /// reported a vehicle or bicycle. Returns and clears them.
  int takeHeld() {
    final h = _held;
    _held = 0;
    return h;
  }

  bool get isWalking => _walking;
  MotionContext get context => _context;
  int get pendingSteps => _pending.fold(0, (a, p) => a + p.steps);
  GateMode get mode => _mode;
  bool get _contextBlocks => _context == MotionContext.vehicle || _context == MotionContext.bicycle;

  /// True while counting is paused because of a vehicle / bicycle report.
  bool get vehicleDetected => _mode == GateMode.passive && _contextBlocks && !_override;

  DateTime? _modeSince;
  DateTime? _offFrom;
  DateTime? _offTo;

  /// The last finished stretch in [GateMode.off]. The sensor may report its
  /// steps later, in one reading with steps that do count.
  void setOffInterval(DateTime? from, DateTime? to) {
    _offFrom = from;
    _offTo = to;
  }

  /// Share (0..1) of [start]..[end] that was not switched off.
  double _countedShare(DateTime start, DateTime end) {
    final from = _offFrom, to = _offTo;
    final total = end.difference(start).inMilliseconds;
    if (from == null || to == null || total <= 0) return 1;
    final a = from.isAfter(start) ? from : start;
    final b = to.isBefore(end) ? to : end;
    final off = b.difference(a).inMilliseconds;
    return off <= 0 ? 1 : 1 - off / total;
  }

  set mode(GateMode m) => setMode(m);

  /// Switches the mode as of [since] (the workout's start).
  void setMode(GateMode m, [DateTime? since]) {
    if (m == _mode) return;
    if (_mode == GateMode.off) setOffInterval(_modeSince, since);
    _mode = m;
    _modeSince = since;
    _endBout();
  }

  int _endBout() {
    final dropped = pendingSteps + _blocked.fold<int>(0, (a, p) => a + p.steps);
    _pending.clear();
    _recent.clear();
    _blocked.clear();
    _walking = false;
    _override = false;
    return dropped;
  }

  /// Current rolling cadence (steps per minute) over the last window, or 0.
  double get cadenceSpm => _spm(_recent.isNotEmpty ? _recent : _pending);

  /// Update the activity-recognition context. Entering a vehicle drops any
  /// unverified steps; a rhythm that is already proven walking is only put on
  /// probation (see [bicycleOverrideSpm]) so a wrong guess cannot lose steps.
  GateDecision updateContext(MotionContext c, [DateTime? at]) {
    final blocks = c == MotionContext.vehicle || c == MotionContext.bicycle;
    if (!blocks) {
      if (_contextBlocks && at != null) {
        // Wait for [releaseDelay]; steps meanwhile stay in [_blocked].
        _releaseAt ??= at.add(releaseDelay);
        _releaseTo = c;
        return GateDecision.none;
      }
      _release(c);
      return GateDecision.none;
    }
    final wasBlocking = _contextBlocks;
    _releaseAt = null;
    _context = c;
    if (!wasBlocking) _blockedSince = at;
    if (_mode != GateMode.passive || _override || wasBlocking) return GateDecision.none;
    final dropped = pendingSteps;
    _pending.clear();
    _recent.clear();
    _walking = false;
    return GateDecision(0, dropped);
  }

  MotionContext _releaseTo = MotionContext.unknown;

  void _maybeRelease(DateTime now) {
    final r = _releaseAt;
    if (r != null && !now.isBefore(r)) _release(_releaseTo);
  }

  void _release(MotionContext c) {
    _context = c;
    _releaseAt = null;
    _blockedSince = null;
    _override = false;
    // Judge the steps held during the release delay normally.
    _pending.addAll(_blocked);
    _blocked.clear();
  }

  /// Latest accelerometer-derived cadence estimate (see [AccelCadenceEstimator]).
  void updateAccelCadence(double? spm) => _accelSpm = spm;

  /// Feed a step-counter delta observed at [at]. Returns what was committed.
  GateDecision addSteps(int delta, DateTime at) {
    if (delta <= 0) return GateDecision.none;

    if (_mode == GateMode.off) {
      _lastEvent = at;
      return GateDecision(0, delta);
    }

    _maybeRelease(at);
    var rejected = 0;
    final last = _lastEvent;
    if (last != null) {
      final gap = at.difference(last);
      if (gap > maxGap) {
        final implied = delta * 60000 / gap.inMilliseconds;
        final lateDelivery = gap <= maxDeliveryGap && implied >= minSpm && implied <= maxSpm;
        // Bout ended: anything still unverified was not real walking.
        if (!lateDelivery) rejected += _endBout();
      }
    }
    _lastEvent = at;

    if (_mode == GateMode.workout) {
      _recent.add(_Pending(at, delta));
      _trim(_recent, at);
      _walking = true;
      return GateDecision(delta, 0);
    }

    if (vehicleDetected) {
      _blocked.add(_Pending(at, delta));
      if (_span(_blocked) >= overrideWindow) {
        if (_isSteadyWalk(_blocked, _overrideSpm)) {
          final accepted = _blocked.fold<int>(0, (a, p) => a + p.steps);
          _recent
            ..clear()
            ..addAll(_blocked);
          _trim(_recent, at);
          _blocked.clear();
          _override = true;
          _walking = true;
          return GateDecision(accepted, rejected);
        }
        final steady = _spm(_blocked) >= minSpm && _spm(_blocked) <= maxSpm;
        while (_blocked.length > 1 && _span(_blocked) >= overrideWindow) {
          final n = _blocked.removeAt(0).steps;
          rejected += n;
          if (steady) _held += n;
        }
      }
      return GateDecision(0, rejected);
    }

    final shaking = (_accelSpm ?? 0) > shakeSpm;

    if (_walking) {
      _recent.add(_Pending(at, delta));
      _trim(_recent, at);
      final spm = _spm(_recent);
      final windowFull = _span(_recent) >= validationWindow * 0.5;
      if (shaking || (windowFull && (spm < minSpm || spm > maxSpm))) {
        // Rhythm broke (e.g. phone started being shaken). Re-validate.
        _walking = false;
        _recent.clear();
        _pending.add(_Pending(at, delta));
        return GateDecision(0, rejected);
      }
      return GateDecision(delta, rejected);
    }

    _pending.add(_Pending(at, delta));
    if (shaking) {
      // Running is as violent as shaking but keeps an even, fast rhythm for a
      // long time. Hold the steps until that is proven instead of losing them.
      if (_span(_pending) < overrideWindow) return GateDecision(0, rejected);
      if (!_isSteadyWalk(_pending, runningSpm)) {
        rejected += pendingSteps;
        _pending.clear();
        return GateDecision(0, rejected);
      }
    }

    if (_span(_pending) > validationWindow) {
      final spm = _spm(_pending);
      if (spm >= minSpm && spm <= maxSpm) {
        final accepted = pendingSteps;
        _recent
          ..clear()
          ..addAll(_pending);
        _pending.clear();
        _walking = true;
        return GateDecision(accepted, rejected);
      }
      // Too fast / too slow: slide the window forward, dropping the oldest.
      while (_pending.length > 1 && _span(_pending) > validationWindow) {
        rejected += _pending.removeAt(0).steps;
      }
    }
    return GateDecision(0, rejected);
  }

  /// Steps the OS delivers as a batched backlog (non-wakeup step counters
  /// hold events while the screen is off and flush them all at once). Their
  /// arrival times are meaningless, so judge them by the whole interval since
  /// the previous reading: credit them when that interval is long enough and
  /// the implied cadence is humanly possible, and the user wasn't in a vehicle.
  /// Returns the number of steps to commit. [at] is the time of this reading;
  /// with it, only the part of the interval spent in a vehicle is dropped.
  int acceptBacklog(int delta, Duration sinceLastReading, [DateTime? at]) {
    if (delta <= 0) return 0;
    if (sinceLastReading < validationWindow) return 0;
    if (_mode == GateMode.off) {
      // Keep only the steps walked before counting was switched off.
      final since = _modeSince;
      if (at == null || since == null) return 0;
      final before = since.difference(at.subtract(sinceLastReading)).inMilliseconds;
      if (before <= 0) return 0;
      return (delta * before / sinceLastReading.inMilliseconds).round().clamp(0, delta);
    }
    final spm = delta / (sinceLastReading.inMilliseconds / 60000);
    // Events may have been taken up to ~10 s before the previous reading.
    final slackSpm = delta / ((sinceLastReading.inMilliseconds + 10000) / 60000);
    if (slackSpm > maxSpm) return 0;
    var accepted = at == null ? delta : (delta * _countedShare(at.subtract(sinceLastReading), at)).round();
    if (accepted <= 0) return 0;
    if (vehicleDetected && spm < _overrideSpm) {
      final since = _blockedSince;
      if (at != null && since != null) {
        final start = at.subtract(sinceLastReading);
        final before = since.difference(start);
        if (before > Duration.zero) {
          // Walked first, then got on: keep the share from before the ride.
          accepted = (accepted * before.inMilliseconds / sinceLastReading.inMilliseconds).round().clamp(0, accepted);
        } else if (sinceLastReading <= contextTtl) {
          if (spm >= minSpm) _held += delta;
          return 0;
        }
      } else if (sinceLastReading <= contextTtl) {
        return 0;
      }
    }
    // A short batch in the middle of a walk keeps the rhythm alive; a long
    // backlog ends any live bout and the next live steps re-validate.
    _endBout();
    if (at != null) {
      _lastEvent = at;
      if (sinceLastReading <= maxDeliveryGap && spm >= minSpm && spm <= maxSpm) {
        _recent
          ..add(_Pending(at.subtract(sinceLastReading), 0))
          ..add(_Pending(at, accepted));
        _walking = !vehicleDetected;
      }
    }
    return accepted;
  }

  /// Call periodically (e.g. every second). Expires a stale pending buffer
  /// once the sensor can no longer be holding steps back.
  GateDecision tick(DateTime now) {
    _maybeRelease(now);
    final last = _lastEvent;
    if (last == null || now.difference(last) <= maxDeliveryGap) return GateDecision.none;
    if (!_walking && _pending.isEmpty && _blocked.isEmpty && _recent.isEmpty) return GateDecision.none;
    return GateDecision(0, _endBout());
  }

  /// Fast enough and even enough to be someone on their feet.
  bool _isSteadyWalk(List<_Pending> l, double floor) {
    final spm = _spm(l);
    if (spm < floor || spm > maxSpm) return false;
    if (l.length < 12) return true; // batched delivery: gaps were checked on arrival
    final start = l.first.at;
    final quarter = _span(l).inMilliseconds / 4;
    final parts = List<int>.filled(4, 0);
    for (final p in l.skip(1)) {
      parts[(p.at.difference(start).inMilliseconds / quarter).floor().clamp(0, 3)] += p.steps;
    }
    final mean = parts.reduce((a, b) => a + b) / 4;
    return parts.every((n) => n >= mean * 0.6);
  }

  void _trim(List<_Pending> list, DateTime now) {
    while (list.length > 2 && now.difference(list.first.at) > validationWindow) {
      list.removeAt(0);
    }
  }

  static Duration _span(List<_Pending> l) => l.length < 2 ? Duration.zero : l.last.at.difference(l.first.at);

  /// Steps per minute across the buffer. The first event's steps happened
  /// before the window started, so they are excluded from the rate.
  static double _spm(List<_Pending> l) {
    if (l.length < 2) return 0;
    final secs = _span(l).inMilliseconds / 1000;
    if (secs <= 0) return 0;
    final steps = l.skip(1).fold<int>(0, (a, p) => a + p.steps);
    return steps / secs * 60;
  }
}

/// Splits [steps] credited from a backlog evenly over the time between two
/// counter readings, in [bucket]-sized slices aligned to the UTC epoch.
///
/// Without a foreground service the hardware counter is read only when the
/// app runs, so a backlog can span hours or midnight. Spreading it keeps
/// daily and hourly totals close to when the walking actually happened,
/// instead of piling everything onto the moment the app was reopened.
/// Returns (time inside slice, steps) pairs whose steps sum to [steps].
List<(DateTime, int)> spreadBacklog(
  int steps,
  DateTime from,
  DateTime to, {
  Duration bucket = const Duration(minutes: 15),
}) {
  if (steps <= 0) return const [];
  final startMs = from.toUtc().millisecondsSinceEpoch;
  final endMs = to.toUtc().millisecondsSinceEpoch;
  final total = endMs - startMs;
  if (total <= bucket.inMilliseconds) return [(to, steps)];
  final b = bucket.inMilliseconds;
  final out = <(DateTime, int)>[];
  var given = 0;
  var cursor = startMs;
  while (cursor < endMs) {
    final sliceEnd = ((cursor ~/ b) + 1) * b;
    final end = sliceEnd < endMs ? sliceEnd : endMs;
    // Cumulative rounding keeps the sum exact.
    final share = ((end - startMs) * steps / total).round() - given;
    if (share > 0) {
      out.add((DateTime.fromMillisecondsSinceEpoch(cursor + (end - cursor) ~/ 2, isUtc: true), share));
      given += share;
    }
    cursor = end;
  }
  return out;
}
