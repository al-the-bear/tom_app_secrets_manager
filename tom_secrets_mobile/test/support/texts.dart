// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The texts the tests install: the app's assembled file
/// (`assets/resources/tom_secrets_mobile_en.json`: tom_secrets_ui under
/// `ui`, this package under `mobile`), as `flutter_test_config.dart` does,
/// and the package's own file mounted at further paths for the tests that
/// check a widget reads its texts where it is mounted.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The package's name, the top key of its resource file.
const String packageName = 'tom_secrets_mobile';

/// The package's own texts file, decoded.
Map<String, dynamic> packageTexts() =>
    jsonDecode(File('lib/resources/${packageName}_en.json').readAsStringSync())
        as Map<String, dynamic>;

/// The app's assembled texts file in [language] (default English), decoded.
Map<String, dynamic> appTexts({String language = 'en'}) =>
    jsonDecode(
          File(
            'assets/resources/${packageName}_$language.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// [id]'s [key] as the package's file writes it.
String fileText(String id, [String key = 'text']) {
  Object? node = packageTexts()[packageName];
  for (final part in [...id.split('.'), key]) {
    node = (node! as Map<String, dynamic>)[part];
  }
  return node! as String;
}

/// The app's texts, with the package's texts mounted at [at] too (`a.b`);
/// with [onlyThere] the app's mount `mobile` is left out, so a text read
/// anywhere but at [at] shows its id. The provider of the test config is
/// put back after the test.
void installTexts({required List<String> at, bool onlyThere = false}) {
  final block = packageTexts()[packageName];
  final out = appTexts();
  if (onlyThere) out.remove('mobile');
  for (final path in at) {
    final ids = path.split('.');
    var node = out;
    for (final id in ids.take(ids.length - 1)) {
      node = (node[id] ??= <String, dynamic>{}) as Map<String, dynamic>;
    }
    node[ids.last] = block;
  }
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from(out),
  );
  addTearDown(
    () => TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(appTexts()),
    ),
  );
}

/// The texts on screen that are ids of the package's file as a missing
/// text shows them (`<scope path>.shell.tabs.vaultsText.label`): texts read
/// where the package has none.
List<String> shownIds() {
  final tops = (packageTexts()[packageName] as Map<String, dynamic>).keys;
  final id = RegExp(
    '^([A-Za-z0-9_]+\\.)*(${tops.join('|')})(\\.[A-Za-z0-9]+)+\$',
  );
  return [
    for (final e in find.byType(RichText, skipOffstage: false).evaluate())
      if ((e.widget as RichText).text.toPlainText() case final t
          when id.hasMatch(t))
        t,
  ];
}
