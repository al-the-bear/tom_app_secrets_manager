// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The server's side of R3 (protocol.md 6.22): a tsm server with no
/// inbound access keeps a WebSocket open to its relay
/// (`/v1/tunnel/<server>/serve`, its instance token in `Authorization`),
/// registers with the signed `tunnel.register`, and reconnects after 1, 2,
/// 4 ... at most `tunnel.maxBackoffSeconds`. Each stream the relay opens
/// runs the end-to-end handshake to the server link key; its plaintext is
/// the HTTP/1.1 exchange of the store API, carried to this server's own
/// listener on the loopback address. The tunnel is `tom_core_relay_client`'s
/// [TomRelayTunnelHost] under tsm's protocol name; this library gives it
/// tsm's signed registration.
library;

import 'dart:convert';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'store_service.dart';

/// The tunnel of [store]'s server to its relay (`tunnel.relay`), each
/// stream handed to [onStream] (which carries its plaintext to the store's
/// own listener); the registration's time read from [clock]. Not started.
Future<TomRelayTunnelHost> tomSecretsTunnelHost(
  TomSecretsStoreService store, {
  required Future<void> Function(TomRelayTunnelSession session) onStream,
  DateTime Function()? clock,
}) async {
  final now = clock ?? DateTime.now;
  final relay = store.config.tunnelRelay!;
  final server = store.server;
  final link = await store.linkKey();
  return TomRelayTunnelHost(
    relay: Uri.parse(relay.startsWith('tsm:') ? relay.substring(4) : relay),
    server: server,
    key: link.key.key,
    token: store.config.tunnelToken,
    protocolName: tomSecretsTunnelProtocolName,
    maxBackoff: store.config.tunnelMaxBackoff,
    onStream: onStream,
    registration: (address) async {
      final time = now().toUtc().toIso8601String().replaceFirst(
        RegExp(r'\.\d+'),
        '',
      );
      return {
        'op': tomRelayTunnelRegisterOp,
        'server': server,
        'identity': base64.encode(store.keys.identity.publicKey),
        'serverKey': link.statement,
        'time': time,
        'signature': base64.encode(
          await store.keys.identity.sign(
            tomSecretsTunnelRegisterBytes(server, address, time),
            tomSecretsTunnelRegisterContext,
          ),
        ),
      };
    },
  );
}
