// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What the setup assistant hands to the app's screen a step opens
/// ([TomSecretsSetupHandoff]): the screen, what to do there (`action`) and
/// the setup's values, so the screen's dialog opens with them filled in.
/// The shell keeps the one pending in [TomSecretsSetupHandoffs]; the screen
/// takes it once ([TomSecretsSetupHandoffs.take]) and it is gone.
library;

import 'package:flutter/foundation.dart';

import 'scenario_catalogue.dart';

/// A step's handoff to its screen.
@immutable
final class TomSecretsSetupHandoff {
  /// The handoff to [screen] of [action] with [values].
  const TomSecretsSetupHandoff(this.screen, this.values, {this.action});

  /// The screen.
  final TomSecretsSetupScreen screen;

  /// What the screen does: [pair] or [profile] on Pairing, [create],
  /// [policy] or [profile] (the members' security profile) on its server
  /// groups; null where the screen does one thing.
  final String? action;

  /// The values: the setup's parameters (filled or their samples), a
  /// refinement's parameter, and what the step's commands name
  /// ([rule], [max], [staleAfter] of a `tsm groups policy`).
  final Map<String, String> values;

  /// Pairing: open the pairing window for a device.
  static const String pair = 'pair';

  /// Pairing: set a paired device's security profile; server groups: the
  /// profile a group's members take.
  static const String profile = 'profile';

  /// Server groups: a new group.
  static const String create = 'create';

  /// Server groups: a group's enrollment policy.
  static const String policy = 'policy';

  /// The enrollment rule (`<platform>:<name>=<value>,...`).
  static const String rule = 'rule';

  /// The most members.
  static const String max = 'max';

  /// The hours a member may stay silent.
  static const String staleAfter = 'staleAfter';

  /// The value of the first of [keys] given, or null.
  String? first(List<String> keys) {
    for (final k in keys) {
      final v = values[k]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }
}

/// The handoff of [step] opened with the setup's [values] (the scenario's
/// filled values): its action read from its commands, and the rule, member
/// limit and silence of a `tsm groups policy` command.
TomSecretsSetupHandoff tomSecretsSetupHandoffOf(
  TomSecretsScenarioStep step,
  Map<String, String> values,
) {
  final commands = [
    for (final c in step.commands) tomSecretsScenarioRender(c, values),
  ];
  final all = commands.join('\n');
  final extra = <String, String>{};
  final policy = RegExp(r'tsm groups policy\s+(\S+)').firstMatch(all);
  if (policy != null) {
    extra['group'] = policy.group(1)!;
    final rule = RegExp(r'--rule\s+(\S+)').firstMatch(all);
    if (rule != null) extra[TomSecretsSetupHandoff.rule] = rule.group(1)!;
    final max = RegExp(r'--max\s+(\d+)').firstMatch(all);
    if (max != null) extra[TomSecretsSetupHandoff.max] = max.group(1)!;
    final stale = RegExp(r'--stale-after\s+(\d+)h').firstMatch(all);
    if (stale != null) {
      extra[TomSecretsSetupHandoff.staleAfter] = stale.group(1)!;
    }
  }
  final profile = RegExp(r'tsm groups profile\s+(\S+)').firstMatch(all);
  if (profile != null) extra['group'] = profile.group(1)!;
  final create = RegExp(r'tsm groups create\s+(\S+)((?:\s+--vault\s+\S+)*)')
      .firstMatch(all);
  if (create != null) {
    extra['group'] = create.group(1)!;
    final vaults = [
      for (final m in RegExp(
        r'--vault\s+(\S+)',
      ).allMatches(create.group(2) ?? ''))
        m.group(1)!,
    ];
    if (vaults.isNotEmpty) extra['vault'] = vaults.join(',');
  }
  final action = switch (step.screen) {
    TomSecretsSetupScreen.serverGroups =>
      profile != null
          ? TomSecretsSetupHandoff.profile
          : policy != null && create == null
          ? TomSecretsSetupHandoff.policy
          : TomSecretsSetupHandoff.create,
    TomSecretsSetupScreen.pairing =>
      RegExp(r'tsm devices profile\s').hasMatch(all)
          ? TomSecretsSetupHandoff.profile
          : TomSecretsSetupHandoff.pair,
    _ => null,
  };
  return TomSecretsSetupHandoff(step.screen!, {
    ...values,
    ...extra,
  }, action: action);
}

/// The handoff waiting for its screen.
final class TomSecretsSetupHandoffs {
  TomSecretsSetupHandoff? _pending;

  /// Keeps [handoff] for its screen (replacing one not taken).
  void put(TomSecretsSetupHandoff handoff) => _pending = handoff;

  /// The handoff for [screen], once: it is forgotten as it is taken.
  TomSecretsSetupHandoff? take(TomSecretsSetupScreen screen) {
    final h = _pending;
    if (h == null || h.screen != screen) return null;
    _pending = null;
    return h;
  }

  /// Whether one waits for [screen].
  bool waitsFor(TomSecretsSetupScreen screen) => _pending?.screen == screen;
}
