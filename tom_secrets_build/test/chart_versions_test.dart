// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The deployment kits' default image versions: the server image at
/// `tom_secrets_relay`'s version, the node image at `tom_secrets_service`'s;
/// a default behind (or ahead of) its package named with the repair.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final workspace = SecretsCiWorkspace.find();
  final relay = p.join(workspace.repoRoot, 'tom_secrets_relay');
  final server = secretsPackageVersion(relay);
  final node = secretsPackageVersion(
    p.join(workspace.managerRoot, 'tom_secrets_service'),
  );

  test('the defaults name the released server and service versions', () {
    expect(
      secretsChartVersionProblems(relay, server: server, node: node),
      isEmpty,
    );
  });

  group('the rule', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('chart_versions_test');
      addTearDown(() => tmp.deleteSync(recursive: true));
      for (final name in secretsChartVersionFiles) {
        final from = File(p.join(relay, name));
        if (!from.existsSync()) continue;
        final to = File(p.join(tmp.path, name));
        to.parent.createSync(recursive: true);
        from.copySync(to.path);
      }
    });

    test('a chart behind its packages is named, then written level', () {
      final problems = secretsChartVersionProblems(
        tmp.path,
        server: '9.9.9',
        node: '8.8.8',
      );
      expect(
        problems,
        contains(
          startsWith(
            'tom_secrets_relay/deploy/helm/tom-secrets-server/Chart.yaml',
          ),
        ),
      );
      expect(
        problems,
        contains(
          startsWith(
            'tom_secrets_relay/deploy/helm/tom-secrets-server/values.yaml',
          ),
        ),
      );
      expect(problems.first, contains('repair: dart run'));
      for (final MapEntry(:key, :value) in secretsChartVersionsWritten(
        tmp.path,
        server: '9.9.9',
        node: '8.8.8',
      ).entries) {
        File(p.join(tmp.path, key)).writeAsStringSync(value);
      }
      expect(
        secretsChartVersionProblems(tmp.path, server: '9.9.9', node: '8.8.8'),
        isEmpty,
      );
      final chart = File(p.join(tmp.path, secretsChartVersionFiles.first))
          .readAsStringSync();
      expect(chart, contains('appVersion: "9.9.9"'));
      final values = File(
        p.join(tmp.path, 'deploy/helm/tom-secrets-server/values.yaml'),
      ).readAsStringSync();
      final tags = RegExp(
        'repository: ${RegExp.escape(secretsNodeImageRepository)}\\n'
        r'(?:[ ]*#[^\n]*\n)*[ ]*tag: "([^"]*)"',
      ).allMatches(values).map((m) => m.group(1)).toList();
      expect(tags, isNotEmpty);
      expect(tags, everyElement('8.8.8'));
      // The server image's tag stays empty: it is the chart's appVersion.
      expect(values, contains('tag: ""'));
    });
  });
}
