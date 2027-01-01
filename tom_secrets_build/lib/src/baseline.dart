/// The golden baseline of the text move (tsm_i18n1): every screen of the
/// desktop and phone apps rendered before the texts move into the
/// resources, kept in `golden_baseline/<platform>/<set>/<screen>.png` with a
/// `manifest.json`, and compared with a later rendering of the same set.
///
/// - [secretsCompareBaseline] compares two folders image by image: an image
///   whose pixels differ by more than the threshold (share of pixels whose
///   colour moved by more than a small tolerance), or whose size changed,
///   or that is missing on one side, is reported.
/// - [secretsWriteBaselineReport] writes the Markdown report with the
///   baseline image, the new one and a diff image side by side.
/// - [secretsWriteBaselineManifest] writes the manifest: the app version,
///   the commit, the date and every set with its size, theme and count.
///
/// Run by hand through the test profiles `golden-baseline`,
/// `golden-compare`, `simulator-baseline` and `simulator-compare`
/// (`test/golden/`, `golden.dart`); the CI pipeline has no stage for it.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// The default threshold: 0.5 % of an image's pixels.
const double secretsBaselineDefaultThreshold = 0.005;

/// How far a pixel's channel may move before the pixel counts as changed
/// (anti-aliasing noise stays below it).
const int secretsBaselinePixelTolerance = 16;

/// What became of one image.
enum SecretsBaselineChange {
  /// More pixels differ than the threshold allows.
  changed,

  /// Its width or height changed.
  resized,

  /// In the baseline, not rendered again.
  missing,

  /// Rendered, not in the baseline.
  added,
}

/// One image the comparison reports.
final class SecretsBaselineDiff {
  /// [path] (relative to both folders) with its [change] and, for a
  /// changed image, the share of its pixels that differ ([ratio]).
  const SecretsBaselineDiff(this.path, this.change, {this.ratio});

  /// The image's path below the folders, with `/`.
  final String path;

  /// What became of it.
  final SecretsBaselineChange change;

  /// The share of pixels that differ (0..1), for [SecretsBaselineChange.changed].
  final double? ratio;

  @override
  String toString() => ratio == null
      ? '$path: ${change.name}'
      : '$path: ${change.name} (${(ratio! * 100).toStringAsFixed(2)} %)';
}

/// The PNG files below [dir], by their path relative to it (with `/`).
Map<String, File> secretsBaselineImages(String dir) {
  final root = Directory(dir);
  if (!root.existsSync()) return const {};
  return {
    for (final f in root.listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.png'))
        p.posix.joinAll(p.split(p.relative(f.path, from: dir))): f,
  };
}

/// The share of pixels of [a] and [b] (the same size) whose colour differs
/// by more than [tolerance] in a channel.
double secretsPixelDifference(
  img.Image a,
  img.Image b, {
  int tolerance = secretsBaselinePixelTolerance,
}) {
  var differ = 0;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      final pa = a.getPixel(x, y);
      final pb = b.getPixel(x, y);
      if ((pa.r - pb.r).abs() > tolerance ||
          (pa.g - pb.g).abs() > tolerance ||
          (pa.b - pb.b).abs() > tolerance ||
          (pa.a - pb.a).abs() > tolerance) {
        differ++;
      }
    }
  }
  return differ / math.max(1, a.width * a.height);
}

/// Compares every image of [baselineDir] with its namesake in [renderedDir]
/// (only below [under], a path relative to both, when given): the images
/// that changed beyond [threshold], changed size, are missing or were added,
/// sorted by path.
List<SecretsBaselineDiff> secretsCompareBaseline(
  String baselineDir,
  String renderedDir, {
  double threshold = secretsBaselineDefaultThreshold,
  String? under,
}) {
  bool inScope(String path) => under == null || p.posix.isWithin(under, path);
  final base = {
    for (final MapEntry(:key, :value) in secretsBaselineImages(
      baselineDir,
    ).entries)
      if (inScope(key)) key: value,
  };
  final now = {
    for (final MapEntry(:key, :value) in secretsBaselineImages(
      renderedDir,
    ).entries)
      if (inScope(key)) key: value,
  };
  final found = <SecretsBaselineDiff>[];
  for (final MapEntry(key: path, value: file) in base.entries) {
    final other = now[path];
    if (other == null) {
      found.add(SecretsBaselineDiff(path, SecretsBaselineChange.missing));
      continue;
    }
    final a = img.decodePng(file.readAsBytesSync());
    final b = img.decodePng(other.readAsBytesSync());
    if (a == null || b == null) {
      found.add(SecretsBaselineDiff(path, SecretsBaselineChange.changed));
      continue;
    }
    if (a.width != b.width || a.height != b.height) {
      found.add(SecretsBaselineDiff(path, SecretsBaselineChange.resized));
      continue;
    }
    final ratio = secretsPixelDifference(a, b);
    if (ratio > threshold) {
      found.add(
        SecretsBaselineDiff(path, SecretsBaselineChange.changed, ratio: ratio),
      );
    }
  }
  for (final path in now.keys) {
    if (!base.containsKey(path)) {
      found.add(SecretsBaselineDiff(path, SecretsBaselineChange.added));
    }
  }
  return found..sort((x, y) => x.path.compareTo(y.path));
}

