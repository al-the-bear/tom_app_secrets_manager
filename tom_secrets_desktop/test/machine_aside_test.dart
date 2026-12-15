// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Set this machine up again" on a desktop (tsm_ux16): any setup, a real
/// one too, moved aside (`<data directory>.aside-<date>`, nothing deleted),
/// the app's own files back in a fresh data directory, this setup's
/// keychain items removed (the primary's or a server's key file's keys and
/// their next keys, its repository's token, the device settings
/// container's key, the slot key, the GitHub App sign-in, the relay
/// servers' tokens), other items kept; a data directory without a setup is
/// refused; on macOS the service's items of the data directory go.
/// Demo data only.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_secrets_client/admin.dart'
    show tomSecretsDataDirectoryKeychainAccounts, tomSecretsKeychainService;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show tomSecretsRelayTokenHandle;

import 'support/scope.dart';

const _primary = 'github:al-the-bear/tom_demo_vaults/primary.kdbx.tsmx';
const _relay = 'tsm:https://relay.example.test';

void main() {
  late Directory root;
  late String data;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tsmaside');
    data = '${root.path}/TomSecretsManager';
    Directory(data).createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  void bootstrap(String body) => File(
    '$data/bootstrap.yaml',
  ).writeAsStringSync('# Written by the first run.\n$body');

  test('a data directory without a setup is refused, nothing moved', () async {
    await expectLater(
      inPackage(
        () => tomSecretsSetMachineAside(dataDirectory: data, macOS: false),
      ),
      throwsA(
        isA<TomSecretsDemoAsideException>().having(
          (e) => e.message,
          'message',
          contains('not set up'),
        ),
      ),
    );
    expect(root.listSync(), hasLength(1));
  });

  test('the handles: the primary\'s keys with their next keys, its '
      'repository\'s token, the device\'s own items, the relay servers\' '
      'tokens as the service names them', () {
    bootstrap('primary: "$_primary"\nhost: "demo-pc"\n');
    final locator = TomSecretsVaultLocator.parse(_primary);
    final handles = tomSecretsMachineKeychainHandles(
      data,
      relays: const [_relay, 'github:al-the-bear/tom_relay'],
    );
    expect(
      handles,
      containsAll([
        locator.keyFileHandle,
        '${locator.keyFileHandle}.next',
        locator.repositoryKeyHandle,
        '${locator.repositoryKeyHandle}.next',
        tomSecretsGitHubTokenHandle('al-the-bear', 'tom_demo_vaults'),
        tomSecretsGitHubTokenExpiryHandle('al-the-bear', 'tom_demo_vaults'),
        'tsm.device-settings.demo-pc',
        tomSecretsSlotKeyHandle('demo-pc'),
        'tsm.github-app.session',
        tomSecretsRelayTokenHandle(_relay),
      ]),
    );
    expect(handles, hasLength(10), reason: 'no handle for a GitHub relay');
  });

  test('a server\'s key file\'s repository and token too', () {
    bootstrap(
      'host_keys: "github:al-the-bear/tom_demo_vaults/hosts/demo-srv.tsmx"\n'
      'host: "demo-srv"\n',
    );
    expect(
      tomSecretsMachineKeychainHandles(data),
      containsAll([
        tomSecretsGitHubTokenHandle('al-the-bear', 'tom_demo_vaults'),
        'tsm.device-settings.demo-srv',
      ]),
    );
  });

  test('the setup goes aside with everything in it; the app\'s own files '
      'come back; this setup\'s items leave the OS store, other items stay; '
      'a second time the next folder', () async {
    bootstrap('primary: "$_primary"\nhost: "demo-pc"\n');
    File('$data/device-settings.kdbx').writeAsStringSync('demo container');
    File('$data/service-identity.json').writeAsStringSync('{"demo":true}');
    File('$data/app-preferences.json').writeAsStringSync('{"a":"b"}');
    File('$data/app.port').writeAsStringSync('1234 token\n');
    final locator = TomSecretsVaultLocator.parse(_primary);
    final keychain = TomInMemorySecretStore();
    final gone = [
      locator.keyFileHandle,
      locator.repositoryKeyHandle,
      tomSecretsGitHubTokenHandle('al-the-bear', 'tom_demo_vaults'),
      'tsm.device-settings.demo-pc',
      tomSecretsSlotKeyHandle('demo-pc'),
      'tsm.github-app.session',
      tomSecretsRelayTokenHandle(_relay),
    ];
    for (final h in gone) {
      await keychain.write(h, 'demo secret');
    }
    final kept = tomSecretsGitHubTokenHandle('al-the-bear', 'tom_other');
    await keychain.write(kept, 'another setup\'s token');

    final aside = await tomSecretsSetMachineAside(
      dataDirectory: data,
      keychain: keychain,
      relays: const [_relay],
      now: () => DateTime(2026, 12, 14, 9),
      macOS: false,
    );
    expect(aside, '$data.aside-20261214');
    for (final name in [
      'bootstrap.yaml',
      'device-settings.kdbx',
      'service-identity.json',
    ]) {
      expect(File('$aside/$name').existsSync(), isTrue, reason: name);
      expect(File('$data/$name').existsSync(), isFalse, reason: name);
    }
    expect(File('$data/app-preferences.json').readAsStringSync(), '{"a":"b"}');
    expect(File('$data/app.port').existsSync(), isTrue);
    for (final h in gone) {
      expect(await keychain.read(h), isNull, reason: h);
    }
    expect(await keychain.read(kept), 'another setup\'s token');
    expect(
      File('$aside/app.log').readAsStringSync(),
      contains('via=machine_aside'),
    );

    bootstrap('primary: "$_primary"\nhost: "demo-pc"\n');
    final again = await tomSecretsSetMachineAside(
      dataDirectory: data,
      now: () => DateTime(2026, 12, 14, 10),
      macOS: false,
    );
    expect(again, '$data.aside-20261214-2');
    expect(Directory(aside).existsSync(), isTrue, reason: 'nothing deleted');
  });

  test('macOS: the service\'s keychain items of the data directory leave '
      'the keychain (a scratch keychain file here)', () async {
    bootstrap('primary: "$_primary"\nhost: "demo-mac"\n');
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
    await tomSecretsSetMachineAside(
      dataDirectory: data,
      macOS: true,
      macKeychainPath: keychain,
    );
    for (final a in accounts) {
      expect(await present(a), isFalse, reason: a);
    }
  }, skip: Platform.isMacOS ? false : 'the macOS keychain');
}
