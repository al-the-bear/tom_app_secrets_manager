// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The package's English texts for widget tests (i18n.md § 7, tsm_i18n2),
/// as `tom_resource_testing`'s `PackageTexts` installs them: the block of
/// `lib/resources/tom_secrets_ui_en.json` under the package name (the scope
/// a test constructs a component in) and under `ui` (the scope both apps
/// mount the package under, `tomSecretsUiScope`), with the Tom UI modules'
/// texts under their package names, where both apps mount them and where
/// the package constructs their components (`tomSecretsInPackageScope`).
/// [clearTexts] takes the
/// provider away again; `test/flutter_test_config.dart` installs it for
/// every test of this package and clears it after each.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The package's name, the top level of its texts file.
const String packageName = 'tom_secrets_ui';

/// The package's texts in [language] (default English), as written.
Map<String, dynamic> packageTexts({String language = 'en'}) => jsonDecode(
  File('lib/resources/${packageName}_$language.json').readAsStringSync(),
) as Map<String, dynamic>;

/// The Tom UI modules whose components the package constructs in their own
/// scope; both apps mount each under its package name.
const List<String> modulePackages = ['tom_credentials_ui', 'tom_sync_ui'];

/// [module]'s English texts as its package ships them (the modules ship
/// English alone; the apps fill the other languages from it), found
/// through the package configuration (a Flutter test resolves no package
/// URI).
Map<String, dynamic> moduleTexts(String module) =>
    _moduleTexts[module] ??= jsonDecode(
      File('${_packageRoot(module)}/lib/resources/${module}_en.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;

final Map<String, Map<String, dynamic>> _moduleTexts = {};

String _packageRoot(String package) {
  final config = File('.dart_tool/package_config.json');
  final packages =
      (jsonDecode(config.readAsStringSync()) as Map)['packages'] as List;
  final entry = packages.cast<Map>().firstWhere((p) => p['name'] == package);
  return config.parent.uri
      .resolve(entry['rootUri'] as String)
      .toFilePath()
      .replaceFirst(RegExp(r'[/\\]$'), '');
}

/// The package's block placed under each scope path of [at] (`a.b` nests),
/// beside the modules' blocks under their package names.
Map<String, dynamic> mountedTexts({
  List<String> at = const [packageName, 'ui'],
  String language = 'en',
}) {
  final block = packageTexts(language: language)[packageName];
  final out = <String, dynamic>{
    for (final module in modulePackages) ...moduleTexts(module),
  };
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

/// Installs the package's texts in [language] (default English) under [at]
/// as the application's provider.
void installTexts({
  List<String> at = const [packageName, 'ui'],
  String language = 'en',
}) => TomTextResourceProvider.setAppResourceProvider(
  TomTextResourceProvider.from(mountedTexts(at: at, language: language)),
);

/// Takes the provider away (a test's `tearDown`).
void clearTexts() => TomTextResourceProvider.clearAppResourceProvider();
