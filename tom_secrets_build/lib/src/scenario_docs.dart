// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scenario documentation (`tom_secrets_manager/doc/scenarios/*.md`):
/// the parts of each document written from the scenario catalogue
/// (`catalogue.yaml`, the source the app's setup assistant reads too),
/// between generated-block markers, and the check that every scenario is
/// documented once, every block current and every family document listed
/// in the index.
///
/// A block is `<!-- scenario-generated: <kind> [<id>] -->`, its text, then
/// `<!-- /scenario-generated -->`. The kinds:
///
/// - `scenario <id>`: a scenario's section (its summary, why, effort and
///   needs, its choices, what a compromise exposes, its recommendations,
///   values, steps with their checks, configuration files and the protocol
///   sections);
/// - `updating <id>`: what an update of the scenario takes and keeps
///   (`operations.md`);
/// - `questions`: the setup assistant's questions and refinements;
/// - `comparison`: every scenario in one table;
/// - `options <group>`: an option group's names and summaries (`setups`,
///   `reach`, `storage`, `backups`, `ownerKeys`, `enrollment`,
///   `delivery`, `updates`).
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'scenario_catalogue.dart';

/// The family documents of `doc/scenarios/`, each holding the sections of
/// its scenarios, as `index.md` lists them.
const List<String> secretsScenarioDocuments = [
  'personal_and_fleet.md',
  'tsm_server.md',
  'isolated_servers.md',
  'server_groups.md',
  'kubernetes.md',
  'serverless.md',
  'operations.md',
];

/// The lines a generated block starts and ends with.
final RegExp secretsScenarioBlock = RegExp(
  r'<!-- scenario-generated: ([a-z]+)(?: ([A-Za-z0-9-]+))? -->\n'
  r'([\s\S]*?)<!-- /scenario-generated -->',
);

/// The width a generated paragraph is wrapped at.
const int _width = 80;

const Map<String, String> _devices = {
  'desktop': 'On your desktop',
  'phone': 'On your phone',
  'server': 'On the server',
  'admin': "On an administrator's machine",
  'cluster': 'With kubectl and helm',
  'cloud': "In the cloud's console or CLI",
  'pipeline': 'In the deployment pipeline',
};

const Map<String, String> _fences = {
  'yaml': 'yaml',
  'json': 'json',
  'compose': 'yaml',
  'helm-values': 'yaml',
  'systemd': 'ini',
  'shell': 'bash',
  'env': 'sh',
  'text': 'text',
};

const Map<String, String> _optionGroups = {
  'setup': 'setups',
  'reach': 'reach',
  'storage': 'storage',
  'backups': 'backups',
  'ownerKey': 'ownerKeys',
  'enrollment': 'enrollment',
  'delivery': 'delivery',
};

const Map<String, String> _choiceLabels = {
  'setup': 'Setup',
  'reach': 'Reach',
  'storage': 'Storage',
  'backups': 'Backups',
  'ownerKey': 'Owner key',
  'enrollment': 'Enrollment',
  'delivery': 'Delivery',
};

const Map<String, String> _protectionLabels = {
  'measured': 'measured (a Nitro enclave)',
  'confidential': 'confidential (a confidential VM)',
  'system': 'system (the system install)',
  'tpm': 'tpm (sealed to the TPM)',
  'signature': "signature (the macOS keychain item's code signature)",
  'user': "user (the user's account)",
  'file': 'file (a plain file)',
};

/// [text] wrapped at [_width], each line after the first starting with
/// [indent], the first with [first].
String _wrap(String text, {String first = '', String indent = ''}) {
  final words = _plain(text).trim().split(RegExp(r'\s+'));
  final lines = <String>[];
  var line = first;
  var empty = true;
  for (final w in words) {
    if (w.isEmpty) continue;
    final candidate = empty ? '$line$w' : '$line $w';
    if (!empty && candidate.length > _width) {
      lines.add(line);
      line = '$indent$w';
    } else {
      line = candidate;
    }
    empty = false;
  }
  lines.add(line);
  return lines.join('\n');
}

