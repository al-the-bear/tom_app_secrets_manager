// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's database (protocol.md 6.24): the generated migration
/// trees are current; the tenancy (clients as tenants of `TomTenancy`'s
/// registry, realms, device lists and invitations as tenant rows) is
/// written and read back, suspended, removed and purged; nonces are single
/// use; the secret store keeps its entries there; `tenancy.json` and
/// `secrets.json` of an older server are taken in once and kept as
/// `*.migrated`. On SQLite, and on PostgreSQL when TSM_POSTGRES_HOST names
/// one (`buildkit -p tom_secrets_build :pipeline ci -- :object`). Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_core_server/tom_core_server.dart' show TomTenantStatus;
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';
import 'store_database_support.dart';

final _created = DateTime.utc(2026, 12, 1, 9, 30, 15, 123, 456);

TomSecretsClientRecord _client(String id) => TomSecretsClientRecord(
  id: id,
  name: 'Demo $id',
  policy: const TomSecretsClientPolicy(
    maxRealms: 2,
    storageKinds: {TomSecretsStorageKind.local},
  ),
  admins: {
    'version': '1',
    'admins': ['demo-admin'],
  },
  created: _created,
);

TomSecretsRealmRecord _realm(String client, String id) => TomSecretsRealmRecord(
  client: client,
  id: id,
  storage: TomSecretsStorageKind.local,
  created: _created,
  deviceLists: {
    'primary.kdbx': {'version': '3', 'devices': <Object?>[]},
  },
);

TomSecretsInvitationRecord _invitation(String id, String client) =>
    TomSecretsInvitationRecord(
      id: id,
      client: client,
      created: _created,
      expires: _created.add(const Duration(days: 7)),
      note: 'demo',
    );

/// The SHA-256 of [bytes], lower-case hex.
String sha256hex(List<int> bytes) => crypto.sha256.convert(bytes).toString();

