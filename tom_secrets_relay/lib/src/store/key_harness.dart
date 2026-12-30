// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service's test harness (protocol.md 6.33): a tsm
/// server for another product's integration tests (Tom UAM's test stack),
/// started with `tom_secrets_relay keyharness`. It holds one test tenant
/// (client `test-tenant`, realm `keys`, vault `uam`, key `tenant-key`), a
/// demo OIDC issuer the tenant trusts (subject `tom-uam`, audience
/// `tsm-key-service`) that mints tokens on request, and a principal granted
/// encrypt, decrypt, read, rotate and import on the key.
///
/// - **The service:** `http://<host>:<port>/v1/keys`, through a proxy the
///   controls cut: an unreachable service on demand.
/// - **The controls:** on the control port, `GET /state`, `POST /token`
///   (`{subject?, audience?, lifetimeSeconds?}`), `POST /control/<action>`
///   for `disable`, `enable`, `delete`, `rotate`, `revoke-grant`, `grant`,
///   `cut`, `restore`, and `grant-import` (`{"key": "keys/uam/<name>"}` or
///   `?key=`: the principal granted the key operations and `import` at
///   another path of the harness vault, for a key it imports there); the
///   issuer at `/issuer`.
///
/// Demo data only; never for real keys (an open relay without TLS).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_server/tom_core_server.dart' show TomBean;
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import '../config.dart';
import '../relay_app.dart';
import 'server_keys.dart';
import 'store_config.dart';
import 'store_service.dart';

/// The harness's test tenant, realm, vault and key.
abstract final class TomSecretsKeyHarnessNames {
  /// The client.
  static const client = 'test-tenant';

  /// The realm.
  static const realm = 'keys';

  /// The vault.
  static const vault = 'uam';

  /// The key.
  static const key = 'tenant-key';

  /// The key's path.
  static const path = '$realm/$vault/$key';

  /// The trusted subject.
  static const subject = 'tom-uam';

  /// The trusted audience.
  static const audience = 'tsm-key-service';

  /// The principal (the trust's id).
  static const principal = 'uam';

  /// What the principal is granted on the key.
  static const ops = ['decrypt', 'encrypt', 'import', 'read', 'rotate'];
}

/// A running key service harness.
final class TomSecretsKeyHarness {
  TomSecretsKeyHarness._(
    this._app,
    this._storage,
    this._host,
    this._port,
    this._control,
    this._issuerKey,
    this._admin,
    this._server,
  );

  /// Starts it: the service's proxy on [port] and the controls on
  /// [controlPort] of [host] (`0` a free port; `0.0.0.0` in a container),
  /// its storage in a fresh temporary directory. Reflection and the runtime
  /// must be initialised (the relay's `main` does).
  static Future<TomSecretsKeyHarness> start({
    String host = '127.0.0.1',
    int port = 0,
    int controlPort = 0,
  }) async {
    TomBean.resetBeanContext();
    final storage = await Directory.systemTemp.createTemp('tsm_key_harness');
    final configuration = TomSecretsRelayServerConfiguration([
      'port=0',
      'host=127.0.0.1',
    ]);
    configuration
      ..port = 0
      ..host = '127.0.0.1'
      ..listenToAnyIp = false
      ..exitOnShutdownSignal = false
      ..relaySettings = const TomSecretsRelayConfig(
        mode: TomSecretsRelayMode.open,
        requestsPerSecond: 1000,
        requestsPerMinute: 100000,
        requestsPerDay: 1000000,
      ).withStorage(storage.path)
      ..storeSettings = const TomSecretsStoreConfig(enabled: true);
    final app = await TomSecretsRelayApp.start(configuration);
    final control = await HttpServer.bind(host, controlPort);
    final random = Random.secure();
    final admin = await TomSecretsApproverKey.fromSeeds(
      [for (var i = 0; i < 32; i++) random.nextInt(256)],
      [for (var i = 0; i < 32; i++) random.nextInt(256)],
    );
    final identity =
        jsonDecode(
              await _get(Uri.parse('http://127.0.0.1:${app.port}/v1/identity')),
            )
            as Map;
    final harness = TomSecretsKeyHarness._(
      app,
      storage,
      host,
      port,
      control,
      _makeIssuerKey(random),
      admin,
      '${identity['fingerprint']}',
    );
    control.listen(harness._serveControl);
    await harness._setUp();
    await harness._openProxy();
    return harness;
  }

