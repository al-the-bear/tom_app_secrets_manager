// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Writes tom_secrets_ui's `lib/src/state/scenario_catalogue.g.dart`, the
/// scenario catalogue the setup assistant bundles (no network needed), from
/// `tom_secrets_manager/doc/scenarios/catalogue.yaml`, found where the CI
/// finds the repositories (`SecretsCiWorkspace.find`: `repositories.yaml`,
/// the workspace layout, side-by-side clones). The catalogue test fails
/// while the bundled copy is not the catalogue as it is.
///
/// ```text
/// dart run bin/scenario_bundle.dart
/// ```
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final workspace = SecretsCiWorkspace.find();
  final source = File(
    p.join(
      workspace.managerRoot,
      secretsScenarioCatalogueDir,
      'catalogue.yaml',
    ),
  );
  final out = File(
    p.join(
      workspace.repoRoot,
      'tom_secrets_ui',
      'lib',
      'src',
      'state',
      'scenario_catalogue.g.dart',
    ),
  );
  try {
    out.writeAsStringSync(
      secretsScenarioBundleSource(source.readAsStringSync()),
    );
  } on ArgumentError catch (e) {
    stderr.writeln('${source.path}: ${e.message}, which the bundle cannot');
    exitCode = 2;
    return;
  }
  stdout.writeln('wrote ${out.path} from ${source.path}');
}
