// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** K4 (protocol.md 6.26): the server's key files wrapped by a cloud
/// KMS, against a fake of each provider's REST shape in the test's
/// process: AWS KMS (`TrentService.Encrypt` / `Decrypt` signed with SigV4,
/// the encryption context), Google Cloud KMS (`:encrypt` / `:decrypt`, the
/// metadata server's token, the associated data) and Azure Key Vault
/// (`wrapkey` / `unwrapkey`, the managed identity's token). For each: the
/// key files are written wrapped (no secret in the clear), a restart with
/// the identity that may unwrap starts with the same keys, one without it
/// fails with what to do. `keys wrap` converts the files of a server that
/// kept them in the clear; a file in the clear with `keys.kms` set, and a
/// wrapped one without it, are refused. Demo keys and fake clouds only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

/// A fake cloud: the KMS of [provider] and its identity endpoint on one
/// loopback port. Only [allowed] (an access key id or a token) may use the
/// key; a "wrapped" key names the binding and the key reversed.
final class _FakeCloud {
  _FakeCloud._(this.server, this.provider);

  static Future<_FakeCloud> start(String provider) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final cloud = _FakeCloud._(server, provider);
    server.listen(cloud._handle);
    return cloud;
  }

  final HttpServer server;
  final String provider;

  /// The credential the KMS accepts.
  String allowed = 'allowed';

  /// The identity the identity endpoint hands out (a token).
  String identity = 'allowed';

  /// How many unwraps were made.
  int unwraps = 0;

  /// The token requests Entra ID's token endpoint answered (AKS workload
  /// identity): each request's form fields.
  final List<Map<String, String>> workloadRequests = [];

  /// The federated token the token endpoint accepts as the client
  /// assertion, and the client it accepts it for.
  static const federatedToken = 'demo-projected-service-account-token';
  static const podClientId = 'pod-identity-client-id';

  String get base => 'http://127.0.0.1:${server.port}';

  String get kms => switch (provider) {
    'aws' => 'aws:arn:aws:kms:eu-central-1:111122223333:key/demo-tsm',
    'gcp' =>
      'gcp:projects/acme-demo/locations/europe-west3/keyRings/tsm/'
          'cryptoKeys/server',
    _ => 'azure:$base/keys/tsm-server',
  };

  /// The server's environment with the identity: AWS static keys, the
  /// metadata host, the App Service identity endpoint.
  Map<String, String> environment(String who) => switch (provider) {
    'aws' => {
      'AWS_ACCESS_KEY_ID': who,
      'AWS_SECRET_ACCESS_KEY': 'demo-secret-of-$who',
    },
    'gcp' => {'GCE_METADATA_HOST': '127.0.0.1:${server.port}'},
    _ => {
      'IDENTITY_ENDPOINT': '$base/identity',
      'IDENTITY_HEADER': 'demo-identity-header',
    },
  };

  TomSecretsKmsConfig get config => TomSecretsKmsConfig.fromMap({
    'kms': kms,
    if (provider != 'azure') 'kmsEndpoint': '$base/',
  })!;

  static String _wrap(String binding, List<int> key) => base64.encode(
    utf8.encode(
      jsonEncode({'b': binding, 'k': base64.encode(key.reversed.toList())}),
    ),
  );

  static List<int>? _unwrap(String binding, String wrapped) {
    final m = jsonDecode(utf8.decode(base64.decode(wrapped))) as Map;
    if (m['b'] != binding) return null;
    return base64.decode(m['k'] as String).reversed.toList();
  }

  Future<void> _handle(HttpRequest request) async {
    final r = request.response..headers.contentType = ContentType.json;
    final text = await utf8.decodeStream(request);
    if (request.uri.path == '/demo-tenant/oauth2/v2.0/token') {
      // Entra ID's token endpoint: the federated token as a JWT-bearer
      // client assertion, for the pod's own identity.
      final form = Uri.splitQueryString(text);
      workloadRequests.add(form);
      final ok =
          form['grant_type'] == 'client_credentials' &&
          form['client_id'] == podClientId &&
          form['client_assertion_type'] ==
              'urn:ietf:params:oauth:client-assertion-type:jwt-bearer' &&
          form['client_assertion'] == federatedToken;
      r.statusCode = ok ? 200 : 401;
      r.write(
        jsonEncode(
          ok
              ? {'access_token': allowed, 'expires_in': 3600}
              : {'error': 'invalid_client'},
        ),
      );
      await r.close();
      return;
    }
    final body = text.isEmpty ? const {} : jsonDecode(text) as Map;
    void deny(int status, Map<String, Object?> json) {
      r.statusCode = status;
      r.write(jsonEncode(json));
    }

    final path = request.uri.path;
    final auth = request.headers.value('authorization') ?? '';
    switch (provider) {
      case 'aws':
        final target = request.headers.value('x-amz-target');
        if (!auth.contains('Credential=$allowed/')) {
          deny(400, {
            '__type': 'AccessDeniedException',
            'message': 'not authorized to use the key',
          });
        } else if (target == 'TrentService.Encrypt') {
          r.write(
            jsonEncode({
              'CiphertextBlob': _wrap(
                jsonEncode(body['EncryptionContext']),
                base64.decode(body['Plaintext'] as String),
              ),
            }),
          );
        } else if (target == 'TrentService.Decrypt') {
          unwraps++;
          final key = _unwrap(
            jsonEncode(body['EncryptionContext']),
            body['CiphertextBlob'] as String,
          );
          key == null
              ? deny(400, {'__type': 'InvalidCiphertextException'})
              : r.write(jsonEncode({'Plaintext': base64.encode(key)}));
        }
      case 'gcp':
        if (path.startsWith('/computeMetadata/')) {
          r.write(jsonEncode({'access_token': identity, 'expires_in': 3600}));
        } else if (auth != 'Bearer $allowed') {
          deny(403, {
            'error': {
              'code': 403,
              'status': 'PERMISSION_DENIED',
              'message':
                  'Permission cloudkms.cryptoKeyVersions.useToDecrypt '
                  'denied',
            },
          });
        } else if (path.endsWith(':encrypt')) {
          r.write(
            jsonEncode({
              'ciphertext': _wrap(
                '${body['additionalAuthenticatedData']}',
                base64.decode(body['plaintext'] as String),
              ),
            }),
          );
        } else if (path.endsWith(':decrypt')) {
          unwraps++;
          final key = _unwrap(
            '${body['additionalAuthenticatedData']}',
            body['ciphertext'] as String,
          );
          key == null
              ? deny(400, {
                  'error': {'status': 'INVALID_ARGUMENT'},
                })
              : r.write(jsonEncode({'plaintext': base64.encode(key)}));
        }
      default:
        if (path == '/identity') {
          r.write(jsonEncode({'access_token': identity, 'expires_in': '3600'}));
        } else if (auth != 'Bearer $allowed') {
          deny(403, {
            'error': {'code': 'Forbidden', 'message': 'no access to the key'},
          });
        } else if (request.method == 'GET' && path == '/keys/tsm-server') {
          r.write(
            jsonEncode({
              'key': {'kid': '$base/keys/tsm-server/v1'},
            }),
          );
        } else if (path == '/keys/tsm-server/v1/wrapkey') {
          r.write(
            jsonEncode({
              'kid': '$base/keys/tsm-server/v1',
              'value': base64Url
                  .encode(
                    utf8.encode(
                      _wrap('azure', _b64url(body['value'] as String)),
                    ),
                  )
                  .replaceAll('=', ''),
            }),
          );
        } else if (path == '/keys/tsm-server/v1/unwrapkey') {
          unwraps++;
          final key = _unwrap(
            'azure',
            utf8.decode(_b64url(body['value'] as String)),
          );
          r.write(
            jsonEncode({
              'kid': '$base/keys/tsm-server/v1',
              'value': base64Url.encode(key!).replaceAll('=', ''),
            }),
          );
        } else {
          deny(404, {
            'error': {'code': 'NotFound'},
          });
        }
    }
    await r.close();
  }

  static List<int> _b64url(String s) =>
      base64Url.decode(base64Url.normalize(s));

  Future<void> close() => server.close(force: true);
}

