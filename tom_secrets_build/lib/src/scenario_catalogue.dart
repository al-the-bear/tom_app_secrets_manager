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
    ...secretsScenarioAssistantProblems(catalogue),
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
/// each part of its `updating` as the catalogue words it (whitespace,
/// code-span backticks and `<`, `>` written as entities aside).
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
  String plain(String text) => text
      .replaceAll('`', '')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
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

// ── The setup assistant's part ───────────────────────────────────────────

/// A `{{parameter}}` placeholder in a step's text or command and in a
/// template (a parameter id: a lower-case letter, then letters and digits;
/// Helm's `{{- include … }}` is no placeholder).
final RegExp secretsScenarioPlaceholder = RegExp(
  r'\{\{([a-z][A-Za-z0-9]*)\}\}',
);

/// Text that looks like a secret: a GitHub token, an AWS access key id, a
/// private key, an `age` secret key, an enrollment token. A template, a
/// step and a sample never hold one: a secret is a `<...>` saying where it
/// comes from.
final RegExp secretsScenarioSecretLike = RegExp(
  r'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}'
  r'|-----BEGIN [A-Z ]*PRIVATE KEY-----|AGE-SECRET-KEY-|tsmenroll1\.',
);

/// The rules of the assistant's part (refinements, parameters, steps,
/// templates; README "How the assistant reads it"): every refinement
/// applies to scenarios there are and its parameter is used; every
/// placeholder is a parameter of the scenario or of a refinement asked for
/// it, every parameter is used; a template's `when` names a refinement
/// asked for its scenario and one of its answers; no sample, step or
/// template holds what looks like a secret; and the assistant's question
/// flow reaches every scenario.
List<String> secretsScenarioAssistantProblems(Object? catalogue) {
  if (catalogue is! Map) return ['the catalogue is no map'];
  final problems = <String>[];
  final scenarios = (catalogue['scenarios'] as List? ?? const []).cast<Map>();
  final scenarioIds = {for (final s in scenarios) '${s['id']}'};
  final refinements = (catalogue['refinements'] as List? ?? const [])
      .cast<Map>();
  final refinementsFor = <String, List<Map>>{};
  for (final r in refinements) {
    for (final s in (r['appliesTo'] as List? ?? const [])) {
      if (!scenarioIds.contains('$s')) {
        problems.add('refinement ${r['id']}: applies to no scenario $s');
      }
      refinementsFor.putIfAbsent('$s', () => []).add(r);
    }
  }
  final refinementParametersUsed = <String>{};
  for (final s in scenarios) {
    final id = '${s['id']}';
    final declared = {
      for (final p in (s['parameters'] as List? ?? const []).cast<Map>())
        '${p['id']}',
    };
    final ofRefinements = {
      for (final r in refinementsFor[id] ?? const <Map>[])
        if (r['parameter'] != null) '${r['parameter']}',
    };
    final usedHere = <String>{};
    void scan(String where, Object? text) {
      if (text is! String) return;
      if (secretsScenarioSecretLike.hasMatch(text)) {
        problems.add('scenario $id: $where holds what looks like a secret');
      }
      for (final m in secretsScenarioPlaceholder.allMatches(text)) {
        final name = m.group(1)!;
        usedHere.add(name);
        if (!declared.contains(name) && !ofRefinements.contains(name)) {
          problems.add('scenario $id: $where names {{$name}}, no parameter');
        }
      }
    }

    for (final p in (s['parameters'] as List? ?? const []).cast<Map>()) {
      scan('parameter ${p['id']}\'s sample', p['sample']);
    }
    final steps = (s['steps'] as List? ?? const []).cast<Map>();
    for (final (i, step) in steps.indexed) {
      final at = 'step ${i + 1}';
      scan('$at text', step['text']);
      for (final c in (step['commands'] as List? ?? const [])) {
        scan('$at command', c);
      }
      final check = step['check'];
      if (check is Map) {
        scan('$at check', check['text']);
        scan('$at check command', check['command']);
      }
      scan('$at onFailure', step['onFailure']);
    }
    // A step's or template's `when` names a refinement asked for the
    // scenario and one of its answers.
    void checkWhen(String what, Object? whenValue) {
      final when = whenValue as Map? ?? const {};
      for (final MapEntry(:key, :value) in when.entries) {
        final r = (refinementsFor[id] ?? const <Map>[])
            .where((r) => r['id'] == key)
            .firstOrNull;
        if (r == null) {
          problems.add(
            'scenario $id: $what names the refinement $key, not asked for it',
          );
        } else if (!(r['answers'] as List? ?? const []).cast<Map>().any(
          (a) => a['id'] == value,
        )) {
          problems.add('scenario $id: $what names $key=$value, no answer of it');
        }
      }
    }

    for (final (i, step) in steps.indexed) {
      checkWhen('step ${i + 1}', step['when']);
    }
    final templates = (s['templates'] as List? ?? const []).cast<Map>();
    for (final t in templates) {
      scan('template ${t['file']}', t['text']);
      checkWhen('template ${t['file']}', t['when']);
    }
    // Two templates of one file never show together: their `when` give
    // a refinement different answers.
    for (final (i, a) in templates.indexed) {
      for (final b in templates.skip(i + 1)) {
        if (a['file'] != b['file']) continue;
        final wa = a['when'] as Map? ?? const {};
        final wb = b['when'] as Map? ?? const {};
        final apart = wa.entries.any(
          (e) => wb.containsKey(e.key) && wb[e.key] != e.value,
        );
        if (!apart) {
          problems.add(
            'scenario $id: template ${a['file']} twice for the same answers',
          );
        }
      }
    }
    for (final p in declared.difference(usedHere)) {
      problems.add('scenario $id: parameter $p is used nowhere');
    }
    refinementParametersUsed.addAll(usedHere.intersection(ofRefinements));
  }
  for (final r in refinements) {
    final parameter = r['parameter'];
    if (parameter != null && !refinementParametersUsed.contains(parameter)) {
      problems.add(
        'refinement ${r['id']}: its parameter $parameter is used nowhere',
      );
    }
  }
  final reached = secretsScenarioReachable(catalogue);
  for (final id in scenarioIds.difference(reached)) {
    problems.add('scenario $id: the questions never lead to it');
  }
  return problems;
}

