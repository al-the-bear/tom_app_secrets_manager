// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The server's side of R3 (protocol.md 6.22): a tsm server with no
/// inbound access keeps a WebSocket open to its relay
/// (`/v1/tunnel/<server>/serve`, its instance token in `Authorization`),
/// registers with the signed `tunnel.register`, and reconnects after 1, 2,
/// 4 ... at most `tunnel.maxBackoffSeconds`. Each stream the relay opens
/// runs the end-to-end handshake to the server link key; its plaintext is
/// the HTTP/1.1 exchange of the store API, carried to this server's own
/// listener on the loopback address.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart' show tomLog;
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'store_service.dart';

/// The address a relay is named by in a registration: `scheme://authority`
/// in lower case, without the default port.
String tomSecretsTunnelRelayAddress(String relay) {
  final uri = Uri.parse(relay.startsWith('tsm:') ? relay.substring(4) : relay);
  final port =
      uri.hasPort &&
          !(uri.scheme == 'https' && uri.port == 443) &&
          !(uri.scheme == 'http' && uri.port == 80)
      ? ':${uri.port}'
      : '';
  return '${uri.scheme}://${uri.host.toLowerCase()}$port';
}

/// One stream of the tunnel: its end-to-end session and the connection to
/// the local listener.
final class _Stream {
  _Stream(this.id);

  final int id;
  final StreamController<List<int>> incoming = StreamController();
  TomSecretsTunnelSession? session;
  Socket? local;
  bool closed = false;
}

/// The server's tunnel to its relay.
final class TomSecretsTunnelClient {
  /// The tunnel of [store] to its relay (`tunnel.relay`), its streams
  /// carried to the listener on the loopback [localPort].
  TomSecretsTunnelClient(
    this.store, {
    required this.localPort,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// The store whose identity and link key the tunnel uses.
  final TomSecretsStoreService store;

  /// The port of this server's own listener.
  final int localPort;

  final DateTime Function() _clock;
  WebSocket? _socket;
  final Map<int, _Stream> _streams = {};
  bool _stopped = false;
  Completer<void>? _wake;
  Duration _backoff = const Duration(seconds: 1);

  /// Whether the tunnel is registered now.
  bool get connected => _socket != null;

  /// Completes each time the tunnel (re)connects; for tests and logs.
  final StreamController<void> _connected = StreamController.broadcast();

  /// An event each time the tunnel (re)connects.
  Stream<void> get onConnected => _connected.stream;

  /// Starts keeping the tunnel open.
  void start() => unawaited(_run());

  Future<void> _run() async {
    while (!_stopped) {
      try {
        await _connectOnce();
      } on Object catch (e) {
        tomLog.info('tunnel: ${store.config.tunnelRelay}: $e');
      }
      if (_stopped) break;
      final wait = _backoff;
      final doubled = _backoff * 2;
      _backoff = doubled > store.config.tunnelMaxBackoff
          ? store.config.tunnelMaxBackoff
          : doubled;
      final w = _wake = Completer<void>();
      await Future.any([Future<void>.delayed(wait), w.future]);
    }
  }

  Future<void> _connectOnce() async {
    final relay = store.config.tunnelRelay!;
    final address = tomSecretsTunnelRelayAddress(relay);
    final server = store.server;
    final base = Uri.parse(address);
    final url = base.replace(
      scheme: base.scheme == 'http' ? 'ws' : 'wss',
      path: '/v1/tunnel/$server/serve',
    );
    final socket = await WebSocket.connect(
      url.toString(),
      headers: {
        if (store.config.tunnelToken != null)
          'authorization': 'Bearer ${store.config.tunnelToken}',
      },
    ).timeout(const Duration(seconds: 30));
    socket.pingInterval = const Duration(seconds: 30);
    final time = _clock().toUtc().toIso8601String().replaceFirst(
      RegExp(r'\.\d+'),
      '',
    );
    final link = await store.linkKey();
    socket.add(
      jsonEncode({
        'op': 'tunnel.register',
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
      }),
    );
    _socket = socket;
    _backoff = const Duration(seconds: 1);
    _connected.add(null);
    tomLog.info('tunnel: registered at $address');
    try {
      await for (final m in socket) {
        if (m is! List<int>) continue;
        final part = tomSecretsTunnelDemux(m);
        if (part == null) continue;
        switch (part.type) {
          case tomSecretsTunnelOpen:
            unawaited(_open(part.stream, link.key, server));
          case tomSecretsTunnelData:
            _streams[part.stream]?.incoming.add(part.bytes);
          case tomSecretsTunnelClose:
            await _close(part.stream, tell: false);
        }
      }
    } finally {
      _socket = null;
      for (final id in _streams.keys.toList()) {
        await _close(id, tell: false);
      }
      if (!_stopped) tomLog.info('tunnel: the relay closed; connecting again');
    }
  }

  void _send(int type, int stream, [List<int>? bytes]) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(tomSecretsTunnelMux(type, stream, bytes));
    } on Object {
      // The tunnel is gone; the streams end with it.
    }
  }

  Future<void> _open(int id, TomSecretsServerLinkKey key, String server) async {
    final s = _Stream(id);
    _streams[id] = s;
    try {
      final session = await TomSecretsTunnelSession.accept(
        incoming: s.incoming.stream,
        send: (bytes) => _send(tomSecretsTunnelData, id, bytes),
        close: () => unawaited(_close(id)),
        key: key,
        server: server,
      );
      s.session = session;
      final local = await Socket.connect(
        InternetAddress.loopbackIPv4,
        localPort,
      );
      s.local = local;
      session.plaintext.listen(
        local.add,
        onError: (Object _) => unawaited(_close(id)),
        onDone: () => unawaited(_close(id)),
      );
      local.listen(
        (bytes) => unawaited(session.write(bytes)),
        onError: (Object _) => unawaited(_close(id)),
        onDone: () => unawaited(_close(id)),
      );
    } on Object catch (e) {
      tomLog.info('tunnel: stream $id refused: $e');
      await _close(id);
    }
  }

  Future<void> _close(int id, {bool tell = true}) async {
    final s = _streams.remove(id);
    if (s == null || s.closed) return;
    s.closed = true;
    if (tell) _send(tomSecretsTunnelClose, id);
    await s.incoming.close();
    await s.session?.close();
    s.local?.destroy();
  }

  /// Stops the tunnel.
  Future<void> stop() async {
    _stopped = true;
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
    await _socket?.close();
    for (final id in _streams.keys.toList()) {
      await _close(id);
    }
    await _connected.close();
  }

  /// Connects again at once (a test's relay restart, without the wait).
  void retryNow() {
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }
}
