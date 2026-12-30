// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scenario documentation: every scenario of the catalogue documented
/// once in its family document, the generated parts current; a missing,
/// doubled or stale scenario named. Demo data only.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final workspace = SecretsCiWorkspace.find();
  final dir = p.join(workspace.managerRoot, secretsScenarioCatalogueDir);

  test('the scenario documentation is complete and current', () {
    final catalogue = secretsScenarioCatalogueOf(dir);
    expect(secretsScenarioDocsProblems(dir, catalogue), isEmpty);
  });

  group('the rules', () {
    late Directory tmp;
    late Map catalogue;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('scenario_docs_test');
      addTearDown(() => tmp.deleteSync(recursive: true));
      catalogue = secretsScenarioCatalogueOf(dir);
      for (final name in ['index.md', ...secretsScenarioDocuments]) {
        File(p.join(dir, name)).copySync(p.join(tmp.path, name));
      }
    });

    test('the copy passes', () {
      expect(secretsScenarioDocsProblems(tmp.path, catalogue), isEmpty);
    });

    test('a scenario documented twice, one missing, a stale block and an '
        'index without a family are named', () {
      final groups = File(p.join(tmp.path, 'server_groups.md'));
      groups.writeAsStringSync(
        groups.readAsStringSync().replaceFirst(
          'scenario server-group-enclave -->',
          'scenario server-group -->',
        ),
      );
      final ops = File(p.join(tmp.path, 'operations.md'));
      ops.writeAsStringSync(
        ops.readAsStringSync().replaceFirst(
          '**A new image or release.**',
          '**A changed image.**',
        ),
      );
      final index = File(p.join(tmp.path, 'index.md'));
      index.writeAsStringSync(
        index.readAsStringSync().replaceAll('(serverless.md', '(other.md'),
      );
      final problems = secretsScenarioDocsProblems(tmp.path, catalogue);
      expect(
        problems,
        containsAll([
          'scenario server-group is documented 2 times, not once',
          'scenario server-group-enclave is documented 0 times, not once',
          'index.md does not link serverless.md',
        ]),
      );
      expect(problems.where((x) => x.contains('is not current')), isNotEmpty);
      // Written again, the stale block is current; the structure stays.
      for (final MapEntry(:key, :value) in secretsScenarioDocsWritten(
        tmp.path,
        catalogue,
      ).entries) {
        File(p.join(tmp.path, key)).writeAsStringSync(value);
      }
      expect(
        secretsScenarioDocsProblems(
          tmp.path,
          catalogue,
        ).where((x) => x.contains('is not current')),
        isEmpty,
      );
    });

    test('a section wraps its prose at 80 characters and writes a '
        'placeholder as text, not HTML', () {
      final section = secretsScenarioSection(
        catalogue,
        'serverless-cloud-store',
      );
      var inFence = false;
      for (final line in section.split('\n')) {
        if (line.startsWith('```')) inFence = !inFence;
        if (inFence || line.startsWith('|')) continue;
        expect(line.length, lessThanOrEqualTo(80), reason: line);
        expect(line.contains(RegExp(r'<[a-z]')), isFalse, reason: line);
      }
    });
  });
}
