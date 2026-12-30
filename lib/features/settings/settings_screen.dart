import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../core/ads/ad_consent.dart';
import '../../core/ads/admob_reward_gateway.dart';
import '../../core/data/backup.dart';
import '../../core/data/database_provider.dart';
import '../../core/notifications/reminders.dart';
import '../../core/pedometer/pedometer_controller.dart';
import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/state/counting_pause.dart';
import '../../core/state/step_history.dart';
import '../../core/workout/workout_session.dart';
import '../../design_system/design_system.dart';
import '../squads/friends_provider.dart';
import '../trails/trail_progress.dart';
import 'profile_dialog.dart';

const _privacyUrl = 'https://sunilkumar101.github.io/aerostep_ai/privacy-policy.html';

/// Profile, counting, reminders and the user's own data.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.aero;
    final profile = ref.watch(userProfileProvider);
    final hasWeight = ref.read(userProfileProvider.notifier).hasWeight;
    final pausedSince = ref.watch(countingPauseProvider);
    final reminders = ref.watch(reminderProvider);
    final time = TimeOfDay(hour: reminders.walkMinute ~/ 60, minute: reminders.walkMinute % 60);

    Future<void> remind(ReminderSettings next) async {
      final ok = await ref.read(reminderProvider.notifier).update(next);
      if (!ok && context.mounted) {
        _say(context, 'Notifications are off for AeroStep. Allow them in your phone settings first.');
      }
    }

    return Scaffold(
      backgroundColor: p.canvas.first,
      body: AeroCanvas(
        child: SafeArea(
          bottom: false,
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              Row(
                children: [
                  AeroCircleButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    size: 44,
                    foreground: p.text,
                    tooltip: 'Back',
                    onPressed: () => context.pop(),
                  ),
                  const SizedBox(width: 12),
                  Text('Settings', style: AeroText.headlineMd.copyWith(color: p.text)),
                ],
              ),
              const SizedBox(height: 12),
              _Section('You', [
                _Row(
                  icon: Icons.person_rounded,
                  title: profile.name.isEmpty ? 'Add your name and weight' : profile.name,
                  subtitle: hasWeight
                      ? '${profile.weightKg.toStringAsFixed(0)} kg, step length ${(profile.strideLengthM * 100).round()} cm'
                      : 'Weight not set, so calories assume 70 kg',
                  onTap: () => showEditProfileDialog(context),
                ),
                _Row(
                  icon: Icons.flag_rounded,
                  title: 'Daily goal',
                  subtitle: '${_fmt(profile.stepGoal)} steps',
                  onTap: () => _editGoal(context, ref, profile.stepGoal),
                ),
              ]),
              _Section('Counting', [
                _Row(
                  icon: Icons.pause_circle_outline_rounded,
                  title: 'Pause counting',
                  subtitle: pausedSince == null
                      ? 'For a bumpy ride or when someone else has your phone'
                      : 'Paused since ${TimeOfDay.fromDateTime(pausedSince).format(context)}. Steps are not counted.',
                  value: pausedSince != null,
                  onChanged: (v) => ref.read(countingPauseProvider.notifier).set(paused: v),
                ),
                _Row(
                  icon: Icons.directions_bus_rounded,
                  title: 'Skip vehicle rides',
                  subtitle: 'Ignores bumps while you are in a car, bus or on a bike',
                  value: profile.autoPauseVehicles,
                  onChanged: (v) {
                    ref.read(userProfileProvider.notifier).setAutoPause(v);
                    ref.read(pedometerControllerProvider).setAutoPause(v);
                  },
                ),
                _Row(
                  icon: Icons.exposure_rounded,
                  title: 'Add or remove steps',
                  subtitle: 'If you walked without your phone, or the count is too high',
                  onTap: () => showDialog<void>(context: context, builder: (_) => const _AdjustStepsDialog()),
                ),
              ]),
              _Section('Reminders', [
                _Row(
                  icon: Icons.directions_walk_rounded,
                  title: 'Walk reminder',
                  subtitle: 'Once a day. Skipped when you already reached your goal.',
                  value: reminders.walk,
                  onChanged: (v) => remind(reminders.copyWith(walk: v)),
                ),
                if (reminders.walk)
                  _Row(
                    icon: Icons.schedule_rounded,
                    title: 'Time',
                    subtitle: 'Around ${time.format(context)}. Your phone may send it a little later to save battery.',
                    onTap: () async {
                      final t = await showTimePicker(context: context, initialTime: time);
                      if (t != null) await remind(reminders.copyWith(walkMinute: t.hour * 60 + t.minute));
                    },
                  ),
                _Row(
                  icon: Icons.water_drop_outlined,
                  title: 'Water reminders',
                  subtitle: 'Around 11 AM, 2 PM, 5 PM and 8 PM',
                  value: reminders.water,
                  onChanged: (v) => remind(reminders.copyWith(water: v)),
                ),
              ]),
              _Section('Your data', [
                _Row(
                  icon: Icons.save_alt_rounded,
                  title: 'Save a backup',
                  subtitle: 'One file with your steps, workouts, water and settings',
                  onTap: () => _backup(context, ref),
                ),
                _Row(
                  icon: Icons.settings_backup_restore_rounded,
                  title: 'Restore a backup',
                  subtitle: 'Adds to what is on this phone. Nothing is deleted.',
                  onTap: () => _restore(context, ref),
                ),
                _Row(
                  icon: Icons.table_chart_outlined,
                  title: 'Export to a spreadsheet',
                  subtitle: 'Two CSV files: days and workouts',
                  onTap: () => _csv(context, ref),
                ),
              ]),
              _Section('About', [
                _Row(
                  icon: Icons.widgets_outlined,
                  title: 'Home-screen widgets',
                  subtitle: 'See your steps without opening the app',
                  onTap: () => context.push(AeroRoutes.widgets),
                ),
                _Row(
                  icon: Icons.privacy_tip_outlined,
                  title: 'Privacy policy',
                  onTap: () => launchUrl(Uri.parse(_privacyUrl), mode: LaunchMode.externalApplication),
                ),
                ValueListenableBuilder(
                  valueListenable: AdConsent.canChangeChoice,
                  builder: (_, canChange, _) => canChange
                      ? _Row(
                          icon: Icons.ads_click_rounded,
                          title: 'Ad privacy choices',
                          subtitle: 'Change how your data is used for ads',
                          onTap: () async {
                            final ok = await AdMobRewardGateway.instance.changeConsent();
                            if (!ok && context.mounted) {
                              _say(context, 'Could not open the form. Check your internet and try again.');
                            }
                          },
                        )
                      : const SizedBox.shrink(),
                ),
                FutureBuilder(
                  future: PackageInfo.fromPlatform(),
                  builder: (_, s) => _Row(
                    icon: Icons.info_outline_rounded,
                    title: 'Version',
                    subtitle: s.data == null ? '' : '${s.data!.version} (${s.data!.buildNumber})',
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  static String _fmt(int n) =>
      n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

  Future<void> _editGoal(BuildContext context, WidgetRef ref, int goal) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Daily goal'),
        children: [
          for (final g in const [3000, 4000, 5000, 6000, 7000, 8000, 10000, 12000, 15000])
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(g),
              child: Row(
                children: [
                  Expanded(child: Text('${_fmt(g)} steps', style: AeroText.numeric(16))),
                  if (g == goal) const Icon(Icons.check_rounded, color: AeroColors.tangerine),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) ref.read(userProfileProvider.notifier).setStepGoal(picked);
  }

  static String _stamp() => DateTime.now().toIso8601String().substring(0, 10);

  static XFile _file(String content, String name, String mime) =>
      XFile.fromData(Uint8List.fromList(utf8.encode(content)), mimeType: mime, name: name);

  static Future<void> _share(List<(String, String, String)> files) => SharePlus.instance.share(ShareParams(
        files: [for (final (content, name, mime) in files) _file(content, name, mime)],
        fileNameOverrides: [for (final f in files) f.$2],
      ));

  Future<void> _backup(BuildContext context, WidgetRef ref) async {
    final json = await Backup.export(ref.read(databaseProvider), ref.read(sharedPrefsProvider));
    await _share([(json, 'aerostep_backup_${_stamp()}.json', 'application/json')]);
  }

  Future<void> _csv(BuildContext context, WidgetRef ref) async {
    final profile = ref.read(userProfileProvider);
    final csv = await Backup.csv(
      ref.read(databaseProvider),
      strideM: profile.strideLengthM,
      weightKg: profile.weightKg,
    );
    await _share([
      (csv.days, 'aerostep_days_${_stamp()}.csv', 'text/csv'),
      (csv.workouts, 'aerostep_workouts_${_stamp()}.csv', 'text/csv'),
    ]);
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'AeroStep backup', extensions: ['json'], mimeTypes: ['application/json', 'text/plain', '*/*']),
    ]);
    if (file == null || !context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: const Text(
          'Its steps, workouts and water are added to this phone. Your name, goal and other settings are replaced '
          'by the ones in the backup.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final r = await Backup.restore(
        ref.read(databaseProvider),
        ref.read(sharedPrefsProvider),
        await file.readAsString(),
      );
      // These read the preferences or database once, so make them read again.
      ref
        ..invalidate(userProfileProvider)
        ..invalidate(themeModeProvider)
        ..invalidate(streakShieldProvider)
        ..invalidate(friendsProvider)
        ..invalidate(trailsProvider)
        ..invalidate(reminderProvider)
        ..invalidate(recentWorkoutsProvider)
        ..invalidate(stepHistoryProvider);
      await ref.read(pedometerControllerProvider).refresh();
      await ref.read(reminderProvider.notifier).apply();
      if (context.mounted) _say(context, 'Restored ${r.days} days and ${r.workouts} workouts.');
    } on BackupException catch (e) {
      if (context.mounted) _say(context, e.message);
    } catch (_) {
      if (context.mounted) _say(context, 'The file could not be read. Nothing was changed.');
    }
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.rows);
  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
            child: Text(title, style: AeroText.titleMd.copyWith(color: p.text, fontWeight: FontWeight.w800)),
          ),
          BentoCard(padding: const EdgeInsets.symmetric(vertical: 6), child: Column(children: rows)),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, this.subtitle, this.onTap, this.value, this.onChanged});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final v = value;
    final sub = subtitle;
    return MergeSemantics(
      child: InkWell(
        onTap: v != null ? () => onChanged?.call(!v) : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 24, color: p.accentText),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AeroText.bodyLg.copyWith(color: p.text, fontWeight: FontWeight.w700, fontSize: 16)),
                    if (sub != null && sub.isNotEmpty)
                      Text(sub, style: AeroText.bodyMd.copyWith(color: p.textMuted, fontSize: 14)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (v != null)
                Switch(
                  value: v,
                  onChanged: onChanged,
                  activeThumbColor: Colors.white,
                  activeTrackColor: AeroColors.tangerineDeep,
                )
              else if (onTap != null)
                Icon(Icons.chevron_right_rounded, color: p.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdjustStepsDialog extends ConsumerStatefulWidget {
  const _AdjustStepsDialog();

  @override
  ConsumerState<_AdjustStepsDialog> createState() => _AdjustStepsDialogState();
}

class _AdjustStepsDialogState extends ConsumerState<_AdjustStepsDialog> {
  final _steps = TextEditingController();
  bool _add = true;
  bool _yesterday = false;
  String? _error;

  @override
  void dispose() {
    _steps.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final n = int.tryParse(_steps.text.trim());
    if (n == null || n < 1 || n > 50000) {
      setState(() => _error = 'Enter 1 to 50,000 steps');
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final changed = await ref.read(pedometerControllerProvider).adjustSteps(_add ? n : -n, yesterday: _yesterday);
    if (!mounted) return;
    Navigator.of(context).pop();
    final day = _yesterday ? 'yesterday' : 'today';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(_add ? '$changed steps added to $day.' : '${-changed} steps removed from $day.'),
      ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add or remove steps'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Add')),
                  ButtonSegment(value: false, label: Text('Remove')),
                ],
                selected: {_add},
                onSelectionChanged: (s) => setState(() => _add = s.first),
              ),
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Today')),
                  ButtonSegment(value: true, label: Text('Yesterday')),
                ],
                selected: {_yesterday},
                onSelectionChanged: (s) => setState(() => _yesterday = s.first),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _steps,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                decoration: InputDecoration(labelText: 'Steps', errorText: _error),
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
