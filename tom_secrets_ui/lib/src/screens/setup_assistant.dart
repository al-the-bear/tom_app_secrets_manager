// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The guided setup assistant (Help › "Set up Tom Secrets Manager…", the
/// First run's last page, an empty Pairing screen): every way to set the
/// product up, from the scenario catalogue bundled in the app, also the
/// setups the app itself takes no part in (an isolated server, a
/// Kubernetes cluster, serverless functions).
///
/// 1. The questions, one at a time, each with its short explanation and
///    "Why do we ask?"; an answer changed later changes the path.
/// 2. The recommendation: the scenario that fits, its alternatives in a
///    comparison table (security, effort, what you need) and why it is
///    recommended; its risk and "Updating this setup".
/// 3. The steps: what each does, the commands to copy, which device runs
///    them, the check and what to do when it fails; a step the app itself
///    does opens its screen.
/// 4. The configuration files, filled with the user's values from the
///    catalogue's templates; copied or saved (never a secret: a `<...>`
///    says where each secret comes from).
/// 5. The progress, kept on the device ([TomSecretsSetupStore]).
///
/// On the phone ([readOnly]) the same assistant, with copying only.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../ports/desktop_ports.dart';
import '../state/scenario_catalogue.dart';
import '../state/setup_handoff.dart';
import '../state/setup_progress.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart';

/// Shows the setup assistant; answers the handoff of the step whose screen
/// of the app was asked to open (the screen, what to do there and the
/// setup's values to fill in, [TomSecretsSetupHandoff]), or null. [readOnly] (the phone) offers copying only; without
/// [canOpenScreens] a step names its screen without a button.
Future<TomSecretsSetupHandoff?> showTomSecretsSetupAssistant(
  BuildContext context, {
  bool readOnly = false,
  bool canOpenScreens = true,
  TomSecretsScenarioCatalogue? catalogue,
  TomSecretsPreferences? preferences,
  TomSecretsFiles? files,
}) => TomDialogs.showDialog<TomSecretsSetupHandoff>(
  context: context,
  builder: (_) => TomSecretsSetupAssistant(
    readOnly: readOnly,
    canOpenScreens: canOpenScreens,
    catalogue: catalogue ?? TomSecretsScenarioCatalogue.bundled,
    preferences: preferences,
    files: files,
  ),
);

/// The assistant's pages.
enum _Page { setups, questions, recommendation, steps }

/// The setup assistant as a dialog.
class TomSecretsSetupAssistant extends TomStatefulWidget {
  /// The assistant over [catalogue].
  TomSecretsSetupAssistant({
    super.key,
    required this.catalogue,
    this.readOnly = false,
    this.canOpenScreens = true,
    this.preferences,
    this.files,
  });

  /// Where the progress is kept; default the host's preferences.
  final TomSecretsPreferences? preferences;

  /// Where a file is saved; default the host's.
  final TomSecretsFiles? files;

  /// The scenario catalogue.
  final TomSecretsScenarioCatalogue catalogue;

  /// Copying only (the phone).
  final bool readOnly;

  /// Whether a step may open its screen of the app.
  final bool canOpenScreens;

  @override
  State<TomSecretsSetupAssistant> createState() => _SetupAssistantState();
}

