// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scenario catalogue is complete, and the check finds what is not.
library;

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

Map<String, Object?> _catalogue() => {
  'version': 1,
  'options': {
    for (final list in const [
      'setups',
      'reach',
      'storage',
      'backups',
      'ownerKeys',
      'enrollment',
      'delivery',
    ])
      list: [
        {'id': 'a', 'name': 'A', 'summary': 'a'},
      ],
    'updates': [
      for (final kind in const ['state', 'programs', 'service', 'restart'])
        {'id': kind, 'kind': kind, 'name': kind, 'summary': kind},
    ],
  },
  'questions': [
    {
      'id': 'q',
      'text': 'Q?',
      'help': 'h',
      'answers': [
        {'id': 'x', 'text': 'X'},
        {'id': 'y', 'text': 'Y'},
      ],
    },
  ],
  'scenarios': [_scenario('one', 'x'), _scenario('two', 'y')],
};

Map<String, Object?> _scenario(String id, String answer) => {
  'id': id,
  'name': id,
  'status': 'specified',
  'summary': id,
  'answers': {'q': answer},
  'setup': 'a',
  'reach': ['a'],
  'storage': ['a'],
  'backups': ['a'],
  'ownerKey': 'a',
  'enrollment': ['a'],
  'delivery': ['a'],
  'updates': {
    'state': ['state'],
    'programs': ['programs'],
    'service': ['service'],
    'restart': ['restart'],
  },
  'updating': {
    for (final part in secretsScenarioUpdatingParts) part: '$id $part text',
  },
  'risk': {
    'protection': ['system'],
    for (final part in secretsScenarioRiskParts) part: '$id $part text',
  },
  'recommendations': ['r'],
  'steps': [
    {'title': 't', 'text': 's'},
  ],
  'templates': [
    {'file': 'f', 'text': 'c'},
  ],
  'specification': ['6.29'],
};

