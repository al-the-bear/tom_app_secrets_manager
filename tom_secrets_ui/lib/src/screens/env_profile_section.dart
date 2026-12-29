// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The entry editor's section of an environment profile
/// (protocol.md 5.9): its variables (name, reference picked from the open
/// vaults, delivery), dimensions (required, allowed values, default),
/// includes and description, each row's problem at its field; and Check,
/// which resolves the saved profile under chosen dimension values and shows
/// each variable's delivery, reference, winning overlay and include, never
/// a value, or what would fail.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/env_profile_draft.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart' show TomSecretsActions;
import '../widgets/style.dart';

/// The section of [draft], the profile of the entry [entryRef]. [onEdited]
/// is called after every edit; [unsaved] says the entry has edits not saved
/// (Check reads the saved profile).
class TomSecretsEnvProfileSection extends TomStatefulWidget {
  /// The section.
  TomSecretsEnvProfileSection({
    super.key,
    required this.entryRef,
    required this.draft,
    required this.readOnly,
    required this.unsaved,
    required this.onEdited,
  });

  /// The entry.
  final TomSecretsEntryRef entryRef;

  /// The profile being edited.
  final TomSecretsEnvProfileDraft draft;

  /// Whether its vault is read-only here.
  final bool readOnly;

  /// Whether the entry has edits not saved yet.
  final bool unsaved;

  /// Called after an edit.
  final VoidCallback onEdited;

  @override
  State<TomSecretsEnvProfileSection> createState() => _EnvProfileSectionState();
}

