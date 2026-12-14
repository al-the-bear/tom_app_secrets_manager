/// The golden baseline's comparison (tsm_i18n1): images the same, changed
/// beyond the threshold, resized, missing and added; the report and the
/// manifest. Images drawn in the test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  late Directory root;
  late String base;
  late String now;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tsm_baseline');
    base = p.join(root.path, 'base');
    now = p.join(root.path, 'now');
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// A 100 x 100 image, white, with [dark] pixels of the first rows black.
  void png(String dir, String path, {int dark = 0, int width = 100}) {
    final image = img.Image(width: width, height: 100)
      ..clear(img.ColorRgb8(255, 255, 255));
    for (var i = 0; i < dark; i++) {
      image.setPixelRgb(i % width, i ~/ width, 0, 0, 0);
    }
    File(p.join(dir, path))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(img.encodePng(image));
  }

  test('the same images: nothing reported', () {
    png(base, 'desktop/1280x800-light/a.png', dark: 3);
    png(now, 'desktop/1280x800-light/a.png', dark: 3);
    expect(secretsCompareBaseline(base, now), isEmpty);
  });

  test('pixels changed below the threshold pass, above it are reported', () {
    png(base, 'desktop/1280x800-light/below.png');
    png(now, 'desktop/1280x800-light/below.png', dark: 40); // 0.4 %
    png(base, 'desktop/1280x800-light/above.png');
    png(now, 'desktop/1280x800-light/above.png', dark: 60); // 0.6 %
    final diffs = secretsCompareBaseline(base, now);
    expect(diffs, hasLength(1));
    expect(diffs.single.path, 'desktop/1280x800-light/above.png');
    expect(diffs.single.change, SecretsBaselineChange.changed);
    expect(diffs.single.ratio, closeTo(0.006, 1e-9));
  });

  test('resized, missing and added images are reported; --platform narrows '
      'it', () {
    png(base, 'mobile/phone-light/r.png');
    png(now, 'mobile/phone-light/r.png', width: 90);
    png(base, 'mobile/phone-light/gone.png');
    png(now, 'mobile/phone-light/new.png');
    png(base, 'desktop/1280x800-light/gone.png');
    expect(
      [
        for (final d in secretsCompareBaseline(base, now))
          '${d.path} ${d.change.name}',
      ],
      [
        'desktop/1280x800-light/gone.png missing',
        'mobile/phone-light/gone.png missing',
        'mobile/phone-light/new.png added',
        'mobile/phone-light/r.png resized',
      ],
    );
    expect(secretsCompareBaseline(base, now, under: 'desktop'), hasLength(1));
  });

  test('the report shows each image side by side, a changed one with its '
      'diff image', () {
    png(base, 'desktop/1280x800-light/a.png');
    png(now, 'desktop/1280x800-light/a.png', dark: 100);
    final diffs = secretsCompareBaseline(base, now);
    final report = secretsWriteBaselineReport(
      diffs,
      baselineDir: base,
      renderedDir: now,
      reportDir: p.join(root.path, 'report'),
      threshold: secretsBaselineDefaultThreshold,
    );
    final text = File(report).readAsStringSync();
    expect(text, contains('1 image(s) differ'));
    expect(text, contains('../base/desktop/1280x800-light/a.png'));
    expect(text, contains('../now/desktop/1280x800-light/a.png'));
    expect(text, contains('diff/desktop/1280x800-light/a.png'));
    expect(
      File(
        p.join(
          root.path,
          'report',
          'diff',
          'desktop',
          '1280x800-light',
          'a.png',
        ),
      ).existsSync(),
      isTrue,
    );
    final empty = secretsWriteBaselineReport(
      const [],
      baselineDir: base,
      renderedDir: base,
      reportDir: p.join(root.path, 'report2'),
      threshold: secretsBaselineDefaultThreshold,
    );
    expect(
      File(empty).readAsStringSync(),
      contains('No image differs from the baseline.'),
    );
  });

  test('the manifest names the app version, the commit, the date and every '
      'set with its size, theme and count', () {
    png(base, 'desktop/1280x800-light/a.png');
    png(base, 'desktop/1280x800-light/b.png');
    png(base, 'ios/iphone-16-pro-dark/a.png');
    secretsWriteBaselineManifest(
      base,
      appVersion: '0.1.59',
      commit: 'abc123',
      now: DateTime.utc(2026, 12, 14, 12),
    );
    final m =
        jsonDecode(File(p.join(base, 'manifest.json')).readAsStringSync())
            as Map;
    expect(m['appVersion'], '0.1.59');
    expect(m['commit'], 'abc123');
    expect(m['date'], '2026-12-14T12:00:00.000Z');
    expect(m['sets'], [
      {
        'platform': 'desktop',
        'set': '1280x800-light',
        'size': '1280x800',
        'theme': 'light',
        'images': 2,
      },
      {
        'platform': 'ios',
        'set': 'iphone-16-pro-dark',
        'size': 'iphone-16-pro',
        'theme': 'dark',
        'images': 1,
      },
    ]);
  });
}
