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
