// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scenario catalogue the setup assistant reads
/// (`tom_secrets_manager/doc/scenarios/catalogue.yaml`, bundled as
/// [tomSecretsScenarioCatalogueYaml]): the questions, the refinements asked
/// once a scenario is chosen, and every scenario with its trade-offs,
/// risk, update procedure, steps and configuration templates. The question
/// flow is the catalogue README's: ask the questions in order, skip one no
/// scenario still possible answers (or all of them alike), stop when one
/// is left. The catalogue's texts are data, in English.
library;

import 'package:flutter/foundation.dart';
import 'package:yaml/yaml.dart';

import 'scenario_catalogue.g.dart';

export 'scenario_catalogue.g.dart' show tomSecretsScenarioCatalogueYaml;

/// A `{{parameter}}` placeholder (Helm's `{{- include … }}` is none).
final RegExp tomSecretsScenarioPlaceholder = RegExp(
  r'\{\{([a-z][A-Za-z0-9]*)\}\}',
);

/// An answer of a question or a refinement.
@immutable
final class TomSecretsScenarioAnswer {
  /// Answer [id] shown as [text]; a refinement's carries [value] and [note].
  const TomSecretsScenarioAnswer(this.id, this.text, {this.value, this.note});

  /// Its id.
  final String id;

  /// What it says.
  final String text;

  /// A refinement answer's value (the parameter it fills).
  final String? value;

  /// A refinement answer's note, shown with the steps.
  final String? note;
}

/// A question the assistant asks: before the scenario is known, or (a
/// refinement) once it is, for the scenarios it [appliesTo].
@immutable
final class TomSecretsScenarioQuestion {
  /// The question.
  const TomSecretsScenarioQuestion({
    required this.id,
    required this.text,
    required this.help,
    required this.why,
    required this.answers,
    this.appliesTo = const [],
    this.parameter,
  });

  /// Its id.
  final String id;

  /// The question.
  final String text;

  /// The short explanation.
  final String help;

  /// "Why do we ask?".
  final String why;

  /// The answers, in order.
  final List<TomSecretsScenarioAnswer> answers;

  /// A refinement's scenarios.
  final List<String> appliesTo;

  /// A refinement's parameter, filled by the answer's value.
  final String? parameter;

  /// The answer [id], or null.
  TomSecretsScenarioAnswer? answer(String? id) =>
      answers.where((a) => a.id == id).firstOrNull;
}

/// A value the user gives for a scenario (never a secret).
@immutable
final class TomSecretsScenarioParameter {
  /// Parameter [id], shown as [label], with a [sample].
  const TomSecretsScenarioParameter(this.id, this.label, this.sample);

  /// Its id, written `{{id}}`.
  final String id;

  /// What it is.
  final String label;

  /// An example value.
  final String sample;
}

/// The devices that run a step.
enum TomSecretsSetupDevice {
  /// A person's desktop with the manager app.
  desktop,

  /// A phone.
  phone,

  /// The server itself.
  server,

  /// An administrator's machine.
  admin,

  /// A machine with kubectl and helm for the cluster.
  cluster,

  /// The cloud's console or command line.
  cloud,

  /// A deployment pipeline.
  pipeline,
}

/// The manager app's screens a step links to.
enum TomSecretsSetupScreen {
  /// The First run.
  firstRun,

  /// Pairing.
  pairing,

  /// Pairing's server groups.
  serverGroups,

  /// The Servers screen.
  servers,

  /// Keys.
  keys,

  /// Add a realm.
  addRealm,
}

/// One step of a scenario.
@immutable
final class TomSecretsScenarioStep {
  /// The step.
  const TomSecretsScenarioStep({
    required this.title,
    required this.text,
    required this.device,
    required this.check,
    required this.onFailure,
    this.commands = const [],
    this.checkCommand,
    this.screen,
    this.when = const {},
  });

  /// Its title.
  final String title;

  /// Its explanation.
  final String text;

  /// The device that runs it.
  final TomSecretsSetupDevice device;

  /// The commands to copy.
  final List<String> commands;

  /// What shows it worked.
  final String check;

  /// The command that shows it, or null.
  final String? checkCommand;

  /// What to do when the check fails.
  final String onFailure;

  /// The app's screen that does it, or null.
  final TomSecretsSetupScreen? screen;

