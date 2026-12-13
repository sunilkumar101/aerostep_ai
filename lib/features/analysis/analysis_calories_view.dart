import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/shell_state.dart';
import '../../core/data/aero_database.dart';
import '../../core/state/activity_state.dart';
import '../../core/state/app_settings.dart';
import '../../core/state/step_history.dart';
import '../../core/workout/workout_session.dart';
import '../../design_system/design_system.dart';
import 'analysis_data.dart';
import 'widgets/analysis_header.dart';
import 'widgets/analysis_status_card.dart';

/// Analysis tab, view 0 — `aerostep_ai_analysis_active_calories`.
class AnalysisCaloriesView extends ConsumerWidget {
  const AnalysisCaloriesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(activityProvider);
    final shields = ref.watch(streakShieldProvider);
    final history = ref.watch(stepHistoryProvider).value;
    final isNew = history != null && history.activeDays == 0 && a.steps == 0 && a.kcal == 0;
    final week = _WeekData.of(
      activity: a,
      history: history,
      workouts: ref.watch(recentWorkoutsProvider).value ?? const [],
      weightKg: ref.watch(userProfileProvider.select((u) => u.weightKg)),
    );
    return AeroScrollPage(
      children: [
        const AnalysisHeader(title: 'Analysis', subtitle: 'Steps & calories', icon: Icons.query_stats_rounded),
        if (isNew)
          const AnalysisStatusCard.empty()
        else ...[
          _WeeklySummaryCard(week: week, goal: a.goal),
          _ActiveMetricsSheet(activity: a, weekAverage: averageOfActive(week.steps)),
        ],
        _StreakShieldSection(streakDays: a.streakDays, shields: shields),
        _GoalTip(steps: a.steps, goal: a.goal),
      ],
    );
  }
}

/// This week's real numbers, Monday first.
class _WeekData {
  const _WeekData({required this.steps, required this.lastWeek, required this.kcal, required this.change});

  factory _WeekData.of({
    required ActivitySnapshot activity,
    required StepHistory? history,
    required List<Workout> workouts,
    required double weightKg,
  }) {
    final days = history?.weekDays ?? weekDaysOf(DateTime.now());
    final steps = history == null ? activity.weeklySteps : days.map(history.stepsOn).toList();
    return _WeekData(
      steps: steps,
      lastWeek: [
        for (final d in days) history?.stepsOn(d.subtract(const Duration(days: 7))) ?? 0,
      ],
      kcal: dailyKcal(days: days, steps: steps, workouts: workouts, weightKg: weightKg),
      change: history == null ? null : weekChangeIfCovered(history),
    );
  }

  final List<int> steps;
  final List<int> lastWeek;

  /// Estimated calories per day.
  final List<int> kcal;

  /// Against the same days of last week, null without a full earlier week.
  final double? change;

  int get totalSteps => steps.fold(0, (a, b) => a + b);
  bool get hasLastWeek => lastWeek.any((v) => v > 0);
}

// ---------------------------------------------------------------------------
// Weekly Summary (Tangerine hero with Trio-Bar chart)
// ---------------------------------------------------------------------------

