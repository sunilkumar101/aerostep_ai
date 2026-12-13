import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/pedometer/health_dedup.dart';
import '../../core/pedometer/streak.dart';
import '../../core/state/app_settings.dart';
import '../../core/state/step_history.dart';

enum TrailScene { inca, fuji, amalfi, milford, ocean, highland }

/// A real walking route. [km] is the one-way length; [approximate] is set when
/// published figures differ, and the app then writes "about".
class Trail {
  const Trail({
    required this.id,
    required this.name,
    required this.route,
    required this.region,
    required this.km,
    required this.scene,
    required this.postcards,
    this.approximate = true,
    this.coastal = false,
    this.free = false,
  });

  final String id;
  final String name;
  final String route;
  final String region;
  final double km;
  final bool approximate;
  final bool coastal;

  /// Can be started without a Trail Pass.
  final bool free;
  final TrailScene scene;

  /// Places along the route, in walking order. One unlocks at each quarter.
  final List<String> postcards;

  String get kmText => km == km.roundToDouble() ? km.toStringAsFixed(0) : km.toStringAsFixed(1);
  String get lengthText => '${approximate ? 'about ' : ''}$kmText km';
  double postcardKm(int i) => km * (i + 1) / postcards.length;
}

const kTrails = <Trail>[
  Trail(
    id: 'inca',
    name: 'Inca Trail',
    route: 'Km 82 to Machu Picchu',
    region: 'Peru',
    km: 42,
    free: true,
    scene: TrailScene.inca,
    postcards: ['Wayllabamba', 'Runkurakay', 'Wiñay Wayna', 'Machu Picchu'],
  ),
  Trail(
    id: 'fuji',
    name: 'Mount Fuji',
    route: 'Yoshida Trail, 5th Station to summit',
    region: 'Japan',
    km: 6.8,
    scene: TrailScene.fuji,
    postcards: ['6th Station', '7th Station', '8th Station', 'Fuji summit'],
  ),
  Trail(
    id: 'amalfi',
    name: 'Path of the Gods',
    route: 'Amalfi Coast, Bomerano to Nocelle',
    region: 'Italy',
    km: 6,
    coastal: true,
    scene: TrailScene.amalfi,
    postcards: ['Grotta del Biscotto', 'Colle Serra', 'View to Positano', 'Nocelle'],
  ),
  Trail(
    id: 'milford',
    name: 'Milford Track',
    route: 'Glade Wharf to Sandfly Point',
    region: 'New Zealand',
    km: 53.5,
    approximate: false,
    scene: TrailScene.milford,
    postcards: ['Clinton Valley', 'Mackinnon Pass', 'Arthur Valley', 'Sandfly Point'],
  ),
  Trail(
    id: 'great_ocean',
    name: 'Great Ocean Walk',
    route: 'Apollo Bay to the Twelve Apostles',
    region: 'Australia',
    km: 110,
    coastal: true,
    scene: TrailScene.ocean,
    postcards: ['Cape Otway', 'Johanna Beach', 'Devils Kitchen', 'Twelve Apostles'],
  ),
  Trail(
    id: 'west_highland',
    name: 'West Highland Way',
    route: 'Milngavie to Fort William',
    region: 'Scotland',
    km: 154,
    scene: TrailScene.highland,
    postcards: ['Loch Lomond', 'Crianlarich', 'Glencoe', 'Fort William'],
  ),
];

Trail? trailById(String id) => kTrails.where((t) => t.id == id).firstOrNull;

enum TrailFilter {
  all('All trails'),
  started('Started'),
  finished('Finished'),
  short('Under 10 km'),
  coastal('Coastal');

  const TrailFilter(this.label);
  final String label;
}

/// One walk along a trail. The ledger stores steps per quarter of an hour, so
/// [baseSteps] remembers what that quarter already held when the walk began.
@immutable
class TrailRun {
  const TrailRun({
    required this.trailId,
    required this.startedAt,
    required this.since,
    this.baseSteps = 0,
    this.bankedSteps = 0,
  });

  /// Starts (or resumes) counting at [now].
  factory TrailRun.begin(String trailId, DateTime now, StepHistory history, {TrailRun? resume}) => TrailRun(
        trailId: trailId,
        startedAt: resume?.startedAt ?? now,
        since: now,
        baseSteps: history.stepsSince(bucketStart(now)),
        bankedSteps: resume?.bankedSteps ?? 0,
      );

