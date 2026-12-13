import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pedometer/pedometer_controller.dart';
import 'app_settings.dart';

/// When the user paused step counting, or null while counting normally. It
/// stays paused across restarts until they resume.
class CountingPauseNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    final ms = ref.watch(sharedPrefsProvider).getInt(PedometerController.pausedAtKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  void set({required bool paused}) {
    if (paused == (state != null)) return;
    final now = DateTime.now();
    ref.read(pedometerControllerProvider).setCountingPaused(paused, now);
    state = paused ? now : null;
  }
}

final countingPauseProvider = NotifierProvider<CountingPauseNotifier, DateTime?>(CountingPauseNotifier.new);