class _WeeklySummaryCard extends ConsumerWidget {
  const _WeeklySummaryCard({required this.week, required this.goal});
  final _WeekData week;
  final int goal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final change = week.change;
    return TangerineCard(
      radius: 32,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -40,
            top: 40,
            child: AsteriskMark(size: 120, color: Colors.white.withValues(alpha: 0.08)),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'THIS WEEK',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AeroText.labelCaps.copyWith(color: Colors.white, fontSize: 14),
                    ),
                  ),
                  _PeriodPill(onTap: () => ref.read(analysisSubViewProvider.notifier).set(1)),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Total steps',
                style: AeroText.bodyLg.copyWith(color: Colors.white),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(fmtInt(week.totalSteps), style: AeroText.displayHeroMobile.copyWith(color: Colors.white)),
                    const SizedBox(width: 6),
                    Text('STEPS', style: AeroText.labelCaps.copyWith(color: Colors.white, fontSize: 14)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              _HeroLine(
                icon: Icons.local_fire_department_rounded,
                value: 'About ${fmtInt(averageOfActive(week.kcal))} kcal',
                text: ' a day on active days',
              ),
              const SizedBox(height: 6),
              _HeroLine(
                icon: change == null ? Icons.event_note_rounded : trendIcon(change),
                value: formatChange(change) ?? '',
                text: change == null ? 'Needs a full earlier week to compare' : ' so far vs the same days last week',
              ),
              const SizedBox(height: 18),
              SizedBox(height: 150, child: _TrioBarChart(week: week, goal: goal)),
              const SizedBox(height: 10),
              Divider(height: 1, color: Colors.white.withValues(alpha: 0.25)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _LegendDot(color: AeroColors.charcoal.withValues(alpha: 0.65), label: 'Goal'),
                  if (week.hasLastWeek) const _LegendDot(color: AeroColors.skyCyan, label: 'Last week'),
                  const _LegendDot(color: Colors.white, label: 'This week'),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Icon disc + one figure + plain text on the tangerine hero.
class _HeroLine extends StatelessWidget {
  const _HeroLine({required this.icon, required this.value, required this.text});
  final IconData icon;
  final String value;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), shape: BoxShape.circle),
            child: Icon(icon, size: 14, color: Colors.white),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: value, style: AeroText.numeric(14, weight: FontWeight.w700)),
                  TextSpan(text: text),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AeroText.bodyMd.copyWith(color: Colors.white),
            ),
          ),
        ],
      );
}

class _PeriodPill extends StatelessWidget {
  const _PeriodPill({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 7, 10, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Weekly',
                  style: AeroText.bodyMd.copyWith(color: AeroColors.charcoal, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.expand_more_rounded, size: 18, color: AeroColors.charcoal),
              ],
            ),
          ),
        ),
      );
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AeroText.bodyMd.copyWith(color: Colors.white),
            ),
          ),
        ],
      );
}

/// Grouped bars per weekday, all in steps: goal (charcoal), the same day last
/// week (cyan) and this week (white).
class _TrioBarChart extends StatelessWidget {
  const _TrioBarChart({required this.week, required this.goal});
  final _WeekData week;
  final int goal;

  static const _labels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    final steps = week.steps;
    final lastWeek = week.lastWeek;
    final maxY = [goal, ...steps, ...lastWeek].reduce(math.max) * 1.08;
    final today = DateTime.now().weekday - 1;

    BarChartRodData rod(double y, Color c, double w) => BarChartRodData(
          toY: y,
          color: c,
          width: w,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(99)),
        );

    return BarChart(
      BarChartData(
        maxY: maxY <= 0 ? 1 : maxY,
        minY: 0,
        alignment: BarChartAlignment.spaceAround,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => AeroColors.charcoal,
            tooltipBorderRadius: BorderRadius.circular(10),
            tooltipPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            tooltipMargin: 6,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItem: (group, _, rod, rodIndex) {
              final i = group.x;
              final text = switch (rodIndex) {
                0 => 'Goal ${fmtCompact(goal)}',
                1 => 'Last week ${fmtInt(lastWeek[i])}',
                _ => '${fmtInt(steps[i])} steps\n~${fmtInt(week.kcal[i])} kcal',
              };
              return BarTooltipItem(text, AeroText.numeric(11, color: Colors.white));
            },
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (v, meta) => SideTitleWidget(
                meta: meta,
                space: 6,
                child: Text(
                  _labels[v.toInt()],
                  style: AeroText.labelCaps.copyWith(
                    fontSize: 14,
                    color: Colors.white,
                    fontWeight: v.toInt() == today ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < 7; i++)
            BarChartGroupData(
              x: i,
              barsSpace: 2,
              barRods: [
                rod(goal.toDouble(), AeroColors.charcoal.withValues(alpha: 0.6), 6),
                rod(lastWeek[i].toDouble(), AeroColors.skyCyan, 6),
                rod(steps[i].toDouble(), Colors.white, 8),
              ],
            ),
        ],
      ),
      duration: const Duration(milliseconds: 400),
    );
  }
}