  final String trailId;

  /// When the user first started this walk.
  final DateTime startedAt;

  /// When counting last (re)started.
  final DateTime since;
  final int baseSteps;

  /// Steps from before the walk was last paused.
  final int bankedSteps;

  int stepsIn(StepHistory history) => bankedSteps + math.max(0, history.stepsSince(bucketStart(since)) - baseSteps);

  TrailRun pausedWith(int steps) =>
      TrailRun(trailId: trailId, startedAt: startedAt, since: since, bankedSteps: steps);

  Map<String, Object> toJson() => {
        'id': trailId,
        'start': startedAt.millisecondsSinceEpoch,
        'since': since.millisecondsSinceEpoch,
        'base': baseSteps,
        'banked': bankedSteps,
      };

  static TrailRun? fromJson(Object? j) {
    if (j is! Map || trailById('${j['id']}') == null) return null;
    final start = j['start'], since = j['since'], base = j['base'], banked = j['banked'];
    if (start is! int || since is! int || base is! int || banked is! int) return null;
    return TrailRun(
      trailId: j['id'] as String,
      startedAt: DateTime.fromMillisecondsSinceEpoch(start),
      since: DateTime.fromMillisecondsSinceEpoch(since),
      baseSteps: base,
      bankedSteps: banked,
    );
  }
}

/// Distance on [trail] for [steps], never beyond its end.
double trailKm(Trail trail, int steps, double strideM) => math.min(trail.km, steps * strideM / 1000);

/// How many of the four postcards [km] has unlocked.
int postcardsAt(Trail trail, double km) =>
    [for (var i = 0; i < trail.postcards.length; i++) i].where((i) => km + 1e-9 >= trail.postcardKm(i)).length;

/// Whole percent, rounded down so 100% only shows at the real end.
int trailPercent(Trail trail, double km) => (km / trail.km * 100 + 1e-9).floor().clamp(0, 100);

/// The local day on which [run] reached the end of its trail, or null when it
/// has not got there yet.
DateTime? completionDay(TrailRun run, StepHistory history, double strideM) {
  final trail = trailById(run.trailId);
  if (trail == null || trailKm(trail, run.stepsIn(history), strideM) < trail.km) return null;
  final from = bucketStart(run.since);
  var steps = run.bankedSteps - run.baseSteps;
  for (final e in history.entries.where((e) => !e.utc.isBefore(from)).toList()..sort((a, b) => a.utc.compareTo(b.utc))) {
    steps += e.steps;
    if (trailKm(trail, steps, strideM) >= trail.km) return parseDayKey(e.localDay);
  }
  return parseDayKey(dayKey(history.now));
}

@immutable
class TrailsState {
  const TrailsState({this.active, this.paused = const {}, this.completed = const {}});

  final TrailRun? active;
  final Map<String, TrailRun> paused;

  /// Trail id -> local day (yyyy-mm-dd) it was first finished.
  final Map<String, String> completed;

  DateTime? finishedOn(String id) {
    final d = completed[id];
    return d == null ? null : parseDayKey(d);
  }

  TrailRun? runOf(String id) => active?.trailId == id ? active : paused[id];

  /// Distance of the current walk on [trail]; its full length once finished.
  double kmOn(Trail trail, StepHistory? history, double strideM) {
    final run = runOf(trail.id);
    if (run == null) return completed.containsKey(trail.id) ? trail.km : 0;
    final counting = run == active && history != null;
    return trailKm(trail, counting ? run.stepsIn(history) : run.bankedSteps, strideM);
  }

  /// Postcards stay collected after a trail was finished once.
  int postcardsOn(Trail trail, StepHistory? history, double strideM) => completed.containsKey(trail.id)
      ? trail.postcards.length
      : postcardsAt(trail, kmOn(trail, history, strideM));

  bool matches(Trail trail, TrailFilter filter) => switch (filter) {
        TrailFilter.all => true,
        TrailFilter.started => runOf(trail.id) != null,
        TrailFilter.finished => completed.containsKey(trail.id),
        TrailFilter.short => trail.km < 10,
        TrailFilter.coastal => trail.coastal,
      };

