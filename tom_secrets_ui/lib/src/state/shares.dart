// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Single-entry exports in the app (part-sharing, BP-34): a package
/// found in the user's inbox folder beside a shared vault.
library;

import 'dart:typed_data';

import 'package:tom_secrets_core/tom_secrets_core.dart';

import 'text_ref.dart';

/// A package in the user's inbox folder of a shared vault: found at the
/// sync, opened with the member key where it can be, imported or declined
/// by the user.
final class TomSecretsInboxPackage {
  /// The package [name] in the folder of [member] beside [store]: its
  /// [bytes], the [share] they hold when the member key opened them, else
  /// [passphrase] (written under one) or [problem] (why it does not open).
  const TomSecretsInboxPackage({
    required this.store,
    required this.member,
    required this.name,
    required this.bytes,
    this.share,
    this.passphrase = false,
    this.problem,
    this.relay,
    this.trust,
  });

  /// **[C]** The relay server whose mailbox holds it (`tsm:<url>`), or null:
  /// the inbox folder beside [store] (part-relay).
  final String? relay;

  /// The shared vault whose folder holds it (for a package on a relay
  /// server, a shared vault whose mailbox is that relay).
  final String store;

  /// The member id of the folder (the user's member key's fingerprint).
  final String member;

  /// Its file name, `<date>-<random>.age`.
  final String name;

  /// The `age` file.
  final Uint8List bytes;

  /// The share, when the member key opened it.
  final TomSecretsShare? share;

  /// Whether it is written under a passphrase, which the user gives at the
  /// import.
  final bool passphrase;

  /// Why it does not open, or null: a text reference to render with
  /// `tomSecretsText` (a literal for the message another package wrote).
  final TomSecretsTextRef? problem;

  /// How far [share] can be trusted to come from the member it names, when
  /// it was opened.
  final TomSecretsShareTrust? trust;

  /// The day it was put in (UTC).
  DateTime? get day => tomSecretsInboxDate(name);

  /// Who sent it, as the share says, or null.
  String? get sender => share?.from?.name;

  /// "1 entry from Bob" in words: how many entries, from whom; a sender
  /// the signature does not confirm is only what the share says. A
  /// reference, resolved by the screen that shows it (i18n.md § 5).
  TomSecretsTextRef get title {
    final n = share?.entries.length;
    final what = tomSecretsRef(
      'shares.whatMessage',
      params: {'opened': n != null, 'count': n},
    );
    final from = sender;
    if (from == null) return what;
    return switch (trust) {
      TomSecretsShareTrust.verified ||
      TomSecretsShareTrust.forwarded => tomSecretsRef(
        'shares.fromMessage',
        params: {'what': what, 'sender': from},
      ),
      TomSecretsShareTrust.wrongSigningKey ||
      TomSecretsShareTrust.badSignature => tomSecretsRef(
        'shares.forgedMessage',
        params: {'what': what, 'sender': from},
      ),
      _ => tomSecretsRef(
        'shares.saysFromMessage',
        params: {'what': what, 'sender': from},
      ),
    };
  }
}