/// The scenarios the assistant's question flow ends at: it asks the
/// questions in order, skips one that no scenario still possible answers or
/// that all of them answer alike, and stops when one is left (README "How
/// the assistant reads it"). Walks every answer.
Set<String> secretsScenarioReachable(Map catalogue) {
  final questions = (catalogue['questions'] as List? ?? const []).cast<Map>();
  final scenarios = (catalogue['scenarios'] as List? ?? const []).cast<Map>();
  final reached = <String>{};
  void walk(List<Map> possible, int from) {
    if (possible.length == 1) {
      reached.add('${possible.single['id']}');
      return;
    }
    for (var i = from; i < questions.length; i++) {
      final q = questions[i];
      final values = {
        for (final s in possible) (s['answers'] as Map? ?? const {})[q['id']],
      };
      if (values.every((v) => v == null) || values.length < 2) continue;
      for (final a in (q['answers'] as List? ?? const []).cast<Map>()) {
        final next = [
          for (final s in possible)
            if ((s['answers'] as Map? ?? const {})[q['id']] == null ||
                (s['answers'] as Map)[q['id']] == a['id'])
              s,
        ];
        if (next.isNotEmpty) walk(next, i + 1);
      }
      return;
    }
  }

  walk(scenarios, 0);
  return reached;
}

/// A template with every placeholder filled by its parameter's sample (a
/// refinement's parameter by its first answer's value).
String secretsScenarioRenderSample(Map catalogue, Map scenario, String text) {
  final values = <String, String>{
    for (final r in (catalogue['refinements'] as List? ?? const []).cast<Map>())
      if (r['parameter'] != null &&
          (r['appliesTo'] as List? ?? const []).contains(scenario['id']))
        '${r['parameter']}':
            '${((r['answers'] as List).first as Map)['value']}',
    for (final p in (scenario['parameters'] as List? ?? const []).cast<Map>())
      '${p['id']}': '${p['sample']}',
  };
  return text.replaceAllMapped(
    secretsScenarioPlaceholder,
    (m) => values[m.group(1)] ?? m.group(0)!,
  );
}

