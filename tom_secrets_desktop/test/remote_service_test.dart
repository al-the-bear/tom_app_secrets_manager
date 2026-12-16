// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Remote admin from the desktop (protocol.md 6.9) against the real
/// service, run in this process on demo vaults: the app device pairs with
/// the code of `remote.pair` (its link key kept in the keychain, the
/// service in the preferences), attaches over the admin link, locks and
/// unlocks the service remotely; a wrong code and a service that is gone
/// say why; Forget revokes the device there. Demo data only.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart' show TomInMemorySecretStore;
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show
        TomSecretsBootstrap,
        TomSecretsPinKdf,
        TomSecretsService,
        TomSecretsServiceConfig;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';
import 'support/active_idle.dart';

const _password = 'primary-demo-pw';

const _argon2 = KdbxArgon2(
  type: KdbxArgon2Type.argon2id,
  memory: 19 << 20,
  iterations: 2,
);

void main() {
  late Directory dir;
  late TomSecretsService service;
  late TomSecretsAdminClient local;
  late TomSecretsMemoryPreferences preferences;
  late TomInMemorySecretStore keychain;
  late TomSecretsDesktopRemoteServices remotes;
  late String address;

  final transport = Platform.isWindows
      ? TomSecretsTransport.tcp
      : TomSecretsTransport.unix;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('tsmr');
    addTearDown(() async {
      for (var i = 0; i < 50; i++) {
        try {
          dir.deleteSync(recursive: true);
          return;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });
    final primary = tomSecretsNewVault(
      tomSecretsVaultCredentials(password: _password),
      'primary',
      argon2: _argon2,
    );
    File('${dir.path}/primary.kdbx').writeAsBytesSync(await primary.save());
    Directory('${dir.path}/data').createSync();
    File('${dir.path}/data/bootstrap.yaml').writeAsStringSync(
      'primary: file:${dir.path}/primary.kdbx\n'
      'device_key: keyfile\n'
      'runtime_dir: ${dir.path}/run\n'
      'host: demo-server\n',
    );
    TomSecretsServiceTrust.fallbackIdentity = TomSecretsIdentityTrust(
      pins: TomSecretsMemoryPins(),
      crypto: const TomSecretsPqcIdentityCrypto(),
      pinOnFirstUse: true,
    );
    final adminKey = tomSecretsRandomBytes();
    service = await TomSecretsService.launch(
      TomSecretsServiceConfig(
        idleSource: const ActiveUserIdle(),
        runtime: TomSecretsRuntime('${dir.path}/run', transport: transport),
        bootstrap: await TomSecretsBootstrap.read(
          '${dir.path}/data/bootstrap.yaml',
        ),
        adminKey: adminKey,
        host: 'demo-server',
        authDelay: (n) => Duration(milliseconds: 10 * n),
        quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
      ),
    );
    addTearDown(service.stop);
    local = await TomSecretsAdminClient.connect(
      TomSecretsRuntime('${dir.path}/run', transport: transport),
      adminKey,
    );
    addTearDown(local.close);
    await local.unlock(_password);
    await local.request('settings.set', {
      'device': {...service.settings.toJson(), 'remoteAdmin': '127.0.0.1:0'},
    });
    address = service.remoteAdminServer!.address;

    preferences = TomSecretsMemoryPreferences();
    keychain = TomInMemorySecretStore();
    remotes = inPackage(
      () => TomSecretsDesktopRemoteServices(
        preferences: preferences,
        keychain: () async => keychain,
        device: 'desk',
      ),
    );
  });

  Future<String> code() async =>
      (await local.request('remote.pair'))['code']! as String;

  test('pairs with the code, keeps the service and its own key, attaches over '
      'the admin link and unlocks the service remotely', () async {
    final paired = await remotes.pair(address, await code());
    expect(paired.service, 'demo-server');
    expect(paired.address, address);
    expect(paired.words, tomSecretsIdentityWords(service.identityKey));
    expect(await keychain.read(tomSecretsRemoteAdminKeyHandle), isNotNull);
    final kept =
        jsonDecode(preferences.read(TomSecretsDesktopRemoteServices.key)!)
            as List;
    expect((kept.single as Map)['device'], 'desk');

    final hosts = TomSecretsDesktopServiceHosts(
      TomSecretsDesktopServiceHost(keychain: keychain),
      remotes: remotes,
    );
    expect(hosts.kinds, contains(paired.kind));
    final attached = await hosts.hostFor(paired.kind).attach();
    expect(attached, isA<TomSecretsAttached>());
    final channel = (attached as TomSecretsAttached).channel;
    expect((await channel.request('status'))['locked'], isFalse);
    await channel.request('lock');
    expect(service.isLocked, isTrue);
    await channel.request('unlock', {'password': _password});
    expect(service.isLocked, isFalse);
    await channel.close();
  });

  test('a wrong code, a malformed address and a service that is gone say '
      'why', () async {
    await code();
    await expectLater(
      remotes.pair(address, '1-guitar-orbit'),
      throwsA(
        isA<TomSecretsRemotePairingException>().having(
          (e) => e.message,
          'message',
          contains('code'),
        ),
      ),
    );
    await expectLater(
      remotes.pair('nowhere', '1-guitar-orbit'),
      throwsA(isA<TomSecretsRemotePairingException>()),
    );
    final paired = await remotes.pair(address, await code());
    await service.stop();
    final attached = await TomSecretsRemoteServiceHost(
      remotes,
      paired.id,
    ).attach();
    expect(attached, isA<TomSecretsServiceStartFailed>());
    expect(
      (attached as TomSecretsServiceStartFailed).message,
      contains(address),
    );
  });

  test('Forget revokes the device on the service and drops it here', () async {
    final paired = await remotes.pair(address, await code());
    expect((await local.request('remote.list'))['devices'], 1);
    await remotes.forget(paired.id);
    expect((await local.request('remote.list'))['devices'], 0);
    expect(remotes.services, isEmpty);
    expect(
      await TomSecretsRemoteServiceHost(remotes, paired.id).attach(),
      isA<TomSecretsServiceStartFailed>(),
    );
  });

  test('paired again with the same service at the same address: one '
      'entry', () async {
    final first = await remotes.pair(address, await code());
    final again = await remotes.pair(address, await code());
    expect(again.id, first.id);
    expect(remotes.services, hasLength(1));
  });

  test('without a keychain nothing is paired', () async {
    final none = inPackage(
      () => TomSecretsDesktopRemoteServices(
        preferences: preferences,
        keychain: () async => null,
        device: 'desk',
      ),
    );
    await expectLater(
      none.pair(address, '7-guitar-orbit'),
      throwsA(
        isA<TomSecretsRemotePairingException>().having(
          (e) => e.message,
          'message',
          contains('keychain'),
        ),
      ),
    );
  });
}
