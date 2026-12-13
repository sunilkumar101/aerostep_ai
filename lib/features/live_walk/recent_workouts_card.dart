import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/data/aero_database.dart';
import '../../core/data/database_provider.dart';
import '../../core/pedometer/pedometer_controller.dart';
import '../../core/workout/workout_session.dart';
import '../../core/workout/workout_type.dart';
import '../../design_system/design_system.dart';

/// Saved workouts of the last 30 days. Long-press removes one.
class RecentWorkoutsCard extends ConsumerWidget {
  const RecentWorkoutsCard({super.key});

  Future<void> _delete(BuildContext context, WidgetRef ref, Workout w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this workout?'),
        content: const Text('Its calories are removed. Steps you walked stay in your daily count.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(databaseProvider).deleteWorkout(w.id);
    ref.invalidate(recentWorkoutsProvider);
    await ref.read(pedometerControllerProvider).refresh();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.aero;
    final items = ref.watch(recentWorkoutsProvider).value ?? const <Workout>[];
    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Recent workouts', style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (items.isEmpty)
            Text('Your saved workouts will appear here.', style: AeroText.bodyMd.copyWith(color: p.textMuted)),
          for (final w in items.take(20)) _row(context, ref, w),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, Workout w) {
    final p = context.aero;
    final type = WorkoutType.parse(w.type);
    final local = DateTime.fromMillisecondsSinceEpoch(w.startUtc, isUtc: true).add(Duration(minutes: w.offsetMinutes));
    final detail = [
      formatWorkoutDuration(Duration(seconds: w.activeSeconds)),
      if (w.distanceKm != null) '${w.distanceKm!.toStringAsFixed(2)} km',
      if (type.countsSteps) '${NumberFormat.decimalPattern('en_US').format(w.steps)} steps',
    ].join(' • ');
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onLongPress: () => _delete(context, ref, w),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            AeroIconTile(icon: type.icon, foreground: p.accentText),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${type.label} • ${DateFormat('d MMM, h:mm a').format(local)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AeroText.bodyMd.copyWith(color: p.text, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AeroText.caption.copyWith(color: p.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text('${w.kcal} kcal', style: AeroText.numeric(14, color: p.text)),
          ],
        ),
      ),
    );
  }
}
