// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Why a relay failed, worded from the texts (tsm_i18n14): tom_secrets_core's
/// `TomSecretsRelayException` names its `failure` with the values it comes
/// with; the screens show [tomSecretsRelayFailureText], never the core's
/// English `message` (which stays for developers and logs, and is what is
/// shown when a relay gives no `failure`).
library;

import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsRelayException, TomSecretsRelayFailure;

import 'text_ref.dart';

/// [e]'s reason as the user reads it: the failure's text with its values,
/// or the relay's own message when it names none (data).
TomSecretsTextRef tomSecretsRelayFailureText(TomSecretsRelayException e) {
  final p = e.params;
  String v(String key) => '${p[key] ?? ''}';
  return switch (e.failure) {
    null => tomSecretsLiteral(e.message),
    TomSecretsRelayFailure.timeout => tomSecretsRef(
      'relayFailures.timeoutMessage',
      params: {'seconds': p['seconds']},
    ),
    TomSecretsRelayFailure.unreachable => tomSecretsRef(
      'relayFailures.unreachableMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.connectionRefused => tomSecretsRef(
      'relayFailures.connectionRefusedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.refused => tomSecretsRef(
      'relayFailures.refusedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.noFreeNameplate => tomSecretsRef(
      'relayFailures.noFreeNameplateMessage',
      params: {'relay': e.relay},
    ),
    TomSecretsRelayFailure.notANameplate => tomSecretsRef(
      'relayFailures.notANameplateMessage',
      params: {'nameplate': v('nameplate')},
    ),
    TomSecretsRelayFailure.noPairingWaits => tomSecretsRef(
      'relayFailures.noPairingWaitsMessage',
      params: {'nameplate': v('nameplate')},
    ),
    TomSecretsRelayFailure.pairingFull => tomSecretsRef(
      'relayFailures.pairingFullMessage',
    ),
    TomSecretsRelayFailure.pairingReclaimed => tomSecretsRef(
      'relayFailures.pairingReclaimedMessage',
    ),
    TomSecretsRelayFailure.nobodyJoined => tomSecretsRef(
      'relayFailures.nobodyJoinedMessage',
      params: {'nameplate': v('nameplate'), 'minutes': p['minutes']},
    ),
    TomSecretsRelayFailure.pairingGone => tomSecretsRef(
      'relayFailures.pairingGoneMessage',
      params: {'nameplate': v('nameplate'), 'relay': e.relay},
    ),
    TomSecretsRelayFailure.nameplateOutOfRange => tomSecretsRef(
      'relayFailures.nameplateOutOfRangeMessage',
      params: {'nameplate': v('nameplate')},
    ),
    TomSecretsRelayFailure.codeWithoutTicket => tomSecretsRef(
      'relayFailures.codeWithoutTicketMessage',
    ),
    TomSecretsRelayFailure.noNameplate => tomSecretsRef(
      'relayFailures.noNameplateMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.notALinkId => tomSecretsRef(
      'relayFailures.notALinkIdMessage',
      params: {'link': v('link')},
    ),
    TomSecretsRelayFailure.notAMemberId => tomSecretsRef(
      'relayFailures.notAMemberIdMessage',
      params: {'member': v('member')},
    ),
    TomSecretsRelayFailure.itemTooLong => tomSecretsRef(
      'relayFailures.itemTooLongMessage',
    ),
    TomSecretsRelayFailure.itemExists => tomSecretsRef(
      'relayFailures.itemExistsMessage',
      params: {'item': v('item')},
    ),
    TomSecretsRelayFailure.itemGone => tomSecretsRef(
      'relayFailures.itemGoneMessage',
      params: {'item': v('item')},
    ),
    TomSecretsRelayFailure.packageRefused => tomSecretsRef(
      'relayFailures.packageRefusedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.mailboxFailed => tomSecretsRef(
      'relayFailures.mailboxFailedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.proofFailed => tomSecretsRef(
      'relayFailures.proofFailedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.proofForeign => tomSecretsRef(
      'relayFailures.proofForeignMessage',
    ),
    TomSecretsRelayFailure.rateLimited => tomSecretsRef(
      'relayFailures.rateLimitedMessage',
      params: {'until': _time(p['until'])},
    ),
    TomSecretsRelayFailure.limitsReached => tomSecretsRef(
      'relayFailures.limitsReachedMessage',
    ),
    TomSecretsRelayFailure.tokenNeeded => tomSecretsRef(
      'relayFailures.tokenNeededMessage',
    ),
    TomSecretsRelayFailure.addressNotServed => tomSecretsRef(
      'relayFailures.addressNotServedMessage',
    ),
    TomSecretsRelayFailure.closed => tomSecretsRef(
      'relayFailures.closedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.broke => tomSecretsRef(
      'relayFailures.brokeMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.githubTokenNeeded => tomSecretsRef(
      'relayFailures.githubTokenNeededMessage',
    ),
    TomSecretsRelayFailure.githubNoLink => tomSecretsRef(
      'relayFailures.githubNoLinkMessage',
    ),
    TomSecretsRelayFailure.githubFailed => tomSecretsRef(
      'relayFailures.githubFailedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.wormholeNoLink => tomSecretsRef(
      'relayFailures.wormholeNoLinkMessage',
    ),
    TomSecretsRelayFailure.wormholeNoMailbox => tomSecretsRef(
      'relayFailures.wormholeNoMailboxMessage',
    ),
    TomSecretsRelayFailure.refusesClients => tomSecretsRef(
      'relayFailures.refusesClientsMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.permissionUnavailable => tomSecretsRef(
      'relayFailures.permissionUnavailableMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.bindingRefused => tomSecretsRef(
      'relayFailures.bindingRefusedMessage',
      params: {'detail': v('detail')},
    ),
    TomSecretsRelayFailure.noServedVault => tomSecretsRef(
      'relayFailures.noServedVaultMessage',
      params: {'address': v('address')},
    ),
  };
}

/// The local time of [until] (a `DateTime`), as the relay's pacer names it.
String _time(Object? until) =>
    until is DateTime ? '${until.toLocal()}' : '${until ?? ''}';
