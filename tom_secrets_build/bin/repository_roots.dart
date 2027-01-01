// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Prints where the CI finds the two other repositories, as shell
/// assignments (`manager=<folder>`, `clients=<folder>`, quoted): where
/// `repositories.yaml` says, else the workspace layout, else side-by-side
/// clones (`SecretsCiWorkspace.find`). For the scripts a person runs
/// outside the CI pipeline (the pipeline `publish-images`).
///
/// ```text
/// dart run bin/repository_roots.dart
/// ```
library;

import 'dart:io';

import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final workspace = SecretsCiWorkspace.find();
  String quoted(String s) => "'${s.replaceAll("'", r"'\''")}'";
  stdout
    ..writeln('manager=${quoted(workspace.managerRoot)}')
    ..writeln('clients=${quoted(workspace.clientsRoot)}');
}