class _EnvProfileSectionState extends TomState<TomSecretsEnvProfileSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final Map<String, TextEditingController> _checkValues = {};
  TomSecretsProfileCheck? _check;

  TomSecretsEnvProfileDraft get _draft => widget.draft;

  void _edited() {
    _draft.edited = true;
    widget.onEdited();
  }

  @override
  void dispose() {
    for (final c in _checkValues.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _errorOf(String fieldId, TomSecretsProfileProblem? p) => switch (p) {
    TomSecretsProfileProblem.variableName ||
    TomSecretsProfileProblem.dimensionName => _text(fieldId, 'error.name'),
    TomSecretsProfileProblem.variableTwice ||
    TomSecretsProfileProblem.dimensionTwice => _text(fieldId, 'error.twice'),
    TomSecretsProfileProblem.noReference => _text(fieldId, 'error.empty'),
    TomSecretsProfileProblem.defaultNotAllowed => _text(
      fieldId,
      'error.notAllowed',
    ),
    null => '',
  };

  String _text(String id, String key) =>
      TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key);

  /// The references of the open vaults' entries, for the suggestions.
  List<String> _references(TomSecretsSession session) {
    final model = session.resolution;
    return [
      for (final s in model.stores)
        for (final e in s.entries)
          if (!e.isOverlay) model.referenceOf(e),
    ]..sort();
  }

  Widget _referenceField({
    required String fieldId,
    required Key key,
    required TextEditingController controller,
    required FocusNode focus,
    required List<String> references,
    String? error,
  }) => RawAutocomplete<String>(
    textEditingController: controller,
    focusNode: focus,
    optionsBuilder: (value) {
      final q = value.text.trim().toLowerCase();
      if (q.isEmpty) return const Iterable<String>.empty();
      return references.where((r) => r.toLowerCase().contains(q)).take(12);
    },
    fieldViewBuilder: (context, c, f, onSubmitted) => TomTextField(
      tomId: fieldId,
      key: key,
      controller: c,
      focusNode: f,
      readOnly: widget.readOnly,
      decoration: InputDecoration(
        isDense: true,
        errorText: error == null || error.isEmpty ? null : error,
      ),
      onChanged: (_) => _edited(),
    ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240, maxWidth: 420),
          child: ListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            children: [
              for (final o in options)
                ListTile(
                  dense: true,
                  title: Text(o, style: tomSecretsMonospace()),
                  onTap: () {
                    onSelected(o);
                    _edited();
                  },
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _variableRow(
    int i,
    TomSecretsProfileVariableRow v,
    List<String> references,
  ) => Padding(
    key: ValueKey(v),
    padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
    child: Wrap(
      spacing: TomSecretsSpacing.s,
      runSpacing: TomSecretsSpacing.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 180,
          child: TomTextField(
            tomId: 'entry.envProfile.variableNameField',
            key: Key('tsm-profile-var-name-$i'),
            controller: v.name,
            readOnly: widget.readOnly,
            decoration: InputDecoration(
              isDense: true,
              errorText: switch (v.problem) {
                TomSecretsProfileProblem.variableName ||
                TomSecretsProfileProblem.variableTwice => _errorOf(
                  'entry.envProfile.variableNameField',
                  v.problem,
                ),
                _ => null,
              },
            ),
            onChanged: (_) => _edited(),
          ),
        ),
        SizedBox(
          width: 280,
          child: _referenceField(
            fieldId: tomSecretsId('entry.envProfile.variableReferenceField'),
            key: Key('tsm-profile-var-ref-$i'),
            controller: v.reference,
            focus: v.referenceFocus,
            references: references,
            error: v.problem == TomSecretsProfileProblem.noReference
                ? _errorOf('entry.envProfile.variableReferenceField', v.problem)
                : null,
          ),
        ),
        TomDropdownButton<TomSecretsProfileDelivery?>(
          tomId: 'entry.envProfile.deliverySelect',
          key: Key('tsm-profile-var-delivery-$i'),
          value: v.delivery,
          isDense: true,
          items: [
            TomDropdownMenuItem(
              value: null,
              child: TomText(tomId: 'entry.envProfile.deviceOption'),
            ),
            TomDropdownMenuItem(
              value: TomSecretsProfileDelivery.env,
              child: TomText(tomId: 'entry.envProfile.envOption'),
            ),
            TomDropdownMenuItem(
              value: TomSecretsProfileDelivery.file,
              child: TomText(tomId: 'entry.envProfile.fileOption'),
            ),
            TomDropdownMenuItem(
              value: TomSecretsProfileDelivery.pipe,
              child: TomText(tomId: 'entry.envProfile.pipeOption'),
            ),
          ],
          onChanged: widget.readOnly
              ? null
              : (d) {
                  setState(() => v.delivery = d);
                  _edited();
                },
        ),
        if (!widget.readOnly)
          TomIconButton(
            tomId: 'entry.envProfile.removeVariableIconButton',
            key: Key('tsm-profile-var-remove-$i'),
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: _actions.trigger(
              'entry.envProfile.removeVariableIconButton',
              () {
                setState(() => _draft.remove(v));
                widget.onEdited();
              },
            ),
          ),
      ],
    ),
  );

  Widget _dimensionRow(int i, TomSecretsProfileDimensionRow d) => Padding(
    key: ValueKey(d),
    padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
    child: Wrap(
      spacing: TomSecretsSpacing.s,
      runSpacing: TomSecretsSpacing.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 140,
          child: TomTextField(
            tomId: 'entry.envProfile.dimensionNameField',
            key: Key('tsm-profile-dim-name-$i'),
            controller: d.name,
            readOnly: widget.readOnly,
            decoration: InputDecoration(
              isDense: true,
              errorText: switch (d.problem) {
                TomSecretsProfileProblem.dimensionName ||
                TomSecretsProfileProblem.dimensionTwice => _errorOf(
                  'entry.envProfile.dimensionNameField',
                  d.problem,
                ),
                _ => null,
              },
            ),
            onChanged: (_) => _edited(),
          ),
        ),
        SizedBox(
          width: 200,
          child: TomTextField(
            tomId: 'entry.envProfile.dimensionValuesField',
            key: Key('tsm-profile-dim-values-$i'),
            controller: d.values,
            readOnly: widget.readOnly,
            decoration: const InputDecoration(isDense: true),
            onChanged: (_) => _edited(),
          ),
        ),
        SizedBox(
          width: 140,
          child: TomTextField(
            tomId: 'entry.envProfile.dimensionDefaultField',
            key: Key('tsm-profile-dim-default-$i'),
            controller: d.defaultValue,
            readOnly: widget.readOnly,
            decoration: InputDecoration(
              isDense: true,
              errorText: d.problem == TomSecretsProfileProblem.defaultNotAllowed
                  ? _errorOf(
                      'entry.envProfile.dimensionDefaultField',
                      d.problem,
                    )
                  : null,
            ),
            onChanged: (_) => _edited(),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TomCheckbox(
              tomId: 'entry.envProfile.requiredCheckbox',
              key: Key('tsm-profile-dim-required-$i'),
              value: d.required,
              onChanged: widget.readOnly
                  ? null
                  : (on) {
                      setState(() => d.required = on == true);
                      _edited();
                    },
            ),
            TomText(tomId: 'entry.envProfile.requiredText'),
          ],
        ),
        if (!widget.readOnly)
          TomIconButton(
            tomId: 'entry.envProfile.removeDimensionIconButton',
            key: Key('tsm-profile-dim-remove-$i'),
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: _actions.trigger(
              'entry.envProfile.removeDimensionIconButton',
              () {
                setState(() => _draft.remove(d));
                widget.onEdited();
              },
            ),
          ),
      ],
    ),
  );

  Widget _includeRow(
    int i,
    TomSecretsProfileIncludeRow inc,
    List<String> references,
  ) => Padding(
    key: ValueKey(inc),
    padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
    child: Row(
      children: [
        Expanded(
          child: _referenceField(
            fieldId: tomSecretsId('entry.envProfile.includeField'),
            key: Key('tsm-profile-include-$i'),
            controller: inc.reference,
            focus: inc.focus,
            references: references,
          ),
        ),
        if (!widget.readOnly)
          TomIconButton(
            tomId: 'entry.envProfile.removeIncludeIconButton',
            key: Key('tsm-profile-include-remove-$i'),
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: _actions.trigger(
              'entry.envProfile.removeIncludeIconButton',
              () {
                setState(() => _draft.remove(inc));
                widget.onEdited();
              },
            ),
          ),
      ],
    ),
  );

  /// The dimension names Check asks values for: the draft's.
  List<String> get _checkDimensions => [
    for (final d in _draft.dimensions)
      if (d.name.text.trim().isNotEmpty) d.name.text.trim(),
  ];

  void _runCheck(TomSecretsSession session) {
    final model = session.resolution;
    final indexed = model.indexed(widget.entryRef.store, widget.entryRef.uuid);
    if (indexed == null) return;
    setState(
      () => _check = tomSecretsCheckProfile(
        stores: model.stores,
        config: model.config,
        machine: model.defaultMachine,
        reference: model.referenceOf(indexed),
        dimensions: {
          for (final d in _checkDimensions)
            d: _checkValues[d]?.text.trim() ?? '',
        },
      ),
    );
  }

  Widget _checkResult(TomSecretsProfileCheck check) {
    final theme = Theme.of(context);
    if (check.plan case final plan?) {
      final dims = plan.dimensions.entries
          .map((e) => '${e.key}=${e.value}')
          .join(', ');
      return Column(
        key: const Key('tsm-profile-check-plan'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TomText(
            tomId: 'entry.envProfile.planText',
            params: {
              'dimensions': dims.isEmpty ? null : dims,
              'variables': plan.variables.length,
            },
          ),
          for (final v in plan.variables)
            SelectableText(
              [
                '${v.name}  ${v.delivery.wireName}  ${v.reference}',
                if (v.bound.isNotEmpty)
                  v.bound.entries.map((e) => '@${e.key}:${e.value}').join(','),
                if (v.profile != plan.profile) '← ${v.profile}',
              ].join('  '),
              style: theme.textTheme.bodySmall?.merge(tomSecretsMonospace()),
            ),
        ],
      );
    }
    final e = check.failure!;
    final details = e.details;
    final (id, params) = switch (e.reason) {
      'dimension_required' => (
        tomSecretsId('entry.envProfile.requiredFailedText'),
        {'dimension': details['dimension']},
      ),
      'dimension_value' => (
        tomSecretsId('entry.envProfile.valueFailedText'),
        {'dimension': details['dimension']},
      ),
      'include_cycle' => (
        tomSecretsId('entry.envProfile.cycleFailedText'),
        <String, Object?>{},
      ),
      'duplicate_variable' => (
        tomSecretsId('entry.envProfile.duplicateFailedText'),
        {'variable': details['variable']},
      ),
      'variable' => (
        tomSecretsId('entry.envProfile.variableFailedText'),
        {'variable': details['variable'], 'profile': details['profile']},
      ),
      _ => (
        tomSecretsId('entry.envProfile.otherFailedText'),
        {'message': e.message},
      ),
    };
    return TomText(
      tomId: id,
      key: const Key('tsm-profile-check-failed'),
      params: params,
      style: TextStyle(color: theme.colorScheme.error),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final references = _references(session);
    for (final d in _checkDimensions) {
      _checkValues.putIfAbsent(d, TextEditingController.new);
    }
    return TomSecretsSection(
      key: const Key('tsm-profile-section'),
      title: TomCtr.text(
        TomCtr.resolvePath(
          'entry.envProfile.envProfileSection',
          TomScope.current,
        ),
        'title',
      ),
      icon: Icons.tune_rounded,
      children: [
        TomText(tomId: 'entry.envProfile.introText'),
        TomText(
          tomId: 'entry.envProfile.securityText',
          key: const Key('tsm-profile-security'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_draft.unreadable case final why?)
          TomText(
            tomId: 'entry.envProfile.unreadableText',
            key: const Key('tsm-profile-unreadable'),
            params: {'message': why},
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        TomTextField(
          tomId: 'entry.envProfile.descriptionField',
          key: const Key('tsm-profile-description'),
          controller: _draft.description,
          readOnly: widget.readOnly,
          onChanged: (_) => _edited(),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomText(tomId: 'entry.envProfile.variablesText'),
        for (final (i, v) in _draft.variables.indexed)
          _variableRow(i, v, references),
        if (!widget.readOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: TomTextButton(
              tomId: 'entry.envProfile.addVariableButton',
              key: const Key('tsm-profile-add-var'),
              icon: const Icon(Icons.add),
              onPressed: _actions.trigger(
                'entry.envProfile.addVariableButton',
                () {
                  setState(
                    () => _draft.variables.add(TomSecretsProfileVariableRow()),
                  );
                  _edited();
                },
              ),
            ),
          ),
        TomText(tomId: 'entry.envProfile.dimensionsText'),
        for (final (i, d) in _draft.dimensions.indexed) _dimensionRow(i, d),
        if (!widget.readOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: TomTextButton(
              tomId: 'entry.envProfile.addDimensionButton',
              key: const Key('tsm-profile-add-dim'),
              icon: const Icon(Icons.add),
              onPressed: _actions.trigger(
                'entry.envProfile.addDimensionButton',
                () {
                  setState(
                    () =>
                        _draft.dimensions.add(TomSecretsProfileDimensionRow()),
                  );
                  _edited();
                },
              ),
            ),
          ),
        TomText(tomId: 'entry.envProfile.includesText'),
        for (final (i, inc) in _draft.includes.indexed)
          _includeRow(i, inc, references),
        if (!widget.readOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: TomTextButton(
              tomId: 'entry.envProfile.addIncludeButton',
              key: const Key('tsm-profile-add-include'),
              icon: const Icon(Icons.add),
              onPressed: _actions.trigger(
                'entry.envProfile.addIncludeButton',
                () {
                  setState(
                    () => _draft.includes.add(TomSecretsProfileIncludeRow()),
                  );
                  _edited();
                },
              ),
            ),
          ),
        const Divider(),
        TomText(tomId: 'entry.envProfile.checkText'),
        Wrap(
          spacing: TomSecretsSpacing.s,
          runSpacing: TomSecretsSpacing.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final d in _checkDimensions)
              SizedBox(
                width: 160,
                child: TomTextField(
                  tomId: 'entry.envProfile.checkValueField',
                  key: Key('tsm-profile-check-dim-$d'),
                  controller: _checkValues[d],
                  params: {'dimension': d},
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
            TomOutlinedButton(
              tomId: 'entry.envProfile.checkButton',
              key: const Key('tsm-profile-check'),
              icon: const Icon(Icons.fact_check_outlined),
              onPressed: widget.unsaved
                  ? null
                  : _actions.trigger(
                      'entry.envProfile.checkButton',
                      () => _runCheck(session),
                    ),
            ),
          ],
        ),
        if (widget.unsaved) TomText(tomId: 'entry.envProfile.saveFirstText'),
        if (_check case final c? when !widget.unsaved) _checkResult(c),
      ],
    );
  }
}