class _SetupAssistantState extends TomState<TomSecretsSetupAssistant> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsSetupStore _store = TomSecretsSetupStore(
    widget.preferences ?? context.read<TomSecretsHost>().preferences,
  );

  TomSecretsFiles? get _files =>
      widget.files ?? context.read<TomSecretsHost?>()?.files;
  final _name = TextEditingController();
  final Map<String, TextEditingController> _values = {};
  TomSecretsSetup? _setup;
  _Page _page = _Page.setups;
  String? _copied;
  String? _refusedParameter;
  bool? _saved;

  TomSecretsScenarioCatalogue get _catalogue => widget.catalogue;

  @override
  void dispose() {
    _name.dispose();
    for (final c in _values.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ---- State ----------------------------------------------------------

  TomSecretsScenario? get _scenario =>
      _setup == null ? null : _catalogue.recommended(_setup!.answers);

  /// The refinement still to answer for the scenario, or null.
  TomSecretsScenarioQuestion? get _openRefinement {
    final s = _scenario;
    if (s == null) return null;
    return _catalogue
        .refinementsFor(s)
        .where((r) => _setup!.refinements[r.id] == null)
        .firstOrNull;
  }

  Future<void> _put(TomSecretsSetup setup) async {
    try {
      await _store.put(setup);
      setState(() {
        _setup = setup;
        _refusedParameter = null;
      });
    } on TomSecretsSetupSecretRefused catch (e) {
      setState(() => _refusedParameter = e.parameter);
    }
  }

  Future<void> _new() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final setup = await _store.create(name);
    _name.clear();
    _open(setup);
  }

  void _open(TomSecretsSetup setup) {
    for (final c in _values.values) {
      c.dispose();
    }
    _values.clear();
    setState(() {
      _setup = setup;
      _saved = null;
      final s = _catalogue.recommended(setup.answers);
      _page = s == null
          ? _Page.questions
          : _catalogue
                .refinementsFor(s)
                .any((r) => setup.refinements[r.id] == null)
          ? _Page.questions
          : setup.done.isEmpty
          ? _Page.recommendation
          : _Page.steps;
    });
  }

  Future<void> _answer(TomSecretsScenarioQuestion q, String answer) async {
    final setup = _setup!;
    final answers = {...setup.answers, q.id: answer};
    // An answer changed: the questions after it may be others now.
    final kept = _catalogue.onPath(answers);
    final changed = setup.answers[q.id] != answer;
    await _put(
      setup.copyWith(
        answers: kept,
        refinements: changed ? const {} : setup.refinements,
        done: changed ? const {} : setup.done,
      ),
    );
    if (_catalogue.recommended(kept) != null && _openRefinement == null) {
      setState(() => _page = _Page.recommendation);
    }
  }

  Future<void> _refine(TomSecretsScenarioQuestion r, String answer) async {
    final setup = _setup!;
    await _put(
      setup.copyWith(refinements: {...setup.refinements, r.id: answer}),
    );
    if (_openRefinement == null) {
      setState(() => _page = _Page.recommendation);
    }
  }

  /// Takes back the answer to [q] and every answer after it.
  Future<void> _change(TomSecretsScenarioQuestion q) async {
    final setup = _setup!;
    final path = _catalogue.path(setup.answers);
    final i = path.indexWhere((x) => x.id == q.id);
    await _put(
      setup.copyWith(
        answers: {
          for (final x in path.take(i < 0 ? 0 : i))
            if (setup.answers[x.id] != null) x.id: setup.answers[x.id]!,
        },
        refinements: const {},
        done: const {},
      ),
    );
    setState(() => _page = _Page.questions);
  }

  Future<void> _changeRefinement(TomSecretsScenarioQuestion r) async {
    final setup = _setup!;
    await _put(
      setup.copyWith(refinements: {...setup.refinements}..remove(r.id)),
    );
    setState(() => _page = _Page.questions);
  }

  /// Takes [alternative] in place of the recommendation: its answer to the
  /// last question asked.
  Future<void> _choose(TomSecretsScenario alternative) async {
    final setup = _setup!;
    await _put(
      setup.copyWith(
        answers: _catalogue.onPath({...setup.answers, ...alternative.answers}),
        refinements: const {},
        done: const {},
      ),
    );
    setState(
      () => _page = _openRefinement == null
          ? _Page.recommendation
          : _Page.questions,
    );
  }

  TextEditingController _valueController(TomSecretsScenarioParameter p) =>
      _values.putIfAbsent(
        p.id,
        () => TextEditingController(text: _setup!.values[p.id] ?? ''),
      );

  Future<void> _setValue(String id, String value) =>
      _put(_setup!.copyWith(values: {..._setup!.values, id: value.trim()}));

  Future<void> _toggleDone(int step, bool done) {
    final set = {..._setup!.done};
    done ? set.add(step) : set.remove(step);
    return _put(_setup!.copyWith(done: set));
  }

  Map<String, String> get _filled => tomSecretsScenarioValues(
    _catalogue,
    _scenario!,
    values: _setup!.values,
    refinements: _setup!.refinements,
  );

  Future<void> _copy(String key, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = key);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted && _copied == key) setState(() => _copied = null);
  }

  Future<void> _save(TomSecretsScenarioTemplate t, String text) async {
    final files = _files;
    if (files == null) return;
    final saved = await files.save(
      t.file,
      Uint8List.fromList(utf8.encode(text)),
    );
    if (mounted) setState(() => _saved = saved);
  }

  // ---- Build ----------------------------------------------------------

  @override
  Widget buildContent(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final setup = _setup;
    return TomDialog(
      tomId: 'setup.assistantDialog',
      key: const Key('tsm-setup-assistant'),
      insetPadding: EdgeInsets.all(size.width < 700 ? 0 : 32),
      child: SizedBox(
        width: size.width < 700
            ? size.width
            : (size.width * 0.9).clamp(0, 1200),
        height: size.width < 700 ? size.height : size.height * 0.9,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                TomSecretsSpacing.l,
                TomSecretsSpacing.m,
                TomSecretsSpacing.s,
                TomSecretsSpacing.s,
              ),
              child: Row(
                children: [
                  if (setup != null)
                    TomIconButton(
                      tomId: 'setup.top.setupsIconButton',
                      key: const Key('tsm-setup-to-setups'),
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: _actions.trigger(
                        'setup.top.setupsIconButton',
                        () => setState(() {
                          _setup = null;
                          _page = _Page.setups;
                        }),
                      ),
                    ),
                  Icon(
                    Icons.assistant_rounded,
                    color: theme.colorScheme.primary,
                  ),
                  SizedBox(width: TomSecretsSpacing.s),
                  Expanded(
                    child: setup == null
                        ? TomText(
                            tomId: 'setup.top.titleText',
                            style: theme.textTheme.titleLarge,
                          )
                        : Text(
                            // The setup's name, the user's (data).
                            setup.name,
                            key: const Key('tsm-setup-name'),
                            style: theme.textTheme.titleLarge,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                  TomIconButton(
                    tomId: 'setup.top.closeIconButton',
                    key: const Key('tsm-setup-close'),
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _actions.trigger(
                      'setup.top.closeIconButton',
                      () => Navigator.of(context).pop(),
                    ),
                  ),
                ],
              ),
            ),
            if (setup != null) _pageTabs(),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                key: const Key('tsm-setup-page'),
                padding: EdgeInsets.all(TomSecretsSpacing.l),
                child: switch (_page) {
                  _Page.setups => _setupsPage(theme),
                  _Page.questions => _questionsPage(theme),
                  _Page.recommendation => _recommendationPage(theme),
                  _Page.steps => _stepsPage(theme),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageTabs() {
    final chosen = _scenario != null && _openRefinement == null;
    Widget tab(_Page page, String id) => Padding(
      padding: EdgeInsets.only(right: TomSecretsSpacing.s),
      child: TomChoiceChip(
        tomId: id,
        key: Key('tsm-setup-tab-${page.name}'),
        selected: _page == page,
        onSelected: page != _Page.questions && !chosen
            ? null
            : (_) => setState(() => _page = page),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        TomSecretsSpacing.l,
        0,
        TomSecretsSpacing.l,
        TomSecretsSpacing.s,
      ),
      child: Wrap(
        children: [
          tab(_Page.questions, tomSecretsId('setup.tabs.questionsChip')),
          tab(
            _Page.recommendation,
            tomSecretsId('setup.tabs.recommendationChip'),
          ),
          tab(_Page.steps, tomSecretsId('setup.tabs.stepsChip')),
        ],
      ),
    );
  }

  // ---- The kept setups ------------------------------------------------

  Widget _setupsPage(ThemeData theme) {
    final setups = _store.setups;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(tomId: 'setup.setups.introText'),
        SizedBox(height: TomSecretsSpacing.m),
        Row(
          children: [
            Expanded(
              child: TomTextField(
                tomId: 'setup.setups.nameField',
                key: const Key('tsm-setup-new-name'),
                controller: _name,
                decoration: const InputDecoration(isDense: true),
                onSubmitted: (_) => _new(),
              ),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomFilledButton(
              tomId: 'setup.setups.newButton',
              key: const Key('tsm-setup-new'),
              icon: const Icon(Icons.add_rounded),
              onPressed: _actions.trigger('setup.setups.newButton', _new),
            ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.m),
        if (setups.isEmpty)
          TomText(
            tomId: 'setup.setups.noneText',
            key: const Key('tsm-setup-none'),
            style: theme.textTheme.bodySmall,
          ),
        for (final s in setups)
          Card(
            child: TomListTile(
              tomId: 'setup.setups.setupTile',
              key: Key('tsm-setup-${s.name}'),
              params: {
                'name': s.name,
                'scenario': _catalogue.recommended(s.answers)?.name,
                'done': s.done.length,
                'steps': switch (_catalogue.recommended(s.answers)) {
                  final r? => tomSecretsScenarioStepsFor(
                    r,
                    s.refinements,
                  ).length,
                  null => null,
                },
              },
              leading: const Icon(Icons.assignment_rounded),
              trailing: TomIconButton(
                tomId: 'setup.setups.removeIconButton',
                key: Key('tsm-setup-remove-${s.name}'),
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: _actions.trigger(
                  'setup.setups.removeIconButton',
                  () async {
                    await _store.remove(s.id);
                    setState(() {});
                  },
                ),
              ),
              onTap: () => _open(s),
            ),
          ),
      ],
    );
  }

  // ---- The questions --------------------------------------------------

  Widget _questionCard(
    ThemeData theme,
    TomSecretsScenarioQuestion q, {
    required void Function(String answer) onAnswer,
  }) => Card(
    key: Key('tsm-setup-question-${q.id}'),
    child: Padding(
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The catalogue's question, help and answers (data).
          Text(q.text, style: theme.textTheme.titleMedium),
          SizedBox(height: TomSecretsSpacing.xs),
          Text(q.help, style: theme.textTheme.bodySmall),
          TomExpansionTile(
            tomId: 'setup.questions.whyTile',
            key: Key('tsm-setup-why-${q.id}'),
            tilePadding: EdgeInsets.zero,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(q.why, key: Key('tsm-setup-why-text-${q.id}')),
              ),
            ],
          ),
          SizedBox(height: TomSecretsSpacing.s),
          for (final a in q.answers)
            Padding(
              padding: EdgeInsets.only(bottom: TomSecretsSpacing.xs),
              child: OutlinedButton(
                key: Key('tsm-setup-answer-${q.id}-${a.id}'),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                ),
                onPressed: () => onAnswer(a.id),
                child: Text(a.text),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _answeredRow(
    ThemeData theme,
    TomSecretsScenarioQuestion q,
    String answer,
    VoidCallback onChange,
  ) => Card(
    child: ListTile(
      key: Key('tsm-setup-answered-${q.id}'),
      dense: true,
      leading: const Icon(Icons.check_circle_outline_rounded),
      // The question and the answer given (data).
      title: Text(q.text),
      subtitle: Text(q.answer(answer)?.text ?? answer),
      trailing: TomTextButton(
        tomId: 'setup.questions.changeButton',
        key: Key('tsm-setup-change-${q.id}'),
        onPressed: _actions.trigger('setup.questions.changeButton', onChange),
      ),
    ),
  );

  Widget _questionsPage(ThemeData theme) {
    final setup = _setup!;
    final path = _catalogue.path(setup.answers);
    final next = _catalogue.next(setup.answers);
    final scenario = _scenario;
    final refinements = scenario == null
        ? const <TomSecretsScenarioQuestion>[]
        : _catalogue.refinementsFor(scenario);
    final open = _openRefinement;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(tomId: 'setup.questions.introText'),
        SizedBox(height: TomSecretsSpacing.m),
        for (final q in path)
          if (setup.answers[q.id] != null)
            _answeredRow(theme, q, setup.answers[q.id]!, () => _change(q)),
        for (final r in refinements)
          if (setup.refinements[r.id] != null)
            _answeredRow(
              theme,
              r,
              setup.refinements[r.id]!,
              () => _changeRefinement(r),
            ),
        if (next != null)
          _questionCard(theme, next, onAnswer: (a) => _answer(next, a))
        else if (open != null)
          _questionCard(theme, open, onAnswer: (a) => _refine(open, a))
        else if (scenario != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TomFilledButton(
              tomId: 'setup.questions.toRecommendationButton',
              key: const Key('tsm-setup-to-recommendation'),
              onPressed: _actions.trigger(
                'setup.questions.toRecommendationButton',
                () => setState(() => _page = _Page.recommendation),
              ),
            ),
          ),
      ],
    );
  }

  // ---- The recommendation ---------------------------------------------

  Widget _recommendationPage(ThemeData theme) {
    final scenario = _scenario!;
    final alternatives = _catalogue.alternatives(scenario);
    Widget heading(String id) => Padding(
      padding: EdgeInsets.only(
        top: TomSecretsSpacing.l,
        bottom: TomSecretsSpacing.s,
      ),
      child: TomText(tomId: id, style: theme.textTheme.titleMedium),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(tomId: 'setup.recommendation.recommendedText'),
        SizedBox(height: TomSecretsSpacing.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                // The scenario's name, summary and texts (data).
                scenario.name,
                key: const Key('tsm-setup-scenario'),
                style: theme.textTheme.headlineSmall,
              ),
            ),
            if (!scenario.built)
              TomChip(
                tomId: 'setup.recommendation.specifiedChip',
                key: const Key('tsm-setup-specified'),
              ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        Text(scenario.summary),
        heading(tomSecretsId('setup.recommendation.whyText')),
        Text(scenario.why, key: const Key('tsm-setup-scenario-why')),
        heading(tomSecretsId('setup.recommendation.comparisonText')),
        _comparison(theme, scenario, alternatives),
        heading(tomSecretsId('setup.recommendation.riskText')),
        TomText(
          tomId: 'setup.recommendation.protectionText',
          params: {'levels': scenario.protection.join(', ')},
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        TomText(tomId: 'setup.recommendation.rebuiltText'),
        Text(scenario.rebuiltAsUser),
        SizedBox(height: TomSecretsSpacing.xs),
        TomText(tomId: 'setup.recommendation.rootText'),
        Text(scenario.root),
        heading(tomSecretsId('setup.recommendation.optionsText')),
        for (final MapEntry(:key, :value) in scenario.options.entries)
          TomText(
            tomId: 'setup.recommendation.optionText',
            params: {'option': key, 'chosen': value},
          ),
        heading(tomSecretsId('setup.recommendation.adviceText')),
        for (final r in scenario.recommendations) Text('• $r'),
        TomExpansionTile(
          tomId: 'setup.recommendation.updatingTile',
          key: const Key('tsm-setup-updating'),
          tilePadding: EdgeInsets.zero,
          children: [
            for (final part in tomSecretsScenarioUpdatingParts)
              Padding(
                padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TomText(
                      tomId: 'setup.recommendation.updatingPartText',
                      params: {'part': part},
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(scenario.updating[part] ?? ''),
                  ],
                ),
              ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.m),
        Align(
          alignment: Alignment.centerLeft,
          child: TomFilledButton(
            tomId: 'setup.recommendation.toStepsButton',
            key: const Key('tsm-setup-to-steps'),
            icon: const Icon(Icons.checklist_rounded),
            onPressed: _actions.trigger(
              'setup.recommendation.toStepsButton',
              () => setState(() => _page = _Page.steps),
            ),
          ),
        ),
      ],
    );
  }

  Widget _comparison(
    ThemeData theme,
    TomSecretsScenario scenario,
    List<TomSecretsScenario> alternatives,
  ) {
    DataCell cell(String text) => DataCell(
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Text(text),
      ),
    );
    DataRow row(TomSecretsScenario s, {required bool recommended}) => DataRow(
      selected: recommended,
      cells: [
        DataCell(
          Column(
            key: Key('tsm-setup-compare-${s.id}'),
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.name, style: theme.textTheme.labelLarge),
              if (recommended)
                TomText(tomId: 'setup.comparison.recommendedText')
              else
                TomTextButton(
                  tomId: 'setup.comparison.chooseButton',
                  key: Key('tsm-setup-choose-${s.id}'),
                  onPressed: _actions.trigger(
                    'setup.comparison.chooseButton',
                    () => _choose(s),
                  ),
                ),
            ],
          ),
        ),
        DataCell(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: TomText(
              tomId: 'setup.comparison.securityText',
              params: {'levels': s.protection.join(', '), 'root': s.root},
            ),
          ),
        ),
        DataCell(
          TomText(
            tomId: 'setup.comparison.effortText',
            params: {'effort': s.effort},
          ),
        ),
        cell(s.needs.map((n) => '• $n').join('\n')),
      ],
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        key: const Key('tsm-setup-comparison'),
        dataRowMinHeight: 56,
        dataRowMaxHeight: double.infinity,
        columns: [
          DataColumn(label: TomText(tomId: 'setup.comparison.scenarioText')),
          DataColumn(
            label: TomText(tomId: 'setup.comparison.securityColumnText'),
          ),
          DataColumn(
            label: TomText(tomId: 'setup.comparison.effortColumnText'),
          ),
          DataColumn(label: TomText(tomId: 'setup.comparison.needsColumnText')),
        ],
        rows: [
          row(scenario, recommended: true),
          for (final a in alternatives) row(a, recommended: false),
        ],
      ),
    );
  }

  // ---- The steps and the files ----------------------------------------

  Widget _copyButton(String key, String text) => TomIconButton(
    tomId: _copied == key
        ? tomSecretsId('setup.steps.copiedIconButton')
        : tomSecretsId('setup.steps.copyIconButton'),
    key: Key('tsm-setup-copy-$key'),
    icon: Icon(_copied == key ? Icons.check_rounded : Icons.copy_rounded),
    onPressed: _actions.trigger(
      'setup.steps.copyIconButton',
      () => _copy(key, text),
    ),
  );

  Widget _code(String key, String text, ThemeData theme) => Container(
    margin: EdgeInsets.only(bottom: TomSecretsSpacing.xs),
    padding: EdgeInsets.only(left: TomSecretsSpacing.s),
    decoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      children: [
        Expanded(
          child: SelectableText(
            text,
            key: Key('tsm-setup-code-$key'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ),
        _copyButton(key, text),
      ],
    ),
  );

  Widget _stepsPage(ThemeData theme) {
    final setup = _setup!;
    final scenario = _scenario!;
    final values = _filled;
    final notes = [
      for (final r in _catalogue.refinementsFor(scenario))
        ?r.answer(setup.refinements[r.id])?.note,
    ];
    final files = tomSecretsScenarioTemplatesFor(scenario, setup.refinements);
    final steps = tomSecretsScenarioStepsFor(scenario, setup.refinements);
    final canSave = !widget.readOnly && _files != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(
          tomId: 'setup.steps.progressText',
          key: const Key('tsm-setup-progress'),
          params: {
            'done': [
              for (final (i, _) in steps)
                if (setup.done.contains(i)) i,
            ].length,
            'steps': steps.length,
          },
          style: theme.textTheme.titleMedium,
        ),
        for (final n in notes)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: Text(n),
          ),
        if (scenario.parameters.isNotEmpty) ...[
          SizedBox(height: TomSecretsSpacing.m),
          TomText(
            tomId: 'setup.steps.valuesText',
            style: theme.textTheme.titleSmall,
          ),
          TomText(
            tomId: 'setup.steps.noSecretsText',
            style: theme.textTheme.bodySmall,
          ),
          SizedBox(height: TomSecretsSpacing.s),
          Wrap(
            spacing: TomSecretsSpacing.m,
            runSpacing: TomSecretsSpacing.s,
            children: [
              for (final p in scenario.parameters)
                SizedBox(
                  width: 280,
                  child: TextField(
                    key: Key('tsm-setup-value-${p.id}'),
                    controller: _valueController(p),
                    decoration: InputDecoration(
                      isDense: true,
                      // The parameter's label and sample (data).
                      labelText: p.label,
                      hintText: p.sample,
                    ),
                    onChanged: (v) => _setValue(p.id, v),
                  ),
                ),
            ],
          ),
          if (_refusedParameter != null)
            Padding(
              padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
              child: TomText(
                tomId: 'setup.steps.secretRefusedText',
                key: const Key('tsm-setup-secret-refused'),
                params: {'parameter': _refusedParameter},
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
        ],
        SizedBox(height: TomSecretsSpacing.m),
        for (final (n, (i, step)) in steps.indexed)
          _stepCard(theme, i, n + 1, step, values),
        SizedBox(height: TomSecretsSpacing.l),
        TomText(
          tomId: 'setup.files.titleText',
          style: theme.textTheme.titleMedium,
        ),
        TomText(
          tomId: 'setup.files.placeholdersText',
          style: theme.textTheme.bodySmall,
        ),
        if (widget.readOnly)
          TomText(
            tomId: 'setup.files.copyOnlyText',
            key: const Key('tsm-setup-copy-only'),
            style: theme.textTheme.bodySmall,
          ),
        if (_saved == false) TomText(tomId: 'setup.files.notSavedText'),
        SizedBox(height: TomSecretsSpacing.s),
        for (final t in files)
          Builder(
            builder: (context) {
              final text = tomSecretsScenarioRender(t.text, values);
              return Card(
                key: Key('tsm-setup-file-${t.file}'),
                child: Padding(
                  padding: EdgeInsets.all(TomSecretsSpacing.m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.description_outlined, size: 20),
                          SizedBox(width: TomSecretsSpacing.s),
                          Expanded(
                            child: Text(
                              t.file,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          TomSecretsChip(
                            t.format,
                            colour: tomSecretsVaultColour(t.format),
                          ),
                          if (canSave)
                            TomTextButton(
                              tomId: 'setup.files.saveButton',
                              key: Key('tsm-setup-save-${t.file}'),
                              onPressed: _actions.trigger(
                                'setup.files.saveButton',
                                () => _save(t, text),
                              ),
                            ),
                        ],
                      ),
                      SizedBox(height: TomSecretsSpacing.xs),
                      _code('file-${t.file}', text, theme),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  /// Step [index] of the scenario's steps, shown as step [number] of those
  /// for the setup's refinement answers.
  Widget _stepCard(
    ThemeData theme,
    int index,
    int number,
    TomSecretsScenarioStep step,
    Map<String, String> values,
  ) {
    final done = _setup!.done.contains(index);
    String r(String text) => tomSecretsScenarioRender(text, values);
    return Card(
      key: Key('tsm-setup-step-$index'),
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Checkbox(
                  key: Key('tsm-setup-done-$index'),
                  value: done,
                  onChanged: (v) => _toggleDone(index, v ?? false),
                ),
                Expanded(
                  child: Text(
                    // The step's title and texts (data).
                    '$number. ${step.title}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                TomText(
                  tomId: 'setup.steps.deviceText',
                  key: Key('tsm-setup-device-$index'),
                  params: {'device': step.device.name},
                  style: theme.textTheme.labelMedium,
                ),
              ],
            ),
            Text(r(step.text)),
            if (step.commands.isNotEmpty) ...[
              SizedBox(height: TomSecretsSpacing.s),
              for (final (j, c) in step.commands.indexed)
                _code('step-$index-$j', r(c), theme),
            ],
            SizedBox(height: TomSecretsSpacing.s),
            TomText(
              tomId: 'setup.steps.checkText',
              style: theme.textTheme.labelLarge,
            ),
            Text(r(step.check), key: Key('tsm-setup-check-$index')),
            if (step.checkCommand case final command?)
              _code('check-$index', r(command), theme),
            TomExpansionTile(
              tomId: 'setup.steps.failureTile',
              key: Key('tsm-setup-failure-$index'),
              tilePadding: EdgeInsets.zero,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(r(step.onFailure)),
                ),
              ],
            ),
            if (step.screen case final screen?)
              Align(
                alignment: Alignment.centerLeft,
                child: widget.canOpenScreens && !widget.readOnly
                    ? TomFilledButton(
                        tomId: 'setup.steps.openScreenButton',
                        tonal: true,
                        key: Key('tsm-setup-open-$index'),
                        params: {'screen': screen.name},
                        icon: const Icon(Icons.open_in_new_rounded),
                        onPressed: _actions.trigger(
                          'setup.steps.openScreenButton',
                          () =>
                              Navigator.of(context)
                                  .pop(tomSecretsSetupHandoffOf(step, values)),
                        ),
                      )
                    : TomText(
                        tomId: 'setup.steps.inTheAppText',
                        params: {'screen': screen.name},
                        style: theme.textTheme.bodySmall,
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
