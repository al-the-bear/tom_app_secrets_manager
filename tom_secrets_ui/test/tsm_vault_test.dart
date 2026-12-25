// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Vaults on a tsm server and moves between backends (protocol.md
/// 6.4, 6.16): the `tsm:` location a new vault gets, the server's identity
/// read and its words computed here (never taken from the server), what
/// the session sends for `vault.create`, `vault.relocate` and
/// `vault.dropCopy`, and the Move dialog from the vault browser, against
/// the fake service. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        tomSecretsIdentityFingerprint,
        tomSecretsIdentityWords;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomFilledButton;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

KdbxFile _light(String password, Uint8List? keyFile, String name) =>
    tomSecretsNewVault(
      tomSecretsVaultCredentials(password: password, keyFile: keyFile),
      name,
      argon2: testArgon2,
    );

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

/// A demo identity key: 64 bytes of a pattern, no real key.
final Uint8List _demoKey = Uint8List.fromList(
  List<int>.generate(64, (i) => (i * 7) & 0xff),
);

void main() {
  group('the location', () {
    test('a realm of a tsm server, with a folder; the address normalised', () {
      expect(
        tomSecretsNewVaultLocation(
          const TomSecretsNewVaultSpec(
            name: 'team2',
            place: TomSecretsNewVaultPlace.tsmServer,
            serverAddress: 'tsm.example.org/',
            client: 'acme',
            realm: 'main',
            folder: '/shared/',
            outer: true,
          ),
          'file:/demo/primary.kdbx',
        ),
        'tsm:https://tsm.example.org/acme/main/shared/team2.kdbx.tsmx',
      );
      expect(
        tomSecretsServerAddress('https://TSM.example.org:8443/'),
        'https://tsm.example.org:8443',
      );
      expect(tomSecretsServerAddress('http://tsm.example.org'), isNull);
      expect(
        tomSecretsServerAddress('http://127.0.0.1:47910'),
        'http://127.0.0.1:47910',
      );
      expect(tomSecretsBackendOfLocation('file:/demo/a.kdbx'), 'file');
      expect(tomSecretsBackendOfLocation('github:o/r/a.kdbx'), 'github');
      expect(
        tomSecretsBackendOfLocation(
          'tsm:https://t.example.org/acme/main/a.kdbx',
        ),
        'tsm',
      );
      expect(tomSecretsBackendOfLocation('nowhere'), isNull);
    });

    test('refused: no address, a client or realm that is no id', () {
      for (final spec in const [
        TomSecretsNewVaultSpec(
          name: 'x',
          place: TomSecretsNewVaultPlace.tsmServer,
          client: 'acme',
          realm: 'main',
        ),
        TomSecretsNewVaultSpec(
          name: 'x',
          place: TomSecretsNewVaultPlace.tsmServer,
          serverAddress: 'https://tsm.example.org',
          client: 'Acme',
          realm: 'main',
        ),
        TomSecretsNewVaultSpec(
          name: 'x',
          place: TomSecretsNewVaultPlace.tsmServer,
          serverAddress: 'https://tsm.example.org',
          client: 'acme',
          realm: 'm',
        ),
      ]) {
        expect(
          () => tomSecretsNewVaultLocation(spec, 'file:/demo/primary.kdbx'),
          throwsArgumentError,
          reason: '${spec.serverAddress} ${spec.client}/${spec.realm}',
        );
      }
    });
  });

  group('the server identity', () {
    // flutter_test answers every HttpClient request with 400; these tests
    // talk to a server of their own on loopback.
    setUp(() => HttpOverrides.global = null);

    test('read from the server, its words computed here: a server that '
        'sends other words is not believed', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'identity': base64.encode(_demoKey),
              'words': 'lying-words-from-the-server',
            }),
          )
          ..close();
      });
      final read = await tomSecretsServerIdentityAt(
        'http://127.0.0.1:${server.port}',
      );
      expect(read.identity, base64.encode(_demoKey));
      expect(read.words, tomSecretsIdentityWords(_demoKey));
      expect(read.words, isNot('lying-words-from-the-server'));
    });

    test('through a tunnel only with the key pasted, and only the server '
        'the address names', () async {
      final fingerprint = tomSecretsIdentityFingerprint(_demoKey);
      final address = 'tunnel+https://relay.example.org/$fingerprint';
      await expectLater(
        tomSecretsServerIdentityAt(address),
        throwsArgumentError,
      );
      await expectLater(
        tomSecretsServerIdentityAt(
          'tunnel+https://relay.example.org/${'0' * 64}',
          given: base64.encode(_demoKey),
        ),
        throwsArgumentError,
      );
      final read = await tomSecretsServerIdentityAt(
        address,
        given: base64.encode(_demoKey),
      );
      expect(read.words, tomSecretsIdentityWords(_demoKey));
    });

    test('a server that answers no identity is refused', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response
          ..statusCode = 404
          ..close();
      });
      await expectLater(
        tomSecretsServerIdentityAt('http://127.0.0.1:${server.port}'),
        throwsArgumentError,
      );
    });
  });

  group('the session', () {
    late FakeService service;
    late TomSecretsServiceConnection connection;
    late TomSecretsSession session;

    setUp(() async {
      service = FakeService(await demoStores());
      connection = TomSecretsServiceConnection(FakeHost(service));
      session = TomSecretsSession(connection, TomSecretsMemoryPreferences())
        ..newVaultFile = _light;
      await connection.connect();
      await connection.unlock(demoPassword);
      await settle();
      while (session.loading) {
        await settle();
      }
    });

    tearDown(() {
      session.dispose();
      connection.dispose();
    });

    test('a vault created on a tsm server sends the key whose words were '
        'compared', () async {
      final created = await session.createVault(
        TomSecretsNewVaultSpec(
          name: 'ops',
          place: TomSecretsNewVaultPlace.tsmServer,
          serverAddress: 'https://tsm.example.org',
          client: 'acme',
          realm: 'main',
          serverIdentity: base64.encode(_demoKey),
        ),
      );
      expect(
        created.location,
        'tsm:https://tsm.example.org/acme/main/ops.kdbx',
      );
      final sent = service.creations.single;
      expect(sent['serverIdentity'], base64.encode(_demoKey));
      expect(sent.containsKey('githubToken'), isFalse);
    });

    test('a move to another backend names the new place in the primary, '
        'keeps the old copy, and drops it only when asked', () async {
      expect(session.backendOf('team'), 'file');
      final previous = await session.relocateVault(
        'team',
        'tsm:https://tsm.example.org/acme/main/team.kdbx',
        serverIdentity: base64.encode(_demoKey),
      );
      expect(previous, 'file:/demo/team.kdbx');
      final sent = service.relocations.single;
      expect(sent['keepSource'], isTrue);
      expect(sent['serverIdentity'], base64.encode(_demoKey));
      expect(session.backendOf('team'), 'tsm');
      expect(service.movedCopies, {'file:/demo/team.kdbx'});
      await session.dropVaultCopy(previous!);
      expect(service.droppedCopies, ['file:/demo/team.kdbx']);
      await expectLater(
        session.dropVaultCopy(previous),
        throwsA(
          isA<TomSecretsAdminException>().having(
            (e) => e.details['reason'],
            'reason',
            'not_moved',
          ),
        ),
      );
    });
  });

  group('the app', () {
    late FakeService service;
    late TomSecretsHost host;

    setUp(() async {
      service = FakeService(await demoStores());
      host = TomSecretsHost(
        service: FakeHost(service),
        preferences: TomSecretsMemoryPreferences(),
        clipboard: _Clipboard(),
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

    testWidgets('Move to another backend…: the vault moved to a file '
        'elsewhere, the old copy removed once confirmed', (tester) async {
      tester.view.physicalSize = const Size(1700, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inScopePath('tom_secrets_ui', () => TomSecretsApp(host: host)),
      );
      await wait(tester, 1);
      await tester.enterText(
        find.byKey(const Key('tsm-unlock-passphrase')),
        demoPassword,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock')));
      await wait(tester, 10);
      expect(
        tester
            .element(find.byKey(const Key('tsm-group-tree')))
            .read<TomSecretsSession>()
            .backendOf('team'),
        'file',
      );

      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('tsm-vault-team')),
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-vault-move-team')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-move-vault')), findsOneWidget);
      // A tsm server is proposed; its Move waits for the words.
      expect(find.byKey(const Key('tsm-server-address')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-move-place-file')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('tsm-move-folder')),
        '/elsewhere',
      );
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('tsm-move-location'))).data,
        'file:/elsewhere/team.kdbx',
      );
      await tester.tap(find.byKey(const Key('tsm-move-go')));
      await wait(tester, 6);
      expect(find.byKey(const Key('tsm-move-moved')), findsOneWidget);
      expect(find.byKey(const Key('tsm-move-old')), findsOneWidget);
      expect(
        service.relocations.single['location'],
        'file:/elsewhere/team.kdbx',
      );
      expect(service.droppedCopies, isEmpty, reason: 'not before asked');
      await tester.tap(find.byKey(const Key('tsm-move-remove-old')));
      await wait(tester, 4);
      expect(service.droppedCopies, ['file:/demo/team.kdbx']);
      await tester.tap(find.byKey(const Key('tsm-move-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-move-vault')), findsNothing);
    });

    testWidgets('Keys: a server vault mirrored on GitHub, then the server '
        'restored from the mirror, then restored onto another server', (
      tester,
    ) async {
      // A primary listing the vault on a tsm server.
      const team = 'tsm:https://tsm.example.org/acme/main/team.kdbx';
      final listing = (await tester.runAsync(
        () => demoVault('primary', demoPassword, (f) {
          TomSecretsPrimaryVaults(f).put(
            TomSecretsVaultKeys(
              name: 'team',
              locator: team,
              password: 'team-demo-pw',
              serverIdentity: base64.encode(_demoKey),
            ),
          );
        }),
      ))!;
      final stores = (await tester.runAsync(demoStores))!;
      service = FakeService([
        FakeStore('primary', demoPassword, listing),
        FakeStore('team', 'team-demo-pw', stores[1].stored, location: team),
      ]);
      host = TomSecretsHost(
        service: FakeHost(service),
        preferences: TomSecretsMemoryPreferences(),
        clipboard: _Clipboard(),
      );
      tester.view.physicalSize = const Size(1700, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inScopePath('tom_secrets_ui', () => TomSecretsApp(host: host)),
      );
      await wait(tester, 1);
      await tester.enterText(
        find.byKey(const Key('tsm-unlock-passphrase')),
        demoPassword,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock')));
      await wait(tester, 10);
      final session = tester
          .element(find.byKey(const Key('tsm-group-tree')))
          .read<TomSecretsSession>();
      await tester.tap(find.text('Keys'));
      await wait(tester, 4);
      await tester.scrollUntilVisible(
        find.byKey(const Key('tsm-mirror-team')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(TomSecretsKeysView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump();
      // No mirror yet: nothing to restore from.
      expect(find.byKey(const Key('tsm-mirror-team')), findsOneWidget);
      expect(find.byKey(const Key('tsm-restore-team')), findsNothing);

      await tester.tap(find.byKey(const Key('tsm-mirror-team')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-mirror-location')),
        'github:demo-owner/team-mirror/team.kdbx',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-mirror-save')));
      await wait(tester, 6);
      expect(service.mirrorRequests.single, {
        'store': 'team',
        'mirror': 'github:demo-owner/team-mirror/team.kdbx',
      });
      expect(
        session.mirrorOf('team'),
        'github:demo-owner/team-mirror/team.kdbx',
      );
      expect(find.byKey(const Key('tsm-vault-mirror-team')), findsOneWidget);

      await tester.tap(find.byKey(const Key('tsm-restore-team')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-restore-go')));
      await wait(tester, 6);
      expect(service.restoreRequests.single, {'store': 'team'});
      expect(find.textContaining('head log begins again'), findsOneWidget);

      // The server and its keys lost: onto another server, its words
      // compared first (the first notice gone).
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-restore-team')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-restore-new')));
      await tester.pumpAndSettle();
      Future<void> type(Key key, String text) async {
        await tester.enterText(find.byKey(key), text);
        await tester.pump();
      }

      await type(const Key('tsm-server-address'), 'https://tsm2.example.org');
      await type(const Key('tsm-server-client'), 'acme');
      await type(const Key('tsm-server-realm'), 'main');
      await type(const Key('tsm-server-key'), base64.encode(_demoKey));
      TomFilledButton go() => tester.widget<TomFilledButton>(
        find.byKey(const Key('tsm-restore-go')),
      );
      expect(go().onPressed, isNull);
      await tester.tap(find.byKey(const Key('tsm-server-read')));
      await wait(tester, 3);
      expect(find.byKey(const Key('tsm-server-words')), findsOneWidget);
      expect(
        go().onPressed,
        isNull,
        reason: 'not before the words are confirmed',
      );
      await tester.tap(find.byKey(const Key('tsm-server-words-same')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-restore-go')));
      await wait(tester, 6);
      await tester.pump(const Duration(seconds: 1));
      expect(service.restoreRequests.last, {
        'store': 'team',
        'location': 'tsm:https://tsm2.example.org/acme/main/team.kdbx',
        'serverIdentity': base64.encode(_demoKey),
      });
      expect(
        find.textContaining('other devices take the new place'),
        findsOneWidget,
      );
      expect(
        TomSecretsPrimaryVaults(
          session.vaults.first.file,
        ).byName('team')!.locator,
        'tsm:https://tsm2.example.org/acme/main/team.kdbx',
      );
      // The notice's timer runs out before the tree goes.
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });
}