  /// Refinement id to answer id: the step is only for those answers; empty
  /// for every answer.
  final Map<String, String> when;
}

/// A configuration file of a scenario.
@immutable
final class TomSecretsScenarioTemplate {
  /// Template [file] of [format], only for the refinement answers [when].
  const TomSecretsScenarioTemplate(
    this.file,
    this.format,
    this.text, {
    this.when = const {},
  });

  /// The file's name.
  final String file;

  /// What the file is (yaml, json, compose, helm-values, systemd, shell,
  /// env, text).
  final String format;

  /// Its text with `{{parameter}}` placeholders.
  final String text;

  /// Refinement id to answer id; empty for every answer.
  final Map<String, String> when;
}

/// One scenario of the catalogue.
@immutable
final class TomSecretsScenario {
  /// The scenario.
  const TomSecretsScenario({
    required this.id,
    required this.name,
    required this.summary,
    required this.built,
    required this.answers,
    required this.effort,
    required this.needs,
    required this.why,
    required this.protection,
    required this.rebuiltAsUser,
    required this.root,
    required this.recommendations,
    required this.updating,
    required this.parameters,
    required this.steps,
    required this.templates,
    required this.options,
  });

  /// Its id.
  final String id;

  /// Its name.
  final String name;

  /// One paragraph.
  final String summary;

  /// Built, or only specified.
  final bool built;

  /// The answers that lead to it.
  final Map<String, String> answers;

  /// low, medium or high.
  final String effort;

  /// What you need.
  final List<String> needs;

  /// Why it is recommended for its answers.
  final String why;

  /// The identity-key protection levels of its unattended machines.
  final List<String> protection;

  /// What a rebuilt binary run by an ordinary user gets.
  final String rebuiltAsUser;

  /// What root or an administrator gets.
  final String root;

  /// Its recommendations.
  final List<String> recommendations;

  /// The update procedure, part name to text (newImage, newService,
  /// newProgram, survives, tradeoff).
  final Map<String, String> updating;

  /// The values the user gives.
  final List<TomSecretsScenarioParameter> parameters;

  /// Its steps.
  final List<TomSecretsScenarioStep> steps;

  /// Its configuration files.
  final List<TomSecretsScenarioTemplate> templates;

  /// Its choice of the options: setup, reach, storage, backups, owner key,
  /// enrollment, delivery (option names, joined).
  final Map<String, String> options;
}

/// The update procedure's parts in the order the assistant shows them.
const List<String> tomSecretsScenarioUpdatingParts = [
  'newImage',
  'newService',
  'newProgram',
  'survives',
  'tradeoff',
];

/// The scenario catalogue.
@immutable
final class TomSecretsScenarioCatalogue {
  /// A catalogue of [questions], [refinements] and [scenarios].
  const TomSecretsScenarioCatalogue({
    required this.questions,
    required this.refinements,
    required this.scenarios,
  });

  /// The catalogue built into the app.
  static final TomSecretsScenarioCatalogue bundled = parse(
    tomSecretsScenarioCatalogueYaml,
  );

