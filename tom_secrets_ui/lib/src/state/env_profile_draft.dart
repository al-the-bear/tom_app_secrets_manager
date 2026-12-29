// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** An environment profile as the entry editor edits it
/// (protocol.md 5.9): its variables, dimensions, includes and description
/// as rows of text, checked row by row, written as the definition JSON of
/// the entry's `tsm.profile` through core's [TomSecretsEnvProfile]; and the
/// profile checked (resolved, never a value read) over the open vaults.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

final RegExp _variableName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$');
final RegExp _dimensionName = RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,63}$');

/// What is wrong with one row of the draft.
enum TomSecretsProfileProblem {
  /// A variable's name is no environment variable name.
  variableName,

  /// A variable's name is used twice.
  variableTwice,

  /// A variable names no reference.
  noReference,

  /// A dimension's name does not read.
  dimensionName,

  /// A dimension is named twice.
  dimensionTwice,

  /// A dimension's default is not one of its values.
  defaultNotAllowed,
}

/// One variable row: its name, reference and delivery (null: the device
/// decides).
final class TomSecretsProfileVariableRow {
  /// A row of [name], [reference] and [delivery].
  TomSecretsProfileVariableRow({
    String name = '',
    String reference = '',
    this.delivery,
  }) : name = TextEditingController(text: name),
       reference = TextEditingController(text: reference);

  /// The environment variable's name.
  final TextEditingController name;

  /// The reference its value is read from.
  final TextEditingController reference;

  /// The focus of [reference], for its suggestions.
  final FocusNode referenceFocus = FocusNode();

  /// How it reaches the command; null: the device decides.
  TomSecretsProfileDelivery? delivery;

  /// What is wrong with it, or null.
  TomSecretsProfileProblem? problem;

  void _dispose() {
    name.dispose();
    reference.dispose();
    referenceFocus.dispose();
  }
}

/// One dimension row: its name, allowed values (comma-separated), default
/// and whether a run must give it.
final class TomSecretsProfileDimensionRow {
  /// A row.
  TomSecretsProfileDimensionRow({
    String name = '',
    String values = '',
    String defaultValue = '',
    this.required = false,
  }) : name = TextEditingController(text: name),
       values = TextEditingController(text: values),
       defaultValue = TextEditingController(text: defaultValue);

  /// The dimension.
  final TextEditingController name;

  /// The values allowed, comma-separated; empty: any.
  final TextEditingController values;

  /// The default, or empty.
  final TextEditingController defaultValue;

  /// Whether a run must give it (a default counts).
  bool required;

  /// What is wrong with it, or null.
  TomSecretsProfileProblem? problem;

  /// The allowed values.
  List<String> get allowed => [
    for (final v in values.text.split(',')) ?_trimmed(v),
  ];

  void _dispose() {
    name.dispose();
    values.dispose();
    defaultValue.dispose();
  }
}

/// One include row: a reference to another profile.
final class TomSecretsProfileIncludeRow {
  /// A row naming [reference].
  TomSecretsProfileIncludeRow([String reference = ''])
    : reference = TextEditingController(text: reference);

  /// The included profile's reference.
  final TextEditingController reference;

  /// The focus of [reference], for its suggestions.
  final FocusNode focus = FocusNode();

  void _dispose() {
    reference.dispose();
    focus.dispose();
  }
}

String? _trimmed(String v) {
  final t = v.trim();
  return t.isEmpty ? null : t;
}

/// An environment profile as rows of text. [listen] is told of every edit.
final class TomSecretsEnvProfileDraft {
  /// An empty draft.
  TomSecretsEnvProfileDraft();

  /// The draft of a definition [text] (the entry's `tsm.profile`); an
  /// empty one when there is none. A definition that does not read leaves
  /// the draft empty and its message in [unreadable], so saving replaces
  /// it only once the user edits.
  factory TomSecretsEnvProfileDraft.fromText(String? text) {
    final draft = TomSecretsEnvProfileDraft();
    if (text == null || text.trim().isEmpty) return draft;
    try {
      final p = TomSecretsEnvProfile.parse(text);
      draft.description.text = p.description;
      draft.variables.addAll([
        for (final v in p.variables)
          TomSecretsProfileVariableRow(
            name: v.name,
            reference: v.reference,
            delivery: v.delivery,
          ),
      ]);
      draft.dimensions.addAll([
        for (final d in p.dimensions)
          TomSecretsProfileDimensionRow(
            name: d.name,
            values: d.values.join(', '),
            defaultValue: d.defaultValue ?? '',
            required: d.required,
          ),
      ]);
      draft.includes.addAll([
        for (final i in p.includes) TomSecretsProfileIncludeRow(i),
      ]);
    } on TomSecretsResolveException catch (e) {
      draft.unreadable = e.message;
      draft._original = text;
    }
    return draft;
  }

  /// What the profile is for.
  final TextEditingController description = TextEditingController();

  /// The variables, in order.
  final List<TomSecretsProfileVariableRow> variables = [];

  /// The dimensions it takes.
  final List<TomSecretsProfileDimensionRow> dimensions = [];

  /// The profiles it includes.
  final List<TomSecretsProfileIncludeRow> includes = [];

  /// Why the stored definition did not read, or null.
  String? unreadable;

