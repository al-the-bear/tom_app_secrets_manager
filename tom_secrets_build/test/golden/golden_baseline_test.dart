/// The golden baseline of the widget-test sets: the `baseline` groups of
/// `tom_secrets_ui`'s desktop and `tom_secrets_mobile`'s phone screenshot
/// tests, rendered into `golden_baseline/` (profile `golden-baseline`) or
/// rendered again and compared with it (profile `golden-compare`):
///
/// ```text
/// testkit :test --profile golden-baseline    # before the change
/// testkit :test --profile golden-compare     # after it
/// ```
///
/// `TSM_GOLDEN_SETS` narrows the sets (`desktop`, `mobile`),
/// `TSM_GOLDEN_THRESHOLD` is the share of pixels in percent (0.5),
/// `TSM_GOLDEN_OUT` the compare's folder. Without a profile it skips.
@Tags(['golden'])
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

import 'golden_support.dart';

void main() {
  final sets = secretsGoldenList(
    Platform.environment,
    secretsGoldenSetsVariable,
    secretsGoldenSets.keys.toList(),
  );
  tearDownAll(goldenFinish);
  for (final set in sets) {
    test('$set: ${goldenMode ?? 'baseline or compare'}', () async {
      if (goldenMode == 'baseline') {
        await secretsRenderGoldenSet(goldenApps, set, goldenBaselineDir);
        expect(
          secretsBaselineImages(p.join(goldenBaselineDir, set)),
          isNotEmpty,
          reason: 'the $set set rendered no image',
        );
      } else {
        await secretsRenderGoldenSet(
          goldenApps,
          set,
          p.join(goldenOut, 'rendered'),
        );
        goldenCompare(set);
      }
    }, skip: goldenSkip);
  }
}