void main() {
  setUpAll(RelayHarness.initialise);

  test('the generated migration trees are those of migrations/', () {
    final files = tomSecretsGeneratedMigrationFiles(Directory.current.path);
    expect(files, isNotEmpty);
    for (final MapEntry(key: path, value: content) in files.entries) {
      final file = File(
        p.joinAll([Directory.current.path, ...path.split('/')]),
      );
      expect(
        file.existsSync() && file.readAsStringSync() == content,
        isTrue,
        reason:
            '$path is not current: run dart run tool/generate_migrations.dart',
      );
    }
  });

  test('the client id is the tenant id\'s digest, the same every time', () {
    final id = tomSecretsTenantIdOf('Acme-Corp.example');
    expect(id, matches(RegExp(r'^t[a-z2-7]{26}$')));
    expect(tomSecretsTenantIdOf('Acme-Corp.example'), id);
    expect(tomSecretsTenantIdOf('acme'), isNot(id));
  });

  group('on ${testsOnPostgres ? 'PostgreSQL' : 'SQLite'}', () {
    late Directory dir;
    late Map<String, dynamic> settings;
    TomSecretsStoreDatabase? open;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('tom_secrets_relay_db');
      settings = await testStoreDatabase();
    });

    tearDown(() async {
      await open?.close();
      open = null;
      await dir.delete(recursive: true);
    });

    Future<TomSecretsStoreDatabase> openDatabase() async {
      await open?.close();
      return open = await TomSecretsStoreDatabase.open(settings, dir.path);
    }

    test('the tenancy is written and read back after a restart', () async {
      var tenancy = await TomSecretsTenancy.open(await openDatabase());
      await tenancy.change(() {
        tenancy.clients['acme'] = _client('acme');
        tenancy.clients['bravo'] = _client('bravo');
        tenancy.realms['acme/home'] = _realm('acme', 'home');
        tenancy.invitations['inv1'] = _invitation('inv1', 'acme');
      });
      final version = await tenancy.database.version();
      expect(version, greaterThan(0));
      // Read again from the rows, as a restarted server reads them.
      tenancy = await TomSecretsTenancy.open(await openDatabase());
      expect(tenancy.clients.keys.toSet(), {'acme', 'bravo'});
      final acme = tenancy.clients['acme']!;
      expect(acme.name, 'Demo acme');
      expect(acme.policy.maxRealms, 2);
      expect(acme.admins, {
        'version': '1',
        'admins': ['demo-admin'],
      });
      final home = tenancy.realm('acme', 'home')!;
      expect(home.created, _created);
      expect(home.deviceLists['primary.kdbx']!['version'], '3');
      expect(tenancy.invitations['inv1']!.client, 'acme');
      // The registry holds each client as a tenant of its own.
      final records = {
        for (final r in await tenancy.database.tenancy.registry.all()) r.id: r,
      };
      final tenant = records[tomSecretsTenantIdOf('acme')]!;
      expect(tenant.status, TomTenantStatus.active);
      expect(tenant.attributes['client'], 'acme');
      // A device list removed, a realm moved: its generation is raised.
      await tenancy.change(() {
        home.deviceLists.remove('primary.kdbx');
        tenancy.realms['acme/home'] = home.movedTo(TomSecretsStorageKind.local);
      });
      tenancy = await TomSecretsTenancy.open(await openDatabase());
      expect(tenancy.realm('acme', 'home')!.deviceLists, isEmpty);
      expect(tenancy.realm('acme', 'home')!.generation, 1);
    });

    test('a client is suspended, removed, and purged', () async {
      final tenancy = await TomSecretsTenancy.open(await openDatabase());
      await tenancy.change(() {
        tenancy.clients['acme'] = _client('acme');
        tenancy.clients['bravo'] = _client('bravo');
        tenancy.realms['acme/home'] = _realm('acme', 'home');
        tenancy.realms['bravo/home'] = _realm('bravo', 'home');
      });
      await tenancy.change(
        () => tenancy.clients['acme']!.state = TomSecretsClientState.suspended,
      );
      Future<Map<String, TomTenantStatus>> statuses() async => {
        for (final r in await tenancy.database.tenancy.registry.all())
          r.id: r.status,
      };
      expect(
        (await statuses())[tomSecretsTenantIdOf('acme')],
        TomTenantStatus.suspended,
      );
      // Removed: the record stays, its rows too.
      await tenancy.change(() {
        tenancy.clients.remove('acme');
        tenancy.realms.remove('acme/home');
      });
      expect(
        (await statuses())[tomSecretsTenantIdOf('acme')],
        TomTenantStatus.removed,
      );
      // Purged: the record kept as purged, the rows gone.
      await tenancy.change(() {
        tenancy.clients.remove('bravo');
        tenancy.purgeOnRemove.add('bravo');
      });
      expect(
        (await statuses())[tomSecretsTenantIdOf('bravo')],
        TomTenantStatus.purged,
      );
      final rows = await tenancy.database.read();
      expect(rows.realms.keys, isNot(contains('bravo/home')));
      final again = await TomSecretsTenancy.open(await openDatabase());
      expect(again.clients, isEmpty);
    });

    test('a nonce is taken once until it expired', () async {
      final db = await openDatabase();
      final now = DateTime.now().toUtc();
      final later = now.add(const Duration(minutes: 5));
      expect(await db.useNonce('request:demo', later), isTrue);
      expect(await db.useNonce('request:demo', later), isFalse);
      await db.dropNonces(now);
      expect(await db.useNonce('request:demo', later), isFalse);
      await db.dropNonces(later.add(const Duration(seconds: 1)));
      expect(await db.useNonce('request:demo', later), isTrue);
    });

    test('secrets are kept sealed in the database', () async {
      final db = await openDatabase();
      final keys = await TomSecretsServerKeys.load(p.join(dir.path, 'keys'));
      try {
        final secrets = TomSecretsServerSecretStore.of(keys, db);
        await secrets.write('github-token/acme/home', 'demo-token');
        expect(await secrets.read('github-token/acme/home'), 'demo-token');
        final sealed = await db.secret('github-token/acme/home');
        expect(sealed, isNot(contains('demo-token')));
        await secrets.delete('github-token/acme/home');
        expect(await secrets.read('github-token/acme/home'), isNull);
        // An entry sealed before the store used tom_crypto's AEAD (with
        // package:cryptography's AES-GCM) opens: the format is the same.
        final key = keys.identity.derive(tomSecretsServerStoreInfo);
        final box = await AesGcm.with256bits().encrypt(
          utf8.encode('demo-older-token'),
          secretKey: SecretKey(key),
          aad: utf8.encode('github-token/acme/old'),
        );
        await db.putSecret(
          'github-token/acme/old',
          jsonEncode({
            'nonce': base64.encode(box.nonce),
            'ciphertext': base64.encode(box.cipherText),
            'mac': base64.encode(box.mac.bytes),
          }),
        );
        expect(await secrets.read('github-token/acme/old'), 'demo-older-token');
      } finally {
        keys.dispose();
      }
    });

    test('tenancy.json and secrets.json are taken in once', () async {
      // The files as an older server wrote them.
      final keys = await TomSecretsServerKeys.load(p.join(dir.path, 'keys'));
      try {
        var db = await openDatabase();
        final sealing = TomSecretsServerSecretStore.of(keys, db);
        await sealing.write('github-token/acme/home', 'demo-token');
        final entry = await db.secret('github-token/acme/home');
        await sealing.delete('github-token/acme/home');
        File(p.join(dir.path, 'secrets.json')).writeAsStringSync(
          jsonEncode({'github-token/acme/home': jsonDecode(entry!)}),
        );
        File(p.join(dir.path, 'tenancy.json')).writeAsStringSync(
          jsonEncode({
            'version': 1,
            'clients': [_client('acme').toJson()],
            'realms': [_realm('acme', 'home').toJson()],
            'invitations': [_invitation('inv1', 'acme').toJson()],
          }),
        );
        db = await openDatabase();
        expect(
          await TomSecretsServerSecretStore.migrateFile(
            File(p.join(dir.path, 'secrets.json')),
            db,
          ),
          1,
        );
        final tenancy = await TomSecretsTenancy.open(db);
        expect(
          await tenancy.migrateFile(File(p.join(dir.path, 'tenancy.json'))),
          1,
        );
        expect(File(p.join(dir.path, 'tenancy.json')).existsSync(), isFalse);
        expect(
          File(p.join(dir.path, 'tenancy.json.migrated')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(dir.path, 'secrets.json.migrated')).existsSync(),
          isTrue,
        );
        final again = await TomSecretsTenancy.open(await openDatabase());
        expect(again.clients.keys, ['acme']);
        expect(again.realm('acme', 'home')!.deviceLists, hasLength(1));
        expect(again.invitations['inv1']!.note, 'demo');
        expect(
          await TomSecretsServerSecretStore.of(
            keys,
            again.database,
          ).read('github-token/acme/home'),
          'demo-token',
        );
      } finally {
        keys.dispose();
      }
    });

    group('the head logs and realm audits (protocol.md 6.17, 6.21)', () {
      late TomSecretsCompositeKey identity;

      setUp(() async {
        identity = await TomSecretsServerKeys.makeKeyFile(
          p.join(dir.path, 'identity.json'),
        );
      });
      tearDown(() => identity.dispose());

      String leaf(int i) => sha256hex(utf8.encode('leaf $i')); // 64 hex digits

      test('two instances appending at once keep one log: every leaf once, '
          'in one order, the same tree head', () async {
        final db = await openDatabase();
        final one = TomSecretsRealmHeadLog(db, dir.path, 'acme', 'main');
        final two = TomSecretsRealmHeadLog(db, dir.path, 'acme', 'main');
        final added = await Future.wait([
          for (var i = 0; i < 20; i++) ...[
            one.append(leaf(i)),
            two.append(leaf(i + 10)),
          ],
        ]);
        // Leaves 10 to 19 were appended by both: each counted once.
        expect(added.where((a) => a), hasLength(30));
        final now = DateTime.utc(2026, 12, 28, 12);
        final a = await one.treeHead(identity, 'srv', now);
        final b = await two.treeHead(identity, 'srv', now);
        expect(a['size'], 30);
        expect(b['size'], 30);
        expect(a['root'], b['root']);
        expect(
          {for (var i = 0; i < 30; i++) one.indexOf(leaf(i))},
          {for (var i = 0; i < 30; i++) i},
        );
        // A third instance reading the log afterwards finds it as it is.
        final three = TomSecretsRealmHeadLog(db, dir.path, 'acme', 'main');
        expect((await three.treeHead(identity, 'srv', now))['root'], a['root']);
      });

      test('two instances appending at once keep one audit chain, which a '
          'device verifies; acknowledged old records are dropped, the base '
          'kept', () async {
        final db = await openDatabase();
        final one = TomSecretsRealmAudit(db, dir.path, 'acme', 'main');
        final two = TomSecretsRealmAudit(db, dir.path, 'acme', 'main');
        final at = DateTime.utc(2026, 11, 1);
        await Future.wait([
          for (var i = 0; i < 20; i++) ...[
            one.append({'event': 'fetch', 'n': i}, at),
            two.append({'event': 'head', 'n': i}, at),
          ],
        ]);
        expect(await one.seq(), 40);
        expect(await two.seq(), 40);
        final records = await two.since(0);
        expect(records.map((r) => r['seq']), [for (var i = 1; i <= 40; i++) i]);
        final head = await one.head(
          identity,
          identity.fingerprint,
          DateTime.utc(2026, 12, 28),
        );
        final check = await tomSecretsCheckStoreAudit(
          records: records,
          head: head,
          identity: identity.publicKey,
          client: 'acme',
          realm: 'main',
        );
        expect(check.isValid, isTrue, reason: '$check');
        // Both admins hold 30: the records up to 30, older than 30 days,
        // go; the chain goes on from the base.
        final now = DateTime.utc(2026, 12, 28);
        await one.acknowledge('mbp/k1', 30, ['mbp/k1', 'pad/k2'], now);
        expect(await two.since(0), hasLength(40), reason: 'pad not yet');
        await two.acknowledge('pad/k2', 35, ['mbp/k1', 'pad/k2'], now);
        expect(await one.acknowledged('pad/k2'), 35);
        final kept = await one.since(0);
        expect(kept.first['seq'], 31);
        final next = await two.append({'event': 'write'}, now);
        expect(next['seq'], 41);
        expect(next['prev'], records.last['hash']);
        final after = await tomSecretsCheckStoreAudit(
          records: await one.since(30),
          head: await two.head(identity, identity.fingerprint, now),
          identity: identity.publicKey,
          client: 'acme',
          realm: 'main',
          afterSeq: 30,
          afterHash: '${records[29]['hash']}',
        );
        expect(after.isValid, isTrue, reason: '$after');
      });

      test('an older server\'s files are taken in once and kept as '
          '.migrated', () async {
        final db = await openDatabase();
        final logFile = File(p.join(dir.path, 'logs', 'acme', 'main.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(
            jsonEncode({
              'version': 1,
              'leaves': [leaf(1), leaf(2)],
            }),
          );
        final base = p.join(dir.path, 'realm-audit', 'acme', 'main');
        Directory(p.dirname(base)).createSync(recursive: true);
        final r1 = <String, Object?>{
          'seq': 1,
          'prev': tomSecretsStoreAuditGenesis,
          'at': '2026-12-01T10:00:00.000Z',
          'event': 'fetch',
        }..['hash'] = '';
        r1['hash'] = tomSecretsStoreAuditHash(r1..remove('hash'));
        final r2 = <String, Object?>{
          'seq': 2,
          'prev': r1['hash'],
          'at': '2026-12-01T10:01:00.000Z',
          'event': 'write',
        };
        r2['hash'] = tomSecretsStoreAuditHash(r2);
        File('$base.jsonl')
            .writeAsStringSync('${jsonEncode(r1)}\n${jsonEncode(r2)}\n');
        File('$base.state.json').writeAsStringSync(
          jsonEncode({
            'acks': {'mbp/k1': 1},
          }),
        );
        final log = TomSecretsRealmHeadLog(db, dir.path, 'acme', 'main');
        await log.sync();
        expect(log.size, 2);
        expect(log.indexOf(leaf(2)), 1);
        expect(logFile.existsSync(), isFalse);
        expect(File('${logFile.path}.migrated').existsSync(), isTrue);
        final audit = TomSecretsRealmAudit(db, dir.path, 'acme', 'main');
        expect(await audit.seq(), 2);
        expect(await audit.acknowledged('mbp/k1'), 1);
        expect((await audit.since(0)).last['hash'], r2['hash']);
        expect(File('$base.jsonl.migrated').existsSync(), isTrue);
        expect(File('$base.state.json.migrated').existsSync(), isTrue);
        final r3 = await audit.append({
          'event': 'head',
        }, DateTime.utc(2026, 12, 2));
        expect(r3['prev'], r2['hash']);
        // Opened again (another instance, or a restart): nothing twice.
        final again = TomSecretsRealmHeadLog(db, dir.path, 'acme', 'main');
        await again.sync();
        expect(again.size, 2);
      });
    });
  });

  test('a relay finding tenancy.json takes it in at its start', () async {
    final dir = await Directory.systemTemp.createTemp('tom_secrets_relay_mig');
    final store = Directory(p.join(dir.path, 'store'))..createSync();
    File(p.join(store.path, 'tenancy.json')).writeAsStringSync(
      jsonEncode({
        'version': 1,
        'clients': [_client('acme').toJson()],
        'realms': [_realm('acme', 'home').toJson()],
      }),
    );
    final relay = await RelayHarness.start(
      const TomSecretsRelayConfig(mode: TomSecretsRelayMode.open),
      storage: dir,
    );
    try {
      final tenancy = relay.app.state.store!.tenancy;
      expect(tenancy.clients.keys, ['acme']);
      expect(tenancy.realm('acme', 'home'), isNotNull);
      expect(
        File(p.join(store.path, 'tenancy.json.migrated')).existsSync(),
        isTrue,
      );
    } finally {
      await relay.stop();
    }
  });
}
