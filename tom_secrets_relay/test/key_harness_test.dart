// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The key service's test harness (protocol.md 6.33, the operator
/// guide's "The key service's test harness"): its state, a token from its
/// issuer, a wrap and unwrap with its test key, the controls that disable,
/// enable and delete the key, revoke the grant, and cut and restore the
/// service. Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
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
  ]) async => http(
    harness.serviceUrl.resolve('/v1/keys'),
    body: {
      'op': op,
      'client': 'test-tenant',
      'key': 'keys/uam/tenant-key',
      ...fields,
    },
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
}
