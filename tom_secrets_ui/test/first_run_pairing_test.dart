// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A new desktop set up by pairing (part-sharing, First run "Pair with
/// another desktop") against a giving `TomSecretsPairingWindow` on loopback
/// and the fake service: the protection step left out, nothing stored
/// before the setup, the machine set up from the bundle (the primary's key
/// file and the further vault's repository key and token in the keychain,
/// the trust material with the giving device recorded, `bootstrap.yaml`),
/// the service started and unlocked; a wrong code told; the last step's
/// "Pair another desktop" opening the Pairing screen. Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart'
    show TomInMemorySecretStore, TomSecretStore;
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

const _argon2 = KdbxArgon2(
  type: KdbxArgon2Type.argon2id,
  memory: 19 << 20,
  iterations: 2,
);

/// A keychain whose every write fails with an error the First run does not
/// map.
final class _FailingStore implements TomSecretStore {
  @override
  Future<String?> read(String handle) async => null;

  @override
  Future<void> write(String handle, String secret) async =>
      throw StateError('keychain write refused');

  @override
  Future<void> delete(String handle) async {}
}

Directory _scratch() {
  final root = Directory('.dart_tool/first_run_pairing_test')
    ..createSync(recursive: true);
  final dir = root.createTempSync('run');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return Directory(dir.absolute.path);
}

