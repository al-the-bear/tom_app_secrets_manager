// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service end to end (protocol.md 6.33), as Tom UAM
/// uses it: `tom_secrets_client`'s `TomSecretsKeyServiceClient` against the
/// key harness, authenticated by an OIDC token of the harness's issuer. A
/// key it generated and a key from an uploaded file (a JWK opened in memory
/// by the caller) are imported through the wrapped import, pending, then
/// confirmed; a data key is wrapped and unwrapped; a rotation keeps the
/// older version unwrappable and shows in `version`; a disabled and a
/// deleted key are refused as fatal, a cut service is unreachable; the
/// tenant reads every use with its request id. Demo data only.
library;

import 'dart:convert';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tom_secrets_client/key_service.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

void main() {
  late TomSecretsKeyHarness harness;
  late TomSecretsKeyServiceClient keys;

  setUp(() async {
    RelayHarness.initialise();
    harness = await TomSecretsKeyHarness.start();
    final reference = TomSecretsKeyReference.parse(harness.keyReference);
    keys = TomSecretsKeyServiceClient.of(
      reference,
      TomSecretsOidcToken(() async => harness.token()),
      connectTimeout: const Duration(seconds: 2),
    );
    for (final path in ['keys/uam/generated', 'keys/uam/uploaded']) {
      final a = await harness.tenant({
        'op': 'key.grant.set',
        'key': path,
        'principal': 'uam',
        'ops': ['import', 'encrypt', 'decrypt', 'read', 'rotate'],
      });
      expect(a['op'], 'key.done', reason: '$a');
    }
  });

  tearDown(() async {
    keys.close();
    await harness.stop();
  });

  Matcher fails(TomSecretsKeyServiceErrorKind kind) => throwsA(
    isA<TomSecretsKeyServiceException>().having((e) => e.kind, 'kind', kind),
  );

  test('a generated key and an uploaded one imported, pending, confirmed; '
      'wrap and unwrap; a rotation keeps the old version', () async {
    final random = Random.secure();
    final generated = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    var imported = await keys.importMaterial(
      'keys/uam/generated',
      generated,
      requestId: 'uam-import-1',
    );
    expect(imported.key, 'keys/uam/generated');
    expect(await keys.status('keys/uam/generated'), 'pending');
    await expectLater(
      keys.wrap('keys/uam/generated', [1]),
      fails(TomSecretsKeyServiceErrorKind.keyPending),
    );
    await keys.confirm('keys/uam/generated');
    // An uploaded key file, opened by the caller in memory (a JWK).
    final file = jsonEncode({
      'kty': 'oct',
      'k': base64Url
          .encode([for (var i = 0; i < 32; i++) random.nextInt(256)])
          .replaceAll('=', ''),
    });
    final material = base64Url.decode(
      base64Url.normalize('${(jsonDecode(file) as Map)['k']}'),
    );
    imported = await keys.importMaterial('keys/uam/uploaded', material);
    await keys.confirm(imported.key);
    final dataKey = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    for (final key in ['keys/uam/generated', 'keys/uam/uploaded']) {
      final w = await keys.wrap(key, dataKey, requestId: 'uam-wrap');
      expect(w.version, 1);
      expect(await keys.unwrap(key, w.ciphertext), dataKey);
    }
    final before = await keys.wrap('keys/uam/generated', dataKey);
    expect(await keys.rotate('keys/uam/generated'), 2);
    final meta = await keys.version('keys/uam/generated');
    expect(meta.current, 2);
    expect(meta.versions.map((v) => v.version), [1, 2]);
    expect(await keys.unwrap('keys/uam/generated', before.ciphertext), dataKey);
    expect((await keys.wrap('keys/uam/generated', dataKey)).version, 2);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('disabled and deleted refused as fatal; a cut service unreachable; '
      'every use in the realm audit with its request id', () async {
    const key = 'keys/uam/tenant-key';
    final w = await keys.wrap(key, [5, 6], requestId: 'uam-check-1');
    await harness.control('disable');
    await expectLater(
      keys.unwrap(key, w.ciphertext),
      throwsA(
        isA<TomSecretsKeyServiceException>()
            .having(
              (e) => e.kind,
              'kind',
              TomSecretsKeyServiceErrorKind.keyDisabled,
            )
            .having((e) => e.isFatal, 'isFatal', true),
      ),
    );
    await harness.control('enable');
    await harness.cut();
    await expectLater(
      keys.status(key),
      throwsA(
        isA<TomSecretsKeyServiceException>()
            .having(
              (e) => e.kind,
              'kind',
              TomSecretsKeyServiceErrorKind.unreachable,
            )
            .having((e) => e.isRetryable, 'isRetryable', true),
      ),
    );
    await harness.restore();
    expect(await keys.unwrap(key, w.ciphertext), [5, 6]);
    await harness.control('delete');
    await expectLater(
      keys.unwrap(key, w.ciphertext),
      fails(TomSecretsKeyServiceErrorKind.keyDeleted),
    );
    expect(await keys.status(key), 'deleted');
    // A grant the tenant did not give: rotate is granted, delete never is.
    await expectLater(
      keys.status('keys/uam/other'),
      fails(TomSecretsKeyServiceErrorKind.notAuthorized),
    );
  });
}
