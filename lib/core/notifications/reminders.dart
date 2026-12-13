import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../state/activity_state.dart';
import '../state/app_settings.dart';

/// Both reminders are off until the user turns them on.
class ReminderSettings {
  const ReminderSettings({this.walk = false, this.walkMinute = 18 * 60, this.water = false});
  final bool walk;

  /// Minute of the day for the walk reminder.
  final int walkMinute;
  final bool water;

  ReminderSettings copyWith({bool? walk, int? walkMinute, bool? water}) => ReminderSettings(
        walk: walk ?? this.walk,
        walkMinute: walkMinute ?? this.walkMinute,
        water: water ?? this.water,
      );
}

/// A notification that repeats daily from [first] (local wall-clock time).
class PlannedReminder {
  const PlannedReminder(this.id, this.first, this.title, this.body);
  final int id;
  final DateTime first;
  final String title;
  final String body;
}

const _waterHours = [11, 14, 17, 20];

/// What should be scheduled now. When today's goal is already reached the walk
/// reminder starts tomorrow, so nobody is nagged after finishing.
List<PlannedReminder> planReminders(ReminderSettings s, {required DateTime now, required bool goalReached}) {
  DateTime next(int minute, {bool skipToday = false}) {
    final today = DateTime(now.year, now.month, now.day, minute ~/ 60, minute % 60);
    return today.isAfter(now) && !skipToday
        ? today
        : DateTime(now.year, now.month, now.day + 1, minute ~/ 60, minute % 60);
  }

  return [
    if (s.walk)
      PlannedReminder(1, next(s.walkMinute, skipToday: goalReached), 'Time for a walk',
          'Open AeroStep to see how many steps are left today.'),
    if (s.water)
      for (final (i, h) in _waterHours.indexed)
        PlannedReminder(10 + i, next(h * 60), 'Drink some water', 'Tap to log a glass in AeroStep.'),
  ];
}

class ReminderNotifier extends Notifier<ReminderSettings> {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  @override
  ReminderSettings build() {
    final p = ref.watch(sharedPrefsProvider);
    // Reaching the goal moves today's walk reminder to tomorrow.
    ref.listen(activityProvider.select((a) => a.steps > 0 && a.remaining == 0), (prev, reached) {
      if (reached && state.walk) apply();
    });
    return ReminderSettings(
      walk: p.getBool('remind_walk') ?? false,
      walkMinute: p.getInt('remind_walk_minute') ?? 18 * 60,
      water: p.getBool('remind_water') ?? false,
    );
  }

  /// Saves and reschedules. Returns false when Android refused notifications;
  /// the switch then stays off.
  Future<bool> update(ReminderSettings next) async {
    final turningOn = (next.walk && !state.walk) || (next.water && !state.water);
    if (turningOn && !await _askPermission()) return false;
    state = next;
    final p = ref.read(sharedPrefsProvider);
    await p.setBool('remind_walk', next.walk);
    await p.setInt('remind_walk_minute', next.walkMinute);
    await p.setBool('remind_water', next.water);
    await apply();
    return true;
  }

  /// (Re)schedules everything from the current settings. Safe to call often.
  Future<void> apply() async {
    if (kAeroDemoMode || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      await _init();
      await _plugin.cancelAllPendingNotifications();
      final a = ref.read(activityProvider);
      final plan = planReminders(state, now: DateTime.now(), goalReached: a.steps > 0 && a.remaining == 0);
      for (final r in plan) {
        final t = r.first;
        await _plugin.zonedSchedule(
          id: r.id,
          title: r.title,
          body: r.body,
          scheduledDate: tz.TZDateTime(tz.local, t.year, t.month, t.day, t.hour, t.minute),
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'aerostep_reminders',
              'Reminders',
              channelDescription: 'Walk and water reminders you turned on',
            ),
            iOS: DarwinNotificationDetails(),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
    } catch (e) {
      debugPrint('Reminders: $e');
    }
  }

  Future<void> _init() async {
    if (!_ready) {
      tzdata.initializeTimeZones();
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_walk'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      _ready = true;
    }
    // The user may have travelled since the last call.
    tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
  }

  Future<bool> _askPermission() async {
    try {
      await _init();
      if (Platform.isAndroid) {
        final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await a?.requestNotificationsPermission();
        return await a?.areNotificationsEnabled() ?? false;
      }
      final i = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      return await i?.requestPermissions(alert: true, sound: true) ?? false;
    } catch (e) {
      debugPrint('Reminders permission: $e');
      return false;
    }
  }
}

final reminderProvider = NotifierProvider<ReminderNotifier, ReminderSettings>(ReminderNotifier.new);
