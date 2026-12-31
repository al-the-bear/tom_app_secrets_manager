// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The `object` storage kind (protocol.md 6.24): the settings read
/// and refused; against MinIO (`buildkit -p tom_secrets_build :pipeline ci -- :object` starts one
/// in a container and names it in `TSM_MINIO_ENDPOINT`,
/// `TSM_MINIO_ACCESS_KEY`, `TSM_MINIO_SECRET_KEY`, with the bucket
/// `tsm-ci` versioned and `tsm-ci-plain` not): a missing bucket and wrong
/// credentials stop the start with what to do, a bucket without versioning
/// is warned about, two clients' realms are kept apart by their prefixes,
/// and two server instances on one bucket cannot both win a write. With
/// `credentials: gcp`, against a GCS emulator (`buildkit :pipeline ci -- :gcs` starts
/// fake-gcs-server and names it in `TSM_GCS_EMULATOR`) and a fake metadata
/// server in the test: the server's token comes from the metadata server,
/// no key is kept, a vault is stored and fetched, and of two instances
/// writing one vault from one head only one wins. Never real cloud storage;
/// demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart'
    show TomAwsCredentials;
import 'package:tom_core_server/tom_core_server.dart'
    show TomGcsBlobStore, TomS3BlobStore;
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'push_support.dart';
import 'relay_harness.dart';
import 'store_database_support.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

final _env = Platform.environment;
final String? _endpoint = _env['TSM_MINIO_ENDPOINT'];
final String _accessKey = _env['TSM_MINIO_ACCESS_KEY'] ?? '';
final String _secretKey = _env['TSM_MINIO_SECRET_KEY'] ?? '';
const _versioned = 'tsm-ci';
const _plain = 'tsm-ci-plain';
final String? _gcsEmulator = _env['TSM_GCS_EMULATOR'];

/// A metadata server in the test, handing out [token] for the default
/// service account as Google Cloud's does; counts the tokens it gave.
final class _FakeMetadata {
  _FakeMetadata._(this._server);

  static Future<_FakeMetadata> start() async =>
      _FakeMetadata._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
        .._serve();

  final HttpServer _server;
  static const token = 'demo-workload-token';
  int issued = 0;

  void _serve() {
    _server.listen((request) async {
      final ok =
          request.headers.value('metadata-flavor') == 'Google' &&
          request.uri.path ==
              '/computeMetadata/v1/instance/service-accounts/default/token';
      if (ok) issued++;
      request.response
        ..statusCode = ok ? 200 : 404
        ..headers.contentType = ContentType.json
        ..write(
          ok
              ? jsonEncode({
                  'access_token': token,
                  'expires_in': 3599,
                  'token_type': 'Bearer',
                })
              : '{}',
        );
      await request.response.close();
    });
  }

  /// The environment a server in Google Cloud would see.
  Map<String, String> get environment => {
    'GCE_METADATA_HOST': '127.0.0.1:${_server.port}',
  };

  Future<void> close() => _server.close(force: true);
}

