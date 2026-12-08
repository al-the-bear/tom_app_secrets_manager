// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A phone set up by hand without a desktop (part-mobile): the place named
/// checked, a new primary made where it is free and opened by the engine
/// with its device record, and every place that cannot be used refused with
/// its reason. Demo data only.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsMemoryPreferences;

import 'support/demo_vaults.dart';
import 'support/net_switch.dart';

const _newRepo = 'al-the-bear/phone-vaults';
const _newPrimary = 'github:$_newRepo/primary.kdbx';
const _password = 'phone-primary-pw';

const _argon2 = KdbxArgon2(
  type: KdbxArgon2Type.argon2id,
  memory: 19 << 20,
  iterations: 2,
);

void main() {
  late FakeGitHubServer server;
  late NetSwitch net;
  late TomInMemorySecretStore keychain;
  late TomSecretsMemoryPreferences preferences;
  late TomSecretsMobileSetup setup;

  setUp(() {
    server = FakeGitHubServer();
    server.commitFiles(_newRepo, {'README.md': '# vaults'});
    net = NetSwitch(server.client);
    keychain = TomInMemorySecretStore();
    preferences = TomSecretsMemoryPreferences();
    setup = TomSecretsMobileSetup(
      preferences: preferences,
      keychain: keychain,
      platform: 'ios',
      httpClient: net,
      githubBaseUrl: FakeGitHubServer.baseUrl,
      argon2: _argon2,
    );
  });

  Matcher problem(TomSecretsFirstRunProblem problem, String text) => throwsA(
    isA<TomSecretsFirstRunException>()
        .having((e) => e.problem, 'problem', problem)
        .having((e) => e.message, 'message', contains(text)),
  );

  Matcher argument(String text) => throwsA(
    isA<ArgumentError>().having((e) => '${e.message}', 'message', contains(text)),
  );

  group('the place checked', () {
    test('free, a vault, a file that is not one', () async {
      expect(
        await setup.inspect(locator: _newPrimary, token: demoToken),
        TomSecretsGitHubLocationState.free,
      );
      server.commitFiles(_newRepo, {'notes.kdbx': 'a note'});
      expect(
        await setup.inspect(
          locator: 'github:$_newRepo/notes.kdbx',
          token: demoToken,
        ),
        TomSecretsGitHubLocationState.notAVault,
      );
      await DemoVaults(server).seed();
      expect(
        await setup.inspect(locator: demoPrimary, token: demoToken),
        TomSecretsGitHubLocationState.vault,
      );
    });

    test('a repository the token cannot see, a refused token, a repository '
        'without a commit, no network: each says why', () async {
      await expectLater(
        setup.inspect(
          locator: 'github:al-the-bear/no-such-repo/primary.kdbx',
          token: demoToken,
        ),
        problem(
          TomSecretsFirstRunProblem.repositoryNotFound,
          'al-the-bear/no-such-repo',
        ),
      );
      server.canned.add(
        http.Response(jsonEncode({'message': 'Bad credentials'}), 401),
      );
      await expectLater(
        setup.inspect(locator: _newPrimary, token: 'wrong'),
        problem(TomSecretsFirstRunProblem.tokenRefused, 'refused the token'),
      );
      server.repo('al-the-bear/empty').uninitialized = true;
      await expectLater(
        setup.inspect(
          locator: 'github:al-the-bear/empty/primary.kdbx',
          token: demoToken,
        ),
        problem(TomSecretsFirstRunProblem.repositoryEmpty, 'README'),
      );
      net.down = true;
      await expectLater(
        setup.inspect(locator: _newPrimary, token: demoToken),
        problem(TomSecretsFirstRunProblem.unreachable, 'network'),
      );
    });

    test('what is no github: vault or has no token is refused before GitHub '
        'is asked', () async {
      net.down = true;
      await expectLater(
        setup.inspect(locator: '  ', token: demoToken),
        argument('Name the primary vault'),
      );
      await expectLater(
        setup.inspect(locator: 'file:/vaults/primary.kdbx', token: demoToken),
        argument('a github: vault'),
      );
      await expectLater(
        setup.inspect(locator: '$_newPrimary.tsmx', token: demoToken),
        argument('repository key'),
      );
      await expectLater(
        setup.inspect(locator: _newPrimary, token: ' '),
        argument('A GitHub token is needed'),
      );
    });
  });

  group('a new primary made on the phone', () {
    test('written to GitHub by the phone, then the phone is set up: the '
        'token and a slot secret in the keychain, the primary and the device '
        'in the preferences', () async {
      await setup.createPrimary(
        locator: _newPrimary,
        token: demoToken,
        device: 'iphone',
        masterPassword: _password,
      );
      final stored = server.bytesAt(_newRepo, 'primary.kdbx')!;
      final file = await KdbxFormat().read(
        stored,
        Credentials(ProtectedValue.fromString(_password)),
      );
      expect(file.argon2?.type, KdbxArgon2Type.argon2id);
      final head = server.commits[server.repo(_newRepo).refs['heads/main']]!;
      expect(head.message, 'tsm: primary.kdbx from iphone');
      expect(
        await keychain.read(
          tomSecretsGitHubTokenHandle('al-the-bear', 'phone-vaults'),
        ),
        demoToken,
      );
      final slot = await keychain.read(tomSecretsSlotKeyHandle('iphone'));
      expect(base64.decode(slot!), hasLength(32));
      expect(preferences.read(TomSecretsMobileKeys.primary), _newPrimary);
      expect(preferences.read(TomSecretsMobileKeys.device), 'iphone');
      expect(setup.isSetUp, isTrue);
    });

    test('the new primary names the phone with its slot key; the engine '
        'opens it with the master password and the same slot key', () async {
      await setup.createPrimary(
        locator: _newPrimary,
        token: demoToken,
        device: 'iphone',
        masterPassword: _password,
      );
      final engine = TomSecretsMobileEngine(
        primaryLocator: setup.primaryLocator!,
        device: setup.device!,
        platform: 'ios',
        keychain: keychain,
        preferences: preferences,
        httpClient: server.client,
        githubBaseUrl: FakeGitHubServer.baseUrl,
      );
      addTearDown(engine.close);
      await engine.request('unlock', {'password': _password});
      expect(engine.isLocked, isFalse);
      final status = await engine.request('status');
      final primary = await KdbxFormat().read(
        server.bytesAt(_newRepo, 'primary.kdbx')!,
        Credentials(ProtectedValue.fromString(_password)),
      );
      final record = TomSecretsDeviceRecords(primary).byDevice('iphone');
      expect(record, isNotNull);
      expect(record!.platform, 'ios');
      expect(record.githubAuth, TomSecretsGitHubAuth.token);
      expect(record.outerKey, status['slotKey']);
    });

    test('a place that holds a file is refused and nothing is kept on the '
        'phone', () async {
      server.commitFiles(_newRepo, {'primary.kdbx': 'a note'});
      await expectLater(
        setup.createPrimary(
          locator: _newPrimary,
          token: demoToken,
          device: 'iphone',
          masterPassword: _password,
        ),
        problem(TomSecretsFirstRunProblem.primaryExists, 'primary.kdbx'),
      );
      expect(server.fileAt(_newRepo, 'primary.kdbx'), 'a note');
      expect(setup.isSetUp, isFalse);
      expect(await keychain.read(tomSecretsSlotKeyHandle('iphone')), isNull);
      expect(
        await keychain.read(
          tomSecretsGitHubTokenHandle('al-the-bear', 'phone-vaults'),
        ),
        isNull,
      );
    });

    test('no master password is refused', () {
      expect(
        setup.createPrimary(
          locator: _newPrimary,
          token: demoToken,
          device: 'iphone',
          masterPassword: '',
        ),
        argument('master password'),
      );
    });
  });
}
