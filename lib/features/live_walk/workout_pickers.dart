import 'package:flutter/material.dart';

import '../../core/workout/workout_type.dart';
import '../../design_system/design_system.dart';

/// Labelled workout types; wraps so every type is visible at 360 px.
class WorkoutTypePicker extends StatelessWidget {
  const WorkoutTypePicker({super.key, this.selected, required this.onChanged});

  /// Null when the chips are shortcuts rather than a selection (Home).
  final WorkoutType? selected;
  final ValueChanged<WorkoutType> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final t in WorkoutType.values)
            _Choice(label: t.label, icon: t.icon, active: t == selected, onTap: () => onChanged(t)),
        ],
      );
}

class EffortPicker extends StatelessWidget {
  const EffortPicker({super.key, required this.selected, required this.onChanged});
  final Effort selected;
  final ValueChanged<Effort> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final e in Effort.values) _Choice(label: e.label, active: e == selected, onTap: () => onChanged(e)),
        ],
      );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.active, required this.onTap, this.icon});
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final bg = active
        ? (p.isDark ? AeroColors.tangerine : AeroColors.charcoal)
        : (p.isDark ? p.chip : Colors.white.withValues(alpha: 0.9));
    final fg = active ? (p.isDark ? AeroColors.charcoal : Colors.white) : p.text;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: StadiumBorder(side: BorderSide(color: active ? Colors.transparent : p.cardBorder)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[Icon(icon, size: 18, color: fg), const SizedBox(width: 6)],
                Text(label, style: AeroText.bodyMd.copyWith(color: fg, fontWeight: FontWeight.w700, fontSize: 14)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class WorkoutTip extends StatelessWidget {
  const WorkoutTip(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline_rounded, size: 18, color: p.cyan),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: AeroText.bodyMd.copyWith(color: p.textMuted, fontSize: 14))),
      ],
    );
  }
}

class StartWorkoutSheet extends StatelessWidget {
  const StartWorkoutSheet({super.key, required this.type, required this.onStart});
  final WorkoutType type;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Container(
        margin: EdgeInsets.fromLTRB(8, 0, 8, 8 + MediaQuery.paddingOf(context).bottom),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AeroColors.charcoal, borderRadius: BorderRadius.circular(32)),
        child: AeroPillButton(
          label: 'Start ${type.label}',
          icon: Icons.play_arrow_rounded,
          height: 56,
          expand: true,
          onPressed: onStart,
        ),
      );
}
