import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pedometer/streak.dart';
import '../state/activity_state.dart';
import '../state/app_settings.dart';

/// Pushes live numbers to the native home-screen widgets (Android RemoteViews
/// providers + iOS WidgetKit extension) and handles the interactive +250 ml tap.
abstract final class HomeWidgetBridge {
  /// Shared App Group so the WidgetKit extension can read the values.
  static const appGroupId = 'group.com.sunilkhatri.aerostep';
  static const iOSSmall = 'AeroStepSmallWidget';
  static const iOSBento = 'AeroStepBentoWidget';
  static const androidSmall = 'com.sunilkhatri.aerostep.AeroStepSmallWidgetProvider';
  static const androidBento = 'com.sunilkhatri.aerostep.AeroStepBentoWidgetProvider';

  static Future<void> init() async {
    try {
      if (Platform.isIOS) await HomeWidget.setAppGroupId(appGroupId);
      await HomeWidget.registerInteractivityCallback(homeWidgetInteraction);
    } catch (e) {
      debugPrint('HomeWidgetBridge.init: $e');
    }
  }

  static Object? _last;

  /// [countedUntil] is the moment the step total is complete up to; the
  /// Android widgets add what is walked after it while the app is closed.
  static Future<void> push(
    ActivitySnapshot a,
    int hydrationMl, {
    required UserProfile profile,
    required bool paused,
    DateTime? countedUntil,
  }) async {
    // Numbers belong to a day, so a widget never shows old steps as today's.
    final now = DateTime.now();
    final day = dayKey(now);
    final next = (day, a.steps, a.goal, a.kcal, hydrationMl, profile.strideLengthM, profile.weightKg, paused);
    if (next == _last) return;
    _last = next;
    try {
      await Future.wait([
        HomeWidget.saveWidgetData<String>('steps_day', day),
        HomeWidget.saveWidgetData<String>('steps_at', '${(countedUntil ?? now).millisecondsSinceEpoch}'),
        HomeWidget.saveWidgetData<int>('stride_cm', (profile.strideLengthM * 100).round()),
        HomeWidget.saveWidgetData<int>('weight_kg', profile.weightKg.round()),
        HomeWidget.saveWidgetData<bool>('paused', paused),
        HomeWidget.saveWidgetData<String>('water_day', day),
        HomeWidget.saveWidgetData<int>('steps', a.steps),
        HomeWidget.saveWidgetData<int>('goal', a.goal),
        HomeWidget.saveWidgetData<int>('kcal', a.kcal),
        HomeWidget.saveWidgetData<int>('hydration_ml', hydrationMl),
      ]);
      await _refresh();
    } catch (e) {
      debugPrint('HomeWidgetBridge.push: $e');
    }
  }

  static Future<void> _refresh() async {
    await HomeWidget.updateWidget(qualifiedAndroidName: androidSmall, iOSName: iOSSmall);
    await HomeWidget.updateWidget(qualifiedAndroidName: androidBento, iOSName: iOSBento);
  }
}

/// Runs in a background isolate when the widget's +250ml button is tapped.
@pragma('vm:entry-point')
Future<void> homeWidgetInteraction(Uri? uri) async {
  if (uri?.host != 'water') return;
  WidgetsFlutterBinding.ensureInitialized();
  final ml = int.tryParse(uri?.queryParameters['ml'] ?? '') ?? 250;
  final prefs = await SharedPreferences.getInstance();
  final n = DateTime.now();
  final today = '${n.year}-${n.month}-${n.day}';
  final current = prefs.getString('hydration_day') == today ? (prefs.getInt('hydration_ml') ?? 0) : 0;
  final next = current + ml;
  await prefs.setString('hydration_day', today);
  await prefs.setInt('hydration_ml', next);
  await HomeWidget.saveWidgetData<String>('water_day', dayKey(n));
  await HomeWidget.saveWidgetData<int>('hydration_ml', next);
  await HomeWidget.updateWidget(
    qualifiedAndroidName: HomeWidgetBridge.androidBento,
    iOSName: HomeWidgetBridge.iOSBento,
  );
}
