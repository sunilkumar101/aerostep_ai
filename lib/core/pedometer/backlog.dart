/// Puts steps taken while the app was closed on the hours and days they were
/// walked. The phone's counter only gives a total, so on its own two days of
/// steps would be averaged and old steps would show up as today's.
library;

import 'dart:math' as math;

import 'health_dedup.dart';

const _bucketMs = bucketMinutes * 60 * 1000;

/// Play services may still be holding back the newest steps for this long.
const recorderLag = Duration(minutes: 30);
const _lagSpm = 130;

/// Steps in [samples] that fall inside [from]..[to].
double recordedIn(Iterable<StepSample> samples, DateTime from, DateTime to) {
  var sum = 0.0;
  for (final s in samples) {
    final length = s.to.difference(s.from).inMilliseconds;
    if (length <= 0) {
      if (!s.from.isBefore(from) && s.from.isBefore(to)) sum += s.steps;
      continue;
    }
    final start = s.from.isAfter(from) ? s.from : from;
    final end = s.to.isBefore(to) ? s.to : to;
    final overlap = end.difference(start).inMilliseconds;
    if (overlap > 0) sum += s.steps * overlap / length;
  }
  return sum;
}

/// Splits [steps] taken between two counter readings at [from] and [to].
///
/// With [recorded] steps (known from [recordedSince] on) each step lands where
/// it was recorded. What the recorder does not explain goes to the time it did
/// not cover, then to the last minutes, which it may not have delivered yet.
/// Without a recording the steps are estimated with [spreadBacklog].
/// Returns (time, steps) pairs whose steps sum to [steps].
List<(DateTime, int)> placeBacklog(
  int steps,
  DateTime from,
  DateTime to, {
  List<StepSample>? recorded,
  DateTime? recordedSince,
}) {
  if (steps <= 0) return const [];
  if (recorded == null || recordedSince == null || !recordedSince.isBefore(to)) {
    return spreadBacklog(steps, from, to);
  }
  final samples = [
    for (final s in recorded)
      if (s.steps > 0 && s.to.isAfter(from) && s.from.isBefore(to)) s,
  ];
  final known = recordedIn(samples, from, to);
  final weights = <int, double>{};
  void add(Map<int, double> parts) => parts.forEach((k, v) => weights[k] = (weights[k] ?? 0) + v);

  if (known > 0) {
    add(_recordedBuckets(samples, from, to, math.min(1, steps / known)));
  }
  var left = steps - known;
  if (left > 0.5) {
    if (recordedSince.difference(from) > const Duration(minutes: bucketMinutes)) {
      // Recording started part-way: the rest was walked before it.
      add(_estimate(left, from, recordedSince));
    } else {
      final heard = samples.fold(from, (DateTime a, s) => s.to.isAfter(a) ? s.to : a);
      final lagStart = to.subtract(recorderLag);
      final tail = heard.isAfter(lagStart) ? heard : lagStart;
      final late = math.min(left, math.max(0, to.difference(tail).inMilliseconds) / 60000 * _lagSpm);
      if (late > 0) add(_estimate(late.toDouble(), tail, to));
      left -= late;
      if (left > 0.5) {
        add(known > 0 ? _recordedBuckets(samples, from, to, left / known) : _estimate(left, from, to));
      }
    }
  }
  return _round(weights, steps, from, to);
}

/// Splits [steps] over the time between two counter readings when nothing
/// better is known, in 15-minute slices. Night hours get almost nothing, so a
/// long gap is not credited while the user slept.
List<(DateTime, int)> spreadBacklog(int steps, DateTime from, DateTime to) {
  if (steps <= 0) return const [];
  if (to.difference(from).inMilliseconds <= _bucketMs) return [(to, steps)];
  return _round(_estimate(steps.toDouble(), from, to), steps, from, to);
}

double _hourWeight(DateTime utc) {
  final h = utc.toLocal().hour;
  return h >= 7 && h < 23 ? 1 : 0.02;
}

/// Bucket start (UTC ms) -> share of [steps].
Map<int, double> _estimate(double steps, DateTime from, DateTime to) {
  final startMs = from.millisecondsSinceEpoch, endMs = to.millisecondsSinceEpoch;
  if (endMs <= startMs) return {bucketStartMs(to): steps};
  final w = <int, double>{};
  for (var b = startMs - startMs % _bucketMs; b < endMs; b += _bucketMs) {
    final overlap = math.min(endMs, b + _bucketMs) - math.max(startMs, b);
    w[b] = overlap * _hourWeight(DateTime.fromMillisecondsSinceEpoch(b));
  }
  final total = w.values.fold(0.0, (a, x) => a + x);
  return w.map((k, v) => MapEntry(k, v * steps / total));
}

Map<int, double> _recordedBuckets(List<StepSample> samples, DateTime from, DateTime to, double scale) {
  final out = <int, double>{};
  for (final s in samples) {
    final a = math.max(s.from.millisecondsSinceEpoch, from.millisecondsSinceEpoch);
    final z = math.min(s.to.millisecondsSinceEpoch, to.millisecondsSinceEpoch);
    final length = s.to.difference(s.from).inMilliseconds;
    if (length <= 0) {
      final b = a - a % _bucketMs;
      out[b] = (out[b] ?? 0) + s.steps * scale;
      continue;
    }
    for (var b = a - a % _bucketMs; b < z; b += _bucketMs) {
      final overlap = math.min(z, b + _bucketMs) - math.max(a, b);
      out[b] = (out[b] ?? 0) + s.steps * scale * overlap / length;
    }
  }
  return out;
}

/// Whole steps that add up to exactly [steps] (cumulative rounding).
List<(DateTime, int)> _round(Map<int, double> weights, int steps, DateTime from, DateTime to) {
  final keys = weights.keys.toList()..sort();
  final total = weights.values.fold(0.0, (a, x) => a + x);
  if (total <= 0) return [(to, steps)];
  final startMs = from.millisecondsSinceEpoch, endMs = to.millisecondsSinceEpoch;
  final out = <(DateTime, int)>[];
  var seen = 0.0;
  var given = 0;
  for (final b in keys) {
    seen += weights[b]!;
    final n = (seen / total * steps).round() - given;
    if (n <= 0) continue;
    given += n;
    final mid = (math.max(startMs, b) + math.min(endMs, b + _bucketMs)) ~/ 2;
    out.add((DateTime.fromMillisecondsSinceEpoch(mid, isUtc: true), n));
  }
  return out;
}
