// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The signing check of `ci.sh :signing` / `ci.ps1 :signing`: `macos` or
/// `windows`, one line per finding; red (exit 1) when an identity this
/// platform's release signs with is missing or not valid. Signs nothing.
library;

import 'dart:io';

import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || !const {'macos', 'windows'}.contains(args[0])) {
    stderr.writeln('usage: signing_check.dart <macos|windows>');
    exitCode = 2;
    return;
  }
  final now = DateTime.now().toUtc();
  final findings = args[0] == 'macos'
      ? secretsMacSigningFindings(
          await secretsMacSigningFacts(Platform.environment),
          now,
        )
      : secretsWindowsSigningFindings(
          await secretsWindowsSigningFacts(Platform.environment),
          now,
        );
  for (final f in findings) {
    stdout.writeln(f.line);
  }
  if (findings.any((f) => !f.ok)) exitCode = 1;
}