// ---------------------------------------------------------------------------
// Active Metrics white sheet (asymmetric bento grid)
// ---------------------------------------------------------------------------

class _ActiveMetricsSheet extends StatelessWidget {
  const _ActiveMetricsSheet({required this.activity, required this.weekAverage});
  final ActivitySnapshot activity;
  final int weekAverage;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final a = activity;
    return BentoCard(
      radius: 32,
      padding: const EdgeInsets.all(16),
      color: p.isDark ? p.card : Colors.white.withValues(alpha: 0.92),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Today',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.headlineMd.copyWith(color: p.text),
                ),
              ),
              // Only while the step sensor reports a walking rhythm.
              if (a.cadenceSpm > 0) ...[
                const SizedBox(width: 8),
                _CadenceBadge(cadenceSpm: a.cadenceSpm),
              ],
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 236,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _StepsTallCard(activity: a, weekAverage: weekAverage)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _CapsuleMetricCard(
                          value: '${fmtInt(a.kcal)} kcal',
                          label: 'Calories',
                          capsuleColor: AeroColors.skyCyan.withValues(alpha: p.isDark ? 0.22 : 0.2),
                          iconColor: p.cyan,
                          icon: Icons.local_fire_department_rounded,
                          capsuleLeading: true,
                          footer: _footer(p, 'Estimate'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: _CapsuleMetricCard(
                          value: '${a.distanceKm.toStringAsFixed(1)} km',
                          label: 'Distance',
                          capsuleColor: AeroColors.charcoal,
                          iconColor: AeroColors.skyCyan,
                          icon: Icons.explore_outlined,
                          capsuleLeading: false,
                          footer: _footer(p, 'From step length'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _footer(AeroPalette p, String text) => Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AeroText.caption.copyWith(color: p.textMuted, fontSize: 11),
      );
}

class _CadenceBadge extends StatelessWidget {
  const _CadenceBadge({required this.cadenceSpm});
  final int cadenceSpm;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 2, 10, 2),
      decoration: BoxDecoration(
        color: AeroColors.telemetryCyan.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PulsingDot(color: p.cyan, size: 6),
          const SizedBox(width: 2),
          Text('$cadenceSpm STEPS/MIN', style: AeroText.labelCaps.copyWith(color: p.cyan)),
        ],
      ),
    );
  }
}

class _StepsTallCard extends StatelessWidget {
  const _StepsTallCard({required this.activity, required this.weekAverage});
  final ActivitySnapshot activity;

  /// Average of this week's days that have steps.
  final int weekAverage;