/// [text] with `<` and `>` outside code spans written as entities, so a
/// placeholder such as `<group>` is not read as HTML.
String _plain(String text) {
  final out = StringBuffer();
  var inCode = false;
  for (final ch in text.split('')) {
    if (ch == '`') inCode = !inCode;
    out.write(
      inCode
          ? ch
          : switch (ch) {
              '<' => '&lt;',
              '>' => '&gt;',
              _ => ch,
            },
    );
  }
  return out.toString();
}

/// [text] safe inside a Markdown table cell.
String _cell(Object? text) => _plain('${text ?? ''}').replaceAll('|', r'\|');

String _item(String text) => _wrap(text, first: '- ', indent: '  ');

Map<String, Map> _options(Map catalogue, String group) => {
  for (final o
      in (catalogue['options']?[group] as List? ?? const []).cast<Map>())
    '${o['id']}': o,
};

List<Map> _scenarios(Map catalogue) =>
    (catalogue['scenarios'] as List? ?? const []).cast<Map>();

List<String> _list(Object? v) => switch (v) {
  final List l => [for (final x in l) '$x'],
  null => const [],
  _ => ['$v'],
};

/// The anchor GitHub gives the heading [text].
String secretsScenarioAnchor(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 _-]'), '')
    .replaceAll(' ', '-');

/// The refinement answer a `when` names, as its answer text.
String _whenText(Map catalogue, Map when) {
  final parts = <String>[];
  for (final MapEntry(:key, :value) in when.entries) {
    final r = (catalogue['refinements'] as List? ?? const [])
        .cast<Map>()
        .where((r) => r['id'] == key)
        .firstOrNull;
    final a = (r?['answers'] as List? ?? const [])
        .cast<Map>()
        .where((a) => a['id'] == value)
        .firstOrNull;
    parts.add('${a?['text'] ?? value}');
  }
  return parts.join(', ');
}

