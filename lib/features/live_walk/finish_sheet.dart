import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/workout/workout_type.dart';
import '../../design_system/design_system.dart';

/// What the user chose on the summary. [steps] / [km] are the machine's own
/// figures when they typed them in.
class FinishResult {
  const FinishResult({this.steps, this.km, this.discard = false});
  final int? steps;
  final double? km;
  final bool discard;
}

/// Workout summary. Pops a [FinishResult], or null to keep going.
class FinishSheet extends StatefulWidget {
  const FinishSheet({
    super.key,
    required this.type,
    required this.duration,
    required this.distanceKm,
    required this.steps,
    required this.kcal,
    required this.pace,
  });

  final WorkoutType type;
  final String duration;
  final double? distanceKm;
  final int steps;
  final int kcal;
  final String pace;

  @override
  State<FinishSheet> createState() => _FinishSheetState();
}

class _FinishSheetState extends State<FinishSheet> {
  final _steps = TextEditingController();
  final _km = TextEditingController();

  @override
  void dispose() {
    _steps.dispose();
    _km.dispose();
    super.dispose();
  }

  void _save() {
    final steps = int.tryParse(_steps.text.trim());
    final km = double.tryParse(_km.text.trim().replaceAll(',', '.'));
    Navigator.of(context).pop(FinishResult(
      steps: steps != null && steps > 0 && steps <= 100000 ? steps : null,
      km: km != null && km > 0 && km <= 300 ? km : null,
    ));
  }

  Widget _field(TextEditingController c, String label, String hint, {bool decimal = false}) => TextField(
        controller: c,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimal ? r'[0-9.,]' : r'[0-9]'))],
        style: AeroText.numeric(18, color: Colors.white),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: AeroText.caption.copyWith(color: Colors.white.withValues(alpha: 0.75)),
          hintStyle: AeroText.caption.copyWith(color: Colors.white.withValues(alpha: 0.45)),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.07),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        ),
      );

  Widget _stat(String label, String value, String unit, Color accent) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: AeroText.labelCaps.copyWith(color: Colors.white.withValues(alpha: 0.7))),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(value, style: AeroText.numeric(26, color: accent)),
                  if (unit.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    Text(unit, style: AeroText.caption.copyWith(color: Colors.white.withValues(alpha: 0.7))),
                  ],
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    final bottom = MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom;
    final steps = NumberFormat.decimalPattern('en_US').format(widget.steps);
    TextButton link(String label, FinishResult? result) => TextButton(
          onPressed: () => Navigator.of(context).pop(result),
          child: Text(
            label,
            style: AeroText.bodyMd.copyWith(color: Colors.white.withValues(alpha: 0.8), fontWeight: FontWeight.w700),
          ),
        );

    return Container(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottom),
      decoration: const BoxDecoration(
        color: AeroColors.charcoal,
        borderRadius: BorderRadius.vertical(top: Radius.circular(36)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(gradient: AeroColors.tangerineGradient, shape: BoxShape.circle),
                  child: Icon(type.icon, color: AeroColors.charcoal, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${type.label} complete', style: AeroText.headlineMd.copyWith(color: Colors.white)),
                      Text('Saved on this phone only', style: AeroText.caption.copyWith(color: AeroColors.peachFixed)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: _stat('DURATION', widget.duration, '', Colors.white)),
                const SizedBox(width: 10),
                Expanded(
                  child: _stat('DISTANCE', widget.distanceKm?.toStringAsFixed(2) ?? '--', 'km', AeroColors.skyCyan),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _stat('STEPS', type.countsSteps ? steps : 'Not counted', '', AeroColors.tangerine),
                ),
                const SizedBox(width: 10),
                Expanded(child: _stat('BURN', '${widget.kcal}', 'kcal', AeroColors.peachFixed)),
              ],
            ),
            if (widget.distanceKm != null) ...[
              const SizedBox(height: 10),
              _stat('AVG PACE', widget.pace, '/km', Colors.white),
            ],
            if (type.asksForDisplay) ...[
              const SizedBox(height: 16),
              Text(
                type == WorkoutType.cycling
                    ? 'Distance on your bike display (optional)'
                    : 'What does the machine show? (optional)',
                style: AeroText.bodyMd.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _field(_km, 'Distance (km)', 'e.g. 3.2', decimal: true)),
                  if (type.countsSteps) ...[
                    const SizedBox(width: 10),
                    Expanded(child: _field(_steps, 'Steps', steps)),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(
                type == WorkoutType.treadmill
                    ? 'The distance teaches AeroStep your real stride for next time.'
                    : 'Leave empty to keep the figures above.',
                style: AeroText.caption.copyWith(color: Colors.white.withValues(alpha: 0.7)),
              ),
            ],
            const SizedBox(height: 18),
            AeroPillButton(label: 'Save workout', trailingIcon: Icons.check_rounded, expand: true, onPressed: _save),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [link('Keep going', null), link("Don't save", const FinishResult(discard: true))],
            ),
          ],
        ),
      ),
    );
  }
}
