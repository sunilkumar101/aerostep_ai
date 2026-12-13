import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../core/state/activity_state.dart';
import '../../core/state/step_history.dart';
import '../../design_system/design_system.dart';
import 'analysis_data.dart';
import 'widgets/analysis_header.dart';
import 'widgets/analysis_status_card.dart';

extension on TrendPeriod {
  String get label => switch (this) {
        TrendPeriod.day => 'Day',
        TrendPeriod.week => 'Week',
        TrendPeriod.month => 'Month',
        TrendPeriod.year => 'Year',
      };

  String get title => switch (this) {
        TrendPeriod.day => 'Steps today',
        TrendPeriod.week => 'Steps this week',
        TrendPeriod.month => 'Last 4 weeks',
        TrendPeriod.year => 'Last 12 months',
      };

  /// What the change badge compares.
  String get comparison => switch (this) {
        TrendPeriod.day => 'Compared with yesterday by this hour',
        TrendPeriod.week => 'So far, compared with the same days last week',
        TrendPeriod.month => 'Compared with the 4 weeks before',
        TrendPeriod.year => 'Last 90 days compared with the 90 before',
      };

  String get noComparison => switch (this) {
        TrendPeriod.day => 'Not enough steps yesterday to compare yet',
        TrendPeriod.week => 'Needs a full earlier week to compare',
        TrendPeriod.month => 'Needs 8 weeks of steps to compare',
        TrendPeriod.year => 'Needs 180 days of steps to compare',
      };

  String goalCaption(TrendSeries s, int goal) => switch (this) {
        TrendPeriod.day => s.goalDays > 0
            ? 'Goal of ${fmtInt(goal)} steps reached'
            : '${fmtInt(goal - s.total)} steps left to your goal of ${fmtInt(goal)}',
        TrendPeriod.week => '${fmtInt(goal)}+ steps on ${s.goalDays} of ${s.spanDays} days this week',
        TrendPeriod.month => '${fmtInt(goal)}+ steps on ${s.goalDays} of the last ${s.spanDays} days',
        TrendPeriod.year => '${fmtInt(goal)}+ steps on ${s.goalDays} of ${s.spanDays} days',
      };
}

/// Analysis tab, view 1 — `aerostep_ai_trends_analytics`.
class TrendsAnalyticsView extends ConsumerStatefulWidget {
  const TrendsAnalyticsView({super.key});

  @override
  ConsumerState<TrendsAnalyticsView> createState() => _TrendsAnalyticsViewState();
}

class _TrendsAnalyticsViewState extends ConsumerState<TrendsAnalyticsView> {
  TrendPeriod _period = TrendPeriod.week;

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(activityProvider);
    final async = ref.watch(stepHistoryProvider);
    final history = async.value;
    return AeroScrollPage(
      children: [
        const AnalysisHeader(title: 'Trends', subtitle: 'Your steps over time', icon: Icons.insights_rounded),
        if (history == null)
          async.hasError ? const AnalysisStatusCard.error() : const AnalysisStatusCard.loading()
        else if (history.activeDays == 0)
          const AnalysisStatusCard.empty()
        else
          ..._cards(a, history),
      ],
    );
  }

  List<Widget> _cards(ActivitySnapshot a, StepHistory history) => [
        AeroSegmented<TrendPeriod>(
          options: TrendPeriod.values,
          selected: _period,
          labelOf: (p) => p.label,
          onChanged: (p) => setState(() => _period = p),
        ),
        _VolumeCard(
          period: _period,
          goal: a.goal,
          series: trendSeries(
            _period,
            history: history,
            todaySteps: a.steps,
            todayHours: a.hourlySteps,
            goal: a.goal,
          ),
        ),
        _BestDayBanner(best: bestDay(history)!, activeDays: history.activeDays),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _DailyAverageCard(days: history.lastDays(28), goal: a.goal)),
              const SizedBox(width: 12),
              Expanded(child: _ActiveHourCard(pattern: HourPattern.of(history))),
            ],
          ),
        ),
        _GoalStreakCard(streakDays: a.streakDays, goal: a.goal),
        _GoalDaysTile(goalDays: goalDaysThisMonth(history, a.goal), goal: a.goal, now: history.now),
      ];
}

