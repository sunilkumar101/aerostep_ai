import 'package:intl/intl.dart';

import '../../core/data/aero_database.dart';
import '../../core/state/activity_state.dart';
import '../../core/workout/workout_type.dart';

/// Offline, rule-based AI Coach reply generator.
///
/// No network: every figure comes from today's activity snapshot, the
/// hydration log or saved workouts. Everything else must read as general
/// advice: a phone cannot measure foot strike, food or body fat.
final NumberFormat _group = NumberFormat('#,##0');

/// `8420` -> `8,420`.
String groupDigits(num n) => _group.format(n);

/// `10000` -> `10k`, `12500` -> `12.5k`.
String compactGoal(int goal) {
  if (goal < 1000) return '$goal';
  final k = goal / 1000;
  return k == k.roundToDouble() ? '${k.round()}k' : '${k.toStringAsFixed(1)}k';
}

/// Brisk walking cadence used for time estimates when no live cadence exists.
const int kBriskCadenceSpm = 110;

/// Approximate kcal burned per walking step (70 kg walker). The same figure
/// the step ledger uses, so an estimate matches what is shown after the walk.
const double kKcalPerStep = 0.04;

/// Minutes needed to walk [steps] at [cadenceSpm] (falls back to brisk pace).
int minutesForSteps(int steps, int cadenceSpm) {
  final spm = cadenceSpm >= 60 ? cadenceSpm : kBriskCadenceSpm;
  return (steps / spm).ceil();
}

/// Rough kcal for [steps] for a walker of [weightKg].
int kcalForSteps(int steps, {double weightKg = 70}) => (steps * kKcalPerStep * weightKg / 70).round();

/// `about 14 minutes at your current pace`, or of brisk walking when the user
/// is not walking now.
String walkTimeLeft(ActivitySnapshot a) {
  final mins = minutesForSteps(a.remaining, a.cadenceSpm);
  final unit = mins == 1 ? 'minute' : 'minutes';
  return 'about $mins $unit ${a.cadenceSpm >= 60 ? 'at your current pace' : 'of brisk walking'}';
}

/// Average steps per minute of the saved workouts of one kind.
typedef CadenceAverage = ({WorkoutType type, int spm, int workouts});

/// Cadence (steps / active minutes) per workout type on foot. Types are kept
/// apart because a mix of walking and running describes neither.
List<CadenceAverage> averageCadences(List<Workout> workouts) {
  final out = <CadenceAverage>[];
  for (final type in const [WorkoutType.walk, WorkoutType.run, WorkoutType.treadmill]) {
    // Under a minute is a false start, not a rhythm.
    final of = workouts.where((w) => w.type == type.name && w.steps > 0 && w.activeSeconds >= 60).toList();
    if (of.isEmpty) continue;
    final steps = of.fold(0, (a, w) => a + w.steps);
    final seconds = of.fold(0, (a, w) => a + w.activeSeconds);
    out.add((type: type, spm: (steps * 60 / seconds).round(), workouts: of.length));
  }
  return out;
}

/// General walking advice. Never personal: nothing here is measured.
const kWalkingFormTips = [
  'Look ahead, not down at your phone.',
  'Keep your shoulders loose and let your arms swing.',
  'To go faster, take quicker steps instead of longer ones.',
  'Let your foot land close to your body, then push off with your toes.',
];

/// True when any [keys] matches: phrases (with a space) by substring,
/// single keys as a word prefix (`hydrat` matches `hydration`).
bool _has(String q, List<String> keys) {
  final words = q.split(RegExp(r'[^a-z0-9]+'));
  return keys.any((k) => k.contains(' ') ? q.contains(k) : words.any((w) => w.startsWith(k)));
}

