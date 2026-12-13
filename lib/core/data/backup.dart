import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pedometer/streak.dart';
import 'aero_database.dart';

/// Thrown when a chosen file is not a usable AeroStep backup.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
}

class RestoreSummary {
  const RestoreSummary({required this.days, required this.workouts});
  final int days;
  final int workouts;
}

/// One file with the user's history and personal settings. The app has no
/// server: the user saves the file wherever they like and opens it again on a
/// new phone. Restoring merges, so it never lowers or duplicates steps.
abstract final class Backup {
  static const _format = 'aerostep-backup';
  static const _version = 1;

  /// Settings worth moving. Sensor baselines, consent and passes stay behind:
  /// they belong to one phone.
  static const _keys = {
    'profile_name',
    'step_goal',
    'stride_m',
    'weight_kg',
    'theme_mode',
    'auto_pause_vehicles',
    'streak_shields',
    'squad_friends',
    'trails_v1',
    'remind_walk',
    'remind_walk_minute',
    'remind_water',
  };
  static const _prefixes = ['stride_m_', 'effort_'];

  static bool _wanted(String key) => _keys.contains(key) || _prefixes.any(key.startsWith);

  static Future<String> export(AeroDatabase db, SharedPreferences prefs, {DateTime? now}) async {
    final steps = await db.select(db.stepBuckets).get();
    final water = await db.select(db.hydrationLogs).get();
    final workouts = await db.select(db.workouts).get();
    return jsonEncode({
      'format': _format,
      'version': _version,
      'created': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'steps': [for (final r in steps) [r.bucketStartUtc, r.phoneSteps, r.healthSteps, r.offsetMinutes]],
      'water': [for (final r in water) [r.atUtc, r.offsetMinutes, r.ml]],
      'workouts': [
        for (final w in workouts)
          [w.type, w.startUtc, w.offsetMinutes, w.activeSeconds, w.steps, w.distanceKm, w.kcal],
      ],
      'shielded': (await db.loadShieldedDays()).toList(),
      'settings': {for (final k in prefs.getKeys().where(_wanted)) k: prefs.get(k)},
    });
  }

  static Future<RestoreSummary> restore(AeroDatabase db, SharedPreferences prefs, String content) async {
    final Map<String, dynamic> j;
    try {
      j = jsonDecode(content) as Map<String, dynamic>;
    } catch (_) {
      throw const BackupException('This is not an AeroStep backup file.');
    }
    if (j['format'] != _format) throw const BackupException('This is not an AeroStep backup file.');
    if ((j['version'] as int? ?? 0) > _version) {
      throw const BackupException('This backup was made by a newer AeroStep. Update the app first.');
    }
    final days = <String>{};
    var addedWorkouts = 0;
    try {
      await db.transaction(() async {
        for (final r in (j['steps'] as List).cast<List<dynamic>>()) {
          final [start as int, phone as int, health as int, offset as int] = r;
          if (phone < 0 || health < 0) throw const FormatException();
          await db.mergeBucket(start, phone, health, offset);
          days.add(LedgerEntry(
            utc: DateTime.fromMillisecondsSinceEpoch(start, isUtc: true),
            offsetMinutes: offset,
            steps: 0,
          ).localDay);
        }
        final water = {for (final r in await db.select(db.hydrationLogs).get()) r.atUtc};
        for (final r in (j['water'] as List).cast<List<dynamic>>()) {
          if (!water.add(r[0] as int)) continue;
          await db.into(db.hydrationLogs).insert(HydrationLogsCompanion.insert(
                atUtc: r[0] as int,
                offsetMinutes: r[1] as int,
                ml: r[2] as int,
              ));
        }
        final known = {for (final w in await db.select(db.workouts).get()) (w.type, w.startUtc)};
        for (final r in (j['workouts'] as List).cast<List<dynamic>>()) {
          if (!known.add((r[0] as String, r[1] as int))) continue;
          addedWorkouts++;
          await db.addWorkout(WorkoutsCompanion.insert(
            type: r[0] as String,
            startUtc: r[1] as int,
            offsetMinutes: r[2] as int,
            activeSeconds: r[3] as int,
            steps: r[4] as int,
            distanceKm: Value((r[5] as num?)?.toDouble()),
            kcal: r[6] as int,
          ));
        }
        await db.markShielded((j['shielded'] as List).cast<String>());
      });
    } catch (_) {
      // The transaction rolled back: nothing was changed.
      throw const BackupException('This backup file is damaged. Nothing was changed.');
    }
    for (final e in (j['settings'] as Map<String, dynamic>? ?? const {}).entries) {
      if (!_wanted(e.key)) continue;
      switch (e.value) {
        case final bool v:
          await prefs.setBool(e.key, v);
        case final int v:
          // JSON has no double/int difference for whole numbers such as 70.
          e.key.startsWith('stride_m') || e.key == 'weight_kg'
              ? await prefs.setDouble(e.key, v.toDouble())
              : await prefs.setInt(e.key, v);
        case final double v:
          await prefs.setDouble(e.key, v);
        case final String v:
          await prefs.setString(e.key, v);
        case final List<dynamic> v:
          await prefs.setStringList(e.key, v.whereType<String>().toList());
      }
    }
    return RestoreSummary(days: days.length, workouts: addedWorkouts);
  }

  /// Spreadsheet files: one row per day, and one row per workout.
  static Future<({String days, String workouts})> csv(
    AeroDatabase db, {
    required double strideM,
    required double weightKg,
  }) async {
    final steps = dailyTotals(await db.entriesSince(DateTime.utc(2000)));
    String day(int utcMs, int offset) =>
        dayKey(DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).add(Duration(minutes: offset)));
    final water = <String, int>{};
    for (final r in await db.select(db.hydrationLogs).get()) {
      final d = day(r.atUtc, r.offsetMinutes);
      water[d] = (water[d] ?? 0) + r.ml;
    }
    final keys = {...steps.keys, ...water.keys}.toList()..sort();
    final days = StringBuffer('date,steps,distance_km_estimate,calories_estimate,water_ml\r\n');
    for (final k in keys) {
      final s = steps[k] ?? 0;
      days.write('$k,$s,${(s * strideM / 1000).toStringAsFixed(2)},${(s * 0.04 * weightKg / 70).round()},${water[k] ?? 0}\r\n');
    }
    final out = StringBuffer('start,type,minutes,steps,distance_km,calories\r\n');
    for (final w in (await db.workoutsSince(DateTime.utc(2000))).reversed) {
      final t = DateTime.fromMillisecondsSinceEpoch(w.startUtc, isUtc: true).add(Duration(minutes: w.offsetMinutes));
      final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      out.write('${dayKey(t)} $hm,${w.type},${(w.activeSeconds / 60).toStringAsFixed(1)},${w.steps},'
          '${w.distanceKm?.toStringAsFixed(2) ?? ''},${w.kcal}\r\n');
    }
    return (days: days.toString(), workouts: out.toString());
  }
}

/// True when the app data was moved to another installation (Android backup or
/// phone transfer). The step counter of this phone then has nothing to do with
/// the saved baseline, so it must be forgotten.
bool isMovedInstall({required int? savedInstallMs, required int installMs, required int updateMs}) =>
    savedInstallMs == null ? installMs == updateMs : savedInstallMs != installMs;
