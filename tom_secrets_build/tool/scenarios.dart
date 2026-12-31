// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scenario documentation (`tom_secrets_manager/doc/scenarios/`):
/// writes every generated block of its documents from the scenario
/// catalogue, or with `--check` fails while one is not current, a scenario
/// is documented not once or the questions never lead to it (`buildkit :pipeline ci --
/// :docs` runs it). The repository is found where the CI finds it
/// (`SecretsCiWorkspace.find`).
///
/// ```text
/// dart run tool/scenarios.dart            write
/// dart run tool/scenarios.dart --check    check
/// ```
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main(List<String> arguments) {
  final check = arguments.contains('--check');
  final dir = p.join(
    SecretsCiWorkspace.find().managerRoot,
    secretsScenarioCatalogueDir,
  );
  final catalogue = secretsScenarioCatalogueOf(dir);
  if (check) {
    final problems = secretsScenarioDocsProblems(dir, catalogue);
    for (final problem in problems) {
      stderr.writeln(problem);
    }
    if (problems.isNotEmpty) {
      exitCode = 1;
      return;
    }
    stdout.writeln('the scenario documentation is complete and current');
    return;
  }
  final written = secretsScenarioDocsWritten(dir, catalogue);
  for (final MapEntry(:key, :value) in written.entries) {
    File(p.join(dir, key)).writeAsStringSync(value);
    stdout.writeln('wrote $key');
  }
  if (written.isEmpty) stdout.writeln('nothing to write');
}
