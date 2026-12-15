/// The golden baseline of the text move (tsm_i18n1), run by hand from
/// `tom_secrets_build`:
///
/// ```text
/// dart run tool/compare_baseline.dart baseline [--set desktop|mobile]
/// dart run tool/compare_baseline.dart compare [--set desktop|mobile]
///     [--threshold 0.5] [--out <folder>]
/// dart run tool/compare_baseline.dart compare --rendered <folder>
///     [--platform ios|android] [--threshold 0.5]
/// dart run tool/compare_baseline.dart manifest
/// ```
///
/// - `baseline` renders the widget-test sets (the `baseline` groups of
///   `tom_secrets_ui/test/screenshots/desktop_screenshots_test.dart` and
///   `tom_secrets_mobile/test/screenshots/mobile_screenshots_test.dart`)
///   into `golden_baseline/` and writes its `manifest.json`.
/// - `compare` renders them again into
///   `<workspace>/ztmp/compare_baseline_<date>_<time>/rendered/` (or
///   `--out`) and compares each image with its
///   baseline image; `--rendered` compares a folder rendered elsewhere (the
///   simulator runs of `tool/simulator_baseline.sh`) without rendering. The
///   report (`report.md`, with the images side by side and diff images) is
///   written beside it; the exit code is 1 when an image differs.
/// - `manifest` writes the manifest again (after the simulator runs added
///   their sets).
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

/// The widget-test sets and the test file of each, by platform.
const _sets = {
  'desktop': (
    package: 'tom_secrets_ui',
    file: 'test/screenshots/desktop_screenshots_test.dart',
  ),
  'mobile': (
    package: 'tom_secrets_mobile',
    file: 'test/screenshots/mobile_screenshots_test.dart',
  ),
};

Future<void> main(List<String> args) async {
  if (args.isEmpty ||
      !const {'baseline', 'compare', 'manifest'}.contains(args.first)) {
    stderr.writeln(
      'usage: compare_baseline.dart baseline|compare|manifest '
      '[--set desktop|mobile] [--threshold <percent>] [--out <folder>] '
      '[--rendered <folder>] [--platform <platform>]',
    );
    exitCode = 2;
    return;
  }
  String? option(String name) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final build = p.normalize(
    p.join(p.dirname(Platform.script.toFilePath()), '..'),
  );
  final apps = p.dirname(build);
  final baselineDir = p.join(build, 'golden_baseline');
  final threshold = double.parse(option('threshold') ?? '0.5') / 100;
  final only = option('set');
  final sets = only == null ? _sets.keys.toList() : [only];

  switch (args.first) {
    case 'baseline':
      for (final set in sets) {
        await _render(apps, set, baselineDir);
      }
      _manifest(apps, baselineDir);
    case 'manifest':
      _manifest(apps, baselineDir);
    case 'compare':
      final rendered = option('rendered');
      final String renderedDir;
      final String reportDir;
      // The baseline folders compared: the platform given with a rendering
      // made elsewhere (or all), else the sets rendered here, never the
      // simulator sets this tool cannot render.
      final List<String?> under;
      if (rendered != null) {
        renderedDir = p.absolute(rendered);
        reportDir = p.join(p.dirname(renderedDir), 'report');
        under = [option('platform')];
      } else {
        final out =
            option('out') ??
            p.join(p.dirname(apps), 'ztmp', 'compare_baseline_${_stamp()}');
        renderedDir = p.join(p.absolute(out), 'rendered');
        reportDir = p.join(p.absolute(out), 'report');
        for (final set in sets) {
          await _render(apps, set, renderedDir);
        }
        under = sets;
      }
      final diffs = [
        for (final folder in under)
          ...secretsCompareBaseline(
            baselineDir,
            renderedDir,
            threshold: threshold,
            under: folder,
          ),
      ];
      final report = secretsWriteBaselineReport(
        diffs,
        baselineDir: baselineDir,
        renderedDir: renderedDir,
        reportDir: reportDir,
        threshold: threshold,
      );
      for (final d in diffs) {
        stdout.writeln(d);
      }
      stdout.writeln(
        diffs.isEmpty
            ? 'No image differs from the baseline. Report: $report'
            : '${diffs.length} image(s) differ. Report: $report',
      );
      if (diffs.isNotEmpty) exitCode = 1;
  }
}

/// Renders [set]'s `baseline` group into [into] (`<into>/<set>/...`).
Future<void> _render(String apps, String set, String into) async {
  final target = _sets[set];
  if (target == null) {
    throw ArgumentError('unknown set $set (desktop, mobile)');
  }
  stdout.writeln('Rendering $set into $into ...');
  final process = await Process.start(
    'flutter',
    ['test', target.file, '--tags', 'screenshots', '--plain-name', 'baseline'],
    workingDirectory: p.join(apps, target.package),
    environment: {'TSM_BASELINE_DIR': into},
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  final code = await process.exitCode;
  if (code != 0) {
    throw StateError('rendering $set failed (flutter test exited $code)');
  }
}

/// Writes the manifest of [dir]: the app's version and the commit.
void _manifest(String apps, String dir) {
  final pubspec = File(
    p.join(apps, 'tom_secrets_app', 'pubspec.yaml'),
  ).readAsStringSync();
  final version =
      RegExp(
        r'^version: (\S+)$',
        multiLine: true,
      ).firstMatch(pubspec)?.group(1) ??
      'unknown';
  final head = Process.runSync('git', [
    'rev-parse',
    'HEAD',
  ], workingDirectory: apps);
  final manifest = secretsWriteBaselineManifest(
    dir,
    appVersion: version,
    commit: '${head.stdout}'.trim(),
  );
  stdout.writeln(
    'Manifest: ${(manifest['sets']! as List).length} sets, app $version.',
  );
}

String _stamp() {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year % 100}${two(n.month)}${two(n.day)}_${two(n.hour)}${two(n.minute)}';
}
