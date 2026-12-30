// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Writes the image versions the tsm server's deployment kits name by
/// default (`lib/src/chart_versions.dart`): the server image and the Helm
/// chart's `appVersion` at `tom_secrets_relay`'s version, the node image
/// at `tom_secrets_service`'s, the plain manifests' labels at the chart's
/// version. Run it at each release of the chart (after raising the
/// chart's `version:`); the test `chart_versions_test.dart` fails while a
/// default differs.
///
/// ```text
/// dart run bin/chart_versions.dart
/// ```
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final workspace = SecretsCiWorkspace.find();
  final relay = p.join(workspace.repoRoot, 'tom_secrets_relay');
  final server = secretsPackageVersion(relay);
  final node = secretsPackageVersion(
    p.join(workspace.managerRoot, 'tom_secrets_service'),
  );
  final written = secretsChartVersionsWritten(
    relay,
    server: server,
    node: node,
  );
  for (final MapEntry(:key, :value) in written.entries) {
    File(p.join(relay, key)).writeAsStringSync(value);
    stdout.writeln('wrote tom_secrets_relay/$key');
  }
  stdout.writeln(
    written.isEmpty
        ? 'the defaults are the server $server and the node image $node'
        : 'server $server, node image $node',
  );
}
