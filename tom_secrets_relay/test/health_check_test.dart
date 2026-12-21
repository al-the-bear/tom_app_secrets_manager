// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The container's health check (`tom_secrets_relay health`): the address it
// asks and its answer for a running relay, a refusing one and none.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

void main() {
  setUpAll(RelayHarness.initialise);

  test('the health address is the configured host and port, the loopback '
      'when the relay listens on every address', () {
    final c = TomSecretsRelayServerConfiguration(['port=18080'])
      ..host = '127.0.0.1'
      ..port = 18080;
    expect(
      tomSecretsRelayHealthUrl(c).toString(),
      'http://127.0.0.1:18080/health',
    );
    c.host = '';
    expect(tomSecretsRelayHealthUrl(c).host, '127.0.0.1');
    c
      ..host = '10.8.0.1'
      ..listenToAnyIp = true;
    expect(tomSecretsRelayHealthUrl(c).host, '127.0.0.1');
    c.listenToAnyIp = false;
    expect(tomSecretsRelayHealthUrl(c).host, '10.8.0.1');
  });

  test('a running relay is healthy', () async {
    final relay = await RelayHarness.start(const TomSecretsRelayConfig());
    addTearDown(relay.stop);
    final err = StringBuffer();
    expect(
      await tomSecretsRelayHealthCheck(relay.http('/health'), err: err),
      0,
    );
    expect(err.toString(), isEmpty);
  });

  test('an answer other than 200 is unhealthy, said with the status', () async {
    final relay = await RelayHarness.start(const TomSecretsRelayConfig());
    addTearDown(relay.stop);
    final err = StringBuffer();
    expect(await tomSecretsRelayHealthCheck(relay.http('/nope'), err: err), 1);
    expect(err.toString(), contains('answered 404'));
  });

  test('no relay listening is unhealthy, said', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final err = StringBuffer();
    expect(
      await tomSecretsRelayHealthCheck(
        Uri.parse('http://127.0.0.1:$port/health'),
        timeout: const Duration(seconds: 2),
        err: err,
      ),
      1,
    );
    expect(err.toString(), contains('relay health:'));
  });

  group('readiness', () {
    test('a relay with the store is ready: the framework\'s checks and its '
        'own', () async {
      final relay = await RelayHarness.start(const TomSecretsRelayConfig());
      addTearDown(relay.stop);
      final r = await relay.send('GET', '/ready');
      final body = String.fromCharCodes(r.body);
      expect(r.status, 200, reason: body);
      expect(body, startsWith('ready'));
      expect(body, contains('datasource tsm_store'));
      expect(body, contains('storage ${relay.storage.path}'));
      expect(body, contains('backup'));
    });

    test('a relay without the store checks its own datasource', () async {
      final relay = await RelayHarness.start(
        const TomSecretsRelayConfig(),
        store: const TomSecretsStoreConfig(enabled: false),
      );
      addTearDown(relay.stop);
      final body = String.fromCharCodes(
        (await relay.send('GET', '/ready')).body,
      );
      expect(body, contains('datasource tsm_relay'));
      expect(body, isNot(contains('tsm_store')));
    });

    test(
      'storage that takes no file is not ready; /health stays alive',
      () async {
        final relay = await RelayHarness.start(const TomSecretsRelayConfig());
        addTearDown(() async {
          await Process.run('chmod', ['700', relay.storage.path]);
          await relay.stop();
        });
        await Process.run('chmod', ['500', relay.storage.path]);
        final r = await relay.send('GET', '/ready');
        expect(r.status, 503);
        expect(String.fromCharCodes(r.body), contains('not writable'));
        expect((await relay.send('GET', '/health')).status, 200);
      },
      skip: Platform.isWindows ? 'POSIX permissions' : null,
    );

    test('a datasource that does not answer is not ready', () async {
      final relay = await RelayHarness.start(const TomSecretsRelayConfig());
      addTearDown(relay.stop);
      await relay.app.state.store!.tenancy.database.datasource.close();
      final r = await relay.send('GET', '/ready');
      expect(r.status, 503);
      expect(String.fromCharCodes(r.body), contains('datasource tsm_store'));
    });
  });

  group('metrics', () {
    test('off by default: /metrics is no route', () async {
      final relay = await RelayHarness.start(const TomSecretsRelayConfig());
      addTearDown(relay.stop);
      expect((await relay.send('GET', '/metrics')).status, 404);
    });

    test(
      'metricsEndpoint serves the framework\'s metrics with its token',
      () async {
        final relay = await RelayHarness.start(
          const TomSecretsRelayConfig(),
          configure: (c) => c
            ..metricsEndpoint = true
            ..metricsToken = 'demo-metrics-token',
        );
        addTearDown(relay.stop);
        await relay.send('POST', '/v1/pair');
        expect((await relay.send('GET', '/metrics')).status, 401);
        final r = await relay.send(
          'GET',
          '/metrics',
          headers: {'authorization': 'Bearer demo-metrics-token'},
        );
        expect(r.status, 200);
        expect(
          String.fromCharCodes(r.body),
          contains('tom_http_server_requests'),
        );
      },
    );
  });
}