  final TomSecretsRelayApp _app;
  final Directory _storage;
  final String _host;
  int _port;
  final HttpServer _control;
  final pc.AsymmetricKeyPair<pc.RSAPublicKey, pc.RSAPrivateKey> _issuerKey;
  final TomSecretsApproverKey _admin;
  final String _server;
  ServerSocket? _proxy;
  final Set<Socket> _open = {};

  /// The service's port (the proxy's).
  int get port => _port;

  /// The controls' port.
  int get controlPort => _control.port;

  String get _visibleHost => _host == '0.0.0.0' ? '127.0.0.1' : _host;

  /// The service's address.
  Uri get serviceUrl => Uri.parse('http://$_visibleHost:$_port');

  /// The demo issuer's URL.
  String get issuer => 'http://127.0.0.1:${_control.port}/issuer';

  /// The key's reference, as Tom UAM's `keyReference` names it.
  String get keyReference =>
      'tsm-key:$serviceUrl/${TomSecretsKeyHarnessNames.client}/'
      '${TomSecretsKeyHarnessNames.path}';

  /// What `GET /state` answers.
  Map<String, Object?> get state => {
    'service': '$serviceUrl',
    'control': 'http://$_visibleHost:${_control.port}',
    'serverIdentity': _server,
    'client': TomSecretsKeyHarnessNames.client,
    'key': TomSecretsKeyHarnessNames.path,
    'keyReference': keyReference,
    'issuer': issuer,
    'subject': TomSecretsKeyHarnessNames.subject,
    'audience': TomSecretsKeyHarnessNames.audience,
    'principal': TomSecretsKeyHarnessNames.principal,
    'reachable': _proxy != null,
  };