// ---------------------------------------------------------------------------
// Step volume bar chart
// ---------------------------------------------------------------------------

class _VolumeCard extends StatelessWidget {
  const _VolumeCard({required this.period, required this.series, required this.goal});
  final TrendPeriod period;
  final TrendSeries series;
  final int goal;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final change = series.change;
    return BentoCard(
      color: p.isDark ? p.card : Colors.white.withValues(alpha: 0.92),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AeroIconTile(icon: Icons.bar_chart_rounded, size: 30),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  period.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.caption.copyWith(color: p.textMuted, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
              if (change != null) ...[
                const SizedBox(width: 8),
                AeroBadge(formatChange(change)!, icon: trendIcon(change), foreground: p.accentText),
              ],
            ],
          ),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(fmtInt(series.total), style: AeroText.displayHeroMobile.copyWith(color: p.text)),
                const SizedBox(width: 6),
                Text('STEPS', style: AeroText.labelCaps.copyWith(color: p.textMuted)),
              ],
            ),
          ),
          if (period != TrendPeriod.day)
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Average '),
                  TextSpan(
                    text: fmtInt(series.dailyAverage),
                    style: AeroText.metricSm.copyWith(color: p.accentText),
                  ),
                  const TextSpan(text: ' on days with steps'),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AeroText.bodyMd.copyWith(color: p.textMuted),
            ),
          const SizedBox(height: 2),
          Text(
            change == null ? period.noComparison : period.comparison,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AeroText.caption.copyWith(color: p.textMuted),
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 170,
            child: _VolumeChart(key: ValueKey(period), series: series),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.isDark ? const Color(0xFF2A221D) : AeroColors.surfaceLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Icon(Icons.workspace_premium_rounded, size: 18, color: p.accentText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    period.goalCaption(series, goal),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AeroText.numeric(12, weight: FontWeight.w600, color: p.text).copyWith(height: 1.35),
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

class _VolumeChart extends StatefulWidget {
  const _VolumeChart({super.key, required this.series});
  final TrendSeries series;

  @override
  State<_VolumeChart> createState() => _VolumeChartState();
}

class _VolumeChartState extends State<_VolumeChart> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final values = widget.series.values;
    final labels = widget.series.labels;
    final n = values.length;
    final maxV = values.fold<int>(0, math.max);

    // Highlight the two strongest buckets.
    final ranked = List<int>.generate(n, (i) => i)..sort((x, y) => values[y].compareTo(values[x]));
    final peaks = maxV > 0 ? ranked.take(2).where((i) => values[i] > 0).toSet() : <int>{};
    final selected = _selected ?? (maxV > 0 ? ranked.first : null);

    final barWidth = switch (n) { <= 4 => 34.0, <= 7 => 26.0, <= 8 => 22.0, _ => 14.0 };
    final restColor = p.isDark ? const Color(0xFF3A2A20) : const Color(0xFFFFDCC6).withValues(alpha: 0.75);
    final maxY = maxV <= 0 ? 1.0 : maxV * 1.22;
    final tooltipBg = p.isDark ? Colors.white : AeroColors.charcoal;
    final tooltipFg = p.isDark ? AeroColors.charcoal : Colors.white;

    return BarChart(
      BarChartData(
        maxY: maxY,
        minY: 0,
        alignment: BarChartAlignment.spaceAround,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          handleBuiltInTouches: false,
          touchCallback: (event, response) {
            final spot = response?.spot;
            if (event.isInterestedForInteractions && spot != null && spot.touchedBarGroupIndex != _selected) {
              setState(() => _selected = spot.touchedBarGroupIndex);
            }
          },
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => tooltipBg,
            tooltipBorderRadius: BorderRadius.circular(99),
            tooltipPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            tooltipMargin: 6,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            direction: TooltipDirection.top,
            getTooltipItem: (group, _, _, _) =>
                BarTooltipItem(fmtCompact(values[group.x]), AeroText.numeric(11, color: tooltipFg)),
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              getTitlesWidget: (v, meta) {
                final i = v.toInt();
                final hot = peaks.contains(i);
                return SideTitleWidget(
                  meta: meta,
                  space: 8,
                  child: Text(
                    labels[i],
                    style: AeroText.labelCaps.copyWith(
                      fontSize: n > 8 ? 9.5 : 11,
                      color: hot ? p.accentText : p.textMuted,
                      fontWeight: hot ? FontWeight.w800 : FontWeight.w700,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < n; i++)
            BarChartGroupData(
              x: i,
              showingTooltipIndicators: i == selected ? const [0] : const [],
              barRods: [
                BarChartRodData(
                  toY: values[i].toDouble(),
                  width: barWidth,
                  borderRadius: BorderRadius.circular(99),
                  color: peaks.contains(i) ? null : restColor,
                  gradient: peaks.contains(i)
                      ? const LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [AeroColors.tangerineDeep, AeroColors.tangerine],
                        )
                      : null,
                ),
              ],
            ),
        ],
      ),
      duration: const Duration(milliseconds: 380),
    );
  }
}

// ---------------------------------------------------------------------------
// Best day banner (the sunset is decoration, not a weather reading)
// ---------------------------------------------------------------------------

class _BestDayBanner extends StatelessWidget {
  const _BestDayBanner({required this.best, required this.activeDays});
  final (DateTime, int) best;
  final int activeDays;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 124,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 20, offset: Offset(0, 6))],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const CustomPaint(painter: _SunsetPainter()),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AeroColors.charcoalWarm.withValues(alpha: 0.86),
                  AeroColors.charcoalWarm.withValues(alpha: 0.62),
                  AeroColors.charcoalWarm.withValues(alpha: 0.1),
                ],
                stops: const [0, 0.6, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.emoji_events_rounded, size: 15, color: AeroColors.skyCyan),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'YOUR BEST DAY',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AeroText.labelCaps.copyWith(color: AeroColors.skyCyan, letterSpacing: 1.6),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text('${fmtInt(best.$2)} steps', style: AeroText.metricLg.copyWith(color: Colors.white)),
                ),
                Text(
                  '${DateFormat('EEEE, MMM d, y').format(best.$1)}. Highest of $activeDays day${activeDays == 1 ? '' : 's'} with steps.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.caption.copyWith(color: Colors.white.withValues(alpha: 0.88)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Coastal sunset: warm sky, low sun, sea bands and a headland path.
class _SunsetPainter extends CustomPainter {
  const _SunsetPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF6B3A2A), Color(0xFFE07A3F), Color(0xFFFFC08A)],
          stops: [0, 0.5, 0.62],
        ).createShader(rect),
    );
    final sun = Offset(w * 0.78, h * 0.55);
    canvas.drawCircle(
      sun,
      h * 0.5,
      Paint()
        ..shader = RadialGradient(
          colors: [const Color(0xFFFFE2B8).withValues(alpha: 0.9), const Color(0x00FFC08A)],
        ).createShader(Rect.fromCircle(center: sun, radius: h * 0.5)),
    );
    canvas.drawCircle(sun, h * 0.12, Paint()..color = const Color(0xFFFFF1DC));
    // Sea
    canvas.drawRect(
      Rect.fromLTWH(0, h * 0.6, w, h * 0.4),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFB8613A), Color(0xFF4A2A22)],
        ).createShader(Rect.fromLTWH(0, h * 0.6, w, h * 0.4)),
    );
    final glint = Paint()
      ..color = const Color(0xFFFFE2B8).withValues(alpha: 0.55)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 5; i++) {
      final y = h * (0.66 + i * 0.06);
      final half = w * (0.07 - i * 0.008);
      canvas.drawLine(Offset(sun.dx - half, y), Offset(sun.dx + half, y), glint);
    }
    // Headland
    final land = Path()
      ..moveTo(0, h * 0.55)
      ..quadraticBezierTo(w * 0.22, h * 0.42, w * 0.42, h * 0.62)
      ..quadraticBezierTo(w * 0.5, h * 0.72, w * 0.56, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(land, Paint()..color = const Color(0xFF2C1A14));
  }

  @override
  bool shouldRepaint(_SunsetPainter oldDelegate) => false;
}