void main() {
  Future<String> fingerprint(RelayHarness relay) async =>
      (RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
              as Map)['fingerprint']!
          as String;

  for (final provider in ['aws', 'gcp', 'azure']) {
    group('$provider: the keys wrapped by the KMS', () {
      late _FakeCloud cloud;
      setUp(() async => cloud = await _FakeCloud.start(provider));
      tearDown(() => cloud.close());

      test('are written wrapped, start again with the identity that may '
          'unwrap, and not without it', () async {
        final relay = await RelayHarness.start(
          _relay,
          store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
          environment: cloud.environment('allowed'),
        );
        final id = await fingerprint(relay);
        // The link key too, made at its first use.
        expect((await relay.send('GET', '/v1/server-key')).status, 200);
        final keys = p.join(relay.storage.path, 'store', 'keys');
        for (final name in [
          tomSecretsServerIdentityFile,
          tomSecretsOwnerKeyFile,
          tomSecretsServerLinkKeyFile,
        ]) {
          final json =
              jsonDecode(File(p.join(keys, name)).readAsStringSync()) as Map;
          expect(json['kms'], cloud.config.name, reason: name);
          expect(json.containsKey('secretKey'), isFalse, reason: name);
          expect(json.containsKey('seed'), isFalse, reason: name);
          expect(json['wrappedKey'], isA<String>(), reason: name);
        }
        await relay.stop(keepStorage: true);

        final again = await RelayHarness.start(
          _relay,
          storage: relay.storage,
          store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
          environment: cloud.environment('allowed'),
        );
        expect(await fingerprint(again), id);
        expect(cloud.unwraps, greaterThanOrEqualTo(2));
        await again.stop(keepStorage: true);

        // Another account's identity: the KMS refuses, the server stops.
        cloud.identity = 'another-account';
        await expectLater(
          RelayHarness.start(
            _relay,
            storage: relay.storage,
            store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
            environment: cloud.environment('another-account'),
          ),
          throwsA(
            isA<TomSecretsKeyWrapException>().having(
              (e) => e.message,
              'message',
              contains('refused to unwrap'),
            ),
          ),
        );
        await relay.storage.delete(recursive: true);
      });
    });
  }

  group('azure: AKS workload identity', () {
    late _FakeCloud cloud;
    late Directory tokens;
    setUp(() async {
      cloud = await _FakeCloud.start('azure');
      tokens = await Directory.systemTemp.createTemp('tsm_relay_wi_');
    });
    tearDown(() async {
      await cloud.close();
      await tokens.delete(recursive: true);
    });

    test('the key is wrapped with the pod\'s own identity, not the node '
        'pool\'s', () async {
      final token = File(p.join(tokens.path, 'azure-identity-token'))
        ..writeAsStringSync(_FakeCloud.federatedToken);
      // The node pool's managed identity answers too, but may not use the
      // key: only the pod's identity may.
      cloud.identity = 'node-pool';
      final environment = {
        ...cloud.environment('node-pool'),
        'AZURE_FEDERATED_TOKEN_FILE': token.path,
        'AZURE_CLIENT_ID': _FakeCloud.podClientId,
        'AZURE_TENANT_ID': 'demo-tenant',
        'AZURE_AUTHORITY_HOST': '${cloud.base}/',
      };
      final relay = await RelayHarness.start(
        _relay,
        store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
        environment: environment,
      );
      final id = await fingerprint(relay);
      await relay.stop(keepStorage: true);
      expect(cloud.workloadRequests, isNotEmpty);
      expect(
        cloud.workloadRequests.first['scope'],
        'https://vault.azure.net/.default',
      );

      final again = await RelayHarness.start(
        _relay,
        storage: relay.storage,
        store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
        environment: environment,
      );
      expect(await fingerprint(again), id);
      expect(cloud.unwraps, greaterThanOrEqualTo(1));
      await again.stop(keepStorage: true);

      // Without the workload identity's variables the node pool's identity
      // is used, which the key refuses.
      await expectLater(
        RelayHarness.start(
          _relay,
          storage: relay.storage,
          store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
          environment: cloud.environment('node-pool'),
        ),
        throwsA(isA<TomSecretsKeyWrapException>()),
      );
      await relay.storage.delete(recursive: true);
    });
  });

  group('keys wrap', () {
    late _FakeCloud cloud;
    setUp(() async => cloud = await _FakeCloud.start('aws'));
    tearDown(() => cloud.close());

    test('converts the keys of a server that kept them in the clear; a file '
        'in the clear with keys.kms, and a wrapped one without, are '
        'refused', () async {
      final relay = await RelayHarness.start(_relay);
      final id = await fingerprint(relay);
      expect((await relay.send('GET', '/v1/server-key')).status, 200);
      await relay.stop(keepStorage: true);

      // keys.kms set, the files in the clear: refused before anything.
      await expectLater(
        RelayHarness.start(
          _relay,
          storage: relay.storage,
          store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
          environment: cloud.environment('allowed'),
        ),
        throwsA(
          isA<TomSecretsKeyWrapException>().having(
            (e) => e.message,
            'message',
            contains('keys wrap --kms'),
          ),
        ),
      );

      RelayHarness.initialise();
      final configuration =
          TomSecretsRelayServerConfiguration(['host=127.0.0.1'])
            ..relaySettings = _relay.withStorage(relay.storage.path)
            ..storeSettings = TomSecretsStoreConfig(
              enabled: true,
              kms: cloud.config,
            );
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await tomSecretsOwnerCommand(
        ['keys', 'wrap', '--kms', cloud.kms],
        configuration,
        out: out,
        err: err,
        environment: cloud.environment('allowed'),
      );
      expect(code, 0, reason: '$out$err');
      expect('$out', contains('kms: ${cloud.kms}'));
      expect(
        RegExp('wrapped by').allMatches('$out').length,
        3,
        reason: 'identity, owner and link key: $out',
      );
      final keys = p.join(relay.storage.path, 'store', 'keys');
      expect(
        File(p.join(keys, tomSecretsOwnerKeyFile)).readAsStringSync(),
        isNot(contains('secretKey')),
      );

      // Without keys.kms the wrapped files are refused.
      await expectLater(
        RelayHarness.start(_relay, storage: relay.storage),
        throwsA(
          isA<TomSecretsKeyWrapException>().having(
            (e) => e.message,
            'message',
            contains('set keys.kms'),
          ),
        ),
      );
      final wrapped = await RelayHarness.start(
        _relay,
        storage: relay.storage,
        store: TomSecretsStoreConfig(enabled: true, kms: cloud.config),
        environment: cloud.environment('allowed'),
      );
      expect(await fingerprint(wrapped), id);
      expect((await wrapped.send('GET', '/v1/server-key')).status, 200);
      await wrapped.stop();
    });
  });

  test('keys.kms is read and refused when malformed', () {
    final aws = TomSecretsKmsConfig.fromMap({
      'kms': 'aws:alias/tsm-server',
      'kmsRegion': 'eu-central-1',
    })!;
    expect(aws.provider, TomSecretsKmsProvider.aws);
    expect(aws.region, 'eu-central-1');
    expect(TomSecretsKmsConfig.fromMap({}), isNull);
    for (final bad in [
      'vault:transit/tsm',
      'aws:',
      'gcp:projects/acme/keys/x',
      'azure:not-a-url',
    ]) {
      expect(
        () => TomSecretsKmsConfig.fromMap({'kms': bad}),
        throwsA(isA<TomSecretsRelayConfigException>()),
        reason: bad,
      );
    }
    expect(
      () => TomSecretsKmsConfig.fromMap({
        'kms': 'aws:alias/x',
      })!.keyEncryptionKey(const {}),
      throwsA(
        isA<TomSecretsRelayConfigException>().having(
          (e) => e.key,
          'key',
          'keys.kmsRegion',
        ),
      ),
    );
  });
}
