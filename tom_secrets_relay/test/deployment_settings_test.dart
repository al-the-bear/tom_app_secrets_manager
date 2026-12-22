// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** What the deployment kits rely on: the key files in a folder of
/// their own (`storage.keysDirectory`), which several instances of one
/// store take read-only from a Kubernetes Secret; and a backup folder the
/// operator made (a volume's root) written into without changing its mode.
/// Demo data only.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

void main() {
  final temps = <Directory>[];
  Directory temp() {
    final d = Directory.systemTemp.createTempSync('tsm_deploy_settings');
    temps.add(d);
    return d;
  }

  tearDown(() {
    for (final d in temps) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    temps.clear();
  });

  test('storage.keysDirectory: the keys made there; a second instance takes '
      'them from a read-only folder and has the same identity', () async {
    final keys = p.join(temp().path, 'keys');
    final first = await RelayHarness.start(
      _relay,
      store: TomSecretsStoreConfig(enabled: true, keysDirectory: keys),
    );
    final identity = (await StoreHarness.of(first, keys: keys)).server;
    // The link key is made at its first use: once, before the keys are
    // copied into the Secret.
    final linkKey = await first.send('GET', '/v1/server-key');
    expect(linkKey.status, 200);
    final linkFile = File(p.join(keys, 'server-link-key.json'));
    final linkBytes = linkFile.readAsBytesSync();
    await first.stop();
    expect(File(p.join(keys, 'server-identity.json')).existsSync(), isTrue);
    expect(
      Directory(p.join(first.storage.path, 'store', 'keys')).existsSync(),
      isFalse,
      reason: 'nothing in the store directory\'s own keys folder',
    );

    if (!Platform.isWindows) {
      await Process.run('chmod', ['-R', 'a-w', keys]);
      addTearDown(() => Process.run('chmod', ['-R', 'u+w', keys]));
    }
    final second = await RelayHarness.start(
      _relay,
      store: TomSecretsStoreConfig(enabled: true, keysDirectory: keys),
    );
    addTearDown(second.stop);
    expect((await StoreHarness.of(second, keys: keys)).server, identity);
    final again = await second.send('GET', '/v1/server-key');
    expect(again.status, 200);
    expect(
      linkFile.readAsBytesSync(),
      linkBytes,
      reason: 'the same link key, not made again',
    );
  });

  test('owner show prepares the whole key set (identity, owner, link key) '
      'in storage.keysDirectory before any start', () async {
    final keys = p.join(temp().path, 'keys');
    RelayHarness.initialise();
    final configuration = TomSecretsRelayServerConfiguration(['port=1'])
      ..port = 1
      ..relaySettings = _relay.withStorage(temp().path)
      ..storeSettings = TomSecretsStoreConfig(
        enabled: true,
        keysDirectory: keys,
      );
    final out = StringBuffer();
    final err = StringBuffer();
    expect(
      await tomSecretsOwnerCommand(
        ['owner', 'show'],
        configuration,
        out: out,
        err: err,
      ),
      0,
      reason: '$err',
    );
    expect('$out', contains('link key'));
    for (final f in [
      'server-identity.json',
      'owner-key.json',
      'server-link-key.json',
    ]) {
      expect(File(p.join(keys, f)).existsSync(), isTrue, reason: f);
    }
  });

  test('a backup folder the operator made keeps its mode', () async {
    final backups = Directory(p.join(temp().path, 'volume'))..createSync();
    if (!Platform.isWindows) {
      await Process.run('chmod', ['755', backups.path]);
    }
    final relay = await RelayHarness.start(
      _relay,
      store: TomSecretsStoreConfig(
        enabled: true,
        backupDirectory: backups.path,
      ),
    );
    addTearDown(relay.stop);
    final store = await StoreHarness.of(relay);
    final info = await store.ownerRequest({'op': 'owner.backup.run'});
    expect(info['op'], 'owner.backupInfo', reason: '$info');
    expect(File(p.join(backups.path, '${info['file']}')).existsSync(), isTrue);
    if (!Platform.isWindows) {
      expect(backups.statSync().modeString(), 'rwxr-xr-x');
    }
  });
}
