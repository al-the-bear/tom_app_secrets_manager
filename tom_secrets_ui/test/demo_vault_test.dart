// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The public demo vault (store publishing, D8): its token read from the
// public vault, a demo vault of the user's own written with it, "Try the
// demo vault" in the First run (the model against a fake GitHub, the
// wizard's button), the banner wherever one is open and its reset.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/settings.dart' show TomInMemorySecretStore;
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/testing.dart' show FakeGitHubServer;
import 'package:tom_github_api/tom_github_api.dart' show GitHubApiClient;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

const _slug = '$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository';
const _own = 'github:$_slug/demos/demo-0a1b2c3d.kdbx';

/// The demo vault's file: an entry and, unless [token] is null, its token.
Future<Uint8List> _demoFile({
  String? token = 'demo-vault-token',
  String password = tomSecretsDemoVaultPassword,
}) => demoVault('primary', password, (f) {
  addEntry(f, 'Before reset', password: 'demo-mail-pw');
  if (token != null) tomSecretsWriteDemoVaultToken(f, token);
});

Directory _scratch() {
  final root = Directory('.dart_tool/demo_vault_test')
    ..createSync(recursive: true);
  final dir = root.createTempSync('run');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return Directory(dir.absolute.path);
}

/// [bytes] committed as the demo vault on [server].
Future<void> _seed(FakeGitHubServer server, Uint8List bytes) async {
  server.commitFiles(_slug, {'README.md': '# The demo vault'});
  final storage = TomGitHubStorage.withClient(
    GitHubApiClient(
      token: 'seed',
      httpClient: server.client,
      baseUrl: FakeGitHubServer.baseUrl,
      minMutativeInterval: Duration.zero,
    ),
    committer: tomSecretsDeviceCommitter('seed'),
  );
  try {
    await storage.commit(
      tomSecretsDemoVaultLocator,
      TomChangeset.singleFile(bytes),
      expectedHead: await storage.headOf(tomSecretsDemoVaultLocator),
      message: 'the demo vault',
    );
  } finally {
    storage.close();
  }
}

