import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';

/// The desktop's theme overrides file (tsm_i18n3).
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('tsm_theme_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('sits beside the service pins', () {
    final file = tomSecretsThemeOverridesFile(
      environment: {'TSM_CONFIG_DIR': dir.path},
    );
    expect(file.path, '${dir.path}${Platform.pathSeparator}theme.json');
  });

  test('is read when present', () async {
    final file = File('${dir.path}/theme.json')
      ..writeAsStringSync('{"light": {"colorScheme": {"seed": "#FF000080"}}}');
    expect(await tomSecretsReadThemeOverrides(file: file), {
      'light': {
        'colorScheme': {'seed': '#FF000080'},
      },
    });
  });

  test('missing or broken gives no overrides', () async {
    final file = File('${dir.path}/theme.json');
    expect(await tomSecretsReadThemeOverrides(file: file), isNull);
    file.writeAsStringSync('{broken');
    expect(await tomSecretsReadThemeOverrides(file: file), isNull);
  });
}
