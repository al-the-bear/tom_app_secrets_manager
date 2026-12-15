// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Leave the demo vault" on a desktop: the demo setup moved aside
/// (`<data directory>.demo-<date>`, nothing deleted), the app's own files
/// back in a fresh data directory, the service's keychain items of that
/// setup removed; a real setup is never moved; afterwards the First run
/// sets a vault of the user's own up in the same folder. Demo data only.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_secrets_client/admin.dart'
    show tomSecretsDataDirectoryKeychainAccounts, tomSecretsKeychainService;
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

const _demo =
    'github:$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository/'
    'demos/demo-0a1b2c3d.kdbx';

void main() {
  late Directory root;
  late String data;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tsmdemo');
    data = '${root.path}/TomSecretsManager';
    Directory(data).createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  void bootstrap(String primary) =>
      File('$data/bootstrap.yaml').writeAsStringSync(
        '# Written by the first run of Tom Secrets Manager.\n'
        'primary: "$primary"\n'
        'host: "demo-mac"\n',
      );

  test('a real setup is never moved', () async {
    bootstrap('file:/Users/demo/vaults/primary.kdbx');
    await expectLater(
      inPackage(
        () => tomSecretsSetDemoAside(dataDirectory: data, macOS: false),
      ),
      throwsA(
        isA<TomSecretsDemoAsideException>().having(
          (e) => e.message,
          'message',
          contains('not a demo vault'),
        ),
      ),
    );
    expect(File('$data/bootstrap.yaml').existsSync(), isTrue);
    expect(root.listSync(), hasLength(1));
  });

  test('the demo setup goes aside with everything in it; the app\'s own '
      'files come back; the service\'s items of the setup leave the OS '
      'store, other items stay; a second time the next folder', () async {
    bootstrap(_demo);
    File('$data/device-settings.kdbx').writeAsStringSync('demo container');
    File(
      '$data/app-preferences.json',
    ).writeAsStringSync('{"view.layout":"list"}');
    File('$data/app.port').writeAsStringSync('1234 token\n');
    final keychain = TomInMemorySecretStore();
    final kept = tomSecretsGitHubTokenHandle('al-the-bear', 'tom_tsm_vaults');
    await keychain.write('tsm.device-settings.demo-mac', 'container key');
    await keychain.write(
      tomSecretsGitHubTokenHandle(
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
      ),
      'demo token',
    );
    await keychain.write(kept, 'the user\'s own token');

    final aside = await tomSecretsSetDemoAside(
      dataDirectory: data,
      keychain: keychain,
      now: () => DateTime(2026, 12, 9, 11),
      macOS: false,
    );
    expect(aside, '$data.demo-20261209');
    // Each item removed is named by kind in the set-aside folder's app.log
    // (tsm_do16b).
    expect(
      File('$aside/app.log').readAsStringSync(),
      contains('keychain_delete kind=tsm.device-settings'),
    );
    expect(File('$aside/bootstrap.yaml').existsSync(), isTrue);
    expect(File('$aside/device-settings.kdbx').existsSync(), isTrue);
    expect(File('$data/bootstrap.yaml').existsSync(), isFalse);
    expect(
      File('$data/app-preferences.json').readAsStringSync(),
      '{"view.layout":"list"}',
    );
    expect(File('$data/app.port').existsSync(), isTrue);
    expect(File('$aside/app.port').existsSync(), isFalse);
    expect(await keychain.read('tsm.device-settings.demo-mac'), isNull);
    expect(
      await keychain.read(
        tomSecretsGitHubTokenHandle(
          tomSecretsDemoVaultOwner,
          tomSecretsDemoVaultRepository,
        ),
      ),
      isNull,
    );
    expect(await keychain.read(kept), 'the user\'s own token');
    if (!Platform.isWindows) {
      expect(Directory(data).statSync().mode & 0x1ff, 0x1c0);
    }

    // Tried again the same day (a second demo left): the next folder.
    bootstrap(_demo);
    final again = await tomSecretsSetDemoAside(
      dataDirectory: data,
      now: () => DateTime(2026, 12, 9, 12),
      macOS: false,
    );
    expect(again, '$data.demo-20261209-2');
    expect(Directory(aside).existsSync(), isTrue, reason: 'nothing deleted');
  });

  test('afterwards the First run sets the user\'s own vault up in the same '
      'data directory', () async {
    bootstrap(_demo);
    await tomSecretsSetDemoAside(dataDirectory: data, macOS: false);
    final keychain = TomInMemorySecretStore();
    final run = TomSecretsFirstRun(
      dataDirectory: data,
      keychain: keychain,
      argon2: const KdbxArgon2(
        type: KdbxArgon2Type.argon2id,
        memory: 19 << 20,
        iterations: 2,
      ),
    );
    final vault = '${root.path}/own/primary.kdbx';
    final result = await run.run(
      TomSecretsFirstRunSetup(
        primary: TomSecretsVaultLocator.parse('file:$vault'),
        create: true,
        masterPassword: 'own-demo-pw',
        host: 'demo-mac',
      ),
    );
    expect(result.created, isTrue);
    expect(File(vault).existsSync(), isTrue);
    expect(tomSecretsBootstrapOf(data).primary, startsWith('file:'));
  });

  test('macOS: the service\'s keychain items of the data directory leave '
      'the keychain (a scratch keychain file here)', () async {
    bootstrap(_demo);
    final keychain = '${root.path}/scratch.keychain-db';
    Future<ProcessResult> security(List<String> args) =>
        Process.run('/usr/bin/security', args);
    expect(
      (await security(['create-keychain', '-p', 'demo', keychain])).exitCode,
      0,
    );
    addTearDown(() => security(['delete-keychain', keychain]));
    final accounts = tomSecretsDataDirectoryKeychainAccounts(data);
    for (final account in accounts) {
      final r = await security([
        'add-generic-password',
        '-a',
        account,
        '-s',
        tomSecretsKeychainService,
        '-w',
        'demo-secret',
        keychain,
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }
    Future<bool> present(String account) async =>
        (await security([
          'find-generic-password',
          '-a',
          account,
          '-s',
          tomSecretsKeychainService,
          keychain,
        ])).exitCode ==
        0;
    for (final a in accounts) {
      expect(await present(a), isTrue);
    }
    await tomSecretsSetDemoAside(
      dataDirectory: data,
      macOS: true,
      macKeychainPath: keychain,
    );
    for (final a in accounts) {
      expect(await present(a), isFalse, reason: a);
    }
  }, skip: Platform.isMacOS ? false : 'the macOS keychain');
}
