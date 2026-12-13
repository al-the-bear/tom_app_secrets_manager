// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Which vault a new passkey goes into (tsm_ux1): the vault that
/// holds its site (a login of the site, or that passkey already); with no
/// such vault and more than one that may take it, the user chooses, never
/// the first one silently; with one, that one.
library;

import 'package:tom_secrets_core/tom_secrets_core.dart';

/// No vault holds the site of [passkey] and more than one of [vaults] may
/// take it: the user chooses the vault.
final class TomSecretsPasskeyVaultNeeded implements Exception {
  /// The passkey and the vaults to choose from.
  const TomSecretsPasskeyVaultNeeded(this.passkey, this.vaults);

  /// The passkey waiting for its vault.
  final TomSecretsPasskey passkey;

  /// The vaults that may take it, in their order.
  final List<String> vaults;

  @override
  String toString() =>
      'no vault holds a login of ${passkey.relyingParty}: choose one of '
      '${vaults.join(', ')}';
}

/// The vault of [candidates] (store name → open file) that [passkey] goes
/// into: its site's vault (`tomSecretsPasskeyHomeOf`); else [store], which
/// must be a candidate; else the only candidate. Throws
/// [TomSecretsPasskeyVaultNeeded] when the user has to choose, [StateError]
/// without candidates, [ArgumentError] for a [store] that is no candidate.
String tomSecretsPasskeyTarget(
  Map<String, KdbxFile> candidates,
  TomSecretsPasskey passkey, {
  String? store,
}) {
  if (candidates.isEmpty) {
    throw StateError('no personal or shared vault is open for writing');
  }
  if (store != null && !candidates.containsKey(store)) {
    throw ArgumentError.value(store, 'store', 'may not take the passkey');
  }
  final home = tomSecretsPasskeyHomeOf(candidates, passkey);
  if (home != null) return home;
  if (store != null) return store;
  if (candidates.length == 1) return candidates.keys.single;
  throw TomSecretsPasskeyVaultNeeded(passkey, candidates.keys.toList());
}