  @override
  Widget build(BuildContext context) {
    final a = activity;
    final delta = a.steps - a.goal;
    final deltaLabel = delta >= 0 ? '+${fmtInt(delta)} over goal' : '${fmtInt(-delta)} to goal';
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFF853A), Color(0xFFFF6B1A)],
        ),
        boxShadow: const [BoxShadow(color: Color(0x47FF6B1A), blurRadius: 20, offset: Offset(0, 8))],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -24,
            bottom: -24,
            child: AsteriskMark(size: 112, color: Colors.white.withValues(alpha: 0.12)),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), shape: BoxShape.circle),
                  child: const Icon(Icons.directions_walk_rounded, size: 20, color: Colors.white),
                ),
                const Spacer(),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(fmtInt(a.steps), style: AeroText.metricLg.copyWith(color: Colors.white)),
                ),
                Text(
                  'STEPS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.labelCaps.copyWith(color: Colors.white, fontSize: 14),
                ),
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Week avg '),
                      TextSpan(text: fmtInt(weekAverage), style: AeroText.numeric(14, weight: FontWeight.w700)),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.bodyMd.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(deltaLabel, style: AeroText.numeric(14, color: Colors.white)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Small bento with a vertical capsule icon (Sky-Cyan or Charcoal) and a metric.
class _CapsuleMetricCard extends StatelessWidget {
  const _CapsuleMetricCard({
    required this.value,
    required this.label,
    required this.capsuleColor,
    required this.iconColor,
    required this.icon,
    required this.capsuleLeading,
    required this.footer,
  });

  final String value;
  final String label;
  final Color capsuleColor;
  final Color iconColor;
  final IconData icon;
  final bool capsuleLeading;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final capsule = Container(
      width: 36,
      height: 60,
      decoration: BoxDecoration(
        color: capsuleColor,
        borderRadius: BorderRadius.circular(99),
        border: p.isDark && capsuleColor == AeroColors.charcoal
            ? Border.all(color: Colors.white.withValues(alpha: 0.08))
            : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 19, color: iconColor),
          const SizedBox(height: 4),
          Container(width: 4, height: 4, decoration: BoxDecoration(color: iconColor, shape: BoxShape.circle)),
        ],
      ),
    );
    final align = capsuleLeading ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final details = Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: align,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: capsuleLeading ? Alignment.centerRight : Alignment.centerLeft,
            child: Text(value, style: AeroText.metricSm.copyWith(color: p.text, fontWeight: FontWeight.w700)),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AeroText.caption.copyWith(color: p.text, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          footer,
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF2A221D) : AeroColors.surfaceLow.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: capsuleLeading
            ? [capsule, const SizedBox(width: 8), details]
            : [details, const SizedBox(width: 8), capsule],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Recovery & Streak Shield banner
// ---------------------------------------------------------------------------

class _StreakShieldSection extends StatelessWidget {
  const _StreakShieldSection({required this.streakDays, required this.shields});
  final int streakDays;
  final int shields;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final active = shields > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Protect your streak', style: AeroText.titleMd.copyWith(color: p.text)),
        ),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(colors: [AeroColors.tangerine, Color(0xFFFF853A), Color(0xFFE48B4F)]),
            boxShadow: const [BoxShadow(color: Color(0x40FF7A2F), blurRadius: 26, offset: Offset(0, 10))],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => context.push(AeroRoutes.unlock),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Stack(
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              boxShadow: [BoxShadow(color: Color(0x26000000), blurRadius: 8, offset: Offset(0, 3))],
                            ),
                            child: const Center(
                              child: Icon(Icons.verified_user_rounded, size: 24, color: AeroColors.tangerine),
                            ),
                          ),
                          if (active)
                            Positioned(
                              top: 0,
                              right: 0,
                              child: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: AeroColors.skyCyan,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 1.5),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  active ? 'Shield ready' : 'Get a shield',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AeroText.titleMd.copyWith(color: Colors.white, fontSize: 15),
                                ),
                              ),
                              if (streakDays > 0) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    'DAY $streakDays',
                                    style: AeroText.labelCaps.copyWith(color: AeroColors.charcoal),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            active
                                ? 'You have $shields. Each one covers one missed day.'
                                : 'Watch a short video to cover one missed day.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AeroText.bodyMd.copyWith(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), shape: BoxShape.circle),
                      child: const Icon(Icons.arrow_forward_rounded, size: 18, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// What is left to today's goal, in steps and walking time.
class _GoalTip extends StatelessWidget {
  const _GoalTip({required this.steps, required this.goal});
  final int steps;
  final int goal;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final left = goal - steps;
    final text = left <= 0
        ? 'You reached your goal of ${fmtInt(goal)} steps today.'
        : '${fmtInt(left)} steps to go today. At 100 steps a minute that takes about ${fmtInt((left / 100).ceil())} min.';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: p.cardBorder),
      ),
      child: Row(
        children: [
          Icon(left <= 0 ? Icons.check_circle_rounded : Icons.flag_rounded, size: 18, color: p.accentText),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AeroText.numeric(13, weight: FontWeight.w500, color: p.text).copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