/// Returns a helpful coach answer for [question].
///
/// [shields] is the number of Streak Shields (rest-day guards) the user owns;
/// [weightKg] scales calorie estimates; [workouts] are the recent saved ones.
String coachReply(
  String question,
  ActivitySnapshot a,
  HydrationState h, {
  int shields = 0,
  double weightKg = 70,
  List<Workout> workouts = const [],
}) {
  final q = question.toLowerCase().trim();
  if (q.isEmpty) return 'Ask me about steps left, hydration, cadence, calories or rest days.';

  final goalLabel = compactGoal(a.goal);
  final waterLeft = (h.goalMl - h.ml).clamp(0, h.goalMl);
  final glasses = (waterLeft / 250).ceil();

  String stepsAnswer() {
    if (a.remaining == 0) {
      return 'Goal reached! You have ${groupDigits(a.steps)} steps today and your goal was $goalLabel. '
          'Anything more is a bonus.';
    }
    final kcal = kcalForSteps(a.remaining, weightKg: weightKg);
    return 'You are ${groupDigits(a.remaining)} steps away from your $goalLabel goal '
        '(${a.percent}% done). That is ${walkTimeLeft(a)} and roughly $kcal kcal.';
  }

  String waterAnswer() {
    if (waterLeft == 0) {
      return 'Water goal reached: ${h.litres} L logged today. From here, just drink when you are thirsty.';
    }
    return 'You have logged ${h.litres} of ${(h.goalMl / 1000).toStringAsFixed(1)} L. '
        '$glasses more ${glasses == 1 ? 'glass' : 'glasses'} of 250 ml finishes today. '
        'Spread it over the day, and drink a little extra when it is hot or you walk for long.';
  }

  /// The user's real cadence in words, or null when nothing was recorded.
  String? cadenceReading() {
    if (a.cadenceSpm > 0) return 'You are at ${a.cadenceSpm} steps per minute right now.';
    final averages = averageCadences(workouts);
    if (averages.isEmpty) return null;
    final parts = [for (final c in averages) '${c.spm} for ${c.type.label.toLowerCase()}'];
    return 'Average steps per minute in your workouts of the last 30 days: ${parts.join(', ')}.';
  }

  String cadenceAnswer() {
    const guide = 'As a general guide, about 100 steps per minute is a brisk walk and about 130 is a very fast one.';
    final reading = cadenceReading();
    if (reading == null) {
      return 'You are not walking right now and there is no saved walk to take a cadence from. '
          'Start a walk and I can tell you. $guide';
    }
    return '$reading $guide To practise a faster rhythm, use the metronome in the Cadence & Drills tab.';
  }

  String restAnswer() {
    const advice = 'Rest days are part of training, and a short easy walk is fine if you feel up to it. '
        'If you are ill or in pain, ask a doctor.';
    final streak = a.streakDays > 0 ? 'your ${a.streakDays}-day streak' : 'your streak';
    if (shields == 0) {
      return 'You have no Streak Shields right now, so a day under your step goal ends $streak. '
          'You can earn one in the Unlock Pass by watching a short video. $advice';
    }
    return 'You have ${shields == 1 ? '1 Streak Shield' : '$shields Streak Shields'}. If a day ends under your '
        'step goal, one is used automatically and $streak carries on. $advice';
  }

  String calorieAnswer() {
    const food = 'AeroStep does not know what you eat, so it cannot tell you your calorie balance.';
    final base = 'You have burned about ${groupDigits(a.kcal)} kcal by moving today, estimated from your steps and workouts.';
    if (a.remaining == 0) return '$base You also reached your step goal. $food';
    final more = kcalForSteps(a.remaining, weightKg: weightKg);
    return '$base Walking your ${groupDigits(a.remaining)} remaining steps adds roughly $more kcal. $food';
  }

  String gaitAnswer() {
    final reading = cadenceReading();
    return 'A phone cannot measure how your foot lands or how your leg moves; it only feels your steps. '
        '${reading == null ? '' : '$reading '}'
        'General tips: ${kWalkingFormTips.join(' ')} '
        'If something hurts, ease off and see a doctor or physiotherapist.';
  }

  String weekAnswer() => 'You have walked ${groupDigits(a.weeklyTotal)} steps this week (since Monday), '
      '${groupDigits(a.steps)} of them today.';

  final words = q.split(RegExp(r'[^a-z0-9]+')).toSet();
  if (words.intersection(const {'hello', 'hi', 'hey', 'hiya', 'yo'}).isNotEmpty && words.length <= 4) {
    return 'Hi! You are at ${groupDigits(a.steps)} steps (${a.percent}%). '
        'Ask me about steps left, water, cadence, calories or rest days.';
  }
  if (_has(q, ['water', 'hydrat', 'drink', 'thirst', 'electrolyte'])) return waterAnswer();
  if (_has(q, ['rest', 'shield', 'tired', 'sore', 'sick', 'illness', 'unwell', 'recover', 'day off', 'injur'])) {
    return restAnswer();
  }
  if (_has(q, ['stride', 'gait', 'pronat', 'forefoot', 'heel', 'foot', 'feet', 'knee', 'posture', 'angle', 'form', 'technique'])) return gaitAnswer();
  if (_has(q, ['calor', 'kcal', 'burn', 'fat', 'weight', 'lose', 'deficit', 'diet', 'meal', 'eat'])) {
    return calorieAnswer();
  }
  if (_has(q, ['cadence', 'spm', 'pace', 'rhythm', 'tempo', 'bpm', 'fast', 'speed'])) return cadenceAnswer();
  if (_has(q, ['streak'])) {
    return 'Your streak is ${a.streakDays} ${a.streakDays == 1 ? 'day' : 'days'}. ${restAnswer()}';
  }
  if (_has(q, ['distance', 'km', 'mile', 'far'])) {
    return 'You have covered about ${a.distanceKm.toStringAsFixed(1)} km in about ${a.activeMinutes} active minutes today, '
        'estimated from your steps. ${stepsAnswer()}';
  }
  if (_has(q, ['week'])) return weekAnswer();
  if (_has(q, ['step', 'goal', 'left', 'remain', 'how many', 'how much more', 'progress', 'walk'])) {
    return stepsAnswer();
  }

  return '${stepsAnswer()} Hydration: ${h.litres} / ${(h.goalMl / 1000).toStringAsFixed(1)} L. '
      'Ask me about cadence, calories, walking form or rest days for more.';
}
