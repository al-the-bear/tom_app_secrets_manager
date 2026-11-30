// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Flutter SDK's fonts the screenshots and the layout tests draw in,
/// found by name in any case: the SDK names them `Roboto-Regular.ttf` on
/// macOS and Linux and `roboto-regular.ttf` on Windows.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/screenshots.dart';

void main() {
  late Directory fonts;

  setUp(() {
    fonts = Directory.systemTemp.createTempSync('tsm_fonts');
    addTearDown(() => fonts.deleteSync(recursive: true));
  });

  void files(List<String> names) {
    for (final name in names) {
      File('${fonts.path}${Platform.pathSeparator}$name').writeAsStringSync('');
    }
  }

  List<String> namesOf(List<File> found) => [
    for (final f in found) f.uri.pathSegments.last,
  ];

  test('Roboto\'s weights, not Roboto Condensed: as macOS and Linux name '
      'them', () {
    files([
      'Roboto-Regular.ttf',
      'Roboto-Bold.ttf',
      'RobotoCondensed-Regular.ttf',
      'Roboto_LICENSE.txt',
      'MaterialIcons-Regular.otf',
    ]);
    expect(namesOf(tomSecretsRobotoFonts(fonts)), [
      'Roboto-Bold.ttf',
      'Roboto-Regular.ttf',
    ]);
    expect(
      tomSecretsMaterialIconsFont(fonts)?.uri.pathSegments.last,
      'MaterialIcons-Regular.otf',
    );
  });

  test('the same in lower case, as Windows names them', () {
    files([
      'roboto-regular.ttf',
      'roboto-bold.ttf',
      'robotocondensed-regular.ttf',
      'roboto_license.txt',
      'materialicons-regular.otf',
    ]);
    expect(namesOf(tomSecretsRobotoFonts(fonts)), [
      'roboto-bold.ttf',
      'roboto-regular.ttf',
    ]);
    expect(
      tomSecretsMaterialIconsFont(fonts)?.uri.pathSegments.last,
      'materialicons-regular.otf',
    );
  });

  test('no icons font: none', () {
    files(['roboto-regular.ttf']);
    expect(tomSecretsMaterialIconsFont(fonts), isNull);
  });
}