/// The section of scenario [id]: its heading, what it is and why, its
/// choices, what a compromise exposes, its values, steps and files.
String secretsScenarioSection(Map catalogue, String id) {
  final s = _scenarios(catalogue).firstWhere((s) => s['id'] == id);
  final out = StringBuffer();
  void para(String text) => out
    ..writeln(_wrap(text))
    ..writeln();
  out
    ..writeln('## ${s['name']}')
    ..writeln();
  para('${s['summary']}');
  if (s['why'] != null) para('**Why this setup.** ${s['why']}');
  out.writeln(_wrap('**Effort:** ${s['effort']}. **What you need:**'));
  out.writeln();
  for (final n in _list(s['needs'])) {
    out.writeln(_item(n));
  }
  out
    ..writeln()
    ..writeln('| Choice | Taken | What it means |')
    ..writeln('| --- | --- | --- |');
  for (final MapEntry(key: field, value: group) in _optionGroups.entries) {
    final options = _options(catalogue, group);
    for (final o in _list(s[field])) {
      final opt = options[o];
      out.writeln(
        '| ${_choiceLabels[field]} | ${_cell(opt?['name'] ?? o)} (`$o`) | '
        '${_cell(opt?['summary'])} |',
      );
    }
  }
  out
    ..writeln()
    ..writeln('### What a compromise exposes')
    ..writeln();
  final risk = s['risk'] as Map? ?? const {};
  final levels = _list(risk['protection']);
  para(
    levels.isEmpty
        ? '**Unattended machines.** None serves its secrets unattended.'
        : '**The identity keys of its unattended machines** are protected '
              'at: ${[for (final l in levels) _protectionLabels[l] ?? l].join('; ')}.',
  );
  if (risk['rebuiltAsUser'] != null) {
    para(
      '**A rebuilt binary run by an ordinary user.** ${risk['rebuiltAsUser']}',
    );
  }
  if (risk['root'] != null) {
    para('**Root or an administrator.** ${risk['root']}');
  }
  final recommendations = _list(s['recommendations']);
  if (recommendations.isNotEmpty) {
    out
      ..writeln('### Recommendations')
      ..writeln();
    for (final r in recommendations) {
      out.writeln(_item(r));
    }
    out.writeln();
  }
  final parameters = (s['parameters'] as List? ?? const []).cast<Map>();
  if (parameters.isNotEmpty) {
    out
      ..writeln('### Your values')
      ..writeln()
      ..writeln(
        _wrap(
          'The steps and files below write each value as `{{id}}`; the '
          'setup assistant fills them in.',
        ),
      )
      ..writeln()
      ..writeln('| Value | What it is | Example |')
      ..writeln('| --- | --- | --- |');
    for (final v in parameters) {
      out.writeln(
        '| `${v['id']}` | ${_cell(v['label'])} | `${_cell(v['sample'])}` |',
      );
    }
    out.writeln();
  }
  final steps = (s['steps'] as List? ?? const []).cast<Map>();
  if (steps.isNotEmpty) {
    out
      ..writeln('### Steps')
      ..writeln();
    var n = 0;
    for (final step in steps) {
      n++;
      final when = step['when'] as Map? ?? const {};
      final screen = step['screen'];
      final head =
          '**$n. ${step['title']}** (${_devices[step['device']] ?? step['device']}'
          '${when.isEmpty ? '' : '; ${_whenText(catalogue, when)} only'}'
          '${screen == null ? '' : '; the app does it: its $screen screen'}).';
      para('$head ${step['text']}');
      final commands = _list(step['commands']);
      if (commands.isNotEmpty) {
        out
          ..writeln('```bash')
          ..writeln(commands.join('\n'))
          ..writeln('```')
          ..writeln();
      }
      final check = step['check'] as Map? ?? const {};
      para('*Check:* ${check['text']}');
      if (check['command'] != null) {
        out
          ..writeln('```bash')
          ..writeln('${check['command']}')
          ..writeln('```')
          ..writeln();
      }
      para('*When it fails:* ${step['onFailure']}');
    }
  }
  final templates = (s['templates'] as List? ?? const []).cast<Map>();
  if (templates.isNotEmpty) {
    out
      ..writeln('### Configuration files')
      ..writeln()
      ..writeln(
        _wrap(
          'Filled with your values by the setup assistant; a `<...>` says '
          'where a secret comes from, never the secret.',
        ),
      )
      ..writeln();
    for (final t in templates) {
      final when = t['when'] as Map? ?? const {};
      para(
        '`${t['file']}`'
        '${when.isEmpty ? '' : ' (${_whenText(catalogue, when)})'}:',
      );
      out
        ..writeln('```${_fences[t['format']] ?? 'text'}')
        ..write(
          '${t['text']}'.endsWith('\n') ? '${t['text']}' : '${t['text']}\n',
        )
        ..writeln('```')
        ..writeln();
    }
  }
  final spec = _list(s['specification']);
  if (spec.isNotEmpty) {
    para(
      '**Specified in** protocol.md sections ${spec.join(', ')}; how it is '
      'kept running and updated: [operations](operations.md#'
      '${secretsScenarioAnchor('${s['name']}')}).',
    );
  }
  return out.toString().trimRight();
}

/// What an update of scenario [id] takes and keeps, as `operations.md`
/// carries it under "Updating".
String secretsScenarioUpdating(Map catalogue, String id) {
  final s = _scenarios(catalogue).firstWhere((s) => s['id'] == id);
  final out = StringBuffer()
    ..writeln('### ${s['name']}')
    ..writeln();
  final updates = s['updates'] as Map? ?? const {};
  final uses = [
    for (final MapEntry(:key, :value) in updates.entries)
      '$key ${[for (final u in _list(value)) '`$u`'].join(', ')}',
  ];
  out
    ..writeln(_wrap('Uses: ${uses.join('; ')}.'))
    ..writeln();
  const labels = {
    'newImage': 'A new image or release.',
    'newService': 'A new service version.',
    'newProgram': 'A new program version.',
    'survives': 'What survives.',
    'tradeoff': 'The trade-off.',
  };
  final parts = s['updating'] as Map? ?? const {};
  for (final part in secretsScenarioUpdatingParts) {
    final text = parts[part];
    if (text == null) continue;
    out
      ..writeln(_wrap('**${labels[part] ?? part}** $text'))
      ..writeln();
  }
  return out.toString().trimRight();
}

