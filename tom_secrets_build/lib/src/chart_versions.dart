// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The image versions the tsm server's deployment kits name by default
/// (`tom_secrets_relay/deploy/` and its guides): the server image
/// (`ghcr.io/al-the-bear/tom-secrets-server`) is the version of
/// `tom_secrets_relay`, the Helm chart's `appVersion`; the node image
/// (`ghcr.io/al-the-bear/tom-secrets-node`, the node service, the sidecar,
/// the gateway and the sync controller) is the version of the secrets
/// service it carries, `tom_secrets_service`. At each release of the chart
/// both follow the released packages, so a chart installed with its
/// defaults runs the images its documents describe.
///
/// [secretsChartVersionProblems] names every default that differs;
/// [secretsChartVersionsWritten] writes them (`bin/chart_versions.dart`).
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'ci_stages.dart'
    show secretsNodeImageRepository, secretsServerImageRepository;

/// The files (relative to the `tom_secrets_relay` folder) that name a
/// default image version.
const List<String> secretsChartVersionFiles = [
  'deploy/helm/tom-secrets-server/Chart.yaml',
  'deploy/helm/tom-secrets-server/values.yaml',
  'deploy/kubernetes/tom-secrets-server.yaml',
  'deploy/compose/.env.example',
  'deploy/cloud/aws/ecs-task-definition.json',
  'doc/deployment.md',
  'doc/user_guide.md',
];

final RegExp _version = RegExp(r'^version:\s*(\S+)', multiLine: true);

/// The `version:` of the pubspec in [dir].
String secretsPackageVersion(String dir) {
  final m = _version.firstMatch(
    File(p.join(dir, 'pubspec.yaml')).readAsStringSync(),
  );
  if (m == null) throw StateError('$dir/pubspec.yaml names no version');
  return m.group(1)!;
}

/// [text] of the file [name] with every default written for the server
/// version [server], the node image version [node] and the chart version
/// [chart] (the rendered manifests' `helm.sh/chart` label).
String _written(
  String name,
  String text, {
  required String server,
  required String node,
  required String chart,
}) {
  var out = text
      .replaceAllMapped(
        RegExp(
          '${RegExp.escape(secretsServerImageRepository)}:[0-9]+\\.[0-9]+\\.[0-9]+',
        ),
        (_) => '$secretsServerImageRepository:$server',
      )
      .replaceAllMapped(
        RegExp(
          '${RegExp.escape(secretsNodeImageRepository)}:[0-9]+\\.[0-9]+\\.[0-9]+',
        ),
        (_) => '$secretsNodeImageRepository:$node',
      );
  switch (p.basename(name)) {
    case 'Chart.yaml':
      out = out.replaceAllMapped(
        RegExp(r'^appVersion:.*$', multiLine: true),
        (_) => 'appVersion: "$server"',
      );
    case 'values.yaml':
      // A node image's tag on the line after its repository.
      out = out.replaceAllMapped(
        RegExp(
          '(repository: ${RegExp.escape(secretsNodeImageRepository)}\\n'
          r'(?:[ ]*#[^\n]*\n)*[ ]*tag: )"[^"]*"',
        ),
        (m) => '${m.group(1)}"$node"',
      );
    case 'tom-secrets-server.yaml':
      out = out
          .replaceAllMapped(
            RegExp(r'app\.kubernetes\.io/version: "[^"]*"'),
            (_) => 'app.kubernetes.io/version: "$server"',
          )
          .replaceAllMapped(
            RegExp(r'helm\.sh/chart: tom-secrets-server-\S+'),
            (_) => 'helm.sh/chart: tom-secrets-server-$chart',
          );
  }
  return out;
}

/// The chart's version (`version:` of its Chart.yaml) in [relayDir].
String secretsChartVersion(String relayDir) {
  final m = _version.firstMatch(
    File(p.join(relayDir, secretsChartVersionFiles.first)).readAsStringSync(),
  );
  if (m == null) throw StateError('the chart names no version');
  return m.group(1)!;
}

/// `{file: text}` of the files of [relayDir] whose defaults differ from
/// the server version [server] and the node image version [node].
Map<String, String> secretsChartVersionsWritten(
  String relayDir, {
  required String server,
  required String node,
}) {
  final chart = secretsChartVersion(relayDir);
  final changed = <String, String>{};
  for (final name in secretsChartVersionFiles) {
    final file = File(p.join(relayDir, name));
    if (!file.existsSync()) continue;
    final text = file.readAsStringSync();
    final next = _written(name, text, server: server, node: node, chart: chart);
    if (next != text) changed[name] = next;
  }
  return changed;
}

/// The problems of the defaults in [relayDir]: each file naming an image
/// version other than the server version [server] (`tom_secrets_relay`'s)
/// or the node image version [node] (`tom_secrets_service`'s), with the
/// repair.
List<String> secretsChartVersionProblems(
  String relayDir, {
  required String server,
  required String node,
}) => [
  for (final name in secretsChartVersionsWritten(
    relayDir,
    server: server,
    node: node,
  ).keys)
    'tom_secrets_relay/$name names an image version other than the '
        'server $server or the node image $node: repair: dart run '
        'bin/chart_versions.dart in tom_secrets_build',
];
