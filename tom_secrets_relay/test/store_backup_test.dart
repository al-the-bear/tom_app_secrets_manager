// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's backup export (protocol.md 6.25, B1): written by
/// `owner.backup.run` with the writes held back for the snapshot, laid out
/// as the protocol's vector says, every file's hash in the manifest, no
/// secret in it (keys, tokens); listed by `owner.backups` and shown by
/// `/ready`; put back by `restore` into a new server holding the old keys,
/// which then serves the same vaults, versions and head log; an export of
/// another identity, a store with clients and a changed file refused.
/// Demo data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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

/// A demo token the secret store holds, never in an export.
const _demoToken = 'github_pat_demo_0000000000000000000000000000000000';

void main() {
  late RelayHarness relay;
  var running = false;
  late StoreHarness store;
  late StoreDevice admin;
  final temps = <Directory>[];

  Directory temp() {
    final d = Directory.systemTemp.createTempSync('tsm_backup_test');
    temps.add(d);
    return d;
  }

  setUp(() async {
    relay = await RelayHarness.start(_relay);
    running = true;
    store = await StoreHarness.of(relay);
    admin = await StoreDevice.make('mbp', 1);
    await store.ownerRequest({
      'op': 'owner.client.create',
      'client': 'acme',
      'name': 'Acme Demo',
      'policy': {
        'maxRealms': 3,
        'storageKinds': ['local'],
      },
      'admin': {
        'device': admin.name,
        'approverKey': admin.key.publicKey.toJson(),
      },
    });
    for (final vault in ['p.kdbx', 'team/shared.kdbx']) {
      await store.adminRequest(admin, 'acme', {
        if (vault == 'p.kdbx') ...{
          'op': 'store.realm.create',
          'realm': 'main',
          'storage': 'local',
        } else ...{
          'op': 'store.realm.create',
          'realm': 'team',
          'storage': 'local',
        },
        'devices': await store.deviceList(
          admin,
          'acme',
          vault == 'p.kdbx' ? 'main' : 'team',
          vault,
          [admin.entry('write', role: 'approver')],
        ),
      });
    }
    final s = await store.session(admin, 'acme', 'main');
    await store.write(admin, s, 'acme', 'main', 'p.kdbx', 1, [1, 1, 1]);
    await store.write(admin, s, 'acme', 'main', 'p.kdbx', 2, [
      2,
      2,
      2,
      2,
    ], previousBlob: tomSecretsBlobId([1, 1, 1]));
    final t = await store.session(admin, 'acme', 'team');
    await store.write(admin, t, 'acme', 'team', 'team/shared.kdbx', 1, [7]);
    // A token in the secret store: never part of an export.
    await relay.app.state.store!.secrets.write(
      'github-token/acme/elsewhere',
      _demoToken,
    );
  });

  /// Stops the first server, its storage kept (one store per process).
  Future<void> stopFirst() async {
    if (!running) return;
    running = false;
    await relay.stop(keepStorage: true);
    temps.add(relay.storage);
  }

  tearDown(() async {
    if (running) await relay.stop();
    running = false;
    for (final d in temps) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    temps.clear();
  });

  Future<Map<String, Object?>> backup() =>
      store.ownerRequest({'op': 'owner.backup.run'});

  test('an export: the vector\'s layout, manifest first, every hash, no '
      'secret; listed and shown by /ready', () async {
    final info = await backup();
    expect(info['op'], 'owner.backupInfo', reason: '$info');
    expect(info['sealed'], isFalse);
    final folder = p.join(relay.storage.path, 'backups');
    final file = File(p.join(folder, '${info['file']}'));
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), info['size']);
    if (!Platform.isWindows) {
      expect(file.statSync().modeString(), 'rw-r-----');
      expect(Directory(folder).statSync().modeString(), 'rwxr-x---');
    }

    final archive = TarDecoder().decodeBytes(file.readAsBytesSync());
    expect(archive.files.first.name, 'manifest.json');
    final names = [for (final f in archive.files) f.name];
    expect(
      names,
      containsAll([
        'server/identity.pub',
        'server/owner.json',
        'clients/acme/client.json',
        'clients/acme/realms/main/realm.json',
        'clients/acme/realms/main/lists/p.kdbx.json',
        'clients/acme/realms/main/heads/p.kdbx.json',
        'clients/acme/realms/main/blobs/${tomSecretsBlobId([1, 1, 1])}',
        'clients/acme/realms/main/blobs/${tomSecretsBlobId([2, 2, 2, 2])}',
        'clients/acme/realms/main/log/leaves.json',
        'clients/acme/realms/team/heads/team/shared.kdbx.json',
        'clients/acme/realms/team/lists/team/shared.kdbx.json',
      ]),
    );
    // Every member is in the manifest with its hash; read back, it holds.
    final unpacked = temp();
    for (final f in archive.files) {
      File(p.join(unpacked.path, f.name))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(f.readBytes()!);
    }
    final export = await TomSecretsBackupExport.read(unpacked.path);
    expect(export.server, store.server);
    expect(export.files.length, archive.files.length - 1);
    expect(export.clients.single.id, 'acme');

    // No secret: no key file's secret half, no token, no session key.
    for (final f in archive.files) {
      final text = latin1.decode(f.readBytes()!);
      expect(text, isNot(contains(_demoToken)), reason: f.name);
      expect(text, isNot(contains('secretKey')), reason: f.name);
    }
    expect(names.where((n) => n.contains('keys/')), isEmpty);

    final list = await store.ownerRequest({'op': 'owner.backups'});
    expect(
      (list['backups']! as List).single,
      containsPair('file', info['file']),
    );
    final ready = String.fromCharCodes(
      (await relay.send('GET', '/ready')).body,
    );
    expect(ready, contains('last ${info['created']}'));
  });

  test('the snapshot holds writes back; a write waiting meanwhile lands '
      'after it', () async {
    final service = relay.app.state.store!;
    final s = await store.session(admin, 'acme', 'main');
    late Future<Object?> writing;
    var landed = false;
    await service.withWritesPaused(() async {
      writing = store
          .write(admin, s, 'acme', 'main', 'p.kdbx', 3, [
            3,
          ], previousBlob: tomSecretsBlobId([2, 2, 2, 2]))
          .then((w) {
            landed = true;
            return w.answer;
          });
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(landed, isFalse, reason: 'the write waits for the snapshot');
    });
    final answer = await writing;
    expect((answer! as Map)['op'], 'store.written');
  });

  test('restore: a new server holding the old keys serves the same vaults, '
      'versions and head log', () async {
    final info = await backup();
    final tar = File(p.join(relay.storage.path, 'backups', '${info['file']}'));
    final oldHead = await store.op(await store.session(admin, 'acme', 'main'), {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    final keys = p.join(relay.storage.path, 'store', 'keys');
    await stopFirst();

    // The new server's storage: the old keys put back, nothing else.
    final fresh = temp();
    final freshKeys = Directory(p.join(fresh.path, 'store', 'keys'))
      ..createSync(recursive: true);
    for (final f in Directory(keys).listSync().whereType<File>()) {
      f.copySync(p.join(freshKeys.path, p.basename(f.path)));
    }
    // Restored from the folder the backup repository holds (unpacked).
    final unpacked = temp();
    for (final f in TarDecoder().decodeBytes(tar.readAsBytesSync()).files) {
      File(p.join(unpacked.path, f.name))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(f.readBytes()!);
    }
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await tomSecretsOwnerCommand(
      ['restore', unpacked.path],
      _configuration(fresh),
      out: out,
      err: err,
    );
    expect(code, 0, reason: '$err');
    expect('$out', contains('1 client(s), 2 realm(s), 2 vault(s)'));

    // Into a store that holds clients: refused.
    final again = StringBuffer();
    expect(
      await tomSecretsOwnerCommand(
        ['restore', tar.path],
        _configuration(fresh),
        out: StringBuffer(),
        err: again,
      ),
      65,
    );
    expect('$again', contains('holds clients already'));

    final restored = await RelayHarness.start(_relay, storage: fresh);
    addTearDown(restored.stop);
    final other = await StoreHarness.of(restored);
    expect(other.server, store.server, reason: 'the same identity key');
    final s = await other.session(admin, 'acme', 'main');
    final head = await other.op(s, {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    expect(head['heads'], oldHead['heads']);
    expect(
      (head['sth']! as Map)['size'],
      (oldHead['sth']! as Map)['size'],
      reason: 'the head log restored',
    );
    final blob = await restored.send(
      'GET',
      '/v1/store/blobs/acme/main/${tomSecretsBlobId([2, 2, 2, 2])}',
      headers: {'authorization': 'Tsm $s'},
    );
    expect(blob.status, 200);
    expect(blob.body, [2, 2, 2, 2]);
    // The next version is written over the restored head.
    final w = await other.write(admin, s, 'acme', 'main', 'p.kdbx', 3, [
      3,
    ], previousBlob: tomSecretsBlobId([2, 2, 2, 2]));
    expect(w.answer['op'], 'store.written');
  });

  test('restore refuses a server without the old keys, another identity, '
      'and a changed file', () async {
    final info = await backup();
    final tar = File(p.join(relay.storage.path, 'backups', '${info['file']}'));
    await stopFirst();

    // No keys put back.
    final bare = temp();
    final err = StringBuffer();
    expect(
      await tomSecretsOwnerCommand(
        ['restore', tar.path],
        _configuration(bare),
        out: StringBuffer(),
        err: err,
      ),
      78,
    );
    expect('$err', contains('put the old server\'s keys/ there first'));

    // Another server's keys.
    final other = await RelayHarness.start(_relay);
    final otherDir = other.storage;
    await other.stop(keepStorage: true);
    temps.add(otherDir);
    final err2 = StringBuffer();
    expect(
      await tomSecretsOwnerCommand(
        ['restore', tar.path],
        _configuration(otherDir),
        out: StringBuffer(),
        err: err2,
      ),
      65,
    );
    expect('$err2', contains('identity key'));

    // A file changed after the export was made.
    final unpacked = temp();
    for (final f in TarDecoder().decodeBytes(tar.readAsBytesSync()).files) {
      File(p.join(unpacked.path, f.name))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(f.readBytes()!);
    }
    File(
      p.join(unpacked.path, 'clients/acme/realms/main/heads/p.kdbx.json'),
    ).writeAsStringSync('{}');
    await expectLater(
      TomSecretsBackupExport.read(unpacked.path),
      throwsA(
        isA<TomSecretsBackupException>().having(
          (e) => e.message,
          'message',
          contains('changed'),
        ),
      ),
    );
  });

  test(
    'names outside A-Z a-z 0-9 . _ ~ - are written as %XX and read back',
    () {
      expect(tomSecretsBackupPath('team/a b*.kdbx'), 'team/a%20b%2A.kdbx');
      expect(tomSecretsBackupName('team/a%20b%2A.kdbx'), 'team/a b*.kdbx');
      expect(tomSecretsBackupPath('..'), '%2E%2E');
      expect(
        tomSecretsBackupCreatedOf(
          tomSecretsBackupFileName(DateTime.utc(2026, 12, 21, 9, 5, 7)),
        ),
        DateTime.utc(2026, 12, 21, 9, 5, 7),
      );
      expect(tomSecretsBackupCreatedOf('other.tar'), isNull);
    },
  );
}

/// A configuration of a stopped server whose storage is [storage] (the
/// owner command line's `restore` reads it).
TomSecretsRelayServerConfiguration _configuration(Directory storage) {
  RelayHarness.initialise();
  final configuration = TomSecretsRelayServerConfiguration([
    'port=1',
    'host=127.0.0.1',
  ]);
  return configuration
    ..port = 1
    ..host = '127.0.0.1'
    ..relaySettings = _relay.withStorage(storage.path)
    ..storeSettings = const TomSecretsStoreConfig(enabled: true);
}