/// Every template rendered with the samples is a valid file of its format:
/// YAML and Helm values parse, JSON decodes, a Compose file parses and,
/// where `docker` runs, passes `docker compose config`; a systemd unit has
/// its sections and, where `systemd-analyze` runs, passes `verify`; a
/// shell script passes `bash -n`; an env file is `NAME=value` lines.
/// [scratch] is a folder for the files the tools read.
List<String> secretsScenarioTemplateProblems(
  Object? catalogue, {
  required Directory scratch,
}) {
  if (catalogue is! Map) return ['the catalogue is no map'];
  final problems = <String>[];
  final hasDocker = _runs('docker', ['compose', 'version']);
  final hasSystemd = _runs('systemd-analyze', ['--version']);
  for (final s in (catalogue['scenarios'] as List? ?? const []).cast<Map>()) {
    for (final t in (s['templates'] as List? ?? const []).cast<Map>()) {
      final at = 'scenario ${s['id']}: template ${t['file']}';
      final text = secretsScenarioRenderSample(catalogue, s, '${t['text']}');
      if (secretsScenarioPlaceholder.hasMatch(text)) {
        problems.add('$at: a placeholder is left after rendering');
      }
      final file = File(p.join(scratch.path, '${s['id']}', '${t['file']}'))
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      switch ('${t['format']}') {
        case 'yaml':
        case 'helm-values':
          try {
            loadYaml(text);
          } on Object catch (e) {
            problems.add('$at: no YAML ($e)');
          }
        case 'compose':
          try {
            final compose = loadYaml(text);
            if (compose is! Map || compose['services'] is! Map) {
              problems.add('$at: a Compose file names its services');
            }
          } on Object catch (e) {
            problems.add('$at: no YAML ($e)');
          }
          if (hasDocker) {
            final r = Process.runSync('docker', [
              'compose',
              '-f',
              file.path,
              'config',
              '-q',
            ], workingDirectory: file.parent.path);
            if (r.exitCode != 0) {
              problems.add('$at: docker compose config: ${r.stderr}'.trim());
            }
          }
        case 'json':
          try {
            jsonDecode(text);
          } on FormatException catch (e) {
            problems.add('$at: no JSON (${e.message})');
          }
        case 'systemd':
          for (final section in const ['[Unit]', '[Service]', '[Install]']) {
            if (!text.contains(section)) problems.add('$at: no $section');
          }
          if (hasSystemd) {
            final r = Process.runSync('systemd-analyze', ['verify', file.path]);
            // The programs a unit starts are not on the checking machine.
            final complaints = [
              for (final line in const LineSplitter().convert('${r.stderr}'))
                if (line.trim().isNotEmpty &&
                    !line.contains('is not executable') &&
                    !line.contains('No such file'))
                  line,
            ];
            if (complaints.isNotEmpty) {
              problems.add(
                '$at: systemd-analyze verify: ${complaints.join('; ')}',
              );
            }
          }
        case 'shell':
          final r = Process.runSync('bash', ['-n', file.path]);
          if (r.exitCode != 0) problems.add('$at: bash -n: ${r.stderr}');
        case 'env':
          for (final line in const LineSplitter().convert(text)) {
            if (line.trim().isEmpty || line.startsWith('#')) continue;
            if (!RegExp(r'^[A-Z_][A-Z0-9_]*=').hasMatch(line)) {
              problems.add('$at: "$line" is no NAME=value line');
            }
          }
        case 'text':
          break;
        default:
          problems.add('$at: unknown format ${t['format']}');
      }
    }
  }
  return problems;
}

bool _runs(String executable, List<String> arguments) {
  try {
    return Process.runSync(executable, arguments).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// The app's bundled copy of the catalogue (the generated
/// `scenario_catalogue.g.dart` of tom_secrets_ui) is the catalogue as it
/// is; else the command that writes it again.
List<String> secretsScenarioBundleProblems(String managerRoot, String uiRoot) {
  final catalogue = File(
    p.join(managerRoot, secretsScenarioCatalogueDir, 'catalogue.yaml'),
  ).readAsStringSync();
  final bundle = File(
    p.join(uiRoot, 'lib', 'src', 'state', 'scenario_catalogue.g.dart'),
  );
  final expected = secretsScenarioBundleSource(catalogue);
  if (!bundle.existsSync() || bundle.readAsStringSync() != expected) {
    return [
      'tom_secrets_ui/lib/src/state/scenario_catalogue.g.dart is not the '
          'catalogue as it is: repair: dart run bin/scenario_bundle.dart '
          'in tom_secrets_build',
    ];
  }
  return const [];
}

/// The Dart source of the app's bundled catalogue: [catalogue]'s text as a
/// raw string constant.
String secretsScenarioBundleSource(String catalogue) {
  if (catalogue.contains("'''")) {
    throw ArgumentError('the catalogue holds three quotes');
  }
  return '''// GENERATED by tom_secrets_build's bin/scenario_bundle.dart from
// tom_secrets_manager/doc/scenarios/catalogue.yaml; do not edit.
// Write it again with `dart run bin/scenario_bundle.dart` there.

/// The scenario catalogue the setup assistant reads, as it was built in.
const String tomSecretsScenarioCatalogueYaml = r\'\'\'
$catalogue\'\'\';
''';
}
