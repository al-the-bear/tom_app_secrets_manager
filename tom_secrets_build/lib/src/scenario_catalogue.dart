// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scenario catalogue's check: `tom_secrets_manager/doc/scenarios/
/// catalogue.yaml` against its JSON Schema (`catalogue.schema.json`), and
/// the rules a schema cannot state (every id a scenario names is an option,
/// every option used, every answer reached, no two scenarios behind the
/// same answers, every specification section in the protocol document,
/// every scenario's update procedure complete and leaving no prompt nobody
/// answers), and `operations.md`'s "Updating" carrying each scenario's
/// procedure as the catalogue words it.
/// The scenario documents and the app's setup assistant read the
/// catalogue, so it must be complete.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// The catalogue's folder below the core repository.
const String secretsScenarioCatalogueDir = 'doc/scenarios';

/// The problems of the catalogue in [managerRoot] (the core repository),
/// its specification sections checked against [protocolFile]; empty when
/// it is complete.
List<String> secretsScenarioCatalogueProblems(
  String managerRoot, {
  String? protocolFile,
}) {
  final dir = p.join(managerRoot, secretsScenarioCatalogueDir);
  final catalogue = secretsPlainYaml(
    loadYaml(File(p.join(dir, 'catalogue.yaml')).readAsStringSync()),
  );
  final schema =
      jsonDecode(File(p.join(dir, 'catalogue.schema.json')).readAsStringSync())
          as Map<String, Object?>;
  final sections = protocolFile == null
      ? null
      : secretsProtocolSections(File(protocolFile).readAsStringSync());
  final operations = File(p.join(dir, 'operations.md'));
  return [
    ...secretsJsonSchemaProblems(catalogue, schema),
    ...secretsScenarioRuleProblems(catalogue, protocolSections: sections),
    if (!operations.existsSync())
      '${p.join(secretsScenarioCatalogueDir, 'operations.md')} is missing'
    else
      ...secretsScenarioOperationsProblems(
        catalogue,
        operations.readAsStringSync(),
      ),
  ];
}

/// The parts of a scenario's update procedure (`updating`), in the order
/// the setup assistant and `operations.md` show them.
const List<String> secretsScenarioUpdatingParts = [
  'newImage',
  'newService',
  'newProgram',
  'survives',
  'tradeoff',
];

/// The parts of a scenario's risk (`risk`, security.md "A rebuilt or
/// modified service") the setup assistant shows as text.
const List<String> secretsScenarioRiskParts = ['rebuiltAsUser', 'root'];

/// Identity-key protection levels only the user's account protects: a
/// production server refuses them (protocol.md 6.11), so no scenario names
/// them.
const Set<String> _userAccountLevels = {'user', 'file'};