void main() {
  late Directory dir;
  late TomInMemorySecretStore keychain;
  late TomSecretsFirstRun firstRun;
  late FakeService service;
  late FakeHost host;
  late TomSecretsServiceConnection connection;
  late TomSecretsKeyFile keyFile;
  late TomSecretsRepositoryKey teamKey;
  late TomSecretsPairingPeerKeys giverKeys;
  late String primaryPath;

  Future<void> prepare() async {
    dir = _scratch();
    keychain = TomInMemorySecretStore();
    firstRun = TomSecretsFirstRun(
      dataDirectory: '${dir.path}/data',
      keychain: keychain,
      argon2: _argon2,
    );
    service = FakeService(await demoStores(), locked: true);
    host = FakeHost(service, running: false, setup: firstRun);
    connection = TomSecretsServiceConnection(host);
    keyFile = TomSecretsKeyFile.generate();
    teamKey = TomSecretsRepositoryKey.generate();
    primaryPath = '${dir.path}/primary.kdbx';
    File(primaryPath).writeAsBytesSync(
      await tomSecretsNewVault(
        tomSecretsVaultCredentials(
          password: demoPassword,
          keyFile: keyFile.toBytes(),
        ),
        'primary',
        argon2: _argon2,
      ).save(),
    );
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      approverKey: (await giver.approverKey()).publicKey,
      linkAddress: '10.8.0.7:47731',
    );
  }

  Future<(TomSecretsPairingWindow, TomSecretsPairingCode)> window() async {
    final code = TomSecretsPairingCode.generate();
    final w = await TomSecretsPairingWindow.open(
      addresses: [InternetAddress.loopbackIPv4],
      allowLoopback: true,
      code: code,
      device: 'mbp',
      bundleFor: (_) async => TomSecretsPairingBundle(
        vaults: [
          TomSecretsPairingVault(
            name: 'primary',
            locator: 'file:$primaryPath',
            primary: true,
            keyFile: keyFile.toBytes(),
          ),
          TomSecretsPairingVault(
            name: 'team',
            locator: 'github:al-the-bear/demo-vaults/team.kdbx.tsmx',
            primary: false,
            repositoryKey: teamKey.toBase64(),
          ),
        ],
        giverKeys: giverKeys,
        tokens: const [
          TomSecretsPairingToken(
            repository: 'al-the-bear/demo-vaults',
            token: 'github_pat_demo_for_this_desktop',
          ),
        ],
      ),
    );
    return (w, code);
  }

  /// What the setup wrote, checked: the keys in the keychain, the giver in
  /// the trust material, the bootstrap.
  Future<void> expectSetUp(String device) async {
    final primary = TomSecretsVaultLocator.parse('file:$primaryPath');
    final team =
        TomSecretsVaultLocator.parse(
              'github:al-the-bear/demo-vaults/team.kdbx.tsmx',
            )
            as TomSecretsGitHubLocator;
    expect(await keychain.read(primary.keyFileHandle), isNotNull);
    expect(await keychain.read(team.repositoryKeyHandle), teamKey.toBase64());
    expect(
      await keychain.read(team.tokenHandle),
      'github_pat_demo_for_this_desktop',
    );
    final bootstrap = File(firstRun.bootstrapPath).readAsStringSync();
    // A YAML double-quoted string: a Windows path's backslashes escaped.
    expect(bootstrap, contains('primary: ${jsonEncode('file:$primaryPath')}'));
    final container = await TomSecretsDeviceContainer.open(
      firstRun.deviceContainerPath,
      (await keychain.read('tsm.device-settings.$device'))!,
    );
    final trust = await container.trust(device);
    expect(trust.approvers.single.device, 'mbp');
    expect(
      trust.approvers.single.approverKey.keyId,
      giverKeys.approverKey!.keyId,
    );
    expect(trust.hosts.single.address, '10.8.0.7:47731');
  }

  test('the model: received, nothing stored; the protection step left out; '
      'set up from the bundle, the service started and unlocked', () async {
    await prepare();
    await connection.connect();
    final m = TomSecretsFirstRunModel(
      firstRun: firstRun,
      connection: connection,
    );
    m
      ..byPairing = true
      ..host = 'newdesk';
    expect(inPackageText(m.blocker), contains('Receive the pairing'));
    final (w, code) = await window();
    m
      ..pairAddress = '127.0.0.1:${w.port}'
      ..pairCode = code.text;
    await m.receive();
    expect(m.error, isNull);
    expect((await w.result).receiver, 'newdesk');
    expect(m.receipt!.giver, 'mbp');
    expect(Directory(firstRun.dataDirectory).existsSync(), isFalse);
    expect(inPackageText(m.blocker), 'Type the master password.');
    m.password = demoPassword;
    m.next();
    expect(m.step, TomSecretsFirstRunStep.machine, reason: 'no protection');
    m.back();
    expect(m.step, TomSecretsFirstRunStep.primary);
    m
      ..next()
      ..deviceKey = TomSecretsDeviceKeyMode.keychain;
    await m.setUp();
    expect(m.error, isNull);
    expect(m.step, TomSecretsFirstRunStep.done);
    expect(m.primaryLocatorText, 'file:$primaryPath');
    await expectSetUp('newdesk');
    expect(host.starts, 1);
    expect(connection.locked, isFalse);
  });

  test('the model: an unexpected error in the setup is told and ends the '
      'wait; nothing is set up', () async {
    await prepare();
    await connection.connect();
    // A keychain that fails on its first write: an error the setup does not
    // know (no TomSecretsFirstRunException).
    final failing = TomSecretsFirstRun(
      dataDirectory: firstRun.dataDirectory,
      keychain: _FailingStore(),
      argon2: _argon2,
    );
    final m = TomSecretsFirstRunModel(
      firstRun: failing,
      connection: connection,
    );
    m
      ..byPairing = true
      ..host = 'newdesk';
    final (w, code) = await window();
    m
      ..pairAddress = '127.0.0.1:${w.port}'
      ..pairCode = code.text;
    await m.receive();
    expect(m.error, isNull);
    m.password = demoPassword;
    m.next();
    expect(m.step, TomSecretsFirstRunStep.machine);
    await m.setUp();
    expect(m.busy, isFalse, reason: 'the spinner ends');
    expect(m.step, TomSecretsFirstRunStep.machine);
    expect(inPackageText(m.error), contains('The setup failed'));
    expect(inPackageText(m.error), contains('keychain write refused'));
    expect(
      File('${firstRun.dataDirectory}/bootstrap.yaml').existsSync(),
      isFalse,
    );
    expect(host.starts, 0);
  });

  test('the model: with this machine\'s approval link, the giver is told it '
      'and the device settings hold it; a link on every interface is '
      'refused before anything is sent', () async {
    await prepare();
    await connection.connect();
    final m = TomSecretsFirstRunModel(
      firstRun: firstRun,
      connection: connection,
    );
    m
      ..byPairing = true
      ..host = 'newdesk';
    final (w, code) = await window();
    m
      ..pairAddress = '127.0.0.1:${w.port}'
      ..pairCode = code.text
      ..pairLink = '0.0.0.0:47731';
    await m.receive();
    expect(inPackageText(m.error), contains('every interface'));
    expect(m.receipt, isNull);

    m.pairLink = ' 10.8.0.6:47731 ';
    expect(m.settings.approvalLink, '10.8.0.6:47731');
    await m.receive();
    expect(m.error, isNull);
    expect((await w.result).receiverKeys.linkAddress, '10.8.0.6:47731');
    m.byPairing = false;
    expect(m.settings.approvalLink, isNull, reason: 'only set up by pairing');
  });

  test('the model: a wrong code is told; nothing is received', () async {
    await prepare();
    final m = TomSecretsFirstRunModel(
      firstRun: firstRun,
      connection: connection,
    )..byPairing = true;
    final (w, code) = await window();
    final failed = expectLater(
      w.result,
      throwsA(isA<TomSecretsPairingException>()),
    );
    final [first, second] = code.words;
    m
      ..pairAddress = '127.0.0.1:${w.port}'
      ..pairCode = first == second
          ? '${code.number == 999 ? 1 : code.number + 1}-$first-$second'
          : '${code.number}-$second-$first';
    await m.receive();
    await failed;
    expect(inPackageText(m.error), startsWith('Wrong code'));
    expect(m.receipt, isNull);
    m.pairAddress = 'no port';
    await m.receive();
    expect(inPackageText(m.error), contains('host:port'));
  });

  test(
    'the model: found on the LAN by the code alone (no address typed)',
    () async {
      await prepare();
      final lan = FakePairingDiscovery();
      final m =
          TomSecretsFirstRunModel(
              firstRun: firstRun,
              connection: connection,
              discovery: lan,
              ownAddresses: () async => [InternetAddress.loopbackIPv4],
            )
            ..byPairing = true
            ..host = 'newdesk';
      expect(m.canFind, isTrue);
      final (w, code) = await window();
      // The giving side's announcement, and another machine's window.
      await lan.advertise(
        TomSecretsPairingAdvert(
          device: 'mbp',
          number: code.number,
          port: w.port,
          addresses: const ['192.0.2.1', '127.0.0.1'],
        ),
      );
      await lan.advertise(
        TomSecretsPairingAdvert(
          device: 'bomber',
          number: code.number == 999 ? 1 : code.number + 1,
          port: 1,
          addresses: const ['127.0.0.1'],
        ),
      );
      m.pairCode = code.text;
      await m.receive();
      expect(m.error, isNull);
      expect(lan.browsed, 1);
      expect(m.pairAddress, '127.0.0.1:${w.port}', reason: 'this network\'s');
      expect(m.receipt!.giver, 'mbp');
      expect((await w.result).receiver, 'newdesk');
    },
  );

  test('the model: no window with the number on the LAN is told; without '
      'mDNS the address is asked for', () async {
    await prepare();
    final lan = FakePairingDiscovery();
    final m =
        TomSecretsFirstRunModel(
            firstRun: firstRun,
            connection: connection,
            discovery: lan,
          )
          ..byPairing = true
          ..pairCode = '7-guitar-orbit';
    await m.receive();
    expect(inPackageText(m.error), contains('No machine on this network'));
    expect(inPackageText(m.error), contains('VPN'));
    const twin = TomSecretsPairingAdvert(
      device: 'a',
      number: 7,
      port: 1,
      addresses: ['127.0.0.1'],
    );
    await lan.advertise(twin);
    await lan.advertise(twin);
    await m.receive();
    expect(inPackageText(m.error), contains('More than one machine'));
    final without =
        TomSecretsFirstRunModel(firstRun: firstRun, connection: connection)
          ..byPairing = true
          ..pairCode = '7-guitar-orbit';
    expect(without.canFind, isFalse);
    await without.receive();
    expect(inPackageText(without.error), contains('Type the other machine'));
  });

  testWidgets('the wizard: Pair with another desktop, then the last step '
      'opens the Pairing screen', (tester) async {
    await tester.runAsync(prepare);
    tester.view.physicalSize = const Size(1400, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: host,
            preferences: TomSecretsMemoryPreferences(),
            firstRunActions: {
              TomSecretsFirstRunActions.pair: tomSecretsShowPairing,
            },
          ),
        ),
      ),
    );
    Future<void> settle([int rounds = 5]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

    await settle();
    await tester.tap(find.byKey(const Key('tsm-fr-pair')));
    await tester.pump();
    final (w, code) = (await tester.runAsync(window))!;
    await tester.enterText(
      find.byKey(const Key('tsm-fr-pair-address')),
      '127.0.0.1:${w.port}',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-fr-pair-code')),
      code.text,
    );
    await tester.enterText(
      find.byKey(const Key('tsm-fr-pair-host')),
      'newdesk',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-fr-pair-receive')));
    for (
      var i = 0;
      i < 50 &&
          find.byKey(const Key('tsm-fr-pair-received')).evaluate().isEmpty;
      i++
    ) {
      await settle(1);
    }
    expect(find.textContaining('Paired with mbp'), findsOneWidget);
    expect(
      find.textContaining('a GitHub token for al-the-bear/demo-vaults'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('tsm-fr-pair-password')),
      demoPassword,
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tsm-fr-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-fr-next')));
    await tester.pump();
    expect(find.byKey(const Key('tsm-fr-setup')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-fr-setup')));
    // The setup's file work completes in real time, step by step (the
    // device settings container is written under its lock).
    for (var i = 0; i < 300; i++) {
      if (find
          .textContaining('set up by pairing with mbp')
          .evaluate()
          .isNotEmpty) {
        break;
      }
      await settle(1);
    }
    expect(find.textContaining('set up by pairing with mbp'), findsOneWidget);
    await tester.runAsync(() => expectSetUp('newdesk'));

    await tester.tap(find.byKey(const Key('tsm-fr-offer-pair')));
    await settle(5);
    expect(find.byKey(const Key('tsm-pairing')), findsOneWidget);
    expect(find.byKey(const Key('tsm-pair-open')), findsOneWidget);
  });
}
