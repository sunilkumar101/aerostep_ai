import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/pedometer/pedometer_controller.dart';
import '../../core/state/app_settings.dart';

/// Name (shown in the header) and body weight (used for calories). Both stay
/// on this phone.
Future<void> showEditProfileDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _ProfileDialog());

class _ProfileDialog extends ConsumerStatefulWidget {
  const _ProfileDialog();

  @override
  ConsumerState<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends ConsumerState<_ProfileDialog> {
  late final UserProfileNotifier _notifier = ref.read(userProfileProvider.notifier);
  late final _name = TextEditingController(text: ref.read(userProfileProvider).name);
  late final _weight = TextEditingController(
    text: _notifier.hasWeight ? ref.read(userProfileProvider).weightKg.toStringAsFixed(0) : '',
  );
  late final _stride = TextEditingController(
    text: (ref.read(userProfileProvider).strideLengthM * 100).round().toString(),
  );
  String? _error;
  String? _strideError;

  @override
  void dispose() {
    _name.dispose();
    _weight.dispose();
    _stride.dispose();
    super.dispose();
  }

  void _save() {
    final raw = _weight.text.trim().replaceAll(',', '.');
    final kg = double.tryParse(raw);
    if (raw.isNotEmpty && (kg == null || kg < 25 || kg > 300)) {
      setState(() => _error = 'Enter a weight from 25 to 300 kg');
      return;
    }
    final cm = int.tryParse(_stride.text.trim());
    if (cm == null || cm < 30 || cm > 130) {
      setState(() => _strideError = 'Enter 30 to 130 cm');
      return;
    }
    _notifier
      ..setName(_name.text)
      ..setStride(cm / 100);
    if (kg != null) _notifier.setWeight(kg);
    ref.read(pedometerControllerProvider).refresh();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Your profile'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                maxLength: 30,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Ayesha'),
              ),
              TextField(
                controller: _weight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Weight (kg)',
                  helperText: 'For correct calories. 70 kg is used until you set it.',
                  helperMaxLines: 2,
                  errorText: _error,
                ),
              ),
              TextField(
                controller: _stride,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Step length (cm)',
                  helperText: 'For correct distance. Roughly 41% of your height.',
                  helperMaxLines: 2,
                  errorText: _strideError,
                ),
                onSubmitted: (_) => _save(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      );
}