  /// The catalogue of [yaml] (catalogue.yaml's text).
  static TomSecretsScenarioCatalogue parse(String yaml) {
    final root = loadYaml(yaml) as Map;
    String s(Object? v) => v == null ? '' : '$v'.trim();
    List<Map> maps(Object? v) => (v as List? ?? const []).cast<Map>();
    List<String> strings(Object? v) => [
      for (final x in (v as List? ?? const [])) s(x),
    ];
    TomSecretsScenarioQuestion question(Map q) => TomSecretsScenarioQuestion(
      id: s(q['id']),
      text: s(q['text']),
      help: s(q['help']),
      why: s(q['why']),
      appliesTo: strings(q['appliesTo']),
      parameter: q['parameter'] == null ? null : s(q['parameter']),
      answers: [
        for (final a in maps(q['answers']))
          TomSecretsScenarioAnswer(
            s(a['id']),
            s(a['text']),
            value: a['value'] == null ? null : s(a['value']),
            note: a['note'] == null ? null : s(a['note']),
          ),
      ],
    );
    final options = root['options'] as Map;
    String optionNames(String list, Object? chosen) {
      final ids = chosen is List ? chosen.map(s) : [s(chosen)];
      final named = {
        for (final o in maps(options[list])) s(o['id']): s(o['name']),
      };
      return ids.map((id) => named[id] ?? id).join(', ');
    }

    return TomSecretsScenarioCatalogue(
      questions: [for (final q in maps(root['questions'])) question(q)],
      refinements: [for (final q in maps(root['refinements'])) question(q)],
      scenarios: [
        for (final x in maps(root['scenarios']))
          TomSecretsScenario(
            id: s(x['id']),
            name: s(x['name']),
            summary: s(x['summary']),
            built: s(x['status']) == 'built',
            answers: {
              for (final e in (x['answers'] as Map).entries)
                s(e.key): s(e.value),
            },
            effort: s(x['effort']),
            needs: strings(x['needs']),
            why: s(x['why']),
            protection: strings((x['risk'] as Map)['protection']),
            rebuiltAsUser: s((x['risk'] as Map)['rebuiltAsUser']),
            root: s((x['risk'] as Map)['root']),
            recommendations: strings(x['recommendations']),
            updating: {
              for (final part in tomSecretsScenarioUpdatingParts)
                part: s((x['updating'] as Map)[part]),
            },
            parameters: [
              for (final p in maps(x['parameters']))
                TomSecretsScenarioParameter(
                  s(p['id']),
                  s(p['label']),
                  s(p['sample']),
                ),
            ],
            steps: [
              for (final st in maps(x['steps']))
                TomSecretsScenarioStep(
                  title: s(st['title']),
                  text: s(st['text']),
                  device: TomSecretsSetupDevice.values.byName(s(st['device'])),
                  commands: strings(st['commands']),
                  check: s((st['check'] as Map)['text']),
                  checkCommand: (st['check'] as Map)['command'] == null
                      ? null
                      : s((st['check'] as Map)['command']),
                  onFailure: s(st['onFailure']),
                  screen: st['screen'] == null
                      ? null
                      : TomSecretsSetupScreen.values.byName(s(st['screen'])),
                  when: {
                    for (final e in ((st['when'] as Map?) ?? const {}).entries)
                      s(e.key): s(e.value),
                  },
                ),
            ],
            templates: [
              for (final t in maps(x['templates']))
                TomSecretsScenarioTemplate(
                  s(t['file']),
                  s(t['format']),
                  '${t['text']}',
                  when: {
                    for (final e in ((t['when'] as Map?) ?? const {}).entries)
                      s(e.key): s(e.value),
                  },
                ),
            ],
            options: {
              'setup': optionNames('setups', x['setup']),
              'reach': optionNames('reach', x['reach']),
              'storage': optionNames('storage', x['storage']),
              'backups': optionNames('backups', x['backups']),
              'ownerKey': optionNames('ownerKeys', x['ownerKey']),
              'enrollment': optionNames('enrollment', x['enrollment']),
              'delivery': optionNames('delivery', x['delivery']),
            },
          ),
      ],
    );
  }

  /// The questions, in the order asked.
  final List<TomSecretsScenarioQuestion> questions;

  /// The refinements.
  final List<TomSecretsScenarioQuestion> refinements;

  /// The scenarios.
  final List<TomSecretsScenario> scenarios;

  /// Scenario [id], or null.
  TomSecretsScenario? scenario(String? id) =>
      scenarios.where((s) => s.id == id).firstOrNull;

  /// The scenarios [answers] (question id to answer id) still allow.
  List<TomSecretsScenario> possible(Map<String, String> answers) => [
    for (final s in scenarios)
      if (answers.entries.every(
        (a) => s.answers[a.key] == null || s.answers[a.key] == a.value,
      ))
        s,
  ];

  /// The questions asked for [answers]: in order, each one some scenario
  /// still possible answers and they answer differently, until one is left.
  /// An answer given to a question no longer asked is left out (the path
  /// changed).
  List<TomSecretsScenarioQuestion> path(Map<String, String> answers) {
    final asked = <TomSecretsScenarioQuestion>[];
    final given = <String, String>{};
    for (final q in questions) {
      final left = possible(given);
      if (left.length <= 1) break;
      final values = {for (final s in left) s.answers[q.id]};
      if (values.every((v) => v == null) || values.length < 2) continue;
      asked.add(q);
      final a = answers[q.id];
      if (a == null) break;
      given[q.id] = a;
    }
    return asked;
  }

