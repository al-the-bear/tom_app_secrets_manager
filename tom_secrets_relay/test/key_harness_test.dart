// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The key service's test harness (protocol.md 6.33, the operator
/// guide's "The key service's test harness"): its state, a token from its
/// issuer, a wrap and unwrap with its test key, the controls that disable,
/// enable and delete the key, revoke the grant, and cut and restore the
/// service; `grant-import`, which lets the principal import a key at
/// another path of the harness vault. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show RSAPublicKey;
import 'package:test/test.dart';
import 'package:tom_crypto/tom_crypto.dart' show TomRsaAesKeyWrap;
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

void main() {
  late TomSecretsKeyHarness harness;

  setUp(() async {
    RelayHarness.initialise();
    harness = await TomSecretsKeyHarness.start();
  });

  tearDown(() => harness.stop());

  Future<({int status, Map<String, Object?> json})> http(
    Uri uri, {
    Object? body,
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient();
    try {
      final request = body == null
          ? await client.getUrl(uri)
          : await client.postUrl(uri);
      headers.forEach(request.headers.set);
      if (body != null) request.add(utf8.encode(jsonEncode(body)));
      final r = await request.close();
      return (
        status: r.statusCode,
        json: (jsonDecode(await r.transform(utf8.decoder).join()) as Map)
            .cast<String, Object?>(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<String> token() async =>
      '${(await http(Uri.parse('http://127.0.0.1:${harness.controlPort}/token'), body: {})).json['token']}';

  Future<({int status, Map<String, Object?> json})> keys(
    String op, [
    Map<String, Object?> fields = const {},
    String key = 'keys/uam/tenant-key',
  ]) async => http(
    harness.serviceUrl.resolve('/v1/keys'),
    body: {'op': op, 'client': 'test-tenant', 'key': key, ...fields},
    headers: {
      'authorization': 'Bearer ${await token()}',
      'content-type': 'application/json',
    },
  );

  Future<void> control(String action) async => expect(
    (await http(
      Uri.parse('http://127.0.0.1:${harness.controlPort}/control/$action'),
      body: {},
    )).status,
    200,
  );

  test('its state names the key reference, the issuer and the principal; '
      'a wrap and unwrap with a token of its issuer', () async {
    final state = (await http(
      Uri.parse('http://127.0.0.1:${harness.controlPort}/state'),
    )).json;
    expect(
      state['keyReference'],
      'tsm-key:${harness.serviceUrl}/test-tenant/keys/uam/tenant-key',
    );
    expect(state['reachable'], isTrue);
    final w = await keys('key.wrap', {
      'plaintext': base64.encode([1, 2, 3]),
    });
    expect(w.status, 200, reason: '${w.json}');
    final u = await keys('key.unwrap', {'ciphertext': w.json['ciphertext']});
    expect(base64.decode('${u.json['plaintext']}'), [1, 2, 3]);
  });

  test('the controls: disable, enable, revoke the grant, grant again, '
      'delete; cut and restore the service', () async {
    await control('disable');
    expect((await keys('key.status')).json['state'], 'disabled');
    expect(
      (await keys('key.wrap', {
        'plaintext': base64.encode([1]),
      })).json['kind'],
      'key_disabled',
    );
    await control('enable');
    await control('revoke-grant');
    expect((await keys('key.status')).json['kind'], 'not_authorized');
    await control('grant');
    await control('rotate');
    expect((await keys('key.version')).json['current'], 2);
    await control('cut');
    await expectLater(keys('key.status'), throwsA(isA<SocketException>()));
    await control('restore');
    expect((await keys('key.status')).json['state'], 'enabled');
    await control('delete');
    expect((await keys('key.status')).json['state'], 'deleted');
    expect(
      (await keys('key.wrap', {
        'plaintext': base64.encode([1]),
      })).json['kind'],
      'key_deleted',
    );
  });

  test('grant-import: the principal imports a key at another path of the '
      'harness vault, confirms it and wraps with it; other paths are '
      'refused', () async {
    const path = 'keys/uam/imported';
    BigInt big(Object? text) {
      var v = BigInt.zero;
      for (final b in base64Url.decode(base64Url.normalize('$text'))) {
        v = (v << 8) | BigInt.from(b);
      }
      return v;
    }

    final ik = await keys('key.importKey', const {}, 'keys/uam');
    expect(ik.status, 200, reason: '${ik.json}');
    final jwk = (ik.json['jwk']! as Map).cast<String, Object?>();
    final public = RSAPublicKey(big(jwk['n']), big(jwk['e']));
    final material = Uint8List.fromList(
      List.generate(32, (_) => Random.secure().nextInt(256)),
    );
    Future<({int status, Map<String, Object?> json})> import() =>
        keys('key.import', {
          'kid': ik.json['kid'],
          'wrapped': base64.encode(TomRsaAesKeyWrap.wrap(public, material)),
        }, path);
    // Not granted there yet.
    expect((await import()).json['kind'], 'not_authorized');

    final control = Uri.parse(
      'http://127.0.0.1:${harness.controlPort}/control/grant-import',
    );
    final granted = await http(control, body: {'key': path});
    expect(granted.status, 200, reason: '${granted.json}');
    expect(granted.json['ops'], [
      'decrypt',
      'encrypt',
      'import',
      'read',
      'rotate',
    ]);
    final imported = await import();
    expect(imported.json['state'], 'pending', reason: '${imported.json}');
    expect(
      (await keys('key.confirm', const {}, path)).json['state'],
      'enabled',
    );
    final w = await keys('key.wrap', {
      'plaintext': base64.encode([4, 2]),
    }, path);
    expect(w.status, 200, reason: '${w.json}');
    final u = await keys('key.unwrap', {
      'ciphertext': w.json['ciphertext'],
    }, path);
    expect(base64.decode('${u.json['plaintext']}'), [4, 2]);

    // The path as a query, too; only paths of the harness vault.
    expect(
      (await http(
        control.replace(query: 'key=keys/uam/second'),
        body: {},
      )).status,
      200,
    );
    for (final other in ['keys/other/x', 'keys/uam/a/b', 'keys/uam/', '']) {
      final refused = await http(control, body: {'key': other});
      expect(refused.status, 400, reason: other);
      expect(refused.json['kind'], 'invalid_input', reason: other);
    }
    expect((await http(control, body: {})).status, 400);
  });
}