/// The setup assistant's questions and refinements, each with its answers.
String secretsScenarioQuestions(Map catalogue) {
  final out = StringBuffer();
  var n = 0;
  for (final q in (catalogue['questions'] as List? ?? const []).cast<Map>()) {
    n++;
    out
      ..writeln(_wrap('**$n. ${q['text']}** ${q['help'] ?? ''}'))
      ..writeln();
    for (final a in (q['answers'] as List? ?? const []).cast<Map>()) {
      out.writeln(_item('${a['text']} (`${a['id']}`)'));
    }
    out
      ..writeln()
      ..writeln(_wrap('*Why we ask:* ${q['why']}'))
      ..writeln();
  }
  out
    ..writeln(
      _wrap(
        'Once the scenario is known, the assistant asks what refines its '
        'steps and files:',
      ),
    )
    ..writeln();
  for (final r in (catalogue['refinements'] as List? ?? const []).cast<Map>()) {
    final names = {
      for (final s in _scenarios(catalogue)) '${s['id']}': '${s['name']}',
    };
    out.writeln(
      _item(
        '**${r['text']}** ${r['help'] ?? ''} For: '
        '${[for (final a in _list(r['appliesTo'])) names[a] ?? a].join('; ')}. '
        'Answers: ${[for (final a in (r['answers'] as List? ?? const []).cast<Map>()) a['text']].join('; ')}.',
      ),
    );
  }
  return out.toString().trimRight();
}

/// Every scenario in one table: its answers, setup, reach, enrollment,
/// delivery, effort, and the document that describes it.
String secretsScenarioComparison(
  Map catalogue,
  Map<String, String> documentOf,
) {
  final out = StringBuffer()
    ..writeln(
      '| Scenario | When | Setup | Reach | Enrollment | Delivery | Effort |',
    )
    ..writeln('| --- | --- | --- | --- | --- | --- | --- |');
  for (final s in _scenarios(catalogue)) {
    final answers = s['answers'] as Map? ?? const {};
    final doc = documentOf['${s['id']}'];
    final name = doc == null
        ? '${s['name']}'
        : '[${s['name']}]($doc#${secretsScenarioAnchor('${s['name']}')})';
    out.writeln(
      '| $name | ${[for (final v in answers.values) '`$v`'].join(', ')} | '
      '${_list(s['setup']).join(', ')} | ${_list(s['reach']).join(', ')} | '
      '${_list(s['enrollment']).join(', ')} | '
      '${_list(s['delivery']).join(', ')} | ${s['effort']} |',
    );
  }
  return out.toString().trimRight();
}

/// An option group's names and summaries as a table.
String secretsScenarioOptions(Map catalogue, String group) {
  final out = StringBuffer()
    ..writeln('| Id | Name | What it is |')
    ..writeln('| --- | --- | --- |');
  for (final o in _options(catalogue, group).values) {
    out.writeln(
      '| `${o['id']}` | ${_cell(o['name'])} | ${_cell(o['summary'])} |',
    );
  }
  return out.toString().trimRight();
}

