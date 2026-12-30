import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../state/app_settings.dart';
import 'step_recorder.dart';

/// Whether the phone lets AeroStep count at all.
enum StepAccess { ok, denied, noSensor, recorderBlocked }

/// Without this the counter would silently stay at 0.
class StepAccessNotifier extends Notifier<StepAccess> {
  @override
  StepAccess build() => StepAccess.ok;

  Future<void> check() async {
    if (!Platform.isAndroid || state == StepAccess.noSensor) return;
    try {
      final granted = await Permission.activityRecognition.isGranted;
      if (!granted) {
        state = StepAccess.denied;
        return;
      }
      const recorder = StepRecorder();
      final blocked = !(ref.read(sharedPrefsProvider).getBool(_ignoreKey) ?? false) &&
          !await recorder.subscribe() &&
          await recorder.canFix();
      state = blocked ? StepAccess.recorderBlocked : StepAccess.ok;
    } catch (e) {
      debugPrint('StepAccess: $e');
    }
  }

  static const _ignoreKey = 'recorder_card_dismissed';

  /// Steps still count without the recorder, so the user may say no.
  void ignoreRecorder() {
    ref.read(sharedPrefsProvider).setBool(_ignoreKey, true);
    state = StepAccess.ok;
  }

  void sensorMissing() {
    if (Platform.isAndroid) state = StepAccess.noSensor;
  }
}

final stepAccessProvider = NotifierProvider<StepAccessNotifier, StepAccess>(StepAccessNotifier.new);
