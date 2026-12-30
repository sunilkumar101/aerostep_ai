import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Google's ad consent, needed in Europe, the UK and Switzerland. Nobody else
/// ever sees a form.
///
/// The form is shown only when the user asks for a rewarded video, never on
/// launch, so it cannot cover the welcome pages or the permission dialogs.
class AdConsent {
  const AdConsent._();

  /// True where the user must be able to change the choice later. Settings
  /// then shows "Ad privacy choices".
  static final ValueNotifier<bool> canChangeChoice = ValueNotifier(false);

  static bool _updated = false;
  static Future<bool>? _updating;

  /// Asks Google whether consent is needed, without showing anything.
  /// True if ads may be requested now.
  static Future<bool> check() async {
    try {
      await _update();
      return await ConsentInformation.instance.canRequestAds();
    } catch (e) {
      debugPrint('Ad consent check: $e');
      return false;
    }
  }

  /// Shows the form if it is needed. True if ads may be requested afterwards.
  static Future<bool> ask() async {
    try {
      if (await _update()) {
        await ConsentForm.loadAndShowConsentFormIfRequired((error) {
          if (error != null) debugPrint('Ad consent form: ${error.message}');
        });
        await _readChoice();
      }
      return await ConsentInformation.instance.canRequestAds();
    } catch (e) {
      debugPrint('Ad consent form: $e');
      return false;
    }
  }

  /// Opens the form again so the user can change the choice. False if it could
  /// not be opened.
  static Future<bool> changeChoice() async {
    var ok = true;
    try {
      await ConsentForm.showPrivacyOptionsForm((error) => ok = error == null);
    } catch (_) {
      ok = false;
    }
    return ok;
  }

  /// Debug builds can pretend to be in Europe to see the form:
  /// --dart-define=CONSENT_TEST_DEVICE=(id that Android prints in the log)
  static const _testDevice = String.fromEnvironment('CONSENT_TEST_DEVICE');
  static final _testAsEurope = kDebugMode && _testDevice != ''
      ? ConsentDebugSettings(
          debugGeography: DebugGeography.debugGeographyEea,
          testIdentifiers: [_testDevice],
        )
      : null;

  /// Once per launch; after a failure (no network) the next call tries again.
  static Future<bool> _update() {
    if (_updated) return Future.value(true);
    return _updating ??= _requestUpdate().whenComplete(() => _updating = null);
  }

  static Future<bool> _requestUpdate() async {
    final done = Completer<bool>();
    void finish(bool ok) {
      if (!done.isCompleted) done.complete(ok);
    }

    // The plugin call returns void, so its errors can only be caught here.
    runZonedGuarded(
      () => ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(consentDebugSettings: _testAsEurope),
        () => finish(true),
        (error) {
          debugPrint('Ad consent update: ${error.message}');
          finish(false);
        },
      ),
      (error, _) => finish(false),
    );
    _updated = await done.future.timeout(const Duration(seconds: 15), onTimeout: () => false);
    if (_updated) await _readChoice();
    return _updated;
  }

  static Future<void> _readChoice() async {
    canChangeChoice.value = await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
        PrivacyOptionsRequirementStatus.required;
  }

  @visibleForTesting
  static void reset() {
    canChangeChoice.value = false;
    _updated = false;
    _updating = null;
  }
}