  /// Starts or resumes [trailId]; the trail being walked is paused, not lost.
  TrailsState start(String trailId, DateTime now, StepHistory history) {
    final current = active;
    if (current?.trailId == trailId || trailById(trailId) == null) return this;
    return TrailsState(
      active: TrailRun.begin(trailId, now, history, resume: paused[trailId]),
      paused: {
        ...paused,
        if (current != null) current.trailId: current.pausedWith(current.stepsIn(history)),
      }..remove(trailId),
      completed: completed,
    );
  }

  /// Moves the active trail to [completed] once its end is reached.
  TrailsState settle(StepHistory history, double strideM) {
    final run = active;
    final day = run == null ? null : completionDay(run, history, strideM);
    if (run == null || day == null) return this;
    return TrailsState(paused: paused, completed: {run.trailId: dayKey(day), ...completed});
  }

  String encode() => jsonEncode({
        'active': active?.toJson(),
        'paused': [for (final r in paused.values) r.toJson()],
        'completed': completed,
      });

  static TrailsState decode(String? s) {
    if (s == null) return const TrailsState();
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      final paused = (j['paused'] as List).map(TrailRun.fromJson).whereType<TrailRun>();
      return TrailsState(
        active: TrailRun.fromJson(j['active']),
        paused: {for (final r in paused) r.trailId: r},
        completed: {
          for (final e in (j['completed'] as Map).entries)
            if (trailById('${e.key}') != null) '${e.key}': '${e.value}',
        },
      );
    } catch (_) {
      return const TrailsState();
    }
  }
}

/// Share text built only from the user's own progress. Null when there is
/// nothing to share yet.
String? trailShareText({
  required TrailsState state,
  required StepHistory? history,
  required double strideM,
  required int todaySteps,
}) {
  final fmt = NumberFormat.decimalPattern('en_US');
  final today = todaySteps > 0 ? ' Today so far: ${fmt.format(todaySteps)} steps.' : '';
  final run = state.active;
  if (run != null) {
    if (history == null) return null;
    final trail = trailById(run.trailId)!;
    final km = state.kmOn(trail, history, strideM);
    return "I'm walking the ${trail.name} (${trail.region}) with my daily steps on AeroStep AI: "
        '${km.toStringAsFixed(1)} of ${trail.lengthText}, ${trailPercent(trail, km)}% done.$today #AeroStepAI';
  }
  if (state.completed.isEmpty) return null;
  final last = state.completed.entries.reduce((a, b) => b.value.compareTo(a.value) > 0 ? b : a);
  final trail = trailById(last.key)!;
  return 'I finished the ${trail.name} (${trail.region}), ${trail.lengthText}, with my daily steps on AeroStep AI.'
      '$today #AeroStepAI';
}

class TrailsNotifier extends Notifier<TrailsState> {
  static const prefsKey = 'trails_v1';

  @override
  TrailsState build() {
    final prefs = ref.watch(sharedPrefsProvider);
    final history = ref.watch(stepHistoryProvider).value;
    final strideM = ref.watch(userProfileProvider.select((p) => p.strideLengthM));
    final raw = prefs.getString(prefsKey);
    if (raw == null && kAeroDemoMode && history != null) return _demo(history);
    final stored = TrailsState.decode(raw);
    if (history == null) return stored;
    final settled = stored.settle(history, strideM);
    if (!identical(settled, stored)) prefs.setString(prefsKey, settled.encode());
    return settled;
  }

  /// Starts or resumes a trail from this moment.
  Future<void> start(String trailId) async {
    // Read the ledger again so steps taken a moment ago are not credited.
    final history = await ref.refresh(stepHistoryProvider.future);
    if (!ref.mounted) return;
    final next = state.start(trailId, DateTime.now(), history);
    await ref.read(sharedPrefsProvider).setString(prefsKey, next.encode());
    if (ref.mounted) state = next;
  }

  /// Screenshot builds only: the Inca Trail started four days back, with the
  /// distance coming from the sample history.
  static TrailsState _demo(StepHistory history) {
    final today = DateTime.utc(history.now.year, history.now.month, history.now.day);
    final start = today.subtract(const Duration(days: 4));
    return TrailsState(active: TrailRun(trailId: 'inca', startedAt: start, since: start));
  }
}

final trailsProvider = NotifierProvider<TrailsNotifier, TrailsState>(TrailsNotifier.new);
