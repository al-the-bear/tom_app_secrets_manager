// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The package's English texts for widget tests (i18n.md § 7, tsm_i18n2),
/// as `tom_resource_testing`'s `PackageTexts` installs them: the block of
/// `lib/resources/tom_secrets_ui_en.json` under the package name (the scope
/// a test constructs a component in) and under `ui` (the scope both apps
/// mount the package under, `tomSecretsUiScope`). [clearTexts] takes the
/// provider away again; `test/flutter_test_config.dart` installs it for
/// every test of this package and clears it after each.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The package's name, the top level of its texts file.
const String packageName = 'tom_secrets_ui';

/// The package's English texts, as written.
Map<String, dynamic> packageTexts() =>
    jsonDecode(File('lib/resources/${packageName}_en.json').readAsStringSync())
        as Map<String, dynamic>;

/// The package's block placed under each scope path of [at] (`a.b` nests).
Map<String, dynamic> mountedTexts({
  List<String> at = const [packageName, 'ui'],
}) {
  final block = packageTexts()[packageName];
  final out = <String, dynamic>{};
  for (final path in at) {
    final ids = path.split('.');
    var node = out;
    for (final id in ids.take(ids.length - 1)) {
      node = (node[id] ??= <String, dynamic>{}) as Map<String, dynamic>;
    }
    node[ids.last] = block;
  }
  return out;
}

/// Installs the package's English texts under [at] as the application's
/// provider.
void installTexts({List<String> at = const [packageName, 'ui']}) =>
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(mountedTexts(at: at)),
    );

/// Takes the provider away (a test's `tearDown`).
void clearTexts() => TomTextResourceProvider.clearAppResourceProvider();
