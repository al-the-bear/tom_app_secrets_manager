// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What tsm puts into `tom_core_relay`'s relay: the recipient's proof of a
/// member key (protocol.md 6.4: the text `tsm-relay-proof-v1`, the relay,
/// the recipient and the token, encrypted with `age` to the member's hybrid
/// recipient) and the check of a tsm server's signed tunnel registration
/// (6.22). The rendezvous, the
/// mailbox, the proofs' tokens and the tunnels themselves are the package's
/// ([TomRelayRendezvous], [TomRelayMailbox], [TomRelayProofs],
/// [TomRelayTunnels]).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_relay/tom_core_relay.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';

/// The first word of a proof challenge's text.
const String tomSecretsRelayProofVersion = 'tsm-relay-proof-v1';

/// Whether [text] is a recipient id: the lower-case base32 SHA-256 of a
/// member's recipient, 52 characters.
bool tomSecretsRelayIsRecipient(String text) => _recipient.hasMatch(text);

final _recipient = RegExp(r'^[a-z2-7]{52}$');

/// The proof text of [token] for [recipient] at the relay [relay] (its
/// authority).
String tomSecretsRelayProofText(String relay, String recipient, String token) =>
    tomRelayProofText(tomSecretsRelayProofVersion, relay, recipient, token);

/// A member's proof: the claim is the member's hybrid `age` recipient
/// (`age1pq1…`), whose fingerprint is the mailbox; the proof text is
/// encrypted to it with `age`.
final class TomSecretsAgeRecipientProof implements TomRelayRecipientProof {
  /// The proof.
  const TomSecretsAgeRecipientProof();

  @override
  String get version => tomSecretsRelayProofVersion;

  @override
  Future<Uint8List> seal({
    required String recipient,
    required String claim,
    required String text,
  }) async {
    final TomSecretsAgeRecipient parsed;
    try {
      parsed = TomSecretsAgeRecipient.parse(claim.trim());
    } on Object {
      throw const TomRelayClaimRefused('the body is no age recipient');
    }
    if (!parsed.isHybrid) {
      throw const TomRelayClaimRefused(
        'a mailbox belongs to a hybrid member key (age1pq1…)',
      );
    }
    if (parsed.fingerprint != recipient) {
      throw const TomRelayClaimRefused(
        'the recipient does not hash to the mailbox\'s id',
      );
    }
    return tomSecretsAgeEncrypt(utf8.encode(text), [parsed]);
  }
}

/// A tsm server's tunnel registration (`tunnel.register`, signed by its
/// identity key for the relay's address and the time): accepted when the
/// signature holds, the time is within five minutes and the identity's
/// fingerprint is the path's server ([tomSecretsTunnelRegistrationValid]);
/// the devices are told the identity and the link key statement.
final class TomSecretsTunnelRegistrar implements TomRelayTunnelRegistrar {
  /// The registrar.
  const TomSecretsTunnelRegistrar();

  @override
  Future<TomRelayTunnelRegistration?> accept(
    Map<String, Object?> register,
    String server,
    String relayAddress,
    DateTime now,
  ) async {
    final valid = await tomSecretsTunnelRegistrationValid(
      register,
      relayAddress,
      now.toUtc(),
    );
    if (valid == null || valid != server) return null;
    return (
      server: server,
      announcement: {
        'op': tomRelayTunnelServerOp,
        'server': server,
        'identity': register['identity'],
        'serverKey': register['serverKey'],
      },
    );
  }
}
