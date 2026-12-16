// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The relay's side of R3, the outbound tunnel (protocol.md 6.22):
/// a tsm server with no inbound access registers its WebSocket under its
/// server id (`/v1/tunnel/<server>/serve`, with an instance token and the
/// signed `tunnel.register`), and devices connect to `/v1/tunnel/<server>`
/// (no token: they are authenticated end to end). Each device connection
/// is one stream on the server's WebSocket: `type` (1 byte) || `stream` (4
/// bytes) || bytes. The relay carries bytes only: it learns which server,
/// when and how much, never a client, a realm or content.
library;

import 'dart:async';
import 'dart:convert';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';

/// The close code of a device connection to a server not registered.
const int tomSecretsTunnelNotRegistered = 4404;

/// The close code of a registration refused.
const int tomSecretsTunnelRefused = 4401;

/// The close code of a device connection over the server's stream limit.
const int tomSecretsTunnelTooMany = 4429;

/// A server's registration.
final class _Registration {
  _Registration(this.socket, this.server, this.announce);

  final TomWebSocketConnection socket;
  final String server;

  /// `tunnel.server {server, identity, serverKey}`, sent to every device.
  final String announce;
  final Map<int, TomWebSocketConnection> streams = {};
  int next = 1;
  bool closed = false;

  void sendToServer(List<int> bytes) {
    if (closed) return;
    try {
      socket.sendBytes(bytes);
    } on Object {
      closed = true;
    }
  }
}

/// The tunnels a relay carries.
final class TomSecretsTunnelRelay {
  /// Tunnels with at most [streamsPerServer] device streams per server.
  TomSecretsTunnelRelay({
    required this.streamsPerServer,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Device streams one server may have open at once.
  final int streamsPerServer;

  final DateTime Function() _clock;
  final Map<String, _Registration> _servers = {};

  /// Whether [server] is registered now.
  bool registered(String server) => _servers.containsKey(server);

  /// The servers registered and their open streams (health, logs).
  Map<String, int> get load => {
    for (final r in _servers.values) r.server: r.streams.length,
  };

  /// A server's tunnel: its first message the registration, checked for
  /// [server] (the path's) and [relayAddress]; then its multiplexed
  /// messages until it ends. A newer registration of a server replaces the
  /// older.
  Future<void> serve(
    TomWebSocketConnection socket,
    String server,
    String relayAddress,
  ) async {
    final messages = StreamIterator(socket.messages);
    _Registration? reg;
    try {
      if (!await messages.moveNext().timeout(const Duration(seconds: 30))) {
        return;
      }
      final first = messages.current;
      Map<String, Object?>? register;
      if (first is String) {
        try {
          register = (jsonDecode(first) as Map).cast<String, Object?>();
        } on Object {
          register = null;
        }
      }
      final valid = register == null
          ? null
          : await tomSecretsTunnelRegistrationValid(
              register,
              relayAddress,
              _clock().toUtc(),
            );
      if (valid == null || valid != server) {
        await socket.close(tomSecretsTunnelRefused, 'registration refused');
        return;
      }
      reg = _Registration(
        socket,
        server,
        jsonEncode({
          'op': 'tunnel.server',
          'server': server,
          'identity': register!['identity'],
          'serverKey': register['serverKey'],
        }),
      );
      final older = _servers[server];
      _servers[server] = reg;
      if (older != null) await _end(older);
      tomLog.info('tunnel: server ${server.substring(0, 8)} registered');
      while (await messages.moveNext()) {
        final m = messages.current;
        if (m is! List<int>) continue;
        final part = tomSecretsTunnelDemux(m);
        if (part == null) continue;
        final device = reg.streams[part.stream];
        if (device == null) continue;
        if (part.type == tomSecretsTunnelData) {
          try {
            device.sendBytes(part.bytes);
          } on Object {
            reg.streams.remove(part.stream);
            reg.sendToServer(
              tomSecretsTunnelMux(tomSecretsTunnelClose, part.stream),
            );
          }
        } else if (part.type == tomSecretsTunnelClose) {
          reg.streams.remove(part.stream);
          await _closeQuietly(device, 1000, 'closed by the server');
        }
      }
    } on Object {
      // A connection that broke is a server that left.
    } finally {
      await messages.cancel();
      if (reg != null) {
        if (identical(_servers[server], reg)) _servers.remove(server);
        await _end(reg);
        tomLog.info('tunnel: server ${server.substring(0, 8)} left');
      }
    }
  }

  /// A device's connection to [server]: told `tunnel.server` first, then
  /// joined as one stream until either side ends.
  Future<void> join(TomWebSocketConnection device, String server) async {
    final reg = _servers[server];
    if (reg == null || reg.closed) {
      await _closeQuietly(
        device,
        tomSecretsTunnelNotRegistered,
        'the server is not connected',
      );
      return;
    }
    if (reg.streams.length >= streamsPerServer) {
      await _closeQuietly(device, tomSecretsTunnelTooMany, 'too many streams');
      return;
    }
    final id = reg.next++;
    reg.streams[id] = device;
    try {
      device.sendText(reg.announce);
      reg.sendToServer(tomSecretsTunnelMux(tomSecretsTunnelOpen, id));
      await for (final m in device.messages) {
        if (reg.closed || !reg.streams.containsKey(id)) break;
        if (m is List<int>) {
          reg.sendToServer(tomSecretsTunnelMux(tomSecretsTunnelData, id, m));
        }
      }
    } on Object {
      // A device that left.
    } finally {
      if (reg.streams.remove(id) != null) {
        reg.sendToServer(tomSecretsTunnelMux(tomSecretsTunnelClose, id));
      }
      await _closeQuietly(device, 1000, 'done');
    }
  }

  Future<void> _end(_Registration reg) async {
    reg.closed = true;
    final devices = reg.streams.values.toList();
    reg.streams.clear();
    for (final d in devices) {
      await _closeQuietly(d, 1000, 'the server left');
    }
    await _closeQuietly(reg.socket, 1000, 'replaced or ended');
  }

  /// Closes every tunnel (the relay stops).
  Future<void> closeAll() async {
    for (final r in _servers.values.toList()) {
      await _end(r);
    }
    _servers.clear();
  }

  static Future<void> _closeQuietly(
    TomWebSocketConnection socket,
    int code,
    String reason,
  ) async {
    try {
      await socket.close(code, reason);
    } on Object {
      // Gone already.
    }
  }
}