/// [a] dimmed with the pixels that differ from [b] in red.
img.Image secretsDiffImage(img.Image a, img.Image b) {
  final out = img.Image(width: a.width, height: a.height);
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      final pa = a.getPixel(x, y);
      final pb = b.getPixel(x, y);
      final moved =
          (pa.r - pb.r).abs() > secretsBaselinePixelTolerance ||
          (pa.g - pb.g).abs() > secretsBaselinePixelTolerance ||
          (pa.b - pb.b).abs() > secretsBaselinePixelTolerance;
      if (moved) {
        out.setPixelRgba(x, y, 230, 0, 0, 255);
      } else {
        final grey = (pa.r + pa.g + pa.b) ~/ 3;
        final dim = 160 + grey ~/ 3;
        out.setPixelRgba(x, y, dim, dim, dim, 255);
      }
    }
  }
  return out;
}

/// Writes `report.md` into [reportDir] for [diffs]: per image the baseline,
/// the new rendering and, for a changed one, a diff image (`diff/<path>`),
/// side by side; answers the report's path.
String secretsWriteBaselineReport(
  List<SecretsBaselineDiff> diffs, {
  required String baselineDir,
  required String renderedDir,
  required String reportDir,
  required double threshold,
}) {
  Directory(reportDir).createSync(recursive: true);
  String link(String path) =>
      p.posix.joinAll(p.split(p.relative(path, from: reportDir)));
  final out = StringBuffer()
    ..writeln('# Golden baseline comparison')
    ..writeln()
    ..writeln('- Baseline: `$baselineDir`')
    ..writeln('- Rendered: `$renderedDir`')
    ..writeln(
      '- Threshold: ${(threshold * 100).toStringAsFixed(2)} % of pixels '
      '(a pixel counts when a channel moved by more than '
      '$secretsBaselinePixelTolerance)',
    )
    ..writeln('- Written: ${DateTime.now().toUtc().toIso8601String()}')
    ..writeln();
  if (diffs.isEmpty) {
    out.writeln('No image differs from the baseline.');
  } else {
    out
      ..writeln('${diffs.length} image(s) differ:')
      ..writeln()
      ..writeln('| Image | Change | Baseline | Now | Difference |')
      ..writeln('| --- | --- | --- | --- | --- |');
    for (final d in diffs) {
      final base = p.join(baselineDir, d.path);
      final now = p.join(renderedDir, d.path);
      var diffCell = '';
      if (d.change == SecretsBaselineChange.changed) {
        final a = img.decodePng(File(base).readAsBytesSync());
        final b = img.decodePng(File(now).readAsBytesSync());
        if (a != null && b != null) {
          final file = File(p.join(reportDir, 'diff', d.path))
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync(img.encodePng(secretsDiffImage(a, b)));
          diffCell = '![diff](${link(file.path)})';
        }
      }
      final change = d.ratio == null
          ? d.change.name
          : '${d.change.name}, ${(d.ratio! * 100).toStringAsFixed(2)} %';
      final baseCell = File(base).existsSync()
          ? '![baseline](${link(base)})'
          : '—';
      final nowCell = File(now).existsSync() ? '![now](${link(now)})' : '—';
      out.writeln(
        '| `${d.path}` | $change | $baseCell | $nowCell | $diffCell |',
      );
    }
  }
  final report = File(p.join(reportDir, 'report.md'))
    ..writeAsStringSync(out.toString());
  return report.path;
}

/// One set of the baseline: `<platform>/<set>`, e.g. `desktop/1280x800-light`.
final class SecretsBaselineSet {
  /// The set [name] of [platform] with [images] images.
  const SecretsBaselineSet(this.platform, this.name, this.images);

  /// `desktop`, `mobile`, `ios`, `android`.
  final String platform;

  /// `<size>-<theme>` or `<device>-<theme>`.
  final String name;

  /// How many images it holds.
  final int images;

  /// Its theme: the part after the last `-` (`light`, `dark`).
  String get theme => name.substring(name.lastIndexOf('-') + 1);

  /// Its size or device: the part before the theme.
  String get size => name.substring(0, name.lastIndexOf('-'));

  /// As the manifest writes it.
  Map<String, Object?> toJson() => {
    'platform': platform,
    'set': name,
    'size': size,
    'theme': theme,
    'images': images,
  };
}

/// The sets below [dir]: every `<platform>/<set>` folder holding images.
List<SecretsBaselineSet> secretsBaselineSets(String dir) {
  final counts = <String, int>{};
  for (final path in secretsBaselineImages(dir).keys) {
    final parts = path.split('/');
    if (parts.length < 3) continue;
    final key = '${parts[0]}/${parts[1]}';
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return [
    for (final key in counts.keys.toList()..sort())
      SecretsBaselineSet(key.split('/')[0], key.split('/')[1], counts[key]!),
  ];
}

/// Writes `manifest.json` into [dir]: the app's [appVersion], the
/// [commit] the images were rendered at, the date and every set (size,
/// theme, number of images). Answers the manifest.
Map<String, Object?> secretsWriteBaselineManifest(
  String dir, {
  required String appVersion,
  required String commit,
  DateTime? now,
}) {
  final manifest = <String, Object?>{
    'description':
        'Golden baseline of the Tom Secrets Manager apps, rendered before a '
        'change and compared after it by the test profiles golden-* and '
        'simulator-* of tom_secrets_build (testkit :test --profile <name>); '
        'deleted once the compare is done.',
    'appVersion': appVersion,
    'commit': commit,
    'date': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'sets': [for (final s in secretsBaselineSets(dir)) s.toJson()],
  };
  File(p.join(dir, 'manifest.json')).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
  );
  return manifest;
}
