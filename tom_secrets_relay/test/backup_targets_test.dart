// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Backups sealed and sent (protocol.md 6.25): the sealed export's
/// header against the protocol's vectors; an export sealed to the owner's
/// backup key that names no client to whoever holds the file and opens
/// with that key alone; round trips, plain and sealed, through every
/// target — a folder (`path:`), a bare git repository on disk and a git
/// remote over smart HTTP (`git:`, a server in memory), and MinIO
/// (`object:`, when `buildkit -p tom_secrets_build :pipeline ci -- :object` names one in
/// `TSM_MINIO_ENDPOINT`) — each restored into a new server that holds the
/// old keys; and the command line's `backup keygen`, `backup --to
/// --seal-to` and `restore --identity`. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_git/testing.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

final Map<String, String> _env = Platform.environment;
final String? _minio = _env['TSM_MINIO_ENDPOINT'];

/// The object storage backups go to (MinIO in `buildkit :pipeline ci -- :object`).
final TomSecretsObjectStorageConfig? _backupObject = _minio == null
    ? null
    : TomSecretsObjectStorageConfig(endpoint: Uri.parse(_minio!), bucket: '');

Uint8List _hex(String h) => Uint8List.fromList([
  for (var i = 0; i < h.length; i += 2)
    int.parse(h.substring(i, i + 2), radix: 16),
]);