void main() {
  final workspace = SecretsCiWorkspace.find();

  test('the catalogue fits its schema and every rule', () {
    final problems = secretsScenarioCatalogueProblems(
      workspace.managerRoot,
      protocolFile: p.join(workspace.clientsRoot, 'protocol', 'protocol.md'),
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  group('the rules', () {
    test('a complete catalogue passes', () {
      expect(
        secretsScenarioRuleProblems(_catalogue(), protocolSections: {'6.29'}),
        isEmpty,
      );
    });

    test('an unknown option, a missing update and a wrong kind are named', () {
      final c = _catalogue();
      final s = (c['scenarios']! as List).first as Map<String, Object?>;
      s['storage'] = ['b'];
      (s['updates']! as Map)['state'] = <String>[];
      (s['updates']! as Map)['restart'] = ['service'];
      final problems = secretsScenarioRuleProblems(c);
      expect(
        problems,
        containsAll([
          'scenario one: storage names b, no option of storage',
          'scenario one: no state update',
          'scenario one: updates.restart names service, no restart update',
        ]),
      );
    });

    test('two scenarios behind the same answers are named', () {
      final c = _catalogue();
      ((c['scenarios']! as List)[1] as Map)['answers'] = {'q': 'x'};
      expect(
        secretsScenarioRuleProblems(c),
        containsAll([
          'scenarios one and two: the same answers',
          'question q: no scenario answers y',
        ]),
      );
    });

    test('a missing or empty update procedure is named', () {
      final c = _catalogue();
      final scenarios = (c['scenarios']! as List).cast<Map<String, Object?>>();
      scenarios[0].remove('updating');
      (scenarios[1]['updating']! as Map)['tradeoff'] = ' ';
      expect(
        secretsScenarioRuleProblems(c),
        containsAll([
          'scenario one: no update procedure (updating)',
          'scenario two: updating.tradeoff is empty',
        ]),
      );
    });

    test('a missing or empty risk, and a level only the user\'s account '
        'protects, are named', () {
      final c = _catalogue();
      final scenarios = (c['scenarios']! as List).cast<Map<String, Object?>>();
      scenarios[0].remove('risk');
      final risk = scenarios[1]['risk']! as Map;
      risk['root'] = ' ';
      risk['protection'] = ['system', 'file'];
      expect(
        secretsScenarioRuleProblems(c),
        containsAll([
          'scenario one: no risk',
          'scenario two: risk.root is empty',
          'scenario two: risk.protection names file, an identity key only the '
              'user\'s account protects (a production server refuses it)',
        ]),
      );
    });

    test('approving by hand without the apps (nobody to answer) is named; '
        'with the apps it is not', () {
      final c = _catalogue();
      final options = c['options']! as Map;
      (options['updates'] as List).add({
        'id': 'programs-manual',
        'kind': 'programs',
        'name': 'm',
        'summary': 'm',
      });
      (options['delivery'] as List).add({
        'id': 'apps',
        'name': 'Apps',
        'summary': 'a',
      });
      final scenarios = (c['scenarios']! as List).cast<Map<String, Object?>>();
      (scenarios[0]['updates']! as Map)['programs'] = ['programs-manual'];
      (scenarios[1]['updates']! as Map)['programs'] = ['programs-manual'];
      scenarios[1]['delivery'] = ['apps'];
      final problems = secretsScenarioRuleProblems(c);
      expect(
        problems,
        contains(
          'scenario one: updates.programs names programs-manual, a prompt '
          'nobody answers without apps among its delivery',
        ),
      );
      expect(problems.where((p) => p.startsWith('scenario two')), isEmpty);
    });

    test('operations.md carries each procedure under the scenario\'s name, '
        'as the catalogue words it', () {
      final c = _catalogue();
      String section(String id) => [
        '### $id',
        '',
        for (final part in secretsScenarioUpdatingParts)
          // Wrapped and with code spans, as Markdown writes it.
          '**$part.** `$id` $part\ntext',
        '',
      ].join('\n');
      final complete =
          '# Operations\n\n## Updating\n\n'
          '${section('one')}${section('two')}';
      expect(secretsScenarioOperationsProblems(c, complete), isEmpty);
      final altered = complete.replaceFirst(
        '`two` newProgram',
        '`two` program',
      );
      expect(secretsScenarioOperationsProblems(c, altered), [
        'operations.md: "### two" does not carry updating.newProgram as the '
            'catalogue words it',
      ]);
      expect(
        secretsScenarioOperationsProblems(
          c,
          '# Operations\n\n## Updating\n\n${section('one')}',
        ),
        ['operations.md: no "### two" under Updating'],
      );
      expect(secretsScenarioOperationsProblems(c, '# Operations\n'), [
        'operations.md: no "## Updating" section',
      ]);
    });

    test('an unused option and a missing protocol section are named', () {
      final c = _catalogue();
      ((c['options']! as Map)['reach'] as List).add({
        'id': 'z',
        'name': 'Z',
        'summary': 'z',
      });
      expect(
        secretsScenarioRuleProblems(c, protocolSections: {'5.2'}),
        containsAll([
          'options.reach: z is used by no scenario',
          'scenario one: protocol.md has no section 6.29',
        ]),
      );
    });
  });

  group('the schema subset', () {
    final schema = <String, Object?>{
      'type': 'object',
      'required': ['a'],
      'additionalProperties': false,
      'properties': {
        'a': {r'$ref': '#/\$defs/list'},
      },
      r'$defs': {
        'list': {
          'type': 'array',
          'minItems': 1,
          'uniqueItems': true,
          'items': {'type': 'string', 'pattern': r'^[a-z]+$'},
        },
      },
    };

    test('a value that fits passes', () {
      expect(
        secretsJsonSchemaProblems({
          'a': ['x', 'y'],
        }, schema),
        isEmpty,
      );
    });

    test('every broken keyword is named', () {
      expect(secretsJsonSchemaProblems({'b': 1}, schema), [
        r'$: no a',
        r'$: unknown member b',
      ]);
      expect(
        secretsJsonSchemaProblems({
          'a': ['x', 'x', 'Y'],
        }, schema),
        [r'$.a: items repeat', r'$.a[2]: "Y" does not match ^[a-z]+$'],
      );
      expect(secretsJsonSchemaProblems({'a': <String>[]}, schema), [
        r'$.a: fewer than 1 items',
      ]);
    });
  });
}