// ---------------------------------------------------------------------------
// Daily average + most active hour
// ---------------------------------------------------------------------------

/// Shared frame of the two half-width cards.
class _HalfCard extends StatelessWidget {
  const _HalfCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.visual,
    required this.caption,
    this.cyan = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final Widget visual;
  final String caption;
  final bool cyan;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    return BentoCard(
      padding: const EdgeInsets.all(16),
      color: p.isDark ? p.card : Colors.white.withValues(alpha: 0.92),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AeroIconTile(
                icon: icon,
                size: 32,
                background: cyan ? AeroColors.cyanFixed.withValues(alpha: p.isDark ? 0.18 : 0.6) : null,
                foreground: cyan ? p.cyan : null,
              ),
              const SizedBox(width: 6),
              const Expanded(child: Align(alignment: Alignment.centerRight, child: AeroBadge('28 days'))),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AeroText.caption.copyWith(color: p.textMuted),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value, style: AeroText.metricLg.copyWith(color: cyan ? p.text : p.accentText)),
                if (unit.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(unit, style: AeroText.labelCaps.copyWith(color: p.textMuted)),
                ],
              ],
            ),
          ),
          const Spacer(),
          const SizedBox(height: 12),
          SizedBox(height: 28, child: visual),
          const SizedBox(height: 6),
          Text(
            caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AeroText.caption.copyWith(color: p.textMuted),
          ),
        ],
      ),
    );
  }
}