/// A new bucket at the GCS emulator, versioned or not.
Future<String> _gcsBucket({bool versioned = true}) async {
  final name = _unique('tsm-gcs');
  final r = await http.post(
    Uri.parse('$_gcsEmulator/storage/v1/b?project=demo'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode({
      'name': name,
      'versioning': {'enabled': versioned},
    }),
  );
  if (r.statusCode != 200) throw StateError('no bucket: ${r.body}');
  return name;
}

TomSecretsObjectStorageConfig _gcs(String bucket) =>
    TomSecretsObjectStorageConfig(
      endpoint: Uri.parse(_gcsEmulator!),
      bucket: bucket,
      credentials: TomSecretsObjectCredentials.gcp,
    );

/// An empty secret store (nothing kept) and how to close it.
Future<(TomSecretsServerSecretStore, Future<void> Function())>
_emptySecrets() async {
  final dir = await _emptyStorage();
  final keys = await TomSecretsServerKeys.load(
    p.join(dir.path, 'store', 'keys'),
  );
  final database = await TomSecretsStoreDatabase.open(
    const {},
    p.join(dir.path, 'store'),
  );
  return (
    TomSecretsServerSecretStore.of(keys, database),
    () async {
      await database.close();
      keys.dispose();
      await dir.delete(recursive: true);
    },
  );
}

/// A storage directory with nothing kept in its secret store.
Future<Directory> _emptyStorage() async {
  RelayHarness.initialise();
  return Directory.systemTemp.createTemp('tom_secrets_relay_gcs');
}

TomSecretsObjectStorageConfig _object(String bucket) =>
    TomSecretsObjectStorageConfig(
      endpoint: Uri.parse(_endpoint!),
      bucket: bucket,
    );

/// A run-unique id, so the tests of one MinIO never meet each other's
/// realms.
String _unique(String base) {
  final r = Random.secure();
  return '$base-${[for (var i = 0; i < 3; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
}

String _time() =>
    DateTime.now().toUtc().toIso8601String().replaceFirst(RegExp(r'\.\d+'), '');

String _nonce() {
  final r = Random.secure();
  return base64.encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
}

/// A storage directory whose store keeps the MinIO access keys [id] and
/// [secret] (as `tom_secrets_relay storage object-keys` writes them), in
/// the test's database (`database.json` names it: [_databaseOf]).
Future<Directory> _storageWithKeys(String id, String secret) async {
  RelayHarness.initialise();
  final dir = await Directory.systemTemp.createTemp('tom_secrets_relay_obj');
  final store = p.join(dir.path, 'store');
  final settings = await testStoreDatabase();
  File(
    p.join(dir.path, 'database.json'),
  ).writeAsStringSync(jsonEncode(settings));
  final keys = await TomSecretsServerKeys.load(p.join(store, 'keys'));
  final database = await TomSecretsStoreDatabase.open(settings, store);
  final secrets = TomSecretsServerSecretStore.of(keys, database);
  await secrets.write(tomSecretsObjectAccessKeyHandle, id);
  await secrets.write(tomSecretsObjectSecretKeyHandle, secret);
  await database.close();
  keys.dispose();
  return dir;
}

/// The database settings [_storageWithKeys] chose for [dir].
Map<String, dynamic> _databaseOf(Directory dir) {
  final file = File(p.join(dir.path, 'database.json'));
  return file.existsSync()
      ? (jsonDecode(file.readAsStringSync()) as Map).cast<String, dynamic>()
      : const {};
}

/// One relay instance seen from a test: requests signed by the store's
/// owner key and the clients' devices.
final class _Instance {
  _Instance(this.relay, this.server, this.owner);

  final RelayEndpoint relay;
  final String server;
  final TomSecretsCompositeKey owner;

  static Future<_Instance> start(
    Directory storage,
    TomSecretsObjectStorageConfig object, {
    Map<String, String>? environment,
  }) async {
    final relay = await RelayHarness.start(
      _relay,
      storage: storage,
      environment: environment,
      store: TomSecretsStoreConfig(
        enabled: true,
        object: object,
      ).withDatabase(_databaseOf(storage)),
    );
    return _of(relay, storage);
  }

  /// An instance in a process of its own on [storage] (the store's keys
  /// there), the bucket [bucket] and the database [_databaseOf] names.
  static Future<_Instance> process(Directory storage, String bucket) async {
    final relay = await RelayProcess.start(storage, {
      'logLevel': 'ERRORS',
      'relay': {
        'mode': 'open',
        'dos': {'perSecond': 1000, 'perMinute': 100000, 'perDay': 1000000},
      },
      'store': {'enabled': true},
      'storage': {
        'object': {'endpoint': _endpoint, 'bucket': bucket},
      },
      'database': _databaseOf(storage),
    });
    return _of(relay, storage);
  }

  static Future<_Instance> _of(RelayEndpoint relay, Directory storage) async {
    final identity =
        (RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
                as Map)
            .cast<String, Object?>();
    return _Instance(
      relay,
      identity['fingerprint']! as String,
      (await TomSecretsServerKeys.loadOwner(
        p.join(storage.path, 'store', 'keys'),
      ))!,
    );
  }

  Future<({int status, Map<String, Object?> json})> post(
    String path,
    Object body, {
    String? session,
  }) async {
    final r = await relay.send(
      'POST',
      path,
      body: utf8.encode(jsonEncode(body)),
      headers: {'authorization': ?(session == null ? null : 'Tsm $session')},
    );
    return (
      status: r.status,
      json: (RelayHarness.json(r.body)! as Map).cast<String, Object?>(),
    );
  }

  Future<Map<String, Object?>> ownerRequest(
    Map<String, Object?> request,
  ) async {
    final env = await TomSecretsStoreService.signOwnerRequest(
      owner,
      server,
      request,
    );
    return (await post('/v1/owner', env)).json;
  }

  Future<Map<String, Object?>> adminRequest(
    TomSecretsApproverKey admin,
    String device,
    String client,
    Map<String, Object?> body,
  ) async => (await post(
    '/v1/store/ops',
    await signedRequest(admin, device, client, body),
  )).json;

  /// A client-admin request signed by [admin], as `store.signed`.
  Future<Map<String, Object?>> signedRequest(
    TomSecretsApproverKey admin,
    String device,
    String client,
    Map<String, Object?> body,
  ) async {
    final env = <String, Object?>{
      'client': client,
      'device': device,
      'keyId': admin.keyId,
      'body': jsonEncode(body),
      'nonce': _nonce(),
      'time': _time(),
    };
    final signed = await tomSecretsSignStoreObject(
      admin,
      TomSecretsStoreLabels.request,
      {...env, 'server': server},
    );
    return {'op': 'store.signed', ...signed}..remove('server');
  }

  Future<String> open(
    TomSecretsApproverKey key,
    String device,
    String client,
    String realm,
  ) async => (await redeem(key, device, client, realm)).$1!;

  /// A challenge asked here, its `store.auth` sent [to] (default here):
  /// the session's token (null when refused) and the auth sent.
  Future<(String?, Map<String, Object?>)> redeem(
    TomSecretsApproverKey key,
    String device,
    String client,
    String realm, {
    _Instance? to,
  }) async {
    final clientNonce = base64Url.encode(List.filled(32, 7));
    final c = await relay.send(
      'GET',
      '/v1/store/challenge?clientNonce=$clientNonce',
    );
    final challenge = (RelayHarness.json(c.body)! as Map)
        .cast<String, Object?>();
    final signed =
        await tomSecretsSignStoreObject(key, TomSecretsStoreLabels.auth, {
          'client': client,
          'realm': realm,
          'device': device,
          'keyId': key.keyId,
          'nonce': challenge['nonce'],
          'clientNonce': challenge['clientNonce'],
          'time': _time(),
          'server': server,
        });
    final auth = {'op': 'store.auth', ...signed}..remove('server');
    final r = await (to ?? this).post('/v1/store/session', auth);
    return (r.json['token'] as String?, auth);
  }

  Future<({int status, Map<String, Object?> json})> write(
    TomSecretsApproverKey key,
    String device,
    String session,
    String client,
    String realm,
    String vault,
    int version,
    List<int> bytes, {
    String previousBlob = '',
    _Instance? through,
  }) async {
    final blob = tomSecretsBlobId(bytes);
    final put = await relay.send(
      'PUT',
      '/v1/store/blobs/$client/$realm/$blob',
      body: bytes,
      headers: {'authorization': 'Tsm $session'},
    );
    expect(put.status, 200, reason: utf8.decode(put.body));
    final record =
        await tomSecretsSignStoreObject(key, TomSecretsStoreLabels.write, {
          'server': server,
          'client': client,
          'realm': realm,
          'vault': vault,
          'version': '$version',
          'previousBlob': previousBlob,
          'blob': blob,
          'size': bytes.length,
          'writer': device,
          'written': _time(),
        });
    return (through ?? this).post(
      '/v1/store/ops',
      {'op': 'store.write', ...record}..remove('server'),
      session: session,
    );
  }

  Future<List<int>?> fetch(
    String session,
    String client,
    String realm,
    String blob,
  ) async {
    final r = await relay.send(
      'GET',
      '/v1/store/blobs/$client/$realm/$blob',
      headers: {'authorization': 'Tsm $session'},
    );
    return r.status == 200 ? r.body : null;
  }

  /// Creates [client] with its admin [admin] and an `object` realm `main`.
  Future<void> client(String client, TomSecretsApproverKey admin) async {
    final created = await ownerRequest({
      'op': 'owner.client.create',
      'client': client,
      'name': 'Demo $client',
      'policy': {
        'maxRealms': 2,
        'storageKinds': ['object'],
        'keepVersions': 2,
      },
      'admin': {'device': 'admin', 'approverKey': admin.publicKey.toJson()},
    });
    expect(created['op'], 'owner.clientInfo', reason: '$created');
    final realm = await adminRequest(admin, 'admin', client, {
      'op': 'store.realm.create',
      'client': client,
      'realm': 'main',
      'storage': 'object',
    });
    expect(realm['op'], 'store.realmList', reason: '$realm');
  }
}

Future<TomSecretsApproverKey> _key(int seed) => TomSecretsApproverKey.fromSeeds(
  List.filled(32, seed),
  List.filled(32, seed + 100),
);

/// A realm's prefix as the path segment listings take.
String _segment(String client, String realm) {
  final prefix = tomSecretsObjectRealmPrefix(client, realm);
  return prefix.substring(0, prefix.length - 1);
}

TomS3BlobStore _direct(String bucket) => TomS3BlobStore(
  endpoint: Uri.parse(_endpoint!),
  bucket: bucket,
  region: 'us-east-1',
  credentials: TomAwsCredentials(
    accessKeyId: _accessKey,
    secretAccessKey: _secretKey,
  ),
);

void main() {
  group('the storage.object settings', () {
    test('are read with their defaults', () {
      final c = TomSecretsStoreConfig.fromMaps(
        storage: {
          'object': {
            'endpoint': 'https://s3.eu-central-1.amazonaws.com',
            'bucket': 'tsm-demo-server',
          },
        },
      ).object!;
      expect(c.endpoint.host, 's3.eu-central-1.amazonaws.com');
      expect(c.bucket, 'tsm-demo-server');
      expect(c.region, 'us-east-1');
      expect(c.pathStyle, isTrue);
      expect(c.credentials, TomSecretsObjectCredentials.keys);
      final role = TomSecretsObjectStorageConfig.fromMap({
        'endpoint': 'https://storage.googleapis.com',
        'bucket': 'tsm-demo',
        'region': 'auto',
        'pathStyle': false,
        'credentials': 'role',
      })!;
      expect(role.region, 'auto');
      expect(role.pathStyle, isFalse);
      expect(role.credentials, TomSecretsObjectCredentials.role);
      expect(TomSecretsStoreConfig.fromMaps().object, isNull);
      final gcp = TomSecretsObjectStorageConfig.fromMap({
        'bucket': 'tsm-demo',
        'credentials': 'gcp',
      })!;
      expect(gcp.credentials, TomSecretsObjectCredentials.gcp);
      expect('${gcp.endpoint}', TomGcsBlobStore.defaultEndpoint);
    });

    test('with gcp, the token comes from the metadata server; refused '
        'credentials and no token stop the start and say so', () async {
      final asked = <String>[];
      Future<http.Response> answer(int status) async => http.Response(
        jsonEncode({
          'error': {'code': status, 'message': 'demo'},
        }),
        status,
      );
      final client = MockClient((r) async {
        asked.add('${r.url.host}${r.url.path}');
        if (r.url.path.startsWith('/computeMetadata/')) {
          return http.Response(
            jsonEncode({'access_token': 'demo', 'expires_in': 3599}),
            200,
          );
        }
        expect(r.headers['authorization'], 'Bearer demo');
        return answer(403);
      });
      final config = TomSecretsObjectStorageConfig.fromMap({
        'bucket': 'tsm-demo',
        'credentials': 'gcp',
      })!;
      final (secrets, closeSecrets) = await _emptySecrets();
      addTearDown(closeSecrets);
      await expectLater(
        tomSecretsOpenObjectStore(
          config,
          secrets,
          environment: const {},
          client: client,
        ),
        throwsA(
          isA<TomSecretsObjectStorageException>().having(
            (e) => e.message,
            'message',
            allOf(contains('credentials are refused'), contains('IAM')),
          ),
        ),
      );
      expect(asked.first, contains('metadata.google.internal'));
      final offline = MockClient((r) async {
        if (r.url.path.startsWith('/computeMetadata/')) {
          throw const SocketException('no metadata server');
        }
        return answer(200);
      });
      await expectLater(
        tomSecretsOpenObjectStore(
          config,
          secrets,
          environment: const {},
          client: offline,
        ),
        throwsA(
          isA<TomSecretsObjectStorageException>().having(
            (e) => e.message,
            'message',
            allOf(contains('no credentials'), contains('gcp')),
          ),
        ),
      );
    });

    test('are refused when the endpoint, bucket or credentials are wrong', () {
      for (final (map, key) in [
        (<String, Object?>{'bucket': 'tsm-demo'}, 'storage.object.endpoint'),
        (
          <String, Object?>{'endpoint': 'ftp://x.example', 'bucket': 'tsm-d'},
          'storage.object.endpoint',
        ),
        (
          <String, Object?>{'endpoint': 'https://x.example', 'bucket': 'A_B'},
          'storage.object.bucket',
        ),
        (
          <String, Object?>{
            'endpoint': 'https://x.example',
            'bucket': 'tsm-demo',
            'credentials': 'hmac',
          },
          'storage.object.credentials',
        ),
      ]) {
        expect(
          () => TomSecretsObjectStorageConfig.fromMap(map),
          throwsA(
            isA<TomSecretsRelayConfigException>().having(
              (e) => e.key,
              'key',
              key,
            ),
          ),
          reason: '$map',
        );
      }
      expect(
        () => TomSecretsStoreConfig.fromMaps(storage: {'object': 'yes'}),
        throwsA(isA<TomSecretsRelayConfigException>()),
      );
    });
  });

  group(
    'against MinIO',
    skip: _endpoint == null
        ? 'TSM_MINIO_ENDPOINT is not set (buildkit -p tom_secrets_build :pipeline ci -- :object)'
        : null,
    () {
      test('a missing bucket stops the start and says so', () async {
        final dir = await _storageWithKeys(_accessKey, _secretKey);
        try {
          await expectLater(
            RelayHarness.start(
              _relay,
              storage: dir,
              store: TomSecretsStoreConfig(
                enabled: true,
                object: _object('tsm-ci-missing'),
              ).withDatabase(_databaseOf(dir)),
            ),
            throwsA(
              isA<TomSecretsObjectStorageException>().having(
                (e) => e.message,
                'message',
                contains('does not exist'),
              ),
            ),
          );
        } finally {
          await dir.delete(recursive: true);
        }
      });

      test('wrong credentials stop the start and say so', () async {
        final dir = await _storageWithKeys('tsm-demo-wrong', 'not-the-secret');
        try {
          await expectLater(
            RelayHarness.start(
              _relay,
              storage: dir,
              store: TomSecretsStoreConfig(
                enabled: true,
                object: _object(_versioned),
              ).withDatabase(_databaseOf(dir)),
            ),
            throwsA(
              isA<TomSecretsObjectStorageException>().having(
                (e) => e.message,
                'message',
                contains('credentials are refused'),
              ),
            ),
          );
        } finally {
          await dir.delete(recursive: true);
        }
      });

      test(
        'no access keys kept stops the start with the command to run',
        () async {
          final dir = await Directory.systemTemp.createTemp(
            'tom_secrets_relay_obj',
          );
          try {
            await expectLater(
              RelayHarness.start(
                _relay,
                storage: dir,
                store: TomSecretsStoreConfig(
                  enabled: true,
                  object: _object(_versioned),
                ),
              ),
              throwsA(
                isA<TomSecretsObjectStorageException>().having(
                  (e) => e.message,
                  'message',
                  contains('storage object-keys'),
                ),
              ),
            );
          } finally {
            await dir.delete(recursive: true);
          }
        },
      );

      test('a bucket without versioning is warned about', () async {
        final dir = await _storageWithKeys(_accessKey, _secretKey);
        final keys = await TomSecretsServerKeys.load(
          p.join(dir.path, 'store', 'keys'),
        );
        final database = await TomSecretsStoreDatabase.open(
          _databaseOf(dir),
          p.join(dir.path, 'store'),
        );
        final secrets = TomSecretsServerSecretStore.of(keys, database);
        try {
          final warnings = <String>[];
          final plain = await tomSecretsOpenObjectStore(
            _object(_plain),
            secrets,
            warn: warnings.add,
          );
          await plain.close();
          expect(warnings.single, contains('versioning is off'));
          warnings.clear();
          final versioned = await tomSecretsOpenObjectStore(
            _object(_versioned),
            secrets,
            warn: warnings.add,
          );
          await versioned.close();
          expect(warnings, isEmpty);
        } finally {
          await database.close();
          keys.dispose();
          await dir.delete(recursive: true);
        }
      });

      test('two clients\' realms are kept apart by their prefixes', () async {
        final dir = await _storageWithKeys(_accessKey, _secretKey);
        final s = await _Instance.start(dir, _object(_versioned));
        final direct = _direct(_versioned);
        try {
          final acme = _unique('acme');
          final bravo = _unique('bravo');
          final adminA = await _key(1);
          final adminB = await _key(3);
          await s.client(acme, adminA);
          await s.client(bravo, adminB);
          final a = await s.open(adminA, 'admin', acme, 'main');
          final b = await s.open(adminB, 'admin', bravo, 'main');
          final bytesA = utf8.encode('acme demo vault v1');
          final bytesB = utf8.encode('bravo demo vault v1');
          expect(
            (await s.write(
              adminA,
              'admin',
              a,
              acme,
              'main',
              'primary.kdbx',
              1,
              bytesA,
            )).json['op'],
            'store.written',
          );
          expect(
            (await s.write(
              adminB,
              'admin',
              b,
              bravo,
              'main',
              'primary.kdbx',
              1,
              bytesB,
            )).json['op'],
            'store.written',
          );
          final idA = tomSecretsBlobId(bytesA);
          final idB = tomSecretsBlobId(bytesB);
          expect(await s.fetch(a, acme, 'main', idA), bytesA);
          // acme's session never reaches bravo's realm or blob.
          expect(await s.fetch(a, bravo, 'main', idB), isNull);
          expect(await s.fetch(b, bravo, 'main', idA), isNull);
          expect((await direct.listKeys(_segment(acme, 'main')))..sort(), [
            '${tomSecretsObjectRealmPrefix(acme, 'main')}blobs/$idA',
            '${tomSecretsObjectRealmPrefix(acme, 'main')}index/primary.kdbx.json',
          ]);
          expect(
            await direct.getBytes(
              '${tomSecretsObjectRealmPrefix(bravo, 'main')}blobs/$idB',
            ),
            bytesB,
          );
          // A newer version, the index conditional on the one read.
          final v2 = utf8.encode('acme demo vault v2');
          expect(
            (await s.write(
              adminA,
              'admin',
              a,
              acme,
              'main',
              'primary.kdbx',
              2,
              v2,
              previousBlob: idA,
            )).json['op'],
            'store.written',
          );
          final head = await s.post('/v1/store/ops', {
            'op': 'store.head',
            'client': acme,
            'realm': 'main',
          }, session: a);
          expect((head.json['heads']! as List).single['version'], '2');
          // A realm removed without purge moves under removed/.
          final removed = await s.adminRequest(adminA, 'admin', acme, {
            'op': 'store.realm.remove',
            'client': acme,
            'realm': 'main',
          });
          expect(removed['op'], 'store.realmList', reason: '$removed');
          expect(await direct.listKeys(_segment(acme, 'main')), isEmpty);
          expect(
            (await direct.listKeys(
              'removed/$acme',
            )).where((k) => k.endsWith('index/primary.kdbx.json')),
            hasLength(1),
          );
          await direct.deletePrefix('removed/$acme');
          await direct.deletePrefix('clients/$bravo');
        } finally {
          await direct.close();
          await s.relay.stop();
        }
      });

      test(
        'two server instances on one PostgreSQL and one bucket share the '
        'tenancy, the sessions and the uploads; only one wins a write',
        skip: testsOnPostgres
            ? null
            : 'TSM_POSTGRES_HOST is not set (buildkit -p tom_secrets_build :pipeline ci -- :object)',
        () async {
          final dir = await _storageWithKeys(_accessKey, _secretKey);
          // Two processes on the same keys, database and bucket, both
          // started before anything is made: each sees what the other
          // changes without a restart.
          final one = await _Instance.process(dir, _versioned);
          final two = await _Instance.process(dir, _versioned);
          final client = _unique('acme');
          try {
            expect(two.server, one.server);
            final admin = await _key(1);
            // A client and its realm made through one are the other's.
            await one.client(client, admin);
            final listed = await two.adminRequest(admin, 'admin', client, {
              'op': 'store.realms',
              'client': client,
            });
            expect(listed['op'], 'store.realmList', reason: '$listed');
            // A challenge of one is redeemed at the other, once.
            final s1 = await one.open(admin, 'admin', client, 'main');
            final replayed = await one.redeem(
              admin,
              'admin',
              client,
              'main',
              to: two,
            );
            expect(replayed.$1, isNotNull);
            final again = await one.post('/v1/store/session', replayed.$2);
            expect(again.status, 403, reason: '$again');
            expect((again.json['details']! as Map)['reason'], 'nonce');
            // A signed request's nonce is single use across both.
            final request = await one.signedRequest(admin, 'admin', client, {
              'op': 'store.realms',
              'client': client,
            });
            expect(
              (await one.post('/v1/store/ops', request)).json['op'],
              'store.realmList',
            );
            final used = await two.post('/v1/store/ops', request);
            expect((used.json['details']! as Map)['reason'], 'nonce');
            // A session of one is good at the other; a blob uploaded to one
            // is written through the other and read back from the first.
            final first = utf8.encode('demo vault v1');
            final written = await one.write(
              admin,
              'admin',
              s1,
              client,
              'main',
              'primary.kdbx',
              1,
              first,
              through: two,
            );
            expect(written.json['op'], 'store.written', reason: '$written');
            expect(
              await one.fetch(s1, client, 'main', tomSecretsBlobId(first)),
              first,
            );
            // A suspension at one holds at the other at once.
            await one.ownerRequest({
              'op': 'owner.client.suspend',
              'client': client,
              'suspended': true,
            });
            final suspended = await two.post('/v1/store/ops', {
              'op': 'store.head',
              'vault': 'primary.kdbx',
            }, session: s1);
            expect(
              (suspended.json['details']! as Map)['reason'],
              'suspended',
              reason: '$suspended',
            );
            await two.ownerRequest({
              'op': 'owner.client.suspend',
              'client': client,
              'suspended': false,
            });
            // Two writes on the same head, one at each instance: one wins.
            final s2 = await two.open(admin, 'admin', client, 'main');
            var previous = tomSecretsBlobId(first);
            for (var round = 2; round < 6; round++) {
              final a = utf8.encode('demo vault v$round from one');
              final b = utf8.encode('demo vault v$round from two');
              final results = await Future.wait([
                one.write(
                  admin,
                  'admin',
                  s1,
                  client,
                  'main',
                  'primary.kdbx',
                  round,
                  a,
                  previousBlob: previous,
                ),
                two.write(
                  admin,
                  'admin',
                  s2,
                  client,
                  'main',
                  'primary.kdbx',
                  round,
                  b,
                  previousBlob: previous,
                ),
              ]);
              final won = [
                for (final r in results)
                  if (r.json['op'] == 'store.written') r,
              ];
              expect(won, hasLength(1), reason: 'round $round: $results');
              final lost = results.firstWhere(
                (r) => r.json['op'] != 'store.written',
              );
              expect(lost.status, 409, reason: '$lost');
              expect((lost.json['details']! as Map)['reason'], 'stale_base');
              previous = won.single.json['blob']! as String;
            }
            // A device subscribed at one instance hears of a write through
            // the other: the cluster bus through the database (protocol.md
            // 6.17).
            final push = await PushClient.connect(
              Uri.parse('ws://127.0.0.1:${two.relay.port}/v1/store/subscribe'),
              s2,
            );
            try {
              await push.next((e) => e['op'] == 'store.subscribed');
              final latest = utf8.encode('demo vault v6 from one');
              final through = await one.write(
                admin,
                'admin',
                s1,
                client,
                'main',
                'primary.kdbx',
                6,
                latest,
                previousBlob: previous,
              );
              expect(through.json['op'], 'store.written', reason: '$through');
              // Notes of the earlier rounds' writes may come first: the
              // head of this write comes within the bus's poll interval.
              await push.next(
                (e) =>
                    e['kind'] == 'head' &&
                    (e['head']! as Map)['blob'] == tomSecretsBlobId(latest),
                timeout: const Duration(seconds: 8),
              );
            } finally {
              await push.close();
            }
            // Each instance keeps its own audit chain; the owner reads both
            // (the client made and suspended at one, resumed at the other).
            final audit = await two.ownerRequest({
              'op': 'owner.audit',
              'target': 'owner',
              'client': client,
            });
            final writers = {
              for (final r in audit['records']! as List) (r as Map)['writer'],
            };
            expect(writers, hasLength(2), reason: '$audit');
          } finally {
            await two.relay.stop(keepStorage: true);
            await one.relay.stop();
            await _direct(_versioned).deletePrefix('clients/$client');
          }
          // The realm storage itself: two instances read the same head, both
          // write; the conditional write lets one through.
          final other = _unique('acme');
          final r1 = TomSecretsObjectRealmStorage(
            _direct(_versioned),
            other,
            'main',
          );
          final r2 = TomSecretsObjectRealmStorage(
            _direct(_versioned),
            other,
            'main',
          );
          TomSecretsVaultIndex next(TomSecretsVaultIndex? i, List<int> b) =>
              TomSecretsVaultIndex('primary.kdbx', [
                {'blob': tomSecretsBlobId(b), 'size': b.length, 'version': '9'},
                ...?i?.versions,
              ]);
          final i1 = await r1.index('primary.kdbx');
          final i2 = await r2.index('primary.kdbx');
          final x = utf8.encode('x');
          final y = utf8.encode('y');
          await r1.write(next(i1, x), Uint8List.fromList(x), 2);
          await expectLater(
            r2.write(next(i2, y), Uint8List.fromList(y), 2),
            throwsA(isA<TomSecretsRealmWriteConflict>()),
          );
          expect(
            (await r2.index('primary.kdbx'))!.head!['blob'],
            tomSecretsBlobId(x),
          );
          await r1.store.deletePrefix('clients/$other');
          await r1.store.close();
          await r2.store.close();
        },
        timeout: const Timeout(Duration(minutes: 8)),
      );

      test(
        'two instances serving one realm keep one head log and one audit '
        'chain: tree heads agree and stay consistent across them, a '
        'rewritten log is still found, a fetch at one reaches a client '
        'admin subscribed at the other',
        skip: testsOnPostgres
            ? null
            : 'TSM_POSTGRES_HOST is not set (buildkit -p tom_secrets_build :pipeline ci -- :object)',
        () async {
          final dir = await _storageWithKeys(_accessKey, _secretKey);
          final one = await _Instance.process(dir, _versioned);
          final two = await _Instance.process(dir, _versioned);
          final client = _unique('acme');
          try {
            final identity = base64.decode(
              (RelayHarness.json((await one.relay.send('GET', '/v1/identity'))
                          .body)!
                      as Map)['identity']!
                  as String,
            );
            final admin = await _key(1);
            await one.client(client, admin);
            // Two device views: the client admin signed in at each instance.
            final s1 = await one.open(admin, 'admin', client, 'main');
            final s2 = await two.open(admin, 'admin', client, 'main');
            Future<Map<String, Object?>> sth(_Instance at, String s) async {
              final r = await at.post('/v1/store/ops', {
                'op': 'store.head',
                'client': client,
                'realm': 'main',
              }, session: s);
              expect(r.json['op'], 'store.heads', reason: '$r');
              final head = (r.json['sth']! as Map).cast<String, Object?>();
              expect(
                await tomSecretsTreeHeadSignedBy(
                  head,
                  identity,
                  client: client,
                  realm: 'main',
                ),
                isTrue,
              );
              return head;
            }

            Future<bool> consistent(
              _Instance at,
              String s,
              Map<String, Object?> older,
              Map<String, Object?> newer,
            ) async {
              final from = older['size']! as int;
              final to = newer['size']! as int;
              if (from == to) return older['root'] == newer['root'];
              if (from == 0) return true;
              final proof = await at.post('/v1/store/ops', {
                'op': 'store.log.proof',
                'client': client,
                'realm': 'main',
                'from': from,
                'to': to,
              }, session: s);
              return tomSecretsVerifyConsistency(
                from,
                to,
                tomSecretsHexBytes('${older['root']}'),
                tomSecretsHexBytes('${newer['root']}'),
                [
                  for (final n in proof.json['consistency']! as List)
                    tomSecretsHexBytes('$n'),
                ],
              );
            }

            // Writes alternately through each instance; after each, both
            // devices' tree heads are the same log, each consistent with
            // what the other device saw before: no split view.
            var previous = '';
            var seenOne = await sth(one, s1);
            var seenTwo = await sth(two, s2);
            for (var version = 1; version <= 6; version++) {
              final bytes = utf8.encode('demo vault v$version');
              final w = await one.write(
                admin,
                'admin',
                version.isOdd ? s1 : s2,
                client,
                'main',
                'primary.kdbx',
                version,
                bytes,
                previousBlob: previous,
                through: version.isOdd ? one : two,
              );
              expect(w.json['op'], 'store.written', reason: '$w');
              previous = tomSecretsBlobId(bytes);
              final a = await sth(one, s1);
              final b = await sth(two, s2);
              expect(a['size'], b['size'], reason: 'version $version');
              expect(a['root'], b['root'], reason: 'version $version');
              expect(await consistent(two, s2, seenOne, b), isTrue);
              expect(await consistent(one, s1, seenTwo, a), isTrue);
              seenOne = a;
              seenTwo = b;
            }
            expect(seenOne['size'], greaterThanOrEqualTo(6));

            // A fetch through one instance reaches the client admin
            // subscribed at the other, on the one chain (records of other
            // instances may come out of order: the device sorts them and
            // reads a gap from the server).
            final push = await PushClient.connect(
              Uri.parse('ws://127.0.0.1:${two.relay.port}/v1/store/subscribe'),
              s2,
            );
            try {
              await push.next((e) => e['op'] == 'store.subscribed');
              final blob = tomSecretsBlobId(utf8.encode('demo vault v6'));
              expect(await one.fetch(s1, client, 'main', blob), isNotNull);
              final event = await push.next(
                (e) =>
                    e['kind'] == 'audit' &&
                    (e['records']! as List).any(
                      (r) =>
                          (r as Map)['event'] ==
                              TomSecretsStoreAuditEvents.fetched &&
                          r['vault'] == 'primary.kdbx' &&
                          r['version'] == '6',
                    ),
                timeout: const Duration(seconds: 8),
              );
              final head = (event['auditHead']! as Map).cast<String, Object?>();
              expect(
                await tomSecretsStoreAuditHeadSignedBy(
                  head,
                  identity,
                  client: client,
                  realm: 'main',
                ),
                isTrue,
              );
            } finally {
              await push.close();
            }
            // The whole chain, read at either instance, is one and verifies.
            final atOne = await one.post('/v1/store/ops', {
              'op': 'store.audit',
              'client': client,
              'realm': 'main',
              'from': 0,
            }, session: s1);
            final atTwo = await two.post('/v1/store/ops', {
              'op': 'store.audit',
              'client': client,
              'realm': 'main',
              'from': 0,
            }, session: s2);
            final records = (atTwo.json['records']! as List)
                .cast<Map>()
                .map((r) => r.cast<String, Object?>())
                .toList();
            expect(
              (atOne.json['records']! as List).length,
              greaterThanOrEqualTo(records.length),
            );
            final check = await tomSecretsCheckStoreAudit(
              records: records,
              head: (atTwo.json['auditHead']! as Map).cast<String, Object?>(),
              identity: identity,
              client: client,
              realm: 'main',
            );
            expect(check.isValid, isTrue, reason: '$check');
            expect(
              records.map((r) => r['event']).toSet(),
              containsAll([
                TomSecretsStoreAuditEvents.written,
                TomSecretsStoreAuditEvents.fetched,
              ]),
            );

            // A log rewritten behind the devices' backs: the first leaf of
            // the shared log replaced. Both instances then sign a tree of
            // the same size with another root, which a device that holds
            // the earlier head finds (a fork).
            final settings = _databaseOf(dir);
            final store = p.join(dir.path, 'store');
            final db = await TomSecretsStoreDatabase.open(settings, store);
            try {
              await db.datasource.executeCommand(
                'UPDATE tsm_head_leaf SET leaf = :leaf '
                'WHERE log_key = :key AND seq = 0',
                {'leaf': 'ab' * 32, 'key': '$client/main'},
              );
            } finally {
              await db.close();
            }
            // A third instance reads the log as the database holds it.
            final three = await _Instance.process(dir, _versioned);
            try {
              final s3 = await three.open(admin, 'admin', client, 'main');
              final forked = await sth(three, s3);
              expect(forked['size'], seenOne['size']);
              expect(forked['root'], isNot(seenOne['root']));
              expect(await consistent(three, s3, seenOne, forked), isFalse);
            } finally {
              await three.relay.stop(keepStorage: true);
            }
          } finally {
            await two.relay.stop(keepStorage: true);
            await one.relay.stop();
            await _direct(_versioned).deletePrefix('clients/$client');
          }
        },
        timeout: const Timeout(Duration(minutes: 8)),
      );

      test(
        'the owner proposals (K3) are the database\'s: a proposal made at '
        'one instance is listed and cosigned at the other, and the same '
        'cosignature at both instances at once applies it once',
        skip: testsOnPostgres
            ? null
            : 'TSM_POSTGRES_HOST is not set (buildkit -p tom_secrets_build :pipeline ci -- :object)',
        () async {
          final dir = await _storageWithKeys(_accessKey, _secretKey);
          final keys = await Directory.systemTemp.createTemp('tsm_obj_owners');
          final operator = await TomSecretsServerKeys.makeKeyFile(
            p.join(keys.path, 'operator.json'),
          );
          final cosigner = await TomSecretsServerKeys.makeKeyFile(
            p.join(keys.path, 'client.json'),
          );
          // The kept owner set wins over the configuration, and
          // _storageWithKeys made the store's keys (a set of one) already:
          // the two-key set is written where both processes read it.
          await TomSecretsOwnerSet([
            TomSecretsOwnerKey('operator', operator.publicKey),
            TomSecretsOwnerKey('client', cosigner.publicKey),
          ], 2).save(p.join(dir.path, 'store', 'keys'));
          Future<RelayProcess> process() => RelayProcess.start(dir, {
            'logLevel': 'ERRORS',
            'relay': {
              'mode': 'open',
              'dos': {
                'perSecond': 1000,
                'perMinute': 100000,
                'perDay': 1000000,
              },
            },
            'store': {'enabled': true},
            'storage': {
              'object': {'endpoint': _endpoint, 'bucket': _versioned},
            },
            'database': _databaseOf(dir),
          });
          final one = await process();
          final two = await process();
          final client = _unique('acme');
          try {
            final server =
                (RelayHarness.json(
                          (await one.send('GET', '/v1/identity')).body,
                        )!
                        as Map)['fingerprint']!
                    as String;
            Future<({int status, Map<String, Object?> json})> post(
              RelayEndpoint to,
              Object body,
            ) async {
              final r = await to.send(
                'POST',
                '/v1/owner',
                body: utf8.encode(jsonEncode(body)),
              );
              return (
                status: r.status,
                json: (RelayHarness.json(r.body)! as Map)
                    .cast<String, Object?>(),
              );
            }

            Future<List<Map>> waiting(RelayEndpoint at) async =>
                ((await post(
                          at,
                          await TomSecretsStoreService.signOwnerRequest(
                            cosigner,
                            server,
                            {'op': 'owner.proposals'},
                          ),
                        )).json['proposals']!
                        as List)
                    .cast<Map>();

            final proposed = await post(
              one,
              await TomSecretsStoreService.signOwnerRequest(operator, server, {
                'op': 'owner.client.create',
                'client': client,
                'name': 'Demo $client',
                'policy': {
                  'maxRealms': 1,
                  'storageKinds': ['object'],
                },
              }),
            );
            expect(proposed.json['op'], 'owner.proposal', reason: '$proposed');
            final atTwo = (await waiting(two))
                .where((w) => w['id'] == proposed.json['id'])
                .single
                .cast<String, Object?>();
            final cosign = await TomSecretsStoreService.cosignOwnerProposal(
              cosigner,
              server,
              atTwo,
            );
            final both = await Future.wait([
              post(one, cosign),
              post(two, cosign),
            ]);
            final applied = [
              for (final r in both)
                if (r.json['op'] == 'owner.clientInfo') r,
            ];
            expect(applied, hasLength(1), reason: '$both');
            final other = both.firstWhere(
              (r) => r.json['op'] != 'owner.clientInfo',
            );
            expect(other.status, 404, reason: '$other');
            expect((other.json['details']! as Map)['reason'], 'proposal');
            expect(
              (await waiting(one)).where((w) => w['id'] == proposed.json['id']),
              isEmpty,
            );
            final clients = await post(
              two,
              await TomSecretsStoreService.signOwnerRequest(operator, server, {
                'op': 'owner.clients',
              }),
            );
            expect([
              for (final c in clients.json['clients']! as List)
                if ((c as Map)['client'] == client) c,
            ], hasLength(1));
          } finally {
            await two.stop(keepStorage: true);
            await one.stop();
            operator.dispose();
            cosigner.dispose();
            await keys.delete(recursive: true);
          }
        },
        timeout: const Timeout(Duration(minutes: 8)),
      );
    },
  );

  group(
    'against a GCS emulator, with the workload identity',
    skip: _gcsEmulator == null
        ? 'TSM_GCS_EMULATOR is not set (buildkit -p tom_secrets_build :pipeline ci -- :gcs)'
        : null,
    () {
      late _FakeMetadata metadata;
      setUp(() async => metadata = await _FakeMetadata.start());
      tearDown(() => metadata.close());

      test('a missing bucket stops the start and says so', () async {
        final dir = await _emptyStorage();
        try {
          await expectLater(
            RelayHarness.start(
              _relay,
              storage: dir,
              environment: metadata.environment,
              store: TomSecretsStoreConfig(
                enabled: true,
                object: _gcs('tsm-gcs-missing'),
              ),
            ),
            throwsA(
              isA<TomSecretsObjectStorageException>().having(
                (e) => e.message,
                'message',
                contains('does not exist'),
              ),
            ),
          );
        } finally {
          await dir.delete(recursive: true);
        }
      });

      test('a bucket without versioning is warned about', () async {
        final (secrets, closeSecrets) = await _emptySecrets();
        addTearDown(closeSecrets);
        final warnings = <String>[];
        final plain = await tomSecretsOpenObjectStore(
          _gcs(await _gcsBucket(versioned: false)),
          secrets,
          environment: metadata.environment,
          warn: warnings.add,
        );
        await plain.close();
        expect(warnings.single, contains('versioning is off'));
        warnings.clear();
        final versioned = await tomSecretsOpenObjectStore(
          _gcs(await _gcsBucket()),
          secrets,
          environment: metadata.environment,
          warn: warnings.add,
        );
        await versioned.close();
        expect(warnings, isEmpty);
      });

      test('a server stores a vault with the token of its service account, '
          'no key kept', () async {
        final bucket = await _gcsBucket();
        final dir = await _emptyStorage();
        final s = await _Instance.start(
          dir,
          _gcs(bucket),
          environment: metadata.environment,
        );
        var stopped = false;
        try {
          expect(metadata.issued, greaterThan(0));
          final client = _unique('acme');
          final admin = await _key(5);
          await s.client(client, admin);
          final session = await s.open(admin, 'admin', client, 'main');
          final v1 = utf8.encode('gcs demo vault v1');
          expect(
            (await s.write(
              admin,
              'admin',
              session,
              client,
              'main',
              'primary.kdbx',
              1,
              v1,
            )).json['op'],
            'store.written',
          );
          final id = tomSecretsBlobId(v1);
          expect(await s.fetch(session, client, 'main', id), v1);
          final direct = TomGcsBlobStore(
            bucket: bucket,
            endpoint: Uri.parse(_gcsEmulator!),
            accessToken: () async => 'emulator',
          );
          addTearDown(direct.close);
          expect((await direct.listKeys(_segment(client, 'main')))..sort(), [
            '${tomSecretsObjectRealmPrefix(client, 'main')}blobs/$id',
            '${tomSecretsObjectRealmPrefix(client, 'main')}index/primary.kdbx.json',
          ]);
          // Nothing of the object storage's is kept in the secret store.
          final keys = await TomSecretsServerKeys.load(
            p.join(dir.path, 'store', 'keys'),
          );
          stopped = true;
          await s.relay.stop(keepStorage: true);
          final database = await TomSecretsStoreDatabase.open(
            const {},
            p.join(dir.path, 'store'),
          );
          try {
            final secrets = TomSecretsServerSecretStore.of(keys, database);
            expect(await secrets.read(tomSecretsObjectAccessKeyHandle), isNull);
            expect(await secrets.read(tomSecretsObjectSecretKeyHandle), isNull);
          } finally {
            await database.close();
            keys.dispose();
          }
        } finally {
          if (!stopped) await s.relay.stop(keepStorage: true);
          if (dir.existsSync()) await dir.delete(recursive: true);
        }
      });

      test('of two instances writing one vault from one head, only one '
          'wins', () async {
        final bucket = await _gcsBucket();
        final (secrets, closeSecrets) = await _emptySecrets();
        addTearDown(closeSecrets);
        final client = _unique('bravo');
        Future<TomSecretsObjectRealmStorage> instance() async =>
            TomSecretsObjectRealmStorage(
              await tomSecretsOpenObjectStore(
                _gcs(bucket),
                secrets,
                environment: metadata.environment,
              ),
              client,
              'main',
            );
        final r1 = await instance();
        final r2 = await instance();
        addTearDown(r1.store.close);
        addTearDown(r2.store.close);
        TomSecretsVaultIndex next(TomSecretsVaultIndex? i, List<int> b) =>
            TomSecretsVaultIndex('primary.kdbx', [
              {'blob': tomSecretsBlobId(b), 'size': b.length, 'version': '1'},
              ...?i?.versions,
            ]);
        // Both create the vault.
        final x = utf8.encode('x');
        final y = utf8.encode('y');
        final n1 = await r1.index('primary.kdbx');
        final n2 = await r2.index('primary.kdbx');
        await r1.write(next(n1, x), Uint8List.fromList(x), 2);
        await expectLater(
          r2.write(next(n2, y), Uint8List.fromList(y), 2),
          throwsA(isA<TomSecretsRealmWriteConflict>()),
        );
        // Both write the next version from the same head.
        final i1 = await r1.index('primary.kdbx');
        final i2 = await r2.index('primary.kdbx');
        final z = utf8.encode('z');
        final w = utf8.encode('w');
        await r2.write(next(i2, z), Uint8List.fromList(z), 2);
        await expectLater(
          r1.write(next(i1, w), Uint8List.fromList(w), 2),
          throwsA(isA<TomSecretsRealmWriteConflict>()),
        );
        expect(
          (await r1.index('primary.kdbx'))!.head!['blob'],
          tomSecretsBlobId(z),
        );
        await r1.store.deletePrefix('clients/$client');
      });
    },
  );
}
