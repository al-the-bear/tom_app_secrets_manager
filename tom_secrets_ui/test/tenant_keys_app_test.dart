// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service on the Servers screen (protocol.md 6.33)
/// against the fake service: the client a server vault names, its keys
/// created, rotated, disabled ("revoked"), enabled and deleted (the path
/// typed again; a tombstone stays), OIDC trusts (the issuer's discovery
/// checked once, a friendly error when it fails) and AWS ones, grants
/// ticked per principal and revoked, a trust removed with its grants, and
/// a client added by address with the server's words compared. Demo data
/// only.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;
  late TomSecretsHost host;
  final checked = <String>[];
  final serverKey = base64.encode(List.filled(64, 3));
  final otherKey = base64.encode(List.filled(64, 5));
  const server = 'https://tsm.example.org';
  const path = 'main/uam/tenant-key';

  setUp(() async {
    checked.clear();
    service = FakeService(await demoStores())
      ..tenantAdmins.addAll({'$server/acme', 'https://tsm2.example.org/beta'});
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      oidcIssuerCheck: (issuer) async {
        checked.add(issuer);
        if (issuer.contains('typo')) {
          throw const TomSecretsOidcIssuerRefused('unreachable', 'no answer');
        }
      },
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> until(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await wait(tester, 1);
    }
    expect(finder, findsWidgets);
  }

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    await wait(tester);
  }

  Future<void> type(WidgetTester tester, Key key, String text) async {
    await tester.enterText(inner<TextField>(find.byKey(key)), text);
    await tester.pump();
  }

  bool enabled(WidgetTester tester, Key key) =>
      tester
          .widget<FilledButton>(inner<FilledButton>(find.byKey(key)))
          .onPressed !=
      null;

  Map<String, Object?> lastKeyRequest() =>
      (service.requests.lastWhere(
                (r) => r['op'] == 'serverRealm.keys',
              )['request']!
              as Map)
          .cast();

  Future<void> serversScreen(WidgetTester tester) async {
    // The primary lists a vault on the tsm server: its client is offered.
    await tester.runAsync(() async {
      final primary = await demoVault('primary', demoPassword, (f) {
        TomSecretsPrimaryVaults(f).put(
          TomSecretsVaultKeys(
            name: 'uam',
            locator: 'tsm:$server/acme/main/uam.kdbx',
            password: 'uam-demo-pw',
            serverIdentity: serverKey,
          ),
        );
      });
      service.stores[0]
        ..stored = primary
        ..revision = tomSecretsBlobId(primary);
    });
    tester.view.physicalSize = const Size(1700, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.text('Servers'));
    await wait(tester, 3);
    await until(tester, find.byKey(const Key('tsm-tenant-keys')));
  }

  testWidgets('keys created, rotated, disabled, enabled and deleted with '
      'the path typed again; trusts and grants', (tester) async {
    await serversScreen(tester);
    final client = find.byKey(const Key('tsm-tenant-client-$server/acme'));
    expect(client, findsOneWidget);
    await until(tester, find.text('No keys yet.'));
    expect(lastKeyRequest(), {'op': 'key.list'});
    final listed = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.keys',
    );
    expect(listed['server'], server);
    expect(listed['client'], 'acme');
    expect(listed['serverIdentity'], serverKey);

    // A new key: a path that is no key path is refused before it is sent.
    await tap(tester, const Key('tsm-tenant-key-create'));
    await type(tester, const Key('tsm-tenant-new-path'), 'main/uam');
    expect(find.byKey(const Key('tsm-tenant-new-path-invalid')), findsOne);
    expect(enabled(tester, const Key('tsm-tenant-new-confirm')), isFalse);
    await type(tester, const Key('tsm-tenant-new-path'), path);
    await tap(tester, const Key('tsm-tenant-new-confirm'));
    await until(tester, find.byKey(const Key('tsm-tenant-key-$path')));
    expect(
      service.requests.where(
        (r) =>
            r['op'] == 'serverRealm.keys' &&
            (r['request']! as Map)['op'] == 'key.create',
      ),
      hasLength(1),
    );
    expect(find.textContaining('The key $path is created.'), findsOne);
    expect(find.textContaining('No grants: no program may use it.'), findsOne);
    // Without trusts nobody can be granted anything yet.
    expect(
      tester
          .widget<OutlinedButton>(
            inner<OutlinedButton>(
              find.byKey(const Key('tsm-tenant-grants-$path')),
            ),
          )
          .onPressed,
      isNull,
    );

    // An OIDC trust whose issuer does not answer: a friendly error,
    // nothing sent.
    await tap(tester, const Key('tsm-tenant-trust-add-oidc'));
    await type(tester, const Key('tsm-tenant-trust-id'), 'uam-k8s');
    await type(
      tester,
      const Key('tsm-tenant-trust-issuer'),
      'https://typo.example.org',
    );
    await type(
      tester,
      const Key('tsm-tenant-trust-subject'),
      'system:serviceaccount:uam:uam-server',
    );
    await type(tester, const Key('tsm-tenant-trust-audience'), 'tsm');
    await tap(tester, const Key('tsm-tenant-trust-add-confirm'));
    expect(
      find.textContaining('The issuer does not answer: no answer'),
      findsOne,
    );
    expect(lastKeyRequest()['op'], isNot('key.trust.set'));

    // The right issuer: checked once, then saved.
    await tap(tester, const Key('tsm-tenant-trust-add-oidc'));
    await type(tester, const Key('tsm-tenant-trust-id'), 'uam-k8s');
    await type(
      tester,
      const Key('tsm-tenant-trust-issuer'),
      'https://oidc.example.org',
    );
    await type(
      tester,
      const Key('tsm-tenant-trust-subject'),
      'system:serviceaccount:uam:uam-server',
    );
    await type(tester, const Key('tsm-tenant-trust-audience'), 'tsm');
    await tap(tester, const Key('tsm-tenant-trust-add-confirm'));
    await until(tester, find.byKey(const Key('tsm-tenant-trust-uam-k8s')));
    expect(checked, ['https://typo.example.org', 'https://oidc.example.org']);
    expect(lastKeyRequest()['op'], 'key.list');
    expect(service.tenants['$server/acme']!['trusts']!['uam-k8s'], {
      'id': 'uam-k8s',
      'kind': 'oidc',
      'issuer': 'https://oidc.example.org',
      'subject': 'system:serviceaccount:uam:uam-server',
      'audience': 'tsm',
    });

    // An AWS trust: no discovery to check.
    await tap(tester, const Key('tsm-tenant-trust-add-aws'));
    await type(tester, const Key('tsm-tenant-trust-id'), 'uam-aws');
    await type(tester, const Key('tsm-tenant-trust-account'), '123456789012');
    await type(
      tester,
      const Key('tsm-tenant-trust-role'),
      'arn:aws:iam::123456789012:role/uam-server',
    );
    await tap(tester, const Key('tsm-tenant-trust-add-confirm'));
    await until(tester, find.byKey(const Key('tsm-tenant-trust-uam-aws')));
    expect(checked, hasLength(2));

    // Grants ticked per principal: encrypt and decrypt for the
    // Kubernetes identity, read for the AWS one.
    await tap(tester, const Key('tsm-tenant-grants-$path'));
    await tester.tap(find.byKey(const Key('tsm-tenant-grant-uam-k8s-encrypt')));
    await tester.tap(find.byKey(const Key('tsm-tenant-grant-uam-k8s-decrypt')));
    await tester.tap(find.byKey(const Key('tsm-tenant-grant-uam-aws-read')));
    await tester.pump();
    await tap(tester, const Key('tsm-tenant-grants-save'));
    await until(
      tester,
      find.byKey(const Key('tsm-tenant-grant-$path-uam-k8s')),
    );
    final grants = service.tenants['$server/acme']!['grants']![path]! as Map;
    expect(grants['uam-k8s'], ['encrypt', 'decrypt']);
    expect(grants['uam-aws'], ['read']);
    expect(find.textContaining('uam-k8s: encrypt, decrypt'), findsOne);

    // A grant revoked.
    await tap(tester, const Key('tsm-tenant-grant-revoke-$path-uam-aws'));
    expect(grants.containsKey('uam-aws'), isFalse);
    expect(find.textContaining('uam-aws may no longer use $path.'), findsOne);

    // Unticking everything for a principal revokes it too.
    await tap(tester, const Key('tsm-tenant-grants-$path'));
    await tester.tap(find.byKey(const Key('tsm-tenant-grant-uam-k8s-decrypt')));
    await tester.pump();
    await tap(tester, const Key('tsm-tenant-grants-save'));
    expect(
      (service.tenants['$server/acme']!['grants']![path]! as Map)['uam-k8s'],
      ['encrypt'],
    );

    // Rotate.
    await tap(tester, const Key('tsm-tenant-rotate-$path'));
    await tap(tester, const Key('tsm-tenant-rotate-confirm'));
    expect(lastKeyRequest()['op'], 'key.list');
    expect(find.textContaining('current version: 2 · versions: 2'), findsOne);

    // Disable ("revoke"), then enable again.
    await tap(tester, const Key('tsm-tenant-disable-$path'));
    await tap(tester, const Key('tsm-tenant-disable-confirm'));
    expect(find.textContaining('disabled (revoked)'), findsOne);
    expect(find.byKey(const Key('tsm-tenant-rotate-$path')), findsNothing);
    await tap(tester, const Key('tsm-tenant-enable-$path'));
    expect(find.textContaining('$path is enabled again.'), findsOne);
    expect(find.byKey(const Key('tsm-tenant-rotate-$path')), findsOne);

    // A trust removed: its grants go.
    await tap(tester, const Key('tsm-tenant-trust-remove-uam-k8s'));
    await tap(tester, const Key('tsm-tenant-trust-remove-confirm'));
    expect(find.byKey(const Key('tsm-tenant-trust-uam-k8s')), findsNothing);
    expect(
      service.tenants['$server/acme']!['grants']![path],
      anyOf(isNull, isEmpty),
    );

    // Delete: only once the path is typed again; a tombstone stays.
    await tap(tester, const Key('tsm-tenant-delete-$path'));
    expect(enabled(tester, const Key('tsm-tenant-delete-confirm')), isFalse);
    await type(tester, const Key('tsm-tenant-delete-typed'), 'main/uam');
    expect(enabled(tester, const Key('tsm-tenant-delete-confirm')), isFalse);
    await type(tester, const Key('tsm-tenant-delete-typed'), path);
    await tap(tester, const Key('tsm-tenant-delete-confirm'));
    final deleted = service.requests
        .where(
          (r) =>
              r['op'] == 'serverRealm.keys' &&
              (r['request']! as Map)['op'] == 'key.delete',
        )
        .single['request']!;
    expect(deleted, {'op': 'key.delete', 'key': path, 'confirm': path});
    expect(find.byKey(const Key('tsm-tenant-key-$path')), findsOne);
    expect(find.textContaining('deleted ·'), findsOne);
    expect(find.byKey(const Key('tsm-tenant-delete-$path')), findsNothing);
  });

  testWidgets('a client added by address with the server\'s words compared; '
      'a client this device is no admin of is refused', (tester) async {
    await serversScreen(tester);

    Future<void> add(String address, String client) async {
      await tap(tester, const Key('tsm-tenant-client-add'));
      await type(tester, const Key('tsm-tenant-add-address'), address);
      await type(tester, const Key('tsm-tenant-add-client'), client);
      await type(tester, const Key('tsm-tenant-add-key'), otherKey);
      expect(enabled(tester, const Key('tsm-tenant-add-confirm')), isFalse);
      await tap(tester, const Key('tsm-tenant-add-read'));
      await until(tester, find.byKey(const Key('tsm-tenant-add-words')));
      expect(
        find.text(tomSecretsIdentityWordsOf(otherKey)),
        findsOne,
        reason: 'the words computed here',
      );
      expect(enabled(tester, const Key('tsm-tenant-add-confirm')), isFalse);
      await tester.tap(find.byKey(const Key('tsm-tenant-add-same')));
      await tester.pump();
      await tap(tester, const Key('tsm-tenant-add-confirm'));
    }

    await add('https://tsm2.example.org', 'beta');
    await until(
      tester,
      find.byKey(const Key('tsm-tenant-client-https://tsm2.example.org/beta')),
    );
    final listed = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.keys',
    );
    expect(listed['client'], 'beta');
    expect(listed['serverIdentity'], otherKey);
    expect(
      host.preferences.read(TomSecretsTenantKeysKeys.clients),
      contains('"client":"beta"'),
    );
    expect(find.byKey(const Key('tsm-tenant-error')), findsNothing);

    // A client of which this device is no admin: the refusal is shown.
    await add('https://tsm2.example.org', 'gamma');
    await until(tester, find.byKey(const Key('tsm-tenant-error')));
    expect(find.textContaining('no admin of the client'), findsOne);

    // Forgotten here (nothing on the server).
    await tap(tester, const Key('tsm-tenant-client-forget'));
    expect(
      find.byKey(const Key('tsm-tenant-client-https://tsm2.example.org/gamma')),
      findsNothing,
    );
  });
}