class _DailyAverageCard extends StatelessWidget {
  const _DailyAverageCard({required this.days, required this.goal});

  /// The last 28 daily totals, oldest first.
  final List<int> days;
  final int goal;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final avg = averageOfActive(days);
    final active = days.where((v) => v > 0).length;
    final share = goal <= 0 ? 0.0 : avg / goal;
    return _HalfCard(
      icon: Icons.calendar_view_week_rounded,
      label: 'Daily average',
      value: active == 0 ? '--' : fmtInt(avg),
      unit: 'STEPS',
      visual: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${(share * 100).round()}% of goal',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AeroText.numeric(12, color: p.accentText),
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: share.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: p.track,
              color: AeroColors.tangerine,
            ),
          ),
        ],
      ),
      caption: 'Over $active day${active == 1 ? '' : 's'} with steps',
    );
  }
}

class _ActiveHourCard extends StatelessWidget {
  const _ActiveHourCard({required this.pattern});
  final HourPattern pattern;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final peak = pattern.peakHour;
    final maxV = pattern.totals.reduce(math.max);
    return _HalfCard(
      icon: Icons.schedule_rounded,
      cyan: true,
      label: 'Most active hour',
      value: peak == null ? '--' : hourRangeLabel(peak),
      unit: '',
      visual: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (h, v) in pattern.totals.indexed)
            Expanded(
              child: Container(
                height: maxV == 0 ? 2 : math.max(2, 28 * v / maxV),
                margin: const EdgeInsets.symmetric(horizontal: 0.75),
                decoration: BoxDecoration(
                  color: v == 0 ? p.track : (h == peak ? p.cyan : AeroColors.skyCyan.withValues(alpha: 0.45)),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
      caption: peak == null ? 'No clear favourite hour yet' : 'About ${(pattern.peakShare * 100).round()}% of your steps',
    );
  }
}

// ---------------------------------------------------------------------------
// Goal streak (dark #141416 card — title forced #FFFFFF, contrast fix)
// ---------------------------------------------------------------------------

class _GoalStreakCard extends StatelessWidget {
  const _GoalStreakCard({required this.streakDays, required this.goal});
  final int streakDays;
  final int goal;

