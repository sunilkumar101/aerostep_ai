import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'health_dedup.dart';

/// Steps with their real times, recorded on the phone by Google Play services
/// while AeroStep is closed (native code in `StepRecorder.kt`). Kept for up to
/// 10 days, without an account and without any upload. Every call answers
/// null / false where it is not available, and the app then estimates.
class StepRecorder {
  const StepRecorder();

  static const _channel = MethodChannel('aerostep/steps');

  Future<T?> _call<T>(String method, [Object? args]) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<T>(method, args).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('StepRecorder.$method: $e');
      return null;
    }
  }

  /// True when recording is on.
  Future<bool> subscribe() async => await _call<bool>('subscribe') ?? false;

  /// Recording is blocked by a Play services setting the user can change.
  Future<bool> canFix() async => await _call<bool>('canFix') ?? false;
  Future<void> fix() => _call<bool>('fix');

  /// Changes with every restart of the phone, which sets its counter to 0.
  Future<int?> bootCount() async {
    final n = await _call<int>('bootCount');
    return n == null || n < 0 ? null : n;
  }

  /// Null when recording is off.
  Future<DateTime?> recordedSince() async {
    final ms = await _call<int>('recordedSince');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<List<StepSample>?> read(DateTime from, DateTime to) async {
    final rows = await _call<List<Object?>>(
      'read',
      {'from': from.millisecondsSinceEpoch, 'to': to.millisecondsSinceEpoch},
    );
    return rows?.map((r) {
      final v = (r! as List).cast<int>();
      return StepSample(
        DateTime.fromMillisecondsSinceEpoch(v[0]),
        DateTime.fromMillisecondsSinceEpoch(v[1]),
        v[2],
      );
    }).toList();
  }
}