/// The problems of `operations.md` ([markdown]) against [catalogue]: under
/// its `## Updating`, every scenario has a `### <its name>` section holding
/// each part of its `updating` as the catalogue words it (whitespace and
/// code-span backticks aside).
List<String> secretsScenarioOperationsProblems(
  Object? catalogue,
  String markdown,
) {
  if (catalogue is! Map) return const [];
  final start = RegExp(r'^## Updating$', multiLine: true).firstMatch(markdown);
  if (start == null) return ['operations.md: no "## Updating" section'];
  final rest = markdown.substring(start.end);
  final end = RegExp(r'^## ', multiLine: true).firstMatch(rest);
  final updating = end == null ? rest : rest.substring(0, end.start);
  String plain(String text) =>
      text.replaceAll('`', '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final problems = <String>[];
  for (final s in (catalogue['scenarios'] as List? ?? const []).cast<Map>()) {
    final name = '${s['name']}';
    final heading = RegExp(
      '^### ${RegExp.escape(name)}\$',
      multiLine: true,
    ).firstMatch(updating);
    if (heading == null) {
      problems.add('operations.md: no "### $name" under Updating');
      continue;
    }
    final after = updating.substring(heading.end);
    final next = RegExp(r'^### ', multiLine: true).firstMatch(after);
    final section = plain(
      next == null ? after : after.substring(0, next.start),
    );
    final parts = s['updating'] as Map? ?? const {};
    for (final part in secretsScenarioUpdatingParts) {
      final text = parts[part];
      if (text is String && !section.contains(plain(text))) {
        problems.add(
          'operations.md: "### $name" does not carry updating.$part as the '
          'catalogue words it',
        );
      }
    }
  }
  return problems;
}

/// [value] from `package:yaml` as plain maps, lists and scalars.
Object? secretsPlainYaml(Object? value) => switch (value) {
  final YamlMap m => {
    for (final e in m.entries) '${e.key}': secretsPlainYaml(e.value),
  },
  final YamlList l => [for (final e in l) secretsPlainYaml(e)],
  _ => value,
};

/// The section numbers (`6.29`, `5.2`, `12`) of a protocol document's
/// headings.
Set<String> secretsProtocolSections(String document) => {
  for (final m in RegExp(
    r'^#{2,3} ([0-9]+(?:\.[0-9]+)?)[ .]',
    multiLine: true,
  ).allMatches(document))
    m.group(1)!,
};

/// The places where [value] breaks [schema], for the JSON Schema keywords
/// the catalogue's schema uses: `type`, `const`, `enum`, `required`,
/// `properties`, `additionalProperties`, `items`, `minItems`,
/// `uniqueItems`, `minLength`, `minProperties`, `pattern` and local `$ref`.
List<String> secretsJsonSchemaProblems(
  Object? value,
  Map<String, Object?> schema,
) {
  final problems = <String>[];
  _check(value, schema, schema, r'$', problems);
  return problems;
}

void _check(
  Object? value,
  Map<String, Object?> schema,
  Map<String, Object?> root,
  String at,
  List<String> problems,
) {
  final reference = schema[r'$ref'];
  if (reference is String) {
    _check(value, _resolve(root, reference), root, at, problems);
  }
  final type = schema['type'];
  if (type is String && !_hasType(value, type)) {
    problems.add('$at: not $type');
    return;
  }
  if (schema.containsKey('const') && value != schema['const']) {
    problems.add('$at: not ${schema['const']}');
  }
  final allowed = schema['enum'];
  if (allowed is List && !allowed.contains(value)) {
    problems.add('$at: $value is none of ${allowed.join(', ')}');
  }
  if (value is String) _checkString(value, schema, at, problems);
  if (value is List) _checkList(value, schema, root, at, problems);
  if (value is Map) _checkMap(value, schema, root, at, problems);
}

Map<String, Object?> _resolve(Map<String, Object?> root, String reference) {
  if (!reference.startsWith('#/')) {
    throw ArgumentError('only local references: $reference');
  }
  Object? node = root;
  for (final part in reference.substring(2).split('/')) {
    node = (node as Map<String, Object?>)[part];
  }
  return node as Map<String, Object?>;
}

bool _hasType(Object? value, String type) => switch (type) {
  'object' => value is Map,
  'array' => value is List,
  'string' => value is String,
  'integer' => value is int,
  'boolean' => value is bool,
  _ => true,
};

void _checkString(
  String value,
  Map<String, Object?> schema,
  String at,
  List<String> problems,
) {
  final minLength = schema['minLength'];
  if (minLength is int && value.length < minLength) {
    problems.add('$at: shorter than $minLength');
  }
  final pattern = schema['pattern'];
  if (pattern is String && !RegExp(pattern).hasMatch(value)) {
    problems.add('$at: "$value" does not match $pattern');
  }
}

void _checkList(
  List<Object?> value,
  Map<String, Object?> schema,
  Map<String, Object?> root,
  String at,
  List<String> problems,
) {
  final minItems = schema['minItems'];
  if (minItems is int && value.length < minItems) {
    problems.add('$at: fewer than $minItems items');
  }
  if (schema['uniqueItems'] == true &&
      value.map(jsonEncode).toSet().length != value.length) {
    problems.add('$at: items repeat');
  }
  final items = schema['items'];
  if (items is Map<String, Object?>) {
    for (var i = 0; i < value.length; i++) {
      _check(value[i], items, root, '$at[$i]', problems);
    }
  }
}

void _checkMap(
  Map<Object?, Object?> value,
  Map<String, Object?> schema,
  Map<String, Object?> root,
  String at,
  List<String> problems,
) {
  for (final name in (schema['required'] as List?) ?? const []) {
    if (!value.containsKey(name)) problems.add('$at: no $name');
  }
  final minProperties = schema['minProperties'];
  if (minProperties is int && value.length < minProperties) {
    problems.add('$at: fewer than $minProperties members');
  }
  final properties =
      (schema['properties'] as Map<String, Object?>?) ?? const {};
  final additional = schema['additionalProperties'];
  for (final MapEntry(:key, value: member) in value.entries) {
    final known = properties[key];
    if (known is Map<String, Object?>) {
      _check(member, known, root, '$at.$key', problems);
    } else if (additional == false) {
      problems.add('$at: unknown member $key');
    } else if (additional is Map<String, Object?>) {
      _check(member, additional, root, '$at.$key', problems);
    }
  }
}

/// The option list each field of a scenario's `alternatives` names.
const Map<String, String> _alternativeLists = {
  'setup': 'setups',
  'reach': 'reach',
  'storage': 'storage',
  'backups': 'backups',
  'ownerKey': 'ownerKeys',
};

/// The update option that approves a new program version at its first
/// request, by a person.
const String _byHand = 'programs-manual';

/// The delivery that means a person at the app.
const String _apps = 'apps';

/// The catalogue's rules beyond its schema. [protocolSections], when
/// given, are the protocol document's section numbers every scenario's
/// `specification` must name.
List<String> secretsScenarioRuleProblems(
  Object? catalogue, {
  Set<String>? protocolSections,
}) {
  if (catalogue is! Map) return ['the catalogue is no map'];
  final problems = <String>[];
  final options = catalogue['options'] as Map? ?? const {};
  final ids = <String, Set<String>>{};
  final updateKinds = <String, String>{};
  for (final MapEntry(:key, :value) in options.entries) {
    final list = (value as List? ?? const []).cast<Map>();
    final seen = <String>{};
    for (final option in list) {
      final id = '${option['id']}';
      if (!seen.add(id)) problems.add('options.$key: $id twice');
      if (key == 'updates') updateKinds[id] = '${option['kind']}';
    }
    ids['$key'] = seen;
  }
  final questions = <String, Set<String>>{};
  for (final q in (catalogue['questions'] as List? ?? const []).cast<Map>()) {
    final answers = {
      for (final a in (q['answers'] as List? ?? const []).cast<Map>())
        '${a['id']}',
    };
    if (questions.containsKey('${q['id']}')) {
      problems.add('questions: ${q['id']} twice');
    }
    questions['${q['id']}'] = answers;
  }
  final used = {for (final k in ids.keys) k: <String>{}};
  final reached = {for (final k in questions.keys) k: <String>{}};
  final scenarioIds = <String>{};
  final answerSets = <String, String>{};
  for (final s in (catalogue['scenarios'] as List? ?? const []).cast<Map>()) {
    final id = '${s['id']}';
    if (!scenarioIds.add(id)) problems.add('scenarios: $id twice');
    void named(String field, String list, Object? value) {
      final values = value is List ? value.map((v) => '$v') : ['$value'];
      for (final v in values) {
        if (!(ids[list] ?? const {}).contains(v)) {
          problems.add('scenario $id: $field names $v, no option of $list');
        }
        used[list]?.add(v);
      }
    }

    named('setup', 'setups', s['setup']);
    named('reach', 'reach', s['reach']);
    named('storage', 'storage', s['storage']);
    named('backups', 'backups', s['backups']);
    named('ownerKey', 'ownerKeys', s['ownerKey']);
    named('enrollment', 'enrollment', s['enrollment']);
    named('delivery', 'delivery', s['delivery']);
    final alternatives = s['alternatives'] as Map? ?? const {};
    for (final MapEntry(:key, :value) in alternatives.entries) {
      final list = _alternativeLists['$key'];
      if (list == null) {
        problems.add('scenario $id: no alternatives for $key');
      } else {
        named('alternatives.$key', list, value);
      }
    }
    final updates = s['updates'] as Map? ?? const {};
    for (final kind in const ['state', 'programs', 'service', 'restart']) {
      final chosen = (updates[kind] as List? ?? const []).map((v) => '$v');
      if (chosen.isEmpty) problems.add('scenario $id: no $kind update');
      for (final u in chosen) {
        used['updates']?.add(u);
        if (updateKinds[u] != kind) {
          problems.add('scenario $id: updates.$kind names $u, no $kind update');
        }
      }
    }
    // The update procedure: complete, and no prompt nobody answers (a new
    // version approved by hand needs a person at the app).
    final procedure = s['updating'];
    if (procedure is! Map) {
      problems.add('scenario $id: no update procedure (updating)');
    } else {
      for (final part in secretsScenarioUpdatingParts) {
        final text = procedure[part];
        if (text is! String || text.trim().isEmpty) {
          problems.add('scenario $id: updating.$part is empty');
        }
      }
    }
    // What a rebuilt service gets (security.md): complete, and never an
    // identity key only the user's account protects.
    final risk = s['risk'];
    if (risk is! Map) {
      problems.add('scenario $id: no risk');
    } else {
      for (final part in secretsScenarioRiskParts) {
        final text = risk[part];
        if (text is! String || text.trim().isEmpty) {
          problems.add('scenario $id: risk.$part is empty');
        }
      }
      for (final level in (risk['protection'] as List? ?? const [])) {
        if (_userAccountLevels.contains('$level')) {
          problems.add(
            'scenario $id: risk.protection names $level, an identity key '
            'only the user\'s account protects (a production server refuses '
            'it)',
          );
        }
      }
    }
    final delivery = {
      for (final d in (s['delivery'] as List? ?? const [])) '$d',
    };
    final programs = (updates['programs'] as List? ?? const []).map(
      (v) => '$v',
    );
    if (programs.contains(_byHand) && !delivery.contains(_apps)) {
      problems.add(
        'scenario $id: updates.programs names $_byHand, a prompt nobody '
        'answers without $_apps among its delivery',
      );
    }
    final answers = (s['answers'] as Map? ?? const {});
    for (final MapEntry(:key, :value) in answers.entries) {
      final offered = questions['$key'];
      if (offered == null) {
        problems.add('scenario $id: answers the unknown question $key');
      } else if (!offered.contains('$value')) {
        problems.add('scenario $id: $key has no answer $value');
      } else {
        reached['$key']!.add('$value');
      }
    }
    final keys = answers.keys.map((k) => '$k').toList()..sort();
    final signature = [for (final k in keys) '$k=${answers[k]}'].join('&');
    final other = answerSets[signature];
    if (other != null) {
      problems.add('scenarios $other and $id: the same answers');
    }
    answerSets[signature] = id;
    if (protocolSections != null) {
      for (final section in (s['specification'] as List? ?? const [])) {
        if (!protocolSections.contains('$section')) {
          problems.add('scenario $id: protocol.md has no section $section');
        }
      }
    }
  }
  for (final MapEntry(:key, :value) in ids.entries) {
    for (final id in value.difference(used[key]!)) {
      problems.add('options.$key: $id is used by no scenario');
    }
  }
  for (final MapEntry(:key, :value) in questions.entries) {
    for (final answer in value.difference(reached[key]!)) {
      problems.add('question $key: no scenario answers $answer');
    }
  }
  return problems;
}
