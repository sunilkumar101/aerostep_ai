import 'package:aerostep_ai/core/ads/ad_consent.dart';
import 'package:aerostep_ai/core/state/app_settings.dart';
import 'package:aerostep_ai/design_system/design_system.dart';
import 'package:aerostep_ai/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ump/user_messaging_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for Google's consent service.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ump = MethodChannel(
    'plugins.flutter.io/google_mobile_ads/ump',
    StandardMethodCodec(UserMessagingCodec()),
  );
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const form = 'loadAndShowConsentFormIfRequired';

  late List<String> calls;
  late bool online, allowedBefore, userAgrees, europe;

  setUp(() {
    AdConsent.reset();
    calls = [];
    online = userAgrees = true;
    allowedBefore = europe = false;
    var updated = false;
    var formDone = false;
    messenger.setMockMethodCallHandler(ump, (call) async {
      final name = call.method.split('#').last;
      calls.add(name);
      switch (name) {
        case 'requestConsentInfoUpdate':
          if (!online) throw PlatformException(code: '2', message: 'offline');
          updated = true;
        case form:
          formDone = true;
        case 'canRequestAds':
          return allowedBefore || updated && (!europe || (formDone && userAgrees));
        case 'getPrivacyOptionsRequirementStatus':
          return europe ? 1 : 0;
        case 'showPrivacyOptionsForm':
          if (!online) throw PlatformException(code: '2', message: 'offline');
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(ump, null));

  test('outside Europe ads may load at launch and no choice is offered', () async {
    expect(await AdConsent.check(), isTrue);
    expect(AdConsent.canChangeChoice.value, isFalse);
  });

  test('in Europe the launch shows no form and loads no ad', () async {
    europe = true;
    expect(await AdConsent.check(), isFalse);
    expect(calls, isNot(contains(form)));
    expect(AdConsent.canChangeChoice.value, isTrue);
  });

  test('in Europe the form comes with the first video', () async {
    europe = true;
    await AdConsent.check();
    expect(await AdConsent.ask(), isTrue);
    expect(calls, contains(form));
  });

  test('no video when consent is not given', () async {
    europe = true;
    userAgrees = false;
    expect(await AdConsent.ask(), isFalse);
  });

  test('offline: no ads, and the next try asks Google again', () async {
    online = false;
    expect(await AdConsent.ask(), isFalse);
    online = true;
    expect(await AdConsent.ask(), isTrue);
  });

  test('offline: an earlier answer still counts', () async {
    online = false;
    allowedBefore = true;
    expect(await AdConsent.ask(), isTrue);
  });

  test('asks Google once per launch', () async {
    await Future.wait([AdConsent.check(), AdConsent.ask()]);
    await AdConsent.ask();
    expect(calls.where((c) => c == 'requestConsentInfoUpdate').length, 1);
  });

  test('changing the choice reports whether the form opened', () async {
    expect(await AdConsent.changeChoice(), isTrue);
    online = false;
    expect(await AdConsent.changeChoice(), isFalse);
  });

  testWidgets('Settings offers the choice only where it is required', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(theme: AeroTheme.light(), home: const SettingsScreen()),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.text('Ad privacy choices'), findsNothing);
    AdConsent.canChangeChoice.value = true;
    await tester.pump();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ad privacy choices'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