void main() {
  group('the sealed header (the protocol\'s vectors)', () {
    final vectors =
        jsonDecode(File('test/fixtures/backup_vectors.json').readAsStringSync())
            as Map<String, Object?>;

    test('the header reads as the vector says', () {
      final header = _hex(vectors['headerHex']! as String);
      final parsed = vectors['parsed']! as Map<String, Object?>;
      final sealed = Uint8List.fromList([
        ...header,
        ...utf8.encode('age-encryption.org/v1\n'),
      ]);
      final h = tomSecretsParseBackupHeader(sealed);
      expect(tomSecretsBackupTime(h.created), parsed['created']);
      expect(h.id, parsed['id']);
      expect(h.headerHash, parsed['headerHash']);
      expect(h.ageOffset, parsed['ageOffset']);
      expect(
        tomSecretsBackupHeaderLine(h.created, base64Url.decode('${h.id}==')),
        header,
        reason: 'written canonically',
      );
    });

    for (final v in (vectors['invalid']! as List).cast<Map>()) {
      test('refused: ${v['why']}', () {
        expect(
          () => tomSecretsParseBackupHeader(_hex('${v['hex']}')),
          throwsA(isA<TomSecretsBackupException>()),
        );
      });
    }
  });

  group('backups through every target', () {
    late RelayHarness relay;
    var running = false;
    late StoreHarness store;
    late StoreDevice admin;
    late TomSecretsMemberKey backupKey;
    late TomSecretsMemberKey otherKey;
    final temps = <Directory>[];

    Directory temp() {
      final d = Directory.systemTemp.createTempSync('tsm_backup_targets');
      temps.add(d);
      return d;
    }

    setUpAll(() async {
      backupKey = await TomSecretsMemberKey.generate();
      otherKey = await TomSecretsMemberKey.generate();
    });
    tearDownAll(() {
      backupKey.dispose();
      otherKey.dispose();
    });

    setUp(() async {
      relay = await RelayHarness.start(
        _relay,
        store: TomSecretsStoreConfig(
          enabled: true,
          backupObject: _backupObject,
        ),
      );
      running = true;
      store = await StoreHarness.of(relay);
      admin = await StoreDevice.make('mbp', 1);
      await store.ownerRequest({
        'op': 'owner.client.create',
        'client': 'acme',
        'name': 'Acme Demo',
        'policy': {
          'maxRealms': 2,
          'storageKinds': ['local'],
        },
        'admin': {
          'device': admin.name,
          'approverKey': admin.key.publicKey.toJson(),
        },
      });
      await store.adminRequest(admin, 'acme', {
        'op': 'store.realm.create',
        'realm': 'main',
        'storage': 'local',
        'devices': await store.deviceList(admin, 'acme', 'main', 'p.kdbx', [
          admin.entry('write', role: 'approver'),
        ]),
      });
      final s = await store.session(admin, 'acme', 'main');
      await store.write(admin, s, 'acme', 'main', 'p.kdbx', 1, [5, 5, 5]);
      if (_minio != null) {
        final secrets = relay.app.state.store!.secrets;
        await secrets.write(
          tomSecretsBackupAccessKeyHandle,
          _env['TSM_MINIO_ACCESS_KEY']!,
        );
        await secrets.write(
          tomSecretsBackupSecretKeyHandle,
          _env['TSM_MINIO_SECRET_KEY']!,
        );
      }
    });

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

    Future<Map<String, Object?>> backup(
      List<String> targets, {
      bool sealed = false,
    }) async {
      final r = await store.ownerRequest({
        'op': 'owner.backup.run',
        'targets': targets,
        if (sealed) 'sealed': true,
        if (sealed) 'recipients': [backupKey.recipient.encoded],
      });
      expect(r['op'], 'owner.backupInfo', reason: '$r');
      return r;
    }

    Future<TomSecretsBackupExport> readBack(
      String source, {
      bool sealed = false,
    }) => tomSecretsReadBackupFrom(
      source,
      TomSecretsBackupTargetContext(
        object: _backupObject,
        environment: {
          'TSM_BACKUP_ACCESS_KEY_ID': ?_env['TSM_MINIO_ACCESS_KEY'],
          'TSM_BACKUP_SECRET_ACCESS_KEY': ?_env['TSM_MINIO_SECRET_KEY'],
        },
        client: relay.app.state.store!.backupHttpClient,
      ),
      identities: sealed
          ? [TomSecretsAgeHybridIdentity(backupKey)]
          : const <TomSecretsAgeIdentity>[],
    );

    void expectAcme(TomSecretsBackupExport export) {
      expect(export.server, store.server);
      expect([for (final c in export.clients) c.id], ['acme']);
      expect(export.vaultsOf('acme', 'main').single.index.vault, 'p.kdbx');
    }

    test('a sealed export names no client and opens with the backup key '
        'alone', () async {
      final info = await backup(const [], sealed: true);
      expect(info['sealed'], isTrue);
      expect('${info['file']}', endsWith('.tsm-backup'));
      final file = File(
        p.join(relay.storage.path, 'backups', '${info['file']}'),
      );
      final bytes = file.readAsBytesSync();
      final text = latin1.decode(bytes);
      for (final name in ['acme', 'Acme Demo', 'p.kdbx', store.server]) {
        expect(text, isNot(contains(name)), reason: 'the file names $name');
      }
      await expectLater(
        TomSecretsBackupExport.read(file.path),
        throwsA(
          isA<TomSecretsBackupException>().having(
            (e) => e.message,
            'message',
            contains('sealed'),
          ),
        ),
      );
      await expectLater(
        TomSecretsBackupExport.read(
          file.path,
          identities: [TomSecretsAgeHybridIdentity(otherKey)],
        ),
        throwsA(
          isA<TomSecretsBackupException>().having(
            (e) => e.message,
            'message',
            contains('no backup identity'),
          ),
        ),
      );
      expectAcme(
        await TomSecretsBackupExport.read(
          file.path,
          identities: [TomSecretsAgeHybridIdentity(backupKey)],
        ),
      );
      final listed = await store.ownerRequest({'op': 'owner.backups'});
      expect((listed['backups']! as List).single, containsPair('sealed', true));
    });

    test('path: plain and sealed round trips', () async {
      final dir = temp();
      final plain = await backup(['path:${dir.path}']);
      expectAcme(await readBack(p.join(dir.path, '${plain['file']}')));
      final sealed = await backup(['path:${dir.path}'], sealed: true);
      expectAcme(
        await readBack(p.join(dir.path, '${sealed['file']}'), sealed: true),
      );
    });

    test('git: a bare repository on disk, plain then sealed, each a '
        'commit replacing the export before', () async {
      final repo = p.join(temp().path, 'backup.git');
      await backup(['git:$repo']);
      expect(File(p.join(repo, 'HEAD')).existsSync(), isTrue);
      expectAcme(await readBack('git:$repo'));
      await backup(['git:$repo'], sealed: true);
      expectAcme(await readBack('git:$repo', sealed: true));
      final log = await Process.run('git', [
        '--git-dir',
        repo,
        'log',
        '--format=%s',
        'main',
      ]);
      if (log.exitCode == 0) {
        expect(
          LineSplitter.split('${log.stdout}').length,
          2,
          reason: 'two backups, two commits',
        );
        final tree = await Process.run('git', [
          '--git-dir',
          repo,
          'ls-tree',
          '--name-only',
          'main',
        ]);
        expect(LineSplitter.split('${tree.stdout}').toSet(), {
          'current.tsm-backup',
          'last-backup.json',
        }, reason: 'the sealed export replaced the plain one');
      }
    });

    test('git: a remote over smart HTTP (a server in memory)', () async {
      final remote = GitMemoryServer(requiredPassword: 'demo-git-token');
      relay.app.state.store!.backupHttpClient = remote.client;
      await relay.app.state.store!.secrets.write(
        tomSecretsBackupGitTokenHandle,
        'demo-git-token',
      );
      await backup(['git:${remote.url}']);
      final plain = await tomSecretsReadBackupFrom(
        'git:${remote.url}',
        TomSecretsBackupTargetContext(
          environment: const {'TSM_BACKUP_GIT_TOKEN': 'demo-git-token'},
          client: remote.client,
        ),
      );
      expectAcme(plain);
      await backup(['git:${remote.url}'], sealed: true);
      expectAcme(
        await tomSecretsReadBackupFrom(
          'git:${remote.url}',
          TomSecretsBackupTargetContext(
            environment: const {'TSM_BACKUP_GIT_TOKEN': 'demo-git-token'},
            client: remote.client,
          ),
          identities: [TomSecretsAgeHybridIdentity(backupKey)],
        ),
      );
    });

    test(
      'object: MinIO, plain and sealed',
      () async {
        final prefix = 'backups/${DateTime.now().microsecondsSinceEpoch}';
        await backup(['object:tsm-ci/$prefix']);
        expectAcme(await readBack('object:tsm-ci/$prefix'));
        final sealed = await backup(['object:tsm-ci/$prefix'], sealed: true);
        expectAcme(await readBack('object:tsm-ci/$prefix', sealed: true));
        expectAcme(
          await readBack(
            'object:tsm-ci/$prefix/${sealed['file']}',
            sealed: true,
          ),
        );
      },
      skip: _minio == null
          ? 'TSM_MINIO_ENDPOINT is not set (buildkit -p tom_secrets_build :pipeline ci -- :object)'
          : null,
    );

    test('a target refused before the snapshot', () async {
      final r = await store.ownerRequest({
        'op': 'owner.backup.run',
        'targets': ['ftp:somewhere'],
      });
      expect(r['kind'], 'malformed', reason: '$r');
      final sealed = await store.ownerRequest({
        'op': 'owner.backup.run',
        'sealed': true,
      });
      expect(sealed['kind'], 'malformed', reason: '$sealed');
      expect(
        (sealed['details']! as Map)['reason'],
        'recipients',
        reason: 'no store.backupRecipients and none in the request',
      );
    });

    test('the command line: backup keygen, backup --to --seal-to, restore '
        '--identity from git into a new server', () async {
      final dir = temp();
      final identity = p.join(dir.path, 'backup-identity.txt');
      final out = StringBuffer();
      expect(
        await tomSecretsOwnerCommand(
          ['backup', 'keygen', identity],
          _configuration(relay.storage, port: relay.port),
          out: out,
          err: StringBuffer(),
        ),
        0,
      );
      final recipient = RegExp(
        r'recipient +(age1pq1\S+)',
      ).firstMatch('$out')!.group(1)!;
      final recipients = File(p.join(dir.path, 'recipients.txt'))
        ..writeAsStringSync('# the owner\'s backup key\n$recipient\n');
      final repo = p.join(dir.path, 'cli.git');
      final err = StringBuffer();
      expect(
        await tomSecretsOwnerCommand(
          ['backup', '--to', 'git:$repo', '--seal-to', recipients.path],
          _configuration(relay.storage, port: relay.port),
          out: StringBuffer(),
          err: err,
        ),
        0,
        reason: '$err',
      );
      final keys = p.join(relay.storage.path, 'store', 'keys');
      await stopFirst();

      final fresh = temp();
      final freshKeys = Directory(p.join(fresh.path, 'store', 'keys'))
        ..createSync(recursive: true);
      for (final f in Directory(keys).listSync().whereType<File>()) {
        f.copySync(p.join(freshKeys.path, p.basename(f.path)));
      }
      final noKey = StringBuffer();
      expect(
        await tomSecretsOwnerCommand(
          ['restore', 'git:$repo'],
          _configuration(fresh),
          out: StringBuffer(),
          err: noKey,
        ),
        65,
      );
      expect('$noKey', contains('sealed'));
      final restored = StringBuffer();
      final restoreErr = StringBuffer();
      expect(
        await tomSecretsOwnerCommand(
          ['restore', 'git:$repo', '--identity', identity],
          _configuration(fresh),
          out: restored,
          err: restoreErr,
        ),
        0,
        reason: '$restoreErr',
      );
      expect('$restored', contains('1 client(s), 1 realm(s), 1 vault(s)'));
    });
  });
}

/// A configuration of the server whose storage is [storage] on [port] (a
/// stopped one's for `restore`).
TomSecretsRelayServerConfiguration _configuration(
  Directory storage, {
  int port = 1,
}) {
  RelayHarness.initialise();
  final configuration = TomSecretsRelayServerConfiguration([
    'port=$port',
    'host=127.0.0.1',
  ]);
  return configuration
    ..port = port
    ..host = '127.0.0.1'
    ..relaySettings = _relay.withStorage(storage.path)
    ..storeSettings = const TomSecretsStoreConfig(enabled: true);
}