  /// The answers of [answers] that are on its path.
  Map<String, String> onPath(Map<String, String> answers) => {
    for (final q in path(answers))
      if (answers[q.id] != null) q.id: answers[q.id]!,
  };

  /// The next question to ask for [answers], or null when the scenario is
  /// known.
  TomSecretsScenarioQuestion? next(Map<String, String> answers) =>
      path(answers).where((q) => answers[q.id] == null).firstOrNull;

  /// The scenario [answers] lead to once [next] is null, else null.
  TomSecretsScenario? recommended(Map<String, String> answers) {
    if (next(answers) != null) return null;
    final left = possible(onPath(answers));
    return left.length == 1 ? left.single : null;
  }

  /// The alternatives of [scenario]: the scenarios whose answers differ from
  /// its in the last question asked only (its siblings), for the comparison.
  List<TomSecretsScenario> alternatives(TomSecretsScenario scenario) {
    final asked = path(scenario.answers);
    if (asked.isEmpty) return const [];
    final last = asked.last.id;
    final before = {
      for (final q in asked.take(asked.length - 1))
        q.id: scenario.answers[q.id]!,
    };
    return [
      for (final s in possible(before))
        if (s.id != scenario.id && s.answers[last] != null) s,
    ];
  }

  /// The refinements asked for [scenario].
  List<TomSecretsScenarioQuestion> refinementsFor(
    TomSecretsScenario scenario,
  ) => [
    for (final r in refinements)
      if (r.appliesTo.contains(scenario.id)) r,
  ];
}

/// The values the placeholders of [scenario] are filled with: the user's
/// [values], else the parameter's sample; a refinement's parameter from its
/// answer in [refinements] (refinement id to answer id), else its first
/// answer.
Map<String, String> tomSecretsScenarioValues(
  TomSecretsScenarioCatalogue catalogue,
  TomSecretsScenario scenario, {
  Map<String, String> values = const {},
  Map<String, String> refinements = const {},
}) => {
  for (final r in catalogue.refinementsFor(scenario))
    if (r.parameter != null)
      r.parameter!:
          (r.answer(refinements[r.id]) ?? r.answers.first).value ?? '',
  for (final p in scenario.parameters)
    p.id: (values[p.id]?.trim().isNotEmpty ?? false)
        ? values[p.id]!.trim()
        : p.sample,
};

/// [text] with every placeholder filled from [values] (one not there kept).
String tomSecretsScenarioRender(String text, Map<String, String> values) =>
    text.replaceAllMapped(
      tomSecretsScenarioPlaceholder,
      (m) => values[m.group(1)] ?? m.group(0)!,
    );

/// The templates of [scenario] for the refinement answers [refinements]
/// (a template with `when` only for its answer).
List<TomSecretsScenarioTemplate> tomSecretsScenarioTemplatesFor(
  TomSecretsScenario scenario,
  Map<String, String> refinements,
) => [
  for (final t in scenario.templates)
    if (t.when.entries.every((w) => refinements[w.key] == w.value)) t,
];

/// The steps of [scenario] for the refinement answers [refinements], each
/// with its index among all its steps (a step with `when` only for its
/// answer); the index is what a kept setup's `done` names.
List<(int, TomSecretsScenarioStep)> tomSecretsScenarioStepsFor(
  TomSecretsScenario scenario,
  Map<String, String> refinements,
) => [
  for (final (i, step) in scenario.steps.indexed)
    if (step.when.entries.every((w) => refinements[w.key] == w.value))
      (i, step),
];

/// Text that looks like a secret: a GitHub token, an AWS access key id, a
/// private key, an `age` secret key, an enrollment token. The assistant
/// keeps no such value: a parameter is a name, an address, a region.
final RegExp tomSecretsSecretLike = RegExp(
  r'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}'
  r'|-----BEGIN [A-Z ]*PRIVATE KEY-----|AGE-SECRET-KEY-|tsmenroll1\.'
  r'|AGE-SECRET-KEY-PQ-',
);

/// Whether [value] looks like a secret, which a parameter never takes.
bool tomSecretsLooksSecret(String value) =>
    tomSecretsSecretLike.hasMatch(value);