  /// The stored text that did not read, kept until the user edits.
  String? _original;

  /// Whether the user edited the draft.
  bool edited = false;

  /// Checks every row (each row's [problem]); true when none has one.
  bool validate() {
    var ok = true;
    final names = <String>{};
    for (final v in variables) {
      final name = v.name.text.trim();
      v.problem = !_variableName.hasMatch(name)
          ? TomSecretsProfileProblem.variableName
          : !names.add(name)
          ? TomSecretsProfileProblem.variableTwice
          : v.reference.text.trim().isEmpty
          ? TomSecretsProfileProblem.noReference
          : null;
      ok &= v.problem == null;
    }
    final dims = <String>{};
    for (final d in dimensions) {
      final name = d.name.text.trim();
      final def = d.defaultValue.text.trim();
      final allowed = d.allowed;
      d.problem = !_dimensionName.hasMatch(name)
          ? TomSecretsProfileProblem.dimensionName
          : !dims.add(name)
          ? TomSecretsProfileProblem.dimensionTwice
          : def.isNotEmpty && allowed.isNotEmpty && !allowed.contains(def)
          ? TomSecretsProfileProblem.defaultNotAllowed
          : null;
      ok &= d.problem == null;
    }
    return ok;
  }

  /// The definition as JSON (version 1), the rows as they are.
  Map<String, Object?> toJson() => {
    'version': 1,
    if (description.text.trim().isNotEmpty)
      'description': description.text.trim(),
    if (dimensions.isNotEmpty)
      'dimensions': {
        for (final d in dimensions)
          d.name.text.trim(): {
            if (d.required) 'required': true,
            if (d.allowed.isNotEmpty) 'values': d.allowed,
            if (d.defaultValue.text.trim().isNotEmpty)
              'default': d.defaultValue.text.trim(),
          },
      },
    if (includes.any((i) => i.reference.text.trim().isNotEmpty))
      'includes': [for (final i in includes) ?_trimmed(i.reference.text)],
    'variables': [
      for (final v in variables)
        {
          'name': v.name.text.trim(),
          'reference': v.reference.text.trim(),
          if (v.delivery case final d?) 'delivery': d.wireName,
        },
    ],
  };

  /// The text the entry's `tsm.profile` gets: the rows written through
  /// core's [TomSecretsEnvProfile] (which refuses what does not read), or
  /// the stored text unchanged when it did not read and was not edited.
  /// Null after [validate] found a problem; throws the core's
  /// [TomSecretsResolveException] for what it refuses.
  String? toText() {
    if (!edited && _original != null) return _original;
    if (!validate()) return null;
    return TomSecretsEnvProfile.parse(jsonEncode(toJson())).toText();
  }

  /// Disposes the controllers.
  void dispose() {
    description.dispose();
    for (final v in variables) {
      v._dispose();
    }
    for (final d in dimensions) {
      d._dispose();
    }
    for (final i in includes) {
      i._dispose();
    }
  }

  /// Removes [row] (a variable, dimension or include) and disposes it.
  void remove(Object row) {
    switch (row) {
      case TomSecretsProfileVariableRow():
        variables.remove(row);
        row._dispose();
      case TomSecretsProfileDimensionRow():
        dimensions.remove(row);
        row._dispose();
      case TomSecretsProfileIncludeRow():
        includes.remove(row);
        row._dispose();
    }
    edited = true;
  }
}

/// The outcome of checking a profile: its plan, or why it would fail.
final class TomSecretsProfileCheck {
  /// A check that resolved [plan].
  const TomSecretsProfileCheck.resolved(TomSecretsProfilePlan this.plan)
    : failure = null;

  /// A check that failed with [failure].
  const TomSecretsProfileCheck.failed(TomSecretsResolveException this.failure)
    : plan = null;

  /// The plan, or null.
  final TomSecretsProfilePlan? plan;

  /// Why it would fail, or null.
  final TomSecretsResolveException? failure;
}

/// Checks the profile [reference] under [dimensions] over [stores] with
/// [config] (the open vaults as the resolver sees them), as the service's
/// `profile.resolve` does with the same core (protocol.md 5.9): the plan
/// and never a value. A variable naming no delivery is shown with the
/// delivery a `production` device gives it: `pipe` for a system vault
/// (Linux and macOS), else `env`.
TomSecretsProfileCheck tomSecretsCheckProfile({
  required List<TomSecretsStore> stores,
  required TomSecretsConfig config,
  required TomSecretsMachine machine,
  required String reference,
  Map<String, String> dimensions = const {},
}) {
  try {
    final plan = tomSecretsResolveProfile(
      TomSecretsResolver(stores: stores, config: config, machine: machine),
      reference,
      dimensions: {
        for (final MapEntry(:key, :value) in dimensions.entries)
          if (value.trim().isNotEmpty) key: value.trim(),
      },
      deliveryOf: (entry) =>
          stores
              .where((s) => s.name == entry.store)
              .any(tomSecretsIsSystemStore)
          ? TomSecretsProfileDelivery.pipe
          : TomSecretsProfileDelivery.env,
    );
    return TomSecretsProfileCheck.resolved(plan);
  } on TomSecretsResolveException catch (e) {
    return TomSecretsProfileCheck.failed(e);
  }
}