  @override
  Widget build(BuildContext context) {
    final next = nextStreakMilestone(streakDays);
    final progress = (streakDays / next).clamp(0.0, 1.0);
    final daysLeft = next - streakDays;
    final white70 = Colors.white.withValues(alpha: 0.72);

    return CharcoalCard(
      radius: 28,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          Positioned(
            right: -40,
            bottom: -40,
            child: Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [AeroColors.tangerine.withValues(alpha: 0.28), AeroColors.tangerine.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: const BoxDecoration(
                        color: AeroColors.tangerine,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: Color(0x80FF7A2F), blurRadius: 12)],
                      ),
                      child: const Icon(Icons.local_fire_department_rounded, size: 16, color: Colors.white),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        streakDays > 0 ? 'STREAK ACTIVE' : 'NO STREAK YET',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AeroText.labelCaps.copyWith(color: AeroColors.peachFixed, letterSpacing: 1.2),
                      ),
                    ),
                    Text(
                      '$streakDays day${streakDays == 1 ? '' : 's'}',
                      style: AeroText.metricSm.copyWith(color: AeroColors.tangerine),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // CONTRAST FIX: explicit #FFFFFF title on #141416.
                Text('Goal streak', style: AeroText.headlineMd.copyWith(color: Colors.white)),
                const SizedBox(height: 4),
                Text(
                  streakDays > 0
                      ? '$streakDays day${streakDays == 1 ? '' : 's'} in a row at ${fmtInt(goal)} steps or more. '
                          'A day covered by a Streak Shield counts too.'
                      : 'Walk ${fmtInt(goal)} steps today to start one.',
                  style: AeroText.bodyMd.copyWith(color: white70),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Next milestone: $next days',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AeroText.numeric(12, weight: FontWeight.w600, color: white70),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$daysLeft to go',
                      style: AeroText.numeric(12, color: Colors.white),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  height: 10,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF303032),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: progress,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(99),
                          gradient: const LinearGradient(colors: [AeroColors.tangerineDeep, AeroColors.tangerine]),
                          boxShadow: [BoxShadow(color: AeroColors.tangerine.withValues(alpha: 0.7), blurRadius: 10)],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Shields cover missed days',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AeroText.caption.copyWith(color: AeroColors.peachFixedDim),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AeroPillButton(
                      label: 'Get a shield',
                      trailingIcon: Icons.arrow_forward_rounded,
                      tone: AeroButtonTone.ghost,
                      height: 34,
                      onPressed: () => context.push(AeroRoutes.unlock),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GoalDaysTile extends StatelessWidget {
  const _GoalDaysTile({required this.goalDays, required this.goal, required this.now});

  /// (days at goal, days of the month that have started)
  final (int, int) goalDays;
  final int goal;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = context.aero;
    final (hit, days) = goalDays;
    return BentoCard(
      padding: const EdgeInsets.all(16),
      color: p.isDark ? p.card : Colors.white.withValues(alpha: 0.75),
      child: Row(
        children: [
          AeroIconTile(
            icon: Icons.event_available_rounded,
            size: 44,
            background: AeroColors.skyCyan.withValues(alpha: p.isDark ? 0.18 : 0.3),
            foreground: p.cyan,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '$hit', style: AeroText.numeric(19, weight: FontWeight.w700)),
                      TextSpan(text: ' goal day${hit == 1 ? '' : 's'} in ${DateFormat('MMMM').format(now)}'),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.titleMd.copyWith(color: p.text),
                ),
                Text(
                  'Days with ${fmtInt(goal)}+ steps, out of $days so far',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AeroText.numeric(12, weight: FontWeight.w500, color: p.textMuted).copyWith(height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