/// The documents of [dir] (`doc/scenarios/`) with every generated block
/// written from [catalogue]; `{file: text}` of those that change.
Map<String, String> secretsScenarioDocsWritten(String dir, Map catalogue) {
  final documentOf = _documentOf(dir);
  final changed = <String, String>{};
  for (final name in ['index.md', ...secretsScenarioDocuments]) {
    final file = File(p.join(dir, name));
    if (!file.existsSync()) continue;
    final text = file.readAsStringSync();
    final next = text.replaceAllMapped(secretsScenarioBlock, (m) {
      final kind = m.group(1)!;
      final id = m.group(2);
      final body = switch (kind) {
        'scenario' => secretsScenarioSection(catalogue, id!),
        'updating' => secretsScenarioUpdating(catalogue, id!),
        'questions' => secretsScenarioQuestions(catalogue),
        'comparison' => secretsScenarioComparison(catalogue, documentOf),
        'options' => secretsScenarioOptions(catalogue, id!),
        _ => throw FormatException('$name: unknown block kind $kind'),
      };
      return '<!-- scenario-generated: $kind${id == null ? '' : ' $id'} -->\n\n'
          '$body\n\n<!-- /scenario-generated -->';
    });
    if (next != text) changed[name] = next;
  }
  return changed;
}

/// Scenario id → the family document whose `scenario` block holds it.
Map<String, String> _documentOf(String dir) => {
  for (final name in secretsScenarioDocuments)
    if (File(p.join(dir, name)).existsSync())
      for (final m in secretsScenarioBlock.allMatches(
        File(p.join(dir, name)).readAsStringSync(),
      ))
        if (m.group(1) == 'scenario') m.group(2)!: name,
};

/// The problems of the scenario documentation in [dir] against
/// [catalogue]: a family document or the index missing, a scenario
/// documented not once, an `updating` block missing, the index without its
/// questions and comparison or a link to a family document, a block that
/// is not current, a scenario the questions never lead to.
List<String> secretsScenarioDocsProblems(String dir, Map catalogue) {
  final problems = <String>[];
  final index = File(p.join(dir, 'index.md'));
  if (!index.existsSync()) problems.add('index.md is missing');
  for (final name in secretsScenarioDocuments) {
    if (!File(p.join(dir, name)).existsSync()) {
      problems.add('$name is missing');
    }
  }
  final counts = <String, int>{};
  final updating = <String>{};
  final kinds = <String>{};
  for (final name in ['index.md', ...secretsScenarioDocuments]) {
    final file = File(p.join(dir, name));
    if (!file.existsSync()) continue;
    for (final m in secretsScenarioBlock.allMatches(file.readAsStringSync())) {
      if (m.group(1) == 'scenario') {
        counts[m.group(2)!] = (counts[m.group(2)!] ?? 0) + 1;
      } else if (m.group(1) == 'updating') {
        updating.add(m.group(2)!);
      }
      if (name == 'index.md') kinds.add(m.group(1)!);
    }
  }
  final reached = secretsScenarioReachable(catalogue);
  for (final s in _scenarios(catalogue)) {
    final id = '${s['id']}';
    final n = counts[id] ?? 0;
    if (n != 1) problems.add('scenario $id is documented $n times, not once');
    if (!updating.contains(id)) {
      problems.add('operations.md has no updating block for $id');
    }
    if (!reached.contains(id)) {
      problems.add('scenario $id: the questions never lead to it');
    }
  }
  if (index.existsSync()) {
    for (final k in const ['questions', 'comparison']) {
      if (!kinds.contains(k)) problems.add('index.md has no $k block');
    }
    final text = index.readAsStringSync();
    for (final name in secretsScenarioDocuments) {
      if (!text.contains('($name')) {
        problems.add('index.md does not link $name');
      }
    }
  }
  for (final name in secretsScenarioDocsWritten(dir, catalogue).keys) {
    problems.add(
      '$name: a generated block is not current: repair: dart run '
      'tool/scenarios.dart in tom_secrets_build',
    );
  }
  return problems;
}

/// The catalogue of [dir] as plain maps.
Map secretsScenarioCatalogueOf(String dir) =>
    secretsPlainYaml(
          loadYaml(File(p.join(dir, 'catalogue.yaml')).readAsStringSync()),
        )!
        as Map;
