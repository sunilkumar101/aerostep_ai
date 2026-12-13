import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the rule that the UI never shows a reading the phone did not make.
/// Each pattern was once hardcoded as if it were the user's own data, or names
/// a measurement no phone sensor can back.
void main() {
  const banned = <String, String>{
    r"'134'": 'fixed heart rate',
    r'[Hh]eart [Rr]ate(?!, sleep)': 'heart rate (no sensor)', // the coach prompt lists it as not measured
    r"'142( m)?'": 'fixed elevation gain',
    r"'48\.2'": 'fixed VO2',
    r"VO2\s*[Mm]ax|'VO2": 'VO2 (no source)',
    r'94%': 'fixed readiness / cadence peak',
    r'99\.4%': 'accuracy claim never measured',
    r'[Pp]ronation.{0,12}\d|DEG/S': 'pronation reading',
    r'\d+% (Forefoot|Heel)': 'foot pressure reading',
    r'50\.1%|49\.9%|49\.8%': 'left/right balance',
    r'gait scan': 'a scan that never happened',
    r'sunset sprint|[Mm]uscular strain': 'invented workout story',
    r'hikers now': 'invented crowd',
    r'TOP \d+%': 'invented ranking',
    r"'[+-]\d+(\.\d+)?%'": 'hardcoded change badge',
    r'GPS ASSIST': 'GPS the app does not use',
    r'fat oxidation': 'unsupported metabolic claim',
  };

  test('no invented readings in lib/', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('.g.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();
        if (line.startsWith('//')) continue;
        for (final b in banned.entries) {
          if (RegExp(b.key).hasMatch(line)) hits.add('${f.path}:${i + 1} ${b.value}: $line');
        }
      }
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });
}
