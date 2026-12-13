import 'package:flutter/material.dart';

import '../pedometer/cadence_gate.dart';

/// Effort chosen by the user for machines whose power the phone cannot see.
enum Effort {
  light('Light'),
  moderate('Moderate'),
  hard('Hard');

  const Effort(this.label);
  final String label;
}

enum WorkoutType {
  walk('Walk', Icons.directions_walk_rounded, GateMode.workout),
  run('Run', Icons.directions_run_rounded, GateMode.workout),
  treadmill('Treadmill', Icons.fitness_center_rounded, GateMode.workout),
  elliptical('Elliptical', Icons.sync_alt_rounded, GateMode.workout),
  cycling('Cycling', Icons.directions_bike_rounded, GateMode.cycling);

  const WorkoutType(this.label, this.icon, this.gateMode);
  final String label;
  final IconData icon;
  final GateMode gateMode;

  bool get countsSteps => this != cycling;

  /// The machine (or bike computer) shows a better figure than the phone can
  /// estimate, so the summary lets the user type it in.
  bool get asksForDisplay => this == treadmill || this == elliptical || this == cycling;

  /// Calories depend on the effort the user picks, not on step rate.
  bool get usesEffort => this == elliptical || this == cycling;

  String get tip => switch (this) {
        walk || run => 'Keep the phone in your pocket or hand. No GPS is used.',
        treadmill => 'Keep the phone in your pocket, not on the machine: it counts by feeling your steps.',
        elliptical => 'Keep the phone in your pocket. The motion is smooth, so steps are an estimate.',
        cycling => 'Pedalling is not counted as steps. Time and calories are tracked.',
      };

  static WorkoutType parse(String? name) =>
      WorkoutType.values.firstWhere((t) => t.name == name, orElse: () => WorkoutType.walk);

  /// Gross MET (2024 Compendium of Physical Activities, pacompendium.com).
  /// Walking and running interpolate on speed; machines use [effort].
  double met({required double speedKmh, required Effort effort}) => switch (this) {
        walk || treadmill || run => _onFootMet(speedKmh),
        // 02048 moderate 5.0, 02049 vigorous 9.0; light is below moderate.
        elliptical => switch (effort) { Effort.light => 4.0, Effort.moderate => 5.0, Effort.hard => 9.0 },
        // Stationary 50 W 4.0, 90-100 W 6.0, 126-150 W 8.0.
        cycling => switch (effort) { Effort.light => 4.0, Effort.moderate => 6.0, Effort.hard => 8.0 },
      };

  /// (km/h, MET) at the middle of each Compendium speed band.
  static const _table = [(0.0, 1.5), (3.5, 3.0), (4.3, 3.5), (5.1, 3.8), (6.0, 4.8), (6.8, 5.8), (8.2, 8.5), (9.9, 9.3), (11.3, 11.0), (12.9, 12.0)];

  static double _onFootMet(double kmh) {
    if (kmh <= 0) return _table.first.$2;
    for (var i = 1; i < _table.length; i++) {
      final (x1, y1) = _table[i];
      if (kmh > x1) continue;
      final (x0, y0) = _table[i - 1];
      return y0 + (y1 - y0) * (kmh - x0) / (x1 - x0);
    }
    return _table.last.$2;
  }
}

/// kcal = MET x kg x hours (includes resting energy, the usual convention).
int kcalFor(double met, double weightKg, Duration active) => (met * weightKg * active.inSeconds / 3600).round();