  static pc.AsymmetricKeyPair<pc.RSAPublicKey, pc.RSAPrivateKey> _makeIssuerKey(
    Random random,
  ) {
    final generator = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          pc.FortunaRandom()..seed(
            pc.KeyParameter(
              Uint8List.fromList([
                for (var i = 0; i < 32; i++) random.nextInt(256),
              ]),
            ),
          ),
        ),
      );
    final pair = generator.generateKeyPair();
    return pc.AsymmetricKeyPair(pair.publicKey, pair.privateKey);
  }

  static Future<String> _get(Uri uri) async {
    final client = HttpClient();
    try {
      final r = await (await client.getUrl(uri)).close();
      return await r.transform(utf8.decoder).join();
    } finally {
      client.close();
    }
  }

  Future<Map<String, Object?>> _post(String path, Object body) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        Uri.parse('http://127.0.0.1:${_app.port}$path'),
      );
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
      final r = await request.close();
      return (jsonDecode(await r.transform(utf8.decoder).join()) as Map)
          .cast<String, Object?>();
    } finally {
      client.close();
    }
  }

  static String _time() => DateTime.now()
      .toUtc()
      .toIso8601String()
      .replaceFirst(RegExp(r'\.\d+'), '');

  String _nonce() {
    final r = Random.secure();
    return base64.encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
  }

  /// A client-admin request of the test tenant's admin device.
  Future<Map<String, Object?>> tenant(Map<String, Object?> body) async {
    final client = TomSecretsKeyHarnessNames.client;
    final signed = await tomSecretsSignStoreObject(
      _admin,
      TomSecretsStoreLabels.request,
      {
        'server': _server,
        'client': client,
        'device': 'harness',
        'keyId': _admin.keyId,
        'body': jsonEncode({'client': client, ...body}),
        'nonce': _nonce(),
        'time': _time(),
      },
    );
    return _post(
      '/v1/store/ops',
      {'op': 'store.signed', ...signed}..remove('server'),
    );
  }

  Future<void> _setUp() async {
    final owner = (await TomSecretsServerKeys.loadOwner(
      p.join(_storage.path, 'store', 'keys'),
    ))!;
    final client = TomSecretsKeyHarnessNames.client;
    await _post(
      '/v1/owner',
      await TomSecretsStoreService.signOwnerRequest(owner, _server, {
        'op': 'owner.client.create',
        'client': client,
        'name': 'Test tenant',
        'policy': {
          'maxRealms': 2,
          'storageKinds': ['local'],
        },
        'admin': {
          'device': 'harness',
          'approverKey': _admin.publicKey.toJson(),
        },
      }),
    );
    final devices = await tomSecretsSignStoreObject(
      _admin,
      TomSecretsStoreLabels.devices,
      {
        'server': _server,
        'client': client,
        'realm': TomSecretsKeyHarnessNames.realm,
        'vault': 'primary.kdbx',
        'version': '1',
        'devices': [
          {
            'device': 'harness',
            'role': 'approver',
            'access': 'write',
            'approverKey': _admin.publicKey.toJson(),
            'approverKeyId': _admin.keyId,
          },
        ],
        'admin': 'harness',
        'issued': _time(),
      },
    );
    for (final body in [
      {
        'op': 'store.realm.create',
        'realm': TomSecretsKeyHarnessNames.realm,
        'storage': 'local',
        'devices': devices,
      },
      {
        'op': 'key.trust.set',
        'trust': {
          'id': TomSecretsKeyHarnessNames.principal,
          'kind': 'oidc',
          'issuer': issuer,
          'subject': TomSecretsKeyHarnessNames.subject,
          'audience': TomSecretsKeyHarnessNames.audience,
        },
      },
      {'op': 'key.create', 'key': TomSecretsKeyHarnessNames.path},
      _grant,
    ]) {
      final answer = await tenant(body);
      if (answer['op'] == 'error') {
        throw StateError('key harness: ${body['op']} refused: $answer');
      }
    }
  }

  Map<String, Object?> get _grant => {
    'op': 'key.grant.set',
    'key': TomSecretsKeyHarnessNames.path,
    'principal': TomSecretsKeyHarnessNames.principal,
    'ops': TomSecretsKeyHarnessNames.ops,
  };

  // ── The proxy ──────────────────────────────────────────────────────────

  Future<void> _openProxy() async {
    final proxy = await ServerSocket.bind(_host, _port);
    _port = proxy.port;
    _proxy = proxy;
    proxy.listen((incoming) async {
      _open.add(incoming);
      try {
        final outgoing = await Socket.connect('127.0.0.1', _app.port);
        _open.add(outgoing);
        incoming.cast<List<int>>().pipe(outgoing).ignore();
        outgoing.cast<List<int>>().pipe(incoming).ignore();
        unawaited(outgoing.done.whenComplete(() => _open.remove(outgoing)));
      } on Object {
        incoming.destroy();
      }
      unawaited(incoming.done.whenComplete(() => _open.remove(incoming)));
    });
  }

  /// Makes the service unreachable: its port closed, its connections
  /// dropped.
  Future<void> cut() async {
    final proxy = _proxy;
    _proxy = null;
    await proxy?.close();
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
  }

  /// Makes it reachable again on the same port.
  Future<void> restore() async {
    if (_proxy == null) await _openProxy();
  }

  // ── The controls ───────────────────────────────────────────────────────

  /// An identity token of the demo issuer.
  String token({
    String subject = TomSecretsKeyHarnessNames.subject,
    String audience = TomSecretsKeyHarnessNames.audience,
    Duration lifetime = const Duration(minutes: 10),
  }) {
    String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final input =
        '${b64(utf8.encode(jsonEncode({'alg': 'RS256', 'typ': 'JWT', 'kid': 'harness'})))}'
        '.${b64(utf8.encode(jsonEncode({'iss': issuer, 'sub': subject, 'aud': audience, 'iat': now, 'nbf': now, 'exp': now + lifetime.inSeconds})))}';
    final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
      ..init(
        true,
        pc.PrivateKeyParameter<pc.RSAPrivateKey>(_issuerKey.privateKey),
      );
    return '$input.${b64(signer.generateSignature(Uint8List.fromList(utf8.encode(input))).bytes)}';
  }

  /// One of the control actions: `disable`, `enable`, `delete`, `rotate`,
  /// `revoke-grant`, `grant`, `cut`, `restore` on the harness key, and
  /// `grant-import`, which grants the principal [TomSecretsKeyHarnessNames.ops]
  /// (with `import`) at [path], a path `keys/uam/<name>` of the harness
  /// vault, where the principal may then import a key. Answers what the
  /// tenant's request answered.
  Future<Map<String, Object?>> control(String action, {String? path}) async {
    if (action == 'grant-import') return grantImport(path);
    const key = TomSecretsKeyHarnessNames.path;
    return switch (action) {
      'disable' => tenant({'op': 'key.disable', 'key': key}),
      'enable' => tenant({'op': 'key.enable', 'key': key}),
      'delete' => tenant({'op': 'key.delete', 'key': key, 'confirm': key}),
      'rotate' => tenant({'op': 'key.rotate', 'key': key}),
      'revoke-grant' => tenant({
        'op': 'key.grant.revoke',
        'key': key,
        'principal': TomSecretsKeyHarnessNames.principal,
      }),
      'grant' => tenant(_grant),
      'cut' => cut().then((_) => {'op': 'key.done', 'reachable': false}),
      'restore' => restore().then((_) => {'op': 'key.done', 'reachable': true}),
      _ => Future.value({
        'op': 'error',
        'kind': 'invalid_input',
        'message': 'no control $action',
      }),
    };
  }

  /// The principal granted [TomSecretsKeyHarnessNames.ops] at [key], a
  /// path `keys/uam/<name>` of the harness vault (no key need exist there:
  /// the principal imports one). Any other path is refused (`invalid_input`).
  Future<Map<String, Object?>> grantImport(String? key) async {
    const vault =
        '${TomSecretsKeyHarnessNames.realm}/${TomSecretsKeyHarnessNames.vault}/';
    final name = key != null && key.startsWith(vault)
        ? key.substring(vault.length)
        : null;
    if (name == null ||
        name.isEmpty ||
        name.contains('/') ||
        !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name)) {
      return {
        'op': 'error',
        'kind': 'invalid_input',
        'message': 'grant-import takes a key path $vault<name>, not $key',
      };
    }
    return tenant({
      'op': 'key.grant.set',
      'key': key,
      'principal': TomSecretsKeyHarnessNames.principal,
      'ops': TomSecretsKeyHarnessNames.ops,
    });
  }

  static String _b64u(BigInt v) {
    var hex = v.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    return base64Url
        .encode([
          for (var i = 0; i < hex.length; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ])
        .replaceAll('=', '');
  }

  Future<void> _serveControl(HttpRequest r) async {
    Object answer;
    var status = 200;
    try {
      final path = r.uri.path;
      if (r.method == 'GET' && path == '/state') {
        answer = state;
      } else if (path == '/issuer/.well-known/openid-configuration') {
        answer = {'issuer': issuer, 'jwks_uri': '$issuer/keys'};
      } else if (path == '/issuer/keys') {
        answer = {
          'keys': [
            {
              'kty': 'RSA',
              'kid': 'harness',
              'use': 'sig',
              'alg': 'RS256',
              'n': _b64u(_issuerKey.publicKey.modulus!),
              'e': _b64u(_issuerKey.publicKey.exponent!),
            },
          ],
        };
      } else if (r.method == 'POST' && path == '/token') {
        final text = await utf8.decoder.bind(r).join();
        final body = text.isEmpty
            ? const <String, Object?>{}
            : (jsonDecode(text) as Map).cast<String, Object?>();
        answer = {
          'token': token(
            subject:
                body['subject'] as String? ?? TomSecretsKeyHarnessNames.subject,
            audience:
                body['audience'] as String? ??
                TomSecretsKeyHarnessNames.audience,
            lifetime: Duration(
              seconds: (body['lifetimeSeconds'] as num?)?.toInt() ?? 600,
            ),
          ),
        };
      } else if (r.method == 'POST' && path.startsWith('/control/')) {
        final text = await utf8.decoder.bind(r).join();
        final body = text.trim().isEmpty ? null : jsonDecode(text);
        answer = await control(
          path.substring('/control/'.length),
          path:
              (body is Map ? body['key'] as String? : null) ??
              r.uri.queryParameters['key'],
        );
        if (answer is Map && answer['op'] == 'error') status = 400;
      } else {
        status = 404;
        answer = {'op': 'error', 'kind': 'not_found', 'message': path};
      }
    } on Object catch (e) {
      status = 500;
      answer = {'op': 'error', 'kind': 'unavailable', 'message': '$e'};
    }
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(answer));
    await r.response.close();
  }

  /// Stops it and deletes its storage.
  Future<void> stop() async {
    await cut();
    await _control.close(force: true);
    await _app.stop();
    if (_storage.existsSync()) await _storage.delete(recursive: true);
  }
}
