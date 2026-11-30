// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The relay's keepalive (`link.pingSeconds`): an approval link that
// carries nothing survives a reverse proxy that closes connections idle
// longer than its timeout, because the relay sends a keepalive frame at
// the interval; with the keepalive off the proxy cuts it. Through a TCP
// proxy in the test that drops idle connections, as Apache's or nginx's
// idle timeout does. Demo bytes only.
@TestOn('vm')
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

/// A TCP proxy to [target] that closes a connection both ways once neither
/// side sent anything for [idle].
final class _IdleCuttingProxy {
  _IdleCuttingProxy._(this._server, this.idle);

  static Future<_IdleCuttingProxy> start(int target, Duration idle) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = _IdleCuttingProxy._(server, idle);
    server.listen((client) async {
      final upstream = await Socket.connect(
        InternetAddress.loopbackIPv4,
        target,
      );
      var last = DateTime.now();
      late final Timer timer;
      void close() {
        timer.cancel();
        client.destroy();
        upstream.destroy();
      }

      timer = Timer.periodic(const Duration(milliseconds: 100), (t) {
        if (DateTime.now().difference(last) > idle) {
          proxy.cuts++;
          close();
        }
      });
      client.listen(
        (data) {
          last = DateTime.now();
          upstream.add(data);
        },
        onDone: close,
        onError: (Object _) => close(),
      );
      upstream.listen(
        (data) {
          last = DateTime.now();
          client.add(data);
        },
        onDone: close,
        onError: (Object _) => close(),
      );
    });
    return proxy;
  }

  final ServerSocket _server;
  final Duration idle;
  int cuts = 0;

  int get port => _server.port;

  Future<void> close() => _server.close();
}

void main() {
  const idle = Duration(milliseconds: 1500);

  /// A link through the proxy: [a] sends, `frames` are what the other side
  /// received, `ended` completes when its channel ends.
  Future<
    ({
      TomSecretsPairingChannel a,
      List<List<int>> frames,
      Future<void> ended,
      _IdleCuttingProxy proxy,
    })
  >
  linkThroughProxy(TomSecretsRelayConfig config) async {
    final h = await RelayHarness.start(config);
    addTearDown(h.stop);
    final proxy = await _IdleCuttingProxy.start(h.port, idle);
    addTearDown(proxy.close);
    final id = TomSecretsRelayId.parse('tsm:http://127.0.0.1:${proxy.port}');
    TomSecretsServerRelay relay() {
      final r = TomSecretsServerRelay(id);
      addTearDown(r.close);
      return r;
    }

    final a = await relay().link('demo-link-keepalive');
    final b = await relay().link('demo-link-keepalive');
    addTearDown(a.close);
    addTearDown(b.close);
    final frames = <List<int>>[];
    final ended = Completer<void>();
    void end() {
      if (!ended.isCompleted) ended.complete();
    }

    b.incoming.listen(frames.add, onDone: end, onError: (Object _) => end());
    // Both sides joined at the relay: one frame through.
    a.send([0]);
    for (var i = 0; i < 50 && frames.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(frames, [
      [0],
    ]);
    return (a: a, frames: frames, ended: ended.future, proxy: proxy);
  }

  test('with the keepalive, an idle link outlives the proxy\'s idle timeout '
      'and still carries the next frame', () async {
    final (:a, :frames, :ended, :proxy) = await linkThroughProxy(
      const TomSecretsRelayConfig(
        mode: TomSecretsRelayMode.open,
        keepaliveInterval: Duration(milliseconds: 500),
      ),
    );
    // Idle for three times the proxy's timeout.
    await Future<void>.delayed(idle * 3);
    expect(proxy.cuts, 0);
    a.send([1, 2, 3]);
    for (var i = 0; i < 50 && frames.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(frames.last, [1, 2, 3]);
  });

  test('without it (pingSeconds 0) the proxy cuts the idle link', () async {
    final (:a, :frames, :ended, :proxy) = await linkThroughProxy(
      const TomSecretsRelayConfig(
        mode: TomSecretsRelayMode.open,
        keepaliveInterval: Duration.zero,
      ),
    );
    await Future<void>.delayed(idle * 3);
    expect(proxy.cuts, greaterThan(0));
    await ended.timeout(const Duration(seconds: 5));
    expect(frames, hasLength(1), reason: 'nothing came after the cut');
  });

  test('link.pingSeconds: 30 by default, 0 switches it off, a negative or '
      'unreadable value is refused', () {
    expect(
      TomSecretsRelayConfig.fromMap(const {}).keepaliveInterval,
      const Duration(seconds: 30),
    );
    expect(
      TomSecretsRelayConfig.fromMap(const {
        'link': {'pingSeconds': 45},
      }).keepaliveInterval,
      const Duration(seconds: 45),
    );
    expect(
      TomSecretsRelayConfig.fromMap(const {
        'link': {'pingSeconds': 0},
      }).keepaliveInterval,
      Duration.zero,
    );
    for (final bad in [-5, 'often']) {
      expect(
        () => TomSecretsRelayConfig.fromMap({
          'link': {'pingSeconds': bad},
        }),
        throwsA(isA<TomSecretsRelayConfigException>()),
      );
    }
  });
}
