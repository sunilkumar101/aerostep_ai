import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Home-screen widgets are drawn by the launcher through RemoteViews, which
/// only inflates a short list of view classes. Anything else (a plain
/// `<View>` spacer, for example) makes the launcher show "An error occurred
/// when loading widget". minSdk is 26, so only classes allowed on API 26
/// are listed here.
const _allowed = {
  'FrameLayout',
  'LinearLayout',
  'RelativeLayout',
  'GridLayout',
  'AnalogClock',
  'Button',
  'Chronometer',
  'ImageButton',
  'ImageView',
  'ProgressBar',
  'TextClock',
  'TextView',
  'ViewFlipper',
  'ListView',
  'GridView',
  'StackView',
  'AdapterViewFlipper',
  'ViewStub',
};

void main() {
  test('widget layouts only use views that RemoteViews can inflate', () {
    final info = Directory('android/app/src/main/res/xml')
        .listSync()
        .whereType<File>()
        .where((f) => f.readAsStringSync().contains('<appwidget-provider'));
    final layouts = <String>{};
    for (final f in info) {
      for (final m in RegExp(r'@layout/(\w+)').allMatches(f.readAsStringSync())) {
        layouts.add(m.group(1)!);
      }
    }
    expect(layouts, isNotEmpty);

    for (final name in layouts) {
      final xml =
          File('android/app/src/main/res/layout/$name.xml').readAsStringSync();
      final tags = RegExp(r'<([A-Za-z][\w.]*)')
          .allMatches(xml)
          .map((m) => m.group(1)!)
          .where((t) => t != 'xml' && t != 'merge');
      for (final tag in tags) {
        expect(_allowed, contains(tag),
            reason: '$name.xml uses <$tag>, which a home-screen widget cannot show');
      }
    }
  });
}
