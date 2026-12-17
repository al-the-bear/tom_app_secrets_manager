// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's database (protocol.md 6.24): the generated migration
/// trees are current; the tenancy (clients as tenants of `TomTenancy`'s
/// registry, realms, device lists and invitations as tenant rows) is
/// written and read back, suspended, removed and purged; nonces are single
/// use; the secret store keeps its entries there; `tenancy.json` and
/// `secrets.json` of an older server are taken in once and kept as
/// `*.migrated`. On SQLite, and on PostgreSQL when TSM_POSTGRES_HOST names
/// one (`tom_secrets_build/ci.sh :object`). Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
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
