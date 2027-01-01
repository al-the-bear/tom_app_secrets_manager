// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Writes the node image's build context, as `:node-image` does, for the
/// scripts a person runs outside the CI pipeline
/// (the pipeline `publish-images`): tom_secrets_service, tom_secrets_core,
/// tom_secrets_age, tsm and `node/`, taken where the CI finds the
/// repositories. Prints the context's folder last.
///
/// ```text
/// dart run bin/node_image_context.dart [context folder]
/// ```
///
/// The folder defaults to `.dart_tool/node-image/context`;
/// `TSM_MANAGER_ROOT` and `TSM_CLIENTS_ROOT` name other repository folders.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main(List<String> args) {
  final workspace = SecretsCiWorkspace.find();
  final context = args.isNotEmpty
      ? p.absolute(args.first)
      : secretsNodeImageContextDir(workspace.buildPackageDir);
  final env = Platform.environment;
  final manager = env['TSM_MANAGER_ROOT'] ?? workspace.managerRoot;
  final clients = env['TSM_CLIENTS_ROOT'] ?? workspace.clientsRoot;
  final lines = secretsWriteNodeImageContext(
    context,
    managerRoot: manager,
    tsmDir: p.join(clients, 'clients', 'dart', 'tsm'),
    buildPackageDir: workspace.buildPackageDir,
  );
  for (final l in lines) {
    stderr.writeln(l);
  }
  stdout.writeln(context);
}