void main() {
  group('the token from the vault', () {
    test('fetched without a token from the public file, opened with the '
        'public password, the token in .tom-secrets/demo', () async {
      final bytes = await _demoFile();
      Uri? asked;
      String? authorization;
      final client = MockClient((request) async {
        asked = request.url;
        authorization = request.headers['authorization'];
        return http.Response.bytes(bytes, 200);
      });
      expect(
        await tomSecretsDemoVaultToken(
          client: client,
          rawBaseUrl: 'https://raw.example',
        ),
        'demo-vault-token',
      );
      expect(
        asked.toString(),
        'https://raw.example/al-the-bear/tom_tsm_demo_vault/main/primary.kdbx',
      );
      expect(authorization, isNull, reason: 'read without a token');
      expect(
        tomSecretsDemoVaultLocator,
        'github:al-the-bear/tom_tsm_demo_vault/primary.kdbx',
      );
      expect(tomSecretsIsDemoVault(tomSecretsDemoVaultLocator), isTrue);
      expect(tomSecretsIsDemoVault(_own), isTrue);
      expect(tomSecretsIsDemoVault('github:al-the-bear/other/x.kdbx'), isFalse);
      expect(tomSecretsIsDemoVault(null), isFalse);
      expect(
        tomSecretsNewDemoVaultLocator(),
        matches(
          RegExp(
            r'^github:al-the-bear/tom_tsm_demo_vault/demos/demo-[0-9a-f]{8}'
            r'\.kdbx$',
          ),
        ),
      );
    });

    test('a demo vault of the user\'s own: written with the token as one '
        'commit, the demo entries under the public password', () async {
      final server = FakeGitHubServer()
        ..commitFiles(_slug, {'README.md': '# The demo vault'});
      expect(
        await tomSecretsCreateDemoVault(
          token: 'demo-vault-token',
          locator: _own,
          device: 'laptop',
          httpClient: server.client,
          baseUrl: FakeGitHubServer.baseUrl,
        ),
        _own,
      );
      final opened = await tomSecretsDecodeStored(
        _own,
        server.bytesAt(_slug, 'demos/demo-0a1b2c3d.kdbx')!,
        tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
      );
      final titles = opened.body.rootGroup
          .getAllEntries()
          .map((e) => e.label)
          .toSet();
      expect(titles, containsAll(['Read me', 'Mail', 'Code hosting']));
      expect(
        titles,
        isNot(contains(tomSecretsDemoVaultTokenEntry)),
        reason: 'the token stays in the shared file',
      );
      // The device's new primary carries a realm uid (protocol.md 6.15).
      expect(tomSecretsRealmUidOf(opened), matches(tomSecretsRealmUidPattern));
      final unreachable = MockClient((_) async => http.Response('', 500));
      await expectLater(
        tomSecretsCreateDemoVault(
          token: 't',
          locator: _own,
          httpClient: unreachable,
          baseUrl: FakeGitHubServer.baseUrl,
        ),
        throwsA(isA<TomSecretsDemoVaultException>()),
      );
    });

    test('the reset: the demo entries back, everything else gone for good, '
        'the product\'s own groups kept', () async {
      final file = tomSecretsNewVault(
        tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
        'primary',
      );
      await tomSecretsFillDemoVault(file);
      tomSecretsWriteDemoVaultToken(file, 'kept');
      addEntry(file, 'Mine/Real secret', password: 'should-not-be-here');
      await tomSecretsResetDemoVault(file);
      final titles = file.body.rootGroup.getAllEntries().map((e) => e.label);
      expect(titles, isNot(contains('Real secret')));
      expect(titles.where((t) => t == 'Mail'), hasLength(1));
      expect(
        file.body.rootGroup.groups.map((g) => g.name.get()),
        isNot(contains('Mine')),
      );
      expect(await tomSecretsDemoVaultTokenOf(await file.save()), 'kept');
    });

    test('writing the token again replaces it', () async {
      final bytes = await demoVault('primary', tomSecretsDemoVaultPassword, (
        f,
      ) {
        tomSecretsWriteDemoVaultToken(f, 'first');
        tomSecretsWriteDemoVaultToken(f, 'second');
        final demo = f.body.rootGroup.groups
            .singleWhere((g) => g.name.get() == tomSecretsProductGroup)
            .groups
            .singleWhere((g) => g.name.get() == tomSecretsDemoVaultGroup);
        expect(demo.entries, hasLength(1));
      });
      expect(await tomSecretsDemoVaultTokenOf(bytes), 'second');
    });

    test('not reachable, not opening with the public password, without a '
        'token: each says why', () async {
      Matcher says(String text) => throwsA(
        isA<TomSecretsDemoVaultException>().having(
          (e) => e.message,
          'message',
          contains(text),
        ),
      );
      await expectLater(
        tomSecretsDemoVaultToken(
          client: MockClient((_) async => http.Response('', 404)),
        ),
        says('HTTP 404'),
      );
      await expectLater(
        tomSecretsDemoVaultToken(
          client: MockClient((_) async => throw const SocketException('down')),
        ),
        says('cannot be reached'),
      );
      await expectLater(
        tomSecretsDemoVaultTokenOf(await _demoFile(password: 'changed-pw')),
        says('does not open with its published password'),
      );
      await expectLater(
        tomSecretsDemoVaultTokenOf(await _demoFile(token: null)),
        says('carries no GitHub token'),
      );
    });
  });

  group('"Try the demo vault" in the First run', () {
    late Directory dir;
    late TomInMemorySecretStore keychain;
    late TomSecretsFirstRun firstRun;
    late FakeGitHubServer server;
    late FakeHost host;
    late TomSecretsServiceConnection connection;

    late List<(String, String)> created;
    // Where the next demo vault of the user's own is written (the app
    // picks a random place each time).
    var ownLocator = _own;

    Future<String> create(String token, String device) async {
      created.add((token, device));
      return tomSecretsCreateDemoVault(
        token: token,
        locator: ownLocator,
        device: device,
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
      );
    }

    Future<void> prepare({bool seeded = true}) async {
      created = [];
      ownLocator = _own;
      dir = _scratch();
      keychain = TomInMemorySecretStore();
      server = FakeGitHubServer();
      final bytes = await _demoFile();
      if (seeded) await _seed(server, bytes);
      firstRun = TomSecretsFirstRun(
        dataDirectory: '${dir.path}/data',
        keychain: keychain,
        argon2: testArgon2,
        httpClient: server.client,
        githubBaseUrl: FakeGitHubServer.baseUrl,
      );
      // The service the setup starts serves the demo vault.
      final service = FakeService([
        FakeStore(
          'primary',
          tomSecretsDemoVaultPassword,
          bytes,
          location: _own,
        ),
      ], masterPassword: tomSecretsDemoVaultPassword);
      host = FakeHost(service, running: false, setup: firstRun);
      connection = TomSecretsServiceConnection(host);
    }

    test('one call: the token read from the vault, the repository and '
        'password filled in and checked, the machine set up with the demo as '
        'its primary, the service started and unlocked', () async {
      await prepare();
      await connection.connect();
      final m = TomSecretsFirstRunModel(
        firstRun: firstRun,
        connection: connection,
        demoToken: () async => 'demo-vault-token',
        createDemo: create,
      );
      await m.tryDemo();
      expect(m.error, isNull);
      expect(m.step, TomSecretsFirstRunStep.done);
      expect(m.demo, isTrue);
      expect(m.result!.created, isFalse, reason: 'the demo is opened');
      expect(File(firstRun.bootstrapPath).readAsStringSync(), contains(_own));
      expect(created, [('demo-vault-token', m.host)]);
      expect(server.bytesAt(_slug, 'demos/demo-0a1b2c3d.kdbx'), isNotNull);
      expect(host.starts, 1);
      expect(connection.phase, TomSecretsConnectionPhase.attached);
      expect(connection.locked, isFalse);
      expect(m.password, isEmpty, reason: 'not kept after the setup');
    });

    test('the demo not reachable, or its repository refusing: the error, the '
        'fields as they were, nothing set up', () async {
      await prepare(seeded: false);
      final unreachable = TomSecretsFirstRunModel(
        firstRun: firstRun,
        connection: connection,
        demoToken: () async =>
            throw const TomSecretsDemoVaultException('GitHub is away.'),
      );
      await unreachable.tryDemo();
      expect(inPackageText(unreachable.error), 'GitHub is away.');
      expect(unreachable.onGitHub, isFalse);
      expect(unreachable.busy, isFalse);

      final refused =
          TomSecretsFirstRunModel(
              firstRun: firstRun,
              connection: connection,
              demoToken: () async => 'demo-vault-token',
              // Written, but the repository then refuses the token.
              createDemo: (_, _) async => 'github:al-the-bear/gone/x.kdbx',
            )
            ..owner = 'someone'
            ..password = 'typed-before';
      await refused.tryDemo();
      expect(inPackageText(refused.error), contains('did not take its token'));
      expect(refused.owner, 'someone');
      expect(refused.password, 'typed-before');
      expect(refused.onGitHub, isFalse);
      expect(refused.step, TomSecretsFirstRunStep.primary);
      expect(File(firstRun.bootstrapPath).existsSync(), isFalse);
      expect(host.starts, 0);
    });

    testWidgets('the wizard\'s button opens the demo in one click; the vaults '
        'then show the demo banner', (tester) async {
      await tester.runAsync(prepare);
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inPackage(
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: host,
              preferences: TomSecretsMemoryPreferences(),
              demoToken: () async => 'demo-vault-token',
              createDemo: create,
            ),
          ),
        ),
      );
      Future<void> settle(Finder until) async {
        for (var i = 0; i < 300 && until.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
      }

      await settle(find.byKey(const Key('tsm-fr-demo')));
      expect(find.text('Try the demo vault'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-fr-demo')));
      await settle(find.byKey(const Key('tsm-fr-finish')));
      expect(find.byKey(const Key('tsm-fr-error')), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-fr-finish')));
      await settle(find.byKey(const Key('tsm-demo-banner')));
      expect(find.byKey(const Key('tsm-demo-banner')), findsOneWidget);
      expect(
        find.textContaining('Demo vault: anything you store here is public.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tsm-rail')), findsOneWidget);

      // "Reset the demo vault": asked, then saved with the demo entries.
      final saves = host.service.saves.length;
      await tester.tap(find.byKey(const Key('tsm-demo-reset')));
      await tester.pumpAndSettle();
      expect(find.text('Reset the demo vault?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-demo-reset-confirm')));
      await settle(find.text('The demo vault has its demo entries back.'));
      expect(host.service.saves.length, saves + 1);
      final saved = await tester.runAsync(
        () => tomSecretsDecodeStored(
          _own,
          host.service.stores.single.stored,
          tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
        ),
      );
      final titles = saved!.body.rootGroup.getAllEntries().map((e) => e.label);
      expect(titles, contains('Read me'));
      expect(titles, isNot(contains('Before reset')));
    });

    testWidgets('"Leave the demo vault": in the banner and in Settings › This '
        'machine; confirmed, the service stops, the setup is moved aside and '
        'the First run opens again, where a vault can be set up', (
      tester,
    ) async {
      await tester.runAsync(prepare);
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final asides = <String>[];
      await tester.pumpWidget(
        inPackage(
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: host,
              preferences: TomSecretsMemoryPreferences(),
              demoToken: () async => 'demo-vault-token',
              createDemo: create,
              // What the desktop does: the data folder moved aside.
              leaveDemo: () async {
                final data = File(firstRun.bootstrapPath).parent.path;
                final aside = '$data.demo-20261209';
                Directory(data).renameSync(aside);
                host.running = false;
                asides.add(aside);
                return aside;
              },
            ),
          ),
        ),
      );
      Future<void> settle(Finder until) async {
        for (var i = 0; i < 300 && until.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
      }

      await settle(find.byKey(const Key('tsm-fr-demo')));
      await tester.tap(find.byKey(const Key('tsm-fr-demo')));
      await settle(find.byKey(const Key('tsm-fr-finish')));
      await tester.tap(find.byKey(const Key('tsm-fr-finish')));
      await settle(find.byKey(const Key('tsm-demo-leave')));
      expect(find.byKey(const Key('tsm-demo-leave')), findsOneWidget);
      expect(
        find.textContaining(
          'To use your own vault instead: "Leave the demo '
          'vault".',
        ),
        findsOneWidget,
      );

      // Settings › This machine offers it too.
      await tester.tap(find.text('Settings'));
      await settle(find.byKey(const Key('tsm-settings-demo-leave')));
      expect(find.byKey(const Key('tsm-settings-demo-leave')), findsOneWidget);

      // Cancelled: nothing happens.
      await tester.tap(find.byKey(const Key('tsm-demo-leave')));
      await tester.pumpAndSettle();
      expect(find.text('Leave the demo vault?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(asides, isEmpty);
      expect(host.service.shutdowns, 0);

      // Confirmed: stopped, moved aside, the First run again.
      await tester.tap(find.byKey(const Key('tsm-settings-demo-leave')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-demo-leave-confirm')));
      await settle(find.byKey(const Key('tsm-fr-demo')));
      expect(host.service.shutdowns, 1);
      expect(host.stoppedReports, 1);
      expect(asides, hasLength(1));
      expect(File(firstRun.bootstrapPath).existsSync(), isFalse);
      expect(find.byKey(const Key('tsm-fr-demo')), findsOneWidget);
      expect(find.byKey(const Key('tsm-rail')), findsNothing);
      expect(
        find.textContaining('The demo setup was moved to ${asides.single}'),
        findsOneWidget,
      );

      // The First run sets a vault up again (a new demo here: any vault).
      ownLocator = 'github:$_slug/demos/demo-0a1b2c3e.kdbx';
      await tester.tap(find.byKey(const Key('tsm-fr-demo')));
      await settle(find.byKey(const Key('tsm-fr-finish')));
      final error = find.descendant(
        of: find.byKey(const Key('tsm-fr-error')),
        matching: find.byType(Text),
      );
      expect(
        error,
        findsNothing,
        reason: error.evaluate().isEmpty
            ? ''
            : tester.widget<Text>(inner<Text>(error.first)).data,
      );
      expect(File(firstRun.bootstrapPath).existsSync(), isTrue);
    });
  });

  testWidgets('no banner and nothing to leave for a vault that is not the '
      'demo', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeService(await tester.runAsync(demoStores) ?? []);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            leaveDemo: () async => fail('not a demo vault'),
          ),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(find.byKey(const Key('tsm-rail')), findsOneWidget);
    expect(find.byKey(const Key('tsm-demo-banner')), findsNothing);
    await tester.tap(find.text('Settings'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(find.text('This machine'), findsWidgets);
    expect(find.byKey(const Key('tsm-settings-demo-leave')), findsNothing);
    expect(find.byKey(const Key('tsm-demo-leave')), findsNothing);
  });
}
