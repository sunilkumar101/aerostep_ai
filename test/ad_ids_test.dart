import 'dart:io';

import 'package:aerostep_ai/core/ads/admob_reward_gateway.dart';
import 'package:flutter_test/flutter_test.dart';

/// A release with Google's test ids earns nothing, and ids of another app or
/// account are against AdMob's rules.
void main() {
  test('release builds use our own app id and ad unit', () {
    const publisher = 'ca-app-pub-3262047496692890';
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('admobReleaseAppId = "$publisher~8967698911"'));
    expect(gradle, contains('manifestPlaceholders["admobAppId"] = admobReleaseAppId'));
    expect(AdMobRewardGateway.releaseUnit, startsWith('$publisher/'));
  });
}
