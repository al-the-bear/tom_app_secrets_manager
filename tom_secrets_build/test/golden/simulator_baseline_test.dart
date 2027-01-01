/// The golden baseline on real devices: `tom_secrets_mobile`'s
/// `integration_test/baseline_test.dart` driven on the iOS Simulator and
/// the Android emulator, in the light and the dark theme, into
/// `golden_baseline/<ios|android>/` (profile `simulator-baseline`) or again
/// and compared with it (profile `simulator-compare`). On a Mac, by hand:
///
/// ```text
/// testkit :test --profile simulator-baseline
/// testkit :test --profile simulator-compare
/// ```
///
/// `TSM_GOLDEN_SIMULATORS` narrows the platforms (`ios`, `android`),
/// `TSM_GOLDEN_THEMES` the themes, `TSM_GOLDEN_IOS_DEVICES` names the
/// simulators (`slug=name;...`; one missing is made from the device type
/// of that name), `TSM_GOLDEN_AVD` the emulator (`Pixel_8_API_35`). The app
/// runs over a fake GitHub in its own process: no network, demo data.
/// Without a profile it skips.
@Tags(['golden'])
@Timeout(Duration(minutes: 90))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

import 'golden_support.dart';

void main() {
  final env = Platform.environment;
  final platforms = secretsGoldenList(env, secretsGoldenSimulatorsVariable, [
    'ios',
    'android',
  ]);
  final themes = secretsGoldenList(env, secretsGoldenThemesVariable, [
    'light',
    'dark',
  ]);
  tearDownAll(goldenFinish);
  for (final platform in platforms) {
    test(
      '$platform: ${goldenMode ?? 'baseline or compare'}',
      () async {
        final into = goldenMode == 'baseline'
            ? goldenBaselineDir
            : p.join(goldenOut, 'rendered');
        if (platform == 'ios') {
          await secretsGoldenIos(
            goldenApps,
            into,
            secretsGoldenIosDevicesOf(env),
            themes,
            print,
          );
        } else if (platform == 'android') {
          await secretsGoldenAndroid(
            goldenApps,
            into,
            env[secretsGoldenAvdVariable] ?? 'Pixel_8_API_35',
            themes,
            print,
          );
        } else {
          fail('unknown platform $platform (ios, android)');
        }
        if (goldenMode == 'compare') goldenCompare(platform);
      },
      skip:
          goldenSkip ??
          (platform == 'ios' && !Platform.isMacOS
              ? 'the iOS Simulator runs on macOS only'
              : null),
    );
  }
}
