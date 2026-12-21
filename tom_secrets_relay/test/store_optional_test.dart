// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store is optional (`store.enabled`, default false): without
/// it the server is the relay alone — pairing answers, every store path
/// answers 404 `unsupported`, and no key, database or store folder is made;
/// with it the identity and owner keys are made at the first start and the
/// store answers.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

void main() {
  test('a configuration without a store section keeps no store; '
      'store.enabled: true turns it on', () {
    expect(TomSecretsStoreConfig.fromMaps().enabled, isFalse);
    expect(const TomSecretsStoreConfig().enabled, isFalse);
    expect(
      TomSecretsStoreConfig.fromMaps(store: {'enabled': true}).enabled,
      isTrue,
    );
    expect(
      TomSecretsStoreConfig.fromMaps(store: {'enabled': 'false'}).enabled,
      isFalse,
    );
  });

  test('without the store: the relay alone, every store path 404, no keys '
      'made', () async {
    final relay = await RelayHarness.start(
      const TomSecretsRelayConfig(),
      store: const TomSecretsStoreConfig(),
    );
    addTearDown(relay.stop);
    expect(relay.app.state.store, isNull);

    // The relay: a pairing nameplate is handed out.
    final pair = await relay.send('POST', '/v1/pair');
    expect(pair.status, 200, reason: String.fromCharCodes(pair.body));

    for (final (method, path) in const [
      ('GET', '/v1/identity'),
      ('GET', '/v1/store/challenge'),
      ('POST', '/v1/store/session'),
      ('POST', '/v1/store/ops'),
      ('GET', '/v1/store/blobs/acme/main/abc'),
      ('POST', '/v1/owner'),
      ('GET', '/v1/server-key'),
    ]) {
      final r = await relay.send(
        method,
        path,
        body: method == 'GET' ? null : [123, 125],
      );
      expect(r.status, 404, reason: '$method $path');
    }
    final identity = RelayHarness.json(
      (await relay.send('GET', '/v1/identity')).body,
    );
    expect(identity, containsPair('kind', 'unsupported'));
    expect((identity! as Map)['details'], containsPair('reason', 'store'));

    expect(
      Directory(p.join(relay.storage.path, 'store')).existsSync(),
      isFalse,
      reason: 'no store folder, no keys, no database',
    );
  });

  test('with the store: its keys made at the first start, the identity '
      'answered', () async {
    final relay = await RelayHarness.start(
      const TomSecretsRelayConfig(),
      store: const TomSecretsStoreConfig(enabled: true),
    );
    addTearDown(relay.stop);
    expect(relay.app.state.store, isNotNull);
    final r = await relay.send('GET', '/v1/identity');
    expect(r.status, 200);
    expect(RelayHarness.json(r.body), contains('fingerprint'));
    expect(
      File(
        p.join(relay.storage.path, 'store', 'keys', tomSecretsOwnerKeyFile),
      ).existsSync(),
      isTrue,
    );
    expect((await relay.send('POST', '/v1/pair')).status, 200);
  });
}
