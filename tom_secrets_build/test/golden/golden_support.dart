/// What the golden tests share: the folders, the mode and the compare's
/// report, written once for every set the file compared.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

/// This package's folder (the tests run in it).
final String goldenBuild = Directory.current.path;

/// The apps' repository.
final String goldenApps = p.dirname(goldenBuild);

/// The committed-nowhere baseline folder (`golden_baseline/`, ignored).
final String goldenBaselineDir = p.join(goldenBuild, 'golden_baseline');

/// `baseline`, `compare`, or null: the tests skip without a profile.
final String? goldenMode = () {
  final m = Platform.environment[secretsGoldenModeVariable]?.trim();
  return m == 'baseline' || m == 'compare' ? m : null;
}();

/// Why the tests skip when no profile runs them.
final String? goldenSkip = goldenMode == null
    ? 'run by the test profiles golden-* and simulator-* '
          '(testkit :test --profile <name>; $secretsGoldenModeVariable)'
    : null;

/// The compare's threshold, a share of pixels.
final double goldenThreshold =
    double.parse(
      Platform.environment[secretsGoldenThresholdVariable] ?? '0.5',
    ) /
    100;

/// The compare's folder, the same for the whole file.
final String goldenOut = secretsGoldenOut(
  Platform.environment,
  p.dirname(p.dirname(goldenApps)),
);

/// The differences found so far, for the report.
final List<SecretsBaselineDiff> goldenDiffs = [];

/// Compares [under] of the rendering with the baseline, remembers the
/// differences for the report and fails the test when there are any.
void goldenCompare(String under) {
  final diffs = secretsCompareBaseline(
    goldenBaselineDir,
    p.join(goldenOut, 'rendered'),
    threshold: goldenThreshold,
    under: under,
  );
  goldenDiffs.addAll(diffs);
  expect(
    diffs.map((d) => '$d').toList(),
    isEmpty,
    reason:
        '${diffs.length} image(s) of $under differ from the baseline; the '
        'report is ${p.join(goldenOut, 'report', 'report.md')}',
  );
}

/// After a compare: the report of every set; after a baseline: the manifest.
void goldenFinish() {
  if (goldenMode == 'compare') {
    final report = secretsWriteBaselineReport(
      goldenDiffs,
      baselineDir: goldenBaselineDir,
      renderedDir: p.join(goldenOut, 'rendered'),
      reportDir: p.join(goldenOut, 'report'),
      threshold: goldenThreshold,
    );
    print(
      goldenDiffs.isEmpty
          ? 'No image differs from the baseline. Report: $report'
          : '${goldenDiffs.length} image(s) differ. Report: $report',
    );
  } else if (goldenMode == 'baseline' &&
      Directory(goldenBaselineDir).existsSync()) {
    final manifest = secretsWriteGoldenManifest(goldenApps, goldenBaselineDir);
    print('Manifest: ${(manifest['sets']! as List).length} sets.');
  }
}
