// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The setup assistant's progress, kept on the device (the preference
/// `setup.assistant`, never synced): per setup its name, the answers, the
/// refinement answers, the parameters the user gave and the steps done, so
/// the user comes back to it; several setups are kept. Never a secret: a
/// parameter is a name, an address, a region, and a value that looks like a
/// secret is refused ([TomSecretsSetupSecretRefused]).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ports/desktop_ports.dart';
import 'scenario_catalogue.dart';

/// The preference the setups are kept in.
const String tomSecretsSetupPreference = 'setup.assistant';

/// A value refused because it looks like a secret.
final class TomSecretsSetupSecretRefused implements Exception {
  /// [parameter]'s value looked like a secret.
  const TomSecretsSetupSecretRefused(this.parameter);

  /// The parameter.
  final String parameter;
}

/// One kept setup.
@immutable
final class TomSecretsSetup {
  /// Setup [id] named [name].
  const TomSecretsSetup({
    required this.id,
    required this.name,
    required this.updated,
    this.answers = const {},
    this.refinements = const {},
    this.values = const {},
    this.done = const {},
  });

  /// The setup of [json], or null when it is none.
  static TomSecretsSetup? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || name is! String) return null;
    Map<String, String> map(Object? v) => {
      if (v is Map)
        for (final e in v.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
    };
    return TomSecretsSetup(
      id: id,
      name: name,
      updated:
          DateTime.tryParse('${json['updated']}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      answers: map(json['answers']),
      refinements: map(json['refinements']),
      values: map(json['values']),
      done: {
        for (final d in (json['done'] as List? ?? const []))
          if (d is int) d,
      },
    );
  }

  /// Its id.
  final String id;

  /// Its name, the user's.
  final String name;

  /// When it was last changed.
  final DateTime updated;

  /// Question id to answer id.
  final Map<String, String> answers;

  /// Refinement id to answer id.
  final Map<String, String> refinements;

  /// Parameter id to the user's value.
  final Map<String, String> values;

  /// The indices of the steps done.
  final Set<int> done;

  /// As kept.
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'updated': updated.toUtc().toIso8601String(),
    'answers': answers,
    'refinements': refinements,
    'values': values,
    'done': done.toList()..sort(),
  };

  /// A copy with the parts given.
  TomSecretsSetup copyWith({
    String? name,
    Map<String, String>? answers,
    Map<String, String>? refinements,
    Map<String, String>? values,
    Set<int>? done,
    DateTime? updated,
  }) => TomSecretsSetup(
    id: id,
    name: name ?? this.name,
    updated: updated ?? DateTime.now(),
    answers: answers ?? this.answers,
    refinements: refinements ?? this.refinements,
    values: values ?? this.values,
    done: done ?? this.done,
  );
}

/// The setups kept on this device.
final class TomSecretsSetupStore extends ChangeNotifier {
  /// The setups in [preferences].
  TomSecretsSetupStore(this.preferences) {
    _load();
  }

  /// Where they are kept.
  final TomSecretsPreferences preferences;

  final List<TomSecretsSetup> _setups = [];

  /// The setups, the last changed first.
  List<TomSecretsSetup> get setups => List.unmodifiable(
    _setups..sort((a, b) => b.updated.compareTo(a.updated)),
  );

  void _load() {
    final text = preferences.read(tomSecretsSetupPreference);
    if (text == null) return;
    try {
      final json = jsonDecode(text);
      if (json is! List) return;
      for (final s in json) {
        final setup = TomSecretsSetup.fromJson(s);
        if (setup != null) _setups.add(setup);
      }
    } on FormatException {
      // A preference written by someone else: start afresh.
    }
  }

  /// Setup [id], or null.
  TomSecretsSetup? setup(String id) =>
      _setups.where((s) => s.id == id).firstOrNull;

  /// A new setup named [name].
  Future<TomSecretsSetup> create(String name) async {
    final setup = TomSecretsSetup(
      id: 'setup-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      updated: DateTime.now(),
    );
    _setups.add(setup);
    await _save();
    return setup;
  }

  /// Keeps [setup] (replacing the one of its id). Throws
  /// [TomSecretsSetupSecretRefused] when a value looks like a secret.
  Future<void> put(TomSecretsSetup setup) async {
    for (final e in setup.values.entries) {
      if (tomSecretsLooksSecret(e.value)) {
        throw TomSecretsSetupSecretRefused(e.key);
      }
    }
    _setups
      ..removeWhere((s) => s.id == setup.id)
      ..add(setup);
    await _save();
  }

  /// Forgets setup [id].
  Future<void> remove(String id) async {
    _setups.removeWhere((s) => s.id == id);
    await _save();
  }

  Future<void> _save() async {
    await preferences.write(
      tomSecretsSetupPreference,
      _setups.isEmpty
          ? null
          : jsonEncode([for (final s in _setups) s.toJson()]),
    );
    notifyListeners();
  }
}
