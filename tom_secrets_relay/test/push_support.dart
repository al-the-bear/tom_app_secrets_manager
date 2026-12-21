// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// A device's subscription to its realm (`GET /v1/store/subscribe`) as the
// tests read it: every message kept, the keepalive pings counted.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A subscription opened with a session token.
final class PushClient {
  PushClient._(this.socket) {
    socket.listen(
      (m) {
        if (m == 'ping') {
          pings++;
          return;
        }
        if (m is String) {
          events.add((jsonDecode(m) as Map).cast<String, Object?>());
          _wake();
        }
      },
      onDone: () {
        _done.complete(socket.closeCode);
        _wake();
      },
    );
  }

  /// Subscribes with [session] at [url] (`ws://.../v1/store/subscribe`).
  static Future<PushClient> connect(Uri url, String session) async =>
      PushClient._(
        await WebSocket.connect(
          url.toString(),
          headers: {'authorization': 'Tsm $session'},
        ),
      );

  /// The socket.
  final WebSocket socket;

  /// Every message but the pings, in order.
  final List<Map<String, Object?>> events = [];

  /// The pings counted.
  int pings = 0;

  final Completer<int?> _done = Completer();
  Completer<void>? _waiting;

  void _wake() {
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  /// The close code once the server closed it.
  Future<int?> get closed => _done.future;

  /// The first message after [from] that [where] takes, waiting up to
  /// [timeout].
  Future<Map<String, Object?>> next(
    bool Function(Map<String, Object?> event) where, {
    int from = 0,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      for (final e in events.skip(from)) {
        if (where(e)) return e;
      }
      if (_done.isCompleted) {
        throw StateError('closed (${socket.closeCode}): $events');
      }
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) throw TimeoutException('no such event: $events');
      final w = _waiting = Completer<void>();
      try {
        await w.future.timeout(left);
      } on TimeoutException {
        throw TimeoutException('no such event: $events');
      }
    }
  }

  /// Whether a message [where] takes arrives within [within].
  Future<bool> arrives(
    bool Function(Map<String, Object?> event) where, {
    int from = 0,
    Duration within = const Duration(milliseconds: 600),
  }) async {
    try {
      await next(where, from: from, timeout: within);
      return true;
    } on TimeoutException {
      return false;
    } on StateError {
      return false;
    }
  }

  /// Sends [message] as JSON.
  void send(Map<String, Object?> message) => socket.add(jsonEncode(message));

  /// Ends it.
  Future<void> close() => socket.close();
}

/// A TCP proxy in front of [port] that closes a connection after [idle]
/// without a byte either way, as a reverse proxy's idle timeout does.
final class IdleProxy {
  IdleProxy._(this._server, this.port, this.idle);

  /// Starts it on a free loopback port.
  static Future<IdleProxy> start(int port, Duration idle) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = IdleProxy._(server, port, idle);
    server.listen(proxy._carry);
    return proxy;
  }

  final ServerSocket _server;

  /// The port it forwards to.
  final int port;

  /// How long a connection may stay silent.
  final Duration idle;

  /// Connections it closed for being idle.
  int closedIdle = 0;

  /// The port it listens on.
  int get listening => _server.port;

  Future<void> _carry(Socket client) async {
    final upstream = await Socket.connect(InternetAddress.loopbackIPv4, port);
    Timer? timer;
    void touch() {
      timer?.cancel();
      timer = Timer(idle, () {
        closedIdle++;
        client.destroy();
        upstream.destroy();
      });
    }

    touch();
    client.listen(
      (d) {
        touch();
        upstream.add(d);
      },
      onDone: () => upstream.destroy(),
      onError: (Object _) => upstream.destroy(),
    );
    upstream.listen(
      (d) {
        touch();
        client.add(d);
      },
      onDone: () {
        timer?.cancel();
        client.destroy();
      },
      onError: (Object _) => client.destroy(),
    );
  }

  /// Stops it.
  Future<void> close() => _server.close();
}
