// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Pairing screen, giving side (part-sharing), against the fake service
/// with a real receiving side over loopback (`tomSecretsReceivePairingAt`;
/// the host's `pairingAllowsLoopback` test switch): the code, addresses and
/// countdown; the bundle chosen arriving (vaults with their keys, the shared
/// configuration, a token pasted for the device); `pair.record`; declined
/// and wrong code; the device list and Revoke. Demo data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        tomSecretsIdentityKeyLength,
        tomSecretsIdentityWords,
        tomSecretsSettingKeys;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

void main() {
  late FakeService service;
  late TomSecretsHost host;
  late TomSecretsKeyFile keyFile;
  late TomSecretsRepositoryKey repositoryKey;
  late TomSecretsPairingPeerKeys giverKeys;
  late TomSecretsPairingPeerKeys receiverKeys;
  late FakePairingDiscovery lan;

  setUpAll(() async {
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      approverKey: (await giver.approverKey()).publicKey,
      linkAddress: '10.8.0.7:47731',
      // The giver's realm has a uid (protocol.md 6.15): the bundle hands it
      // on, so the new device records it.
      realm: tomSecretsNewRealmUid(),
    );
    final receiver = TomSecretsTrust.create('bigbeast');
    receiverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await receiver.linkKey()).publicKey,
      approverKey: (await receiver.approverKey()).publicKey,
      linkAddress: '10.8.0.1:47731',
    );
  });

  setUp(() async {
    lan = FakePairingDiscovery();
    final stores = await demoStores();
    keyFile = TomSecretsKeyFile.generate();
    repositoryKey = TomSecretsRepositoryKey.generate();
    stores[1]
      ..location = 'github:al-the-bear/demo-vaults/team.kdbx.tsmx'
      ..keyFile = keyFile.toBytes()
      ..outerKey = repositoryKey.toBase64();
    service = FakeService(stores)
      ..pairIdentity = {'device': 'mbp', ...giverKeys.toJson()};
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      pairingAddresses: () async => [InternetAddress.loopbackIPv4],
      pairingAllowsLoopback: true,
      pairingDiscovery: lan,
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

  Future<void> pairingScreen(
    WidgetTester tester, {
    String scopePath = 'tom_secrets_ui',
  }) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(scopePath, () => TomSecretsApp(host: host)),
    );
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.text('Pairing'));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-pairing')), findsOneWidget);
  }

  /// Opens the window; answers the code shown and the port.
  Future<(TomSecretsPairingCode, int)> openWindow(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('tsm-pair-open')));
    await wait(tester, 5);
    final code = TomSecretsPairingCode.parse(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(find.byKey(const Key('tsm-pair-code'))),
          )
          .data!,
    );
    final addresses = tester
        .widget<Text>(inner<Text>(find.byKey(const Key('tsm-pair-addresses'))))
        .data!;
    final port = int.parse(
      RegExp(r'127\.0\.0\.1:(\d+)').firstMatch(addresses)!.group(1)!,
    );
    expect(find.byKey(const Key('tsm-pair-countdown')), findsOneWidget);
    expect(find.textContaining('Windows Defender'), findsOneWidget);
    // The QR code a phone scans holds the same addresses, port and code.
    final qr = tester.widget<TomSecretsQrCode>(
      find.byKey(const Key('tsm-pair-qr')),
    );
    final invitation = TomSecretsPairingInvitation.parse(qr.data);
    expect(invitation.code.text, code.text);
    expect(invitation.port, port);
    expect(invitation.addresses, contains('127.0.0.1'));
    return (code, port);
  }

  /// A real receiving side, started outside the fake clock.
  Future<Future<TomSecretsPairingReceived>> receive(
    WidgetTester tester,
    TomSecretsPairingCode code,
    int port,
  ) async {
    late Future<TomSecretsPairingReceived> received;
    await tester.runAsync(() async {
      received = tomSecretsReceivePairingAt(
        '127.0.0.1',
        port,
        code: code,
        device: 'bigbeast',
        keysFor: (_, _) async => receiverKeys,
      );
      // Errors are awaited by the test; keep them from escaping meanwhile.
      unawaited(received.then((_) {}, onError: (_) {}));
    });
    return received;
  }

  Future<void> until(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await wait(tester, 1);
    }
    expect(finder, findsOneWidget);
  }

  testWidgets('the bundle chosen arrives; pair.record is sent; the device '
      'is listed', (tester) async {
    final primary = service.stores.first
      ..stored = await demoVault('primary', demoPassword, (f) {
        TomSecretsMetadata(
          store: 'primary',
          kind: TomSecretsVaultKind.system,
          configYaml: systemConfig,
        ).writeTo(f);
      });
    primary.revision = tomSecretsBlobId(primary.stored);
    await pairingScreen(tester);
    final (code, port) = await openWindow(tester);
    // Announced on the LAN while the window is open.
    final announced = lan.adverts.single;
    expect(announced.device, 'mbp');
    expect(announced.number, code.number);
    expect(announced.port, port);
    expect(announced.addresses, ['127.0.0.1']);
    expect(find.byKey(const Key('tsm-pair-announced')), findsOneWidget);
    final received = await receive(tester, code, port);
    await until(tester, find.byKey(const Key('tsm-pair-choosing')));
    expect(find.textContaining('bigbeast proved the code'), findsOneWidget);
    expect(find.byKey(const Key('tsm-pair-vault-primary')), findsOneWidget);
    expect(find.byKey(const Key('tsm-pair-vault-team')), findsOneWidget);
    expect(find.byKey(const Key('tsm-pair-config')), findsOneWidget);

    // Without the primary; with the team vault, its keys and a token.
    await tester.tap(find.byKey(const Key('tsm-pair-vault-primary')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('tsm-pair-token-al-the-bear/demo-vaults')),
      ' github_pat_demo_for_bigbeast ',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-pair-confirm')));
    await until(tester, find.textContaining('bigbeast is paired'));
    expect(lan.adverts, isEmpty, reason: 'no longer announced');

    late TomSecretsPairingReceived got;
    await tester.runAsync(() async => got = await received);
    expect(got.giver, 'mbp');
    final bundle = got.bundle;
    expect(bundle.vaults.map((v) => v.name), ['team']);
    final team = bundle.vaults.single;
    expect(team.locator, 'github:al-the-bear/demo-vaults/team.kdbx.tsmx');
    expect(team.primary, isFalse);
    expect(team.keyFile, keyFile.toBytes());
    expect(team.repositoryKey, repositoryKey.toBase64());
    expect(bundle.configYaml, systemConfig);
    expect(bundle.tokens.single.repository, 'al-the-bear/demo-vaults');
    expect(bundle.tokens.single.token, 'github_pat_demo_for_bigbeast');
    expect(bundle.giverKeys.linkKey.toJson(), giverKeys.linkKey.toJson());
    expect(bundle.giverKeys.approverKey!.keyId, giverKeys.approverKey!.keyId);
    expect(bundle.giverKeys.realm, giverKeys.realm);
    expect(bundle.giverKeys.realm, matches(tomSecretsRealmUidPattern));

    final record = service.pairRecords.single;
    expect(record['device'], 'bigbeast');
    expect(
      Uint8List.fromList(base64.decode(record['tokenKey']! as String)),
      got.tokenKey,
    );
    expect(record['host'], {
      'linkKey': receiverKeys.linkKey.toJson(),
      'address': '10.8.0.1:47731',
    });
    expect(record['approver'], {
      'approverKey': receiverKeys.approverKey!.toJson(),
      'linkKey': receiverKeys.linkKey.toJson(),
    });
    expect(record['record'], {
      'keyIds': [keyFile.hash, repositoryKey.keyIdHex],
      // The receiving side's platform, from its done answer.
      'platform': Platform.operatingSystem,
    });
    await until(tester, find.byKey(const Key('tsm-paired-bigbeast')));
    expect(find.textContaining(keyFile.hash), findsOneWidget);
    expect(
      find.text(
        'bigbeast · ${tomSecretsPlatformLabel(Platform.operatingSystem)}',
      ),
      findsOneWidget,
      reason: 'the device list names the platform',
    );
    expect(tomSecretsPlatformLabel('macos'), 'macOS');
    expect(tomSecretsPlatformLabel('android'), 'Android');
    expect(tomSecretsPlatformLabel('haiku'), 'haiku');
  });

  testWidgets('a server pairs (protocol.md 9.8): "This is a server", the '
      'primary never offered, a bundle without any vault naming its key file; '
      'kept as a server and its key file written with the vaults ticked', (
    tester,
  ) async {
    await pairingScreen(tester);
    final (code, port) = await openWindow(tester);
    late Future<TomSecretsPairingReceived> received;
    await tester.runAsync(() async {
      received = tomSecretsReceivePairingAt(
        '127.0.0.1',
        port,
        code: code,
        device: 'srv1',
        server: true,
        keysFor: (_, _) async => receiverKeys,
      );
      unawaited(received.then((_) {}, onError: (_) {}));
    });
    await until(tester, find.byKey(const Key('tsm-pair-server')));
    expect(find.textContaining('This is a server'), findsOneWidget);
    expect(find.byKey(const Key('tsm-pair-config')), findsNothing);
    final primaryBox = tester.widget<CheckboxListTile>(
      inner<CheckboxListTile>(find.byKey(const Key('tsm-pair-vault-primary'))),
    );
    expect(primaryBox.value, isFalse);
    expect(primaryBox.onChanged, isNull, reason: 'never a server\'s');
    // Never beside the primary: no pairing before its control location is
    // chosen (protocol.md 6.14).
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(find.byKey(const Key('tsm-pair-confirm'))),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-pair-control')));
    await until(tester, find.byKey(const Key('tsm-control-location')));
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await until(tester, find.textContaining('hosts/srv1.tsmx'));
    // Its own token (protocol.md 6.14): the pairing waits for it, checked
    // for its repositories before the bundle goes.
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(find.byKey(const Key('tsm-pair-confirm'))),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-pair-server-token')));
    await until(tester, find.byKey(const Key('tsm-server-token')));
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-server-token-field'))),
      'github_pat_demo_srv1',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-token-check')));
    await until(tester, find.byKey(const Key('tsm-server-token-done')));
    await tester.tap(find.byKey(const Key('tsm-server-token-done')));
    await tester.pumpAndSettle();
    expect(service.serverTokens.single.check, isTrue);
    await tester.tap(find.byKey(const Key('tsm-pair-confirm')));
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      find.textContaining(
        'Anyone who gains root or administrator rights on srv1 can read',
      ),
      findsOneWidget,
    );
    // The admin-breach warning (protocol.md 6.11): Continue only once the
    // checkbox is ticked.
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(
              find.byKey(const Key('tsm-admin-risk-continue')),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await tester.pumpAndSettle();
    await until(tester, find.textContaining('srv1 is paired as a server'));
    expect(service.adminRisks.single['host'], 'srv1');
    expect(
      (service.adminRisks.single['adminRisk']! as Map)['acknowledged'],
      isTrue,
    );

    late TomSecretsPairingReceived got;
    await tester.runAsync(() async => got = await received);
    expect(got.bundle.vaults, isEmpty);
    expect(got.bundle.forServer, isTrue);
    // In the vault repository chosen, laid out per server (L1).
    expect(
      got.bundle.hostKeys,
      'github:al-the-bear/demo-vaults/hosts/srv1.tsmx',
    );
    final record = service.pairRecords.single;
    expect(record['record'], containsPair('serverMode', true));
    expect(
      record['record'],
      containsPair('control', 'github:al-the-bear/demo-vaults'),
    );
    expect(record['record'], containsPair('layout', 'per_server'));
    // The bundle carried its own token for its repository; once paired it
    // was kept in its key file.
    expect(got.bundle.tokens.single.token, 'github_pat_demo_srv1');
    expect(service.serverTokens.last, (
      host: 'srv1',
      token: 'github_pat_demo_srv1',
      check: false,
      allowWrite: false,
    ));
    expect((record['record']! as Map)['keyIds'], isEmpty);
    expect(service.serverVaults['srv1'], ['team']);
    await until(tester, find.textContaining('server mode, serves: team'));
  });

  testWidgets('declined: nothing is sent, nothing recorded', (tester) async {
    await pairingScreen(tester);
    final (code, port) = await openWindow(tester);
    final received = await receive(tester, code, port);
    await until(tester, find.byKey(const Key('tsm-pair-choosing')));
    await tester.tap(find.byKey(const Key('tsm-pair-decline')));
    await until(tester, find.textContaining('Declined: nothing was sent.'));
    await tester.runAsync(
      () => expectLater(
        received,
        throwsA(
          isA<TomSecretsPairingException>().having(
            (e) => e.failure,
            'failure',
            TomSecretsPairingFailure.declined,
          ),
        ),
      ),
    );
    expect(service.pairRecords, isEmpty);
  });

  testWidgets('a wrong code closes the window with a message', (tester) async {
    await pairingScreen(tester);
    final (code, port) = await openWindow(tester);
    final [first, second] = code.words;
    final wrong = TomSecretsPairingCode.parse(
      first == second
          ? '${code.number + 1}-$first-$second'
          : '${code.number}-$second-$first',
    );
    final received = await receive(tester, wrong, port);
    await until(tester, find.textContaining('Wrong code'));
    await tester.runAsync(
      () => expectLater(received, throwsA(isA<TomSecretsPairingException>())),
    );
    expect(find.byKey(const Key('tsm-pair-open')), findsOneWidget);
    expect(service.pairRecords, isEmpty);
  });

  testWidgets('the device list and Revoke, the confirmation naming the keys '
      'to rotate', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'legiondary01',
        platform: 'windows',
        paired: DateTime.utc(2026, 11, 2),
        pairedBy: 'mbp',
        keyIds: const ['0a1b2c3d', 'deadbeefcafe'],
        approverKeyId: 'a1b2c3d4',
        approverKeySince: DateTime.utc(2026, 11, 2),
        linkKeySince: DateTime.utc(2026, 11, 2),
        // The identity key of that machine's service (demo bytes).
        serviceKey: base64.encode(
          Uint8List(tomSecretsIdentityKeyLength)..fillRange(0, 40, 7),
        ),
      ),
    );
    await pairingScreen(tester);
    expect(find.textContaining('legiondary01 · Windows'), findsOneWidget);
    // Its words, as that machine's `tsm status` shows them.
    expect(
      find.textContaining(
        'service identity: ${tomSecretsIdentityWords(Uint8List(tomSecretsIdentityKeyLength)..fillRange(0, 40, 7))}',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('paired 2026-11-02 by mbp'), findsOneWidget);
    expect(
      find.textContaining('approver key since 2026-11-02'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-legiondary01')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-paired-revoke')), findsOneWidget);
    expect(
      find.textContaining('the keys 0a1b2c3d, deadbeefcafe'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-go')));
    await wait(tester, 3);
    // No other device approves for this machine: the master password does.
    expect(find.byKey(const Key('tsm-paired-revoke-password')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('tsm-paired-revoke-password-field')),
      'not-it',
    );
    // The master password has its reveal button (tsm_ux14).
    bool masked() => tester
        .widget<TextField>(
          inner<TextField>(
            find.byKey(const Key('tsm-paired-revoke-password-field')),
          ),
        )
        .obscureText;
    expect(masked(), isTrue);
    await tester.tap(
      find.byKey(const Key('tsm-paired-revoke-password-field-reveal')),
    );
    await tester.pump();
    expect(masked(), isFalse);
    expect(find.text('not-it'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-password-go')));
    await wait(tester, 3);
    expect(find.textContaining('revoked 2026-11-16'), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-legiondary01')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-go')));
    await wait(tester, 3);
    await tester.enterText(
      find.byKey(const Key('tsm-paired-revoke-password-field')),
      demoPassword,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-password-go')));
    await wait(tester, 4);
    expect(service.requests.where((r) => r['op'] == 'device.change').last, {
      'op': 'device.change',
      'action': 'revoke',
      'device': 'legiondary01',
      'password': '(sealed)',
    });
    expect(
      find.textContaining('revoked 2026-11-16, approved by mbp'),
      findsOneWidget,
    );
    // Revoked, it can be forgotten: the same approval.
    await tester.tap(find.byKey(const Key('tsm-paired-forget-legiondary01')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-paired-forget-go')));
    await wait(tester, 3);
    expect(find.text('Forget legiondary01 with the master password'), findsOne);
    await tester.enterText(
      find.byKey(const Key('tsm-paired-revoke-password-field')),
      demoPassword,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-password-go')));
    await wait(tester, 4);
    expect(service.requests.where((r) => r['op'] == 'device.change').last, {
      'op': 'device.change',
      'action': 'forget',
      'device': 'legiondary01',
      'password': '(sealed)',
    });
    expect(find.byKey(const Key('tsm-paired-legiondary01')), findsNothing);
    expect(
      find.byKey(const Key('tsm-paired-revoke-legiondary01')),
      findsNothing,
    );
  });

  testWidgets('This device was compromised…: both rotations preselected, '
      'the master password typed again, the report shown; a wrong password '
      'changes nothing (protocol.md 6.13)', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'laptop',
        platform: 'linux',
        paired: DateTime.utc(2026, 11, 2),
      ),
    );
    await pairingScreen(tester);
    await tester.tap(find.byKey(const Key('tsm-paired-compromised-laptop')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-compromise')), findsOneWidget);
    CheckboxListTile box(String key) => tester.widget<CheckboxListTile>(
      inner<CheckboxListTile>(find.byKey(Key(key))),
    );
    expect(box('tsm-compromise-rotate').value, isTrue);
    expect(box('tsm-compromise-mark').value, isTrue);
    await tester.enterText(
      find.byKey(const Key('tsm-compromise-password')),
      'not-it',
    );
    await tester.tap(find.byKey(const Key('tsm-compromise-go')));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-compromise-report')), findsNothing);
    expect(find.textContaining('declared compromised'), findsNothing);

    await tester.tap(find.byKey(const Key('tsm-paired-compromised-laptop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-compromise-mark')));
    await tester.enterText(
      find.byKey(const Key('tsm-compromise-password')),
      demoPassword,
    );
    await tester.tap(find.byKey(const Key('tsm-compromise-go')));
    await wait(tester, 4);
    expect(
      service.requests.where((r) => r['op'] == 'device.compromised').last,
      {
        'op': 'device.compromised',
        'device': 'laptop',
        'rotate': true,
        'mark': false,
        'password': '(sealed)',
      },
    );
    expect(find.byKey(const Key('tsm-compromise-report')), findsOneWidget);
    final text = tester
        .widget<SelectableText>(
          inner<SelectableText>(
            find.byKey(const Key('tsm-compromise-report-text')),
          ),
        )
        .data!;
    expect(text, contains('## Served (certain)'));
    expect(text, contains('`team/Api/Token`: 3 times'));
    expect(text, contains('## Reachable (worst case)'));
    await tester.tap(find.text('Close'));
    await wait(tester, 2);
    expect(
      find.textContaining('approved by mbp, declared compromised'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tsm-paired-compromised-laptop')),
      findsNothing,
    );
  });

  testWidgets('a host this device approves for: its settings read and '
      'changed over the approval link; a store it does not list is refused '
      'with the reason; a device without a link has no Settings', (
    tester,
  ) async {
    for (final device in ['bigbeast', 'phone']) {
      service.pairedDevices.add(
        TomSecretsDeviceRecord(
          device: device,
          paired: DateTime.utc(2026, 11, 2),
        ),
      );
    }
    service.links = [
      {'device': 'bigbeast', 'role': 'host', 'state': 'connected'},
    ];
    service.hostSettings['bigbeast'] = {
      'serviceLock': {'mode': 'idle', 'idleSeconds': 1800},
      'refreshMinutes': 5,
      'offlineCache': false,
    };
    await pairingScreen(tester);
    expect(find.byKey(const Key('tsm-paired-settings-phone')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-paired-settings-bigbeast')));
    await wait(tester, 3);
    expect(find.text('Settings of bigbeast'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(
              find.byKey(const Key('tsm-host-setting-refreshMinutes')),
            ),
          )
          .controller!
          .text,
      '5',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-host-setting-refreshMinutes')),
      '12',
    );
    // Labels for a person, never a dotted key (tsm_ux12).
    final dialog = find.byKey(const Key('tsm-host-settings'));
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Minutes between pulls of the GitHub vaults'),
      ),
      findsOneWidget,
    );
    final shown = [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: dialog, matching: find.byType(Text)),
      ))
        t.data ?? t.textSpan?.toPlainText() ?? '',
      for (final f in tester.widgetList<TextField>(
        find.descendant(of: dialog, matching: find.byType(TextField)),
      ))
        f.decoration?.labelText ?? '',
    ];
    for (final k in tomSecretsSettingKeys) {
      expect(shown, isNot(contains(k.key)), reason: k.key);
    }
    expect(
      shown.where((t) => RegExp(r'^[a-z]+\.[a-zA-Z.]+$').hasMatch(t)),
      isEmpty,
      reason: 'no dotted key shown',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-host-setting-servedStores')),
      'primary,nowhere',
    );
    await tester.tap(find.byKey(const Key('tsm-host-settings-save')));
    await wait(tester, 3);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-host-settings-error'))),
          )
          .data,
      contains('nowhere'),
    );
    expect(service.hostSettings['bigbeast']!['refreshMinutes'], 5);

    // A wrong value is said before anything is sent.
    await tester.enterText(
      find.byKey(const Key('tsm-host-setting-servedStores')),
      '',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-host-setting-refreshMinutes')),
      'often',
    );
    await tester.tap(find.byKey(const Key('tsm-host-settings-save')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-host-settings-error'))),
          )
          .data,
      'Minutes between pulls of the GitHub vaults: takes 0 to 1440',
      reason: 'the refusal names the setting by its label (tsm_ux12)',
    );

    await tester.enterText(
      find.byKey(const Key('tsm-host-setting-refreshMinutes')),
      '12',
    );
    final offline = find.byKey(const Key('tsm-host-setting-offlineCache'));
    await tester.ensureVisible(offline);
    await tester.pumpAndSettle();
    await tester.tap(offline);
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-host-settings-save')));
    await wait(tester, 3);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-host-settings')), findsNothing);
    final written = service.hostSettings['bigbeast']!;
    expect(written['refreshMinutes'], 12);
    expect(written['offlineCache'], isTrue);
    expect(written.containsKey('servedStores'), isFalse);
    expect(
      (written['serviceLock']! as Map)['idleSeconds'],
      1800,
      reason: 'what was not changed stays',
    );
    expect(find.textContaining('settings of bigbeast are written'), findsOne);
  });

  testWidgets("a device's GitHub kind in the list, and the revoke says what "
      'cuts it off GitHub (DP-83)', (tester) async {
    service.pairedDevices
      ..add(
        TomSecretsDeviceRecord(
          device: 'phone',
          paired: DateTime.utc(2026, 11, 2),
          githubAuth: TomSecretsGitHubAuth.app,
        ),
      )
      ..add(
        TomSecretsDeviceRecord(
          device: 'bigbeast',
          paired: DateTime.utc(2026, 11, 2),
          githubAuth: TomSecretsGitHubAuth.token,
          githubTokenExpires: DateTime.utc(2027, 2, 1),
        ),
      );
    await pairingScreen(tester);
    expect(
      find.textContaining('GitHub: signed in with the App'),
      findsOneWidget,
    );
    expect(
      find.textContaining('GitHub: a pasted token until 2027-02-01'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-phone')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('every signed-in device must sign in again'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-bigbeast')));
    await tester.pumpAndSettle();
    expect(find.textContaining("delete this device's token"), findsOneWidget);
  });

  testWidgets('a device with no device key yet: "Set its device key…" takes '
      'the key pasted, refuses one that is none; with another trusted '
      'device it waits for its approval', (tester) async {
    final key = (await tester.runAsync(
      TomSecretsSlotKeyPair.generate,
    ))!.publicKey;
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'laptop',
        paired: DateTime.utc(2026, 11, 2),
      ),
    );
    service.changeApprovers = ['bigbeast'];
    await pairingScreen(tester);
    expect(find.textContaining('no device key yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-paired-slot-laptop')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-paired-slot')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('tsm-paired-slot-field')),
      'not a key',
    );
    await tester.tap(find.byKey(const Key('tsm-paired-slot-go')));
    await tester.pumpAndSettle();
    expect(find.textContaining('That is not a device key'), findsOneWidget);
    expect(service.requests.where((r) => r['op'] == 'device.change'), isEmpty);
    // Pasted with the line breaks a terminal adds.
    final text = key.toBase64();
    await tester.enterText(
      find.byKey(const Key('tsm-paired-slot-field')),
      '${text.substring(0, 60)}\n${text.substring(60)}\n',
    );
    await tester.pump();
    // The pasted key's id, to compare with laptop's Status.
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-paired-slot-key-id'))),
          )
          .data,
      startsWith('Device key id ${key.keyIdHex}: compare it'),
    );
    await tester.tap(find.byKey(const Key('tsm-paired-slot-go')));
    await wait(tester, 3);
    expect(service.requests.where((r) => r['op'] == 'device.change').last, {
      'op': 'device.change',
      'action': 'slot',
      'device': 'laptop',
      'outerKey': text,
    });
    expect(
      find.text('Waiting for bigbeast to approve the device key of laptop.'),
      findsOneWidget,
    );
    expect(find.textContaining('device key waiting for approval'), findsOne);
    expect(find.byKey(const Key('tsm-paired-revoke-password')), findsNothing);
  });

  testWidgets('with no other trusted device, the master password sets the '
      'device key; the row then shows its id and no longer offers it', (
    tester,
  ) async {
    final key = (await tester.runAsync(
      TomSecretsSlotKeyPair.generate,
    ))!.publicKey;
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'laptop',
        paired: DateTime.utc(2026, 11, 2),
      ),
    );
    await pairingScreen(tester);
    await tester.tap(find.byKey(const Key('tsm-paired-slot-laptop')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-paired-slot-field')),
      key.toBase64(),
    );
    await tester.tap(find.byKey(const Key('tsm-paired-slot-go')));
    await wait(tester, 3);
    expect(
      find.text('Set the device key of laptop with the master password'),
      findsOne,
    );
    // The master password path shows the id to compare too.
    expect(
      tester
          .widget<Text>(
            inner<Text>(
              find.byKey(const Key('tsm-paired-revoke-password-key-id')),
            ),
          )
          .data,
      startsWith('Device key id ${key.keyIdHex}: compare it'),
    );
    await tester.enterText(
      find.byKey(const Key('tsm-paired-revoke-password-field')),
      demoPassword,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-password-go')));
    await wait(tester, 4);
    expect(service.requests.where((r) => r['op'] == 'device.change').last, {
      'op': 'device.change',
      'action': 'slot',
      'device': 'laptop',
      'outerKey': key.toBase64(),
      'password': '(sealed)',
    });
    expect(find.textContaining('device key ${key.keyIdHex}'), findsOneWidget);
    expect(find.textContaining('no device key yet'), findsNothing);
    expect(find.byKey(const Key('tsm-paired-slot-laptop')), findsNothing);
  });

  testWidgets('with another trusted device, a revocation waits for its '
      'approval and is carried out once it comes', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'laptop',
        paired: DateTime.utc(2026, 11, 2),
      ),
    );
    service.changeApprovers = ['bigbeast'];
    await pairingScreen(tester);
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-laptop')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Another of your devices approves'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-go')));
    await wait(tester, 3);
    expect(
      find.text('Waiting for bigbeast to approve the revocation of laptop.'),
      findsOneWidget,
    );
    expect(find.textContaining('revocation waiting for approval'), findsOne);
    expect(find.byKey(const Key('tsm-paired-revoke-password')), findsNothing);
    // bigbeast approved: the service carried it out.
    service.revokeDevice('laptop');
    service.emit({
      'op': 'device_change',
      'changeId': 'dc-1',
      'action': 'revoke',
      'device': 'laptop',
      'state': 'done',
      'approver': 'bigbeast',
      'rewritten': ['primary', 'team'],
    });
    await wait(tester, 4);
    expect(
      find.textContaining(
        'laptop is revoked (approved by bigbeast); 2 vault(s)',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('revoked 2026-11-16'), findsOneWidget);
  });

  testWidgets('a device change another machine asks for is shown on top: '
      'what it does and who asks; approved or refused here', (tester) async {
    await pairingScreen(tester);
    Map<String, Object?> asked(String id) => {
      'op': 'devicechange_needed',
      'approvalId': 'bigbeast/$id',
      'host': 'bigbeast',
      'change': {
        'id': id,
        'action': 'revoke',
        'device': 'laptop',
        'preparedBy': 'bigbeast',
        'created': '2026-11-30T12:00:00Z',
      },
    };
    service.emit(asked('dc-1'));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-devicechange-prompt')), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-devicechange-what'))),
          )
          .data,
      startsWith('Revoke laptop'),
    );
    expect(find.text('bigbeast asks you to approve a device change'), findsOne);
    await tester.tap(find.byKey(const Key('tsm-devicechange-approve')));
    await wait(tester, 3);
    expect(service.deviceChangeAnswers.single, {
      'approvalId': 'bigbeast/dc-1',
      'decision': 'approve',
    });
    expect(find.byKey(const Key('tsm-devicechange-prompt')), findsNothing);

    service.emit(asked('dc-2'));
    await wait(tester, 3);
    await tester.tap(find.byKey(const Key('tsm-devicechange-refuse')));
    await wait(tester, 3);
    expect(service.deviceChangeAnswers.last['decision'], 'never');

    // Answered elsewhere (closed): the dialog goes by itself.
    service.emit(asked('dc-3'));
    await wait(tester, 3);
    service.emit({
      'op': 'devicechange_closed',
      'approvalId': 'bigbeast/dc-3',
      'host': 'bigbeast',
      'outcome': 'approved',
    });
    await wait(tester, 3);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-devicechange-prompt')), findsNothing);
  });

  testWidgets('a device key set by hand, asked by another machine: the '
      'prompt shows the key\'s id to compare with the device\'s Status; a '
      'key that cannot be read cannot be approved', (tester) async {
    final key = (await tester.runAsync(
      TomSecretsSlotKeyPair.generate,
    ))!.publicKey;
    await pairingScreen(tester);
    Map<String, Object?> asked(String id, String outerKey) => {
      'op': 'devicechange_needed',
      'approvalId': 'bigbeast/$id',
      'host': 'bigbeast',
      'change': {
        'id': id,
        'action': 'slot',
        'device': 'laptop',
        'outerKey': outerKey,
        'preparedBy': 'bigbeast',
        'created': '2026-11-30T12:00:00Z',
      },
    };
    service.emit(asked('dc-1', key.toBase64()));
    await wait(tester, 3);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-devicechange-what'))),
          )
          .data,
      'Set the device key of laptop by hand to the key with the id '
      '${key.keyIdHex}: every vault with per-device keys is written again '
      'with a slot for it.',
    );
    expect(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(
              find.byKey(const Key('tsm-devicechange-key-id')),
            ),
          )
          .data,
      key.keyIdHex,
    );
    expect(
      find.textContaining(
        'Compare it with the id under Status › Device key '
        'on laptop',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('slot key'), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-devicechange-approve')));
    await wait(tester, 3);
    expect(service.deviceChangeAnswers.single['decision'], 'approve');

    service.emit(asked('dc-2', 'not a key'));
    await wait(tester, 3);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-devicechange-what'))),
          )
          .data,
      'Set the device key of laptop by hand: the key cannot be read.',
    );
    expect(find.byKey(const Key('tsm-devicechange-key-id')), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(
              find.byKey(const Key('tsm-devicechange-approve')),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-devicechange-refuse')));
    await wait(tester, 3);
    expect(service.deviceChangeAnswers.last['decision'], 'never');
  });

  testWidgets('a device\'s page: its addresses and labels shown, its grants '
      'alone, its labels set', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'laptop',
        paired: DateTime.utc(2026, 11, 2),
        addresses: const ['10.8.0.9'],
      ),
    );
    service.grants.add({
      'id': 'g-9',
      'host': 'laptop',
      'subject': 'exe /usr/bin/laptop-tool',
      'secret': 'all',
      'decision': 'allow',
      'created': '2026-11-03T00:00:00Z',
      'accepted': true,
    });
    await pairingScreen(tester);
    expect(find.textContaining('addresses: 10.8.0.9'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-paired-grants-laptop')));
    await wait(tester, 3);
    expect(find.text('Grants of laptop'), findsOneWidget);
    expect(find.text('1 of 1 grant'), findsOneWidget);
    expect(find.text('Executable /usr/bin/laptop-tool'), findsOneWidget);
    expect(find.byKey(const Key('tsm-grants-chip-host')), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tsm-paired-labels-laptop')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-paired-labels-field')),
      'prod, vpn ,',
    );
    await tester.tap(find.byKey(const Key('tsm-paired-labels-save')));
    await wait(tester, 3);
    expect(
      service.pairedDevices.singleWhere((d) => d.device == 'laptop').labels,
      ['prod', 'vpn'],
    );
    expect(find.textContaining('labels: prod, vpn'), findsOneWidget);
  });

  testWidgets('a server in server mode: the vaults its key file gives it, '
      'changed with Change… (host.keys.set)', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'srv',
        paired: DateTime.utc(2026, 12, 2),
        serverMode: true,
      ),
    );
    service.serverVaults['srv'] = ['team'];
    service.serverKeysVersions['srv'] = 1;
    await pairingScreen(tester);
    expect(find.textContaining('server mode, serves: team'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-paired-vaults-srv')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-server-vaults')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-server-vault-ops')));
    await tester.tap(find.byKey(const Key('tsm-server-vault-team')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-vaults-save')));
    await tester.pumpAndSettle();
    // Not acknowledged for ops (protocol.md 6.11): the warning names it.
    expect(find.byKey(const Key('tsm-admin-risk-vault-ops')), findsOneWidget);
    // The admin-breach warning (protocol.md 6.11): Continue only once the
    // checkbox is ticked.
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(
              find.byKey(const Key('tsm-admin-risk-continue')),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await tester.pumpAndSettle();
    await wait(tester, 3);
    expect(service.serverVaults['srv'], ['ops']);
    expect(find.textContaining('server mode, serves: ops'), findsOneWidget);
    expect(
      (service.adminRisks.single['adminRisk']! as Map)['vaults'],
      ['ops'],
    );
    // Fewer vaults: covered, not asked again.
    await tester.tap(find.byKey(const Key('tsm-paired-vaults-srv')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-server-vault-ops')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-vaults-save')));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-admin-risk')), findsNothing);
    expect(service.serverVaults['srv'], isEmpty);
    expect(service.adminRisks, hasLength(1));
  });

  testWidgets('a device paired before server mode: Make it a server… '
      'writes its key file with the vaults ticked (host.serverMode); its '
      'line then says it held the primary and offers the rotation', (
    tester,
  ) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'srv',
        paired: DateTime.utc(2026, 11, 2),
        outerKey: 'demo-slot-key',
      ),
    );
    // The primary lists the team vault, which a server may be given.
    await tester.runAsync(() async {
      final primary = await demoVault('primary', demoPassword, (f) {
        TomSecretsPrimaryVaults(f).put(
          TomSecretsVaultKeys(
            name: 'team',
            locator: 'file:/demo/team.kdbx',
            password: 'team-demo-pw',
          ),
        );
      });
      service.stores[0]
        ..stored = primary
        ..revision = tomSecretsBlobId(primary);
    });
    await pairingScreen(tester);
    expect(
      find.byKey(const Key('tsm-paired-rotate-primary-srv')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-make-server-srv')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-make-server')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-make-server-vault-team')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-make-server-go')));
    await tester.pumpAndSettle();
    // The admin-breach warning (protocol.md 6.11): Cancel makes nothing.
    expect(find.byKey(const Key('tsm-admin-risk-vault-team')), findsOneWidget);
    expect(find.textContaining('has not reported how its service'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-admin-risk-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-control-location')), findsNothing);
    expect(service.serverVaults['srv'], isNull);
    await tester.tap(find.byKey(const Key('tsm-paired-make-server-srv')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-make-server-vault-team')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-make-server-go')));
    await tester.pumpAndSettle();
    // The admin-breach warning (protocol.md 6.11): Continue only once the
    // checkbox is ticked.
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(
              find.byKey(const Key('tsm-admin-risk-continue')),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await tester.pumpAndSettle();
    // Its control location: no vault repository on GitHub, so another one,
    // with the token the approvers keep for it (protocol.md 6.14).
    expect(find.byKey(const Key('tsm-control-location')), findsOneWidget);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/srv-control',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-token'))),
      'github_pat_demo_control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await wait(tester, 3);
    // Its own token next (protocol.md 6.14).
    expect(find.byKey(const Key('tsm-server-token')), findsOneWidget);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-server-token-field'))),
      'github_pat_demo_srv',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-token-check')));
    await wait(tester, 3);
    await tester.tap(find.byKey(const Key('tsm-server-token-done')));
    await wait(tester, 3);
    expect(service.serverTokens.single.check, isFalse);
    expect(service.serverVaults['srv'], ['team']);
    expect(service.tokenRequests.last, {
      'repository': 'demo-owner/srv-control',
      'token': 'github_pat_demo_control',
      'control': true,
    });
    final made = service.pairedDevices.singleWhere((d) => d.device == 'srv');
    expect(made.control, 'github:demo-owner/srv-control');
    expect(made.layout, TomSecretsServerLayout.perServer);
    expect(find.byKey(const Key('tsm-server-made')), findsOneWidget);
    expect(find.textContaining('On srv, run'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('server mode, serves: team'), findsOneWidget);
    expect(
      find.textContaining('held the primary\'s keys until'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-paired-make-server-srv')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-paired-rotate-primary-srv')));
    await tester.pumpAndSettle();
    expect(find.byType(TomSecretsRotateDialog), findsOneWidget);
  });

  testWidgets('a server beside the primary: its line says so; Control '
      'location… moves its files to a repository of its own and offers to '
      'cut the primary\'s history (protocol.md 6.14)', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'srv',
        paired: DateTime.utc(2026, 11, 2),
        outerKey: 'demo-slot-key',
        serverMode: true,
      ),
    );
    service.serverVaults['srv'] = ['team'];
    service.serverKeysVersions['srv'] = 3;
    await pairingScreen(tester);
    expect(
      find.textContaining('control files beside the primary (L0)'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-paired-control-srv')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-control-location')), findsOneWidget);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/srv-control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await wait(tester, 3);
    expect(service.controlMoves.single, {
      'host': 'srv',
      'control': 'github:demo-owner/srv-control',
      'layout': 'per_server',
    });
    expect(find.byKey(const Key('tsm-control-moved')), findsOneWidget);
    expect(find.textContaining('follows at its next fetch'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-control-moved-close')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'control files at github:demo-owner/srv-control (L1), moving',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Read-only… makes a server read-only through the relays this '
      'device keeps a token for; its line says so (protocol.md 6.14)', (
    tester,
  ) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'srv',
        paired: DateTime.utc(2026, 11, 2),
        outerKey: 'demo-slot-key',
        serverMode: true,
        control: 'github:demo-owner/srv-control',
        layout: TomSecretsServerLayout.perServer,
      ),
    );
    service.serverVaults['srv'] = ['team'];
    service.serverKeysVersions['srv'] = 3;
    service.relayTokens['tsm:https://relay.example'] = 'demo-relay-token';
    await host.preferences.write(
      TomSecretsRelaySettings.listKey,
      jsonEncode([
        'tsm:https://relay.example',
        'tsm:https://other.example',
        'wormhole:wss://relay.magic-wormhole.io:4000/v1',
      ]),
    );
    await pairingScreen(tester);
    expect(find.textContaining('read-only'), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-paired-read-only-srv')));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-read-only')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-read-only-on')));
    await tester.pumpAndSettle();
    // Only the relay server this device keeps a token for.
    expect(
      find.byKey(const Key('tsm-read-only-relay-tsm:https://relay.example')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tsm-read-only-relay-tsm:https://other.example')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const Key('tsm-read-only-relay-tsm:https://relay.example')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-read-only-save')));
    await wait(tester, 3);
    expect(service.hostKeysSets.last, {
      'host': 'srv',
      'readOnly': true,
      'relays': ['tsm:https://relay.example'],
    });
    expect(
      find.textContaining('read-only, through tsm:https://relay.example'),
      findsOneWidget,
    );
  });

  testWidgets("a server's key file and vaults as it sent them over the link "
      "(protocol.md 9.7): offline with the cached copy's time and age, in red; "
      'a new state follows the host_state event; a closed link says as of when '
      '(tsm_ux13)', (tester) async {
    service.pairedDevices.addAll([
      TomSecretsDeviceRecord(
        device: 'bigbeast',
        paired: DateTime.utc(2026, 12),
        serverMode: true,
      ),
      TomSecretsDeviceRecord(device: 'bomber', paired: DateTime.utc(2026, 12)),
    ]);
    final copy = DateTime.now().toUtc().subtract(const Duration(minutes: 7));
    service.hostStates['bigbeast'] = {
      'host': 'bigbeast',
      'received': DateTime.now().toUtc().toIso8601String(),
      'connected': true,
      'hostKeys': {
        'state': 'offline',
        'reason': 'offline',
        'version': 7,
        'fetchedAt': copy.toIso8601String(),
      },
      'stores': [
        {
          'name': 'dev_vault',
          'state': 'offline',
          'source': 'cache',
          'fetchedAt': copy.toIso8601String(),
          'notPushed': 0,
        },
        {'name': 'ops', 'state': 'current', 'source': 'github', 'notPushed': 0},
      ],
    };
    service.hostStates['bomber'] = {
      'host': 'bomber',
      'received': DateTime.now().toUtc().toIso8601String(),
      'connected': true,
      'stores': [
        {
          'name': 'primary',
          'state': 'current',
          'source': 'github',
          'notPushed': 0,
        },
        {
          'name': 'team',
          'state': 'current',
          'source': 'github',
          'notPushed': 0,
        },
      ],
    };
    await pairingScreen(tester);
    final at = tomSecretsClockTime(copy);
    Text line(String host) => tester.widget<Text>(
      inner<Text>(find.byKey(Key('tsm-paired-state-$host'))),
    );
    expect(
      line('bigbeast').data,
      'Key file offline, the cached copy from $at (7 min ago); '
      'dev_vault offline, the cached copy from $at (7 min ago); '
      '1 vault current',
    );
    expect(line('bigbeast').style?.color, isNotNull, reason: 'red: degraded');
    expect(line('bomber').data, 'all 2 vaults current');
    expect(line('bomber').style, isNull);

    // bigbeast reaches GitHub again, and its link closes later.
    service.hostStates['bigbeast'] = {
      ...service.hostStates['bigbeast']!,
      'connected': false,
      'received': DateTime.utc(2026, 12, 11, 17, 49).toIso8601String(),
      'hostKeys': {'state': 'current', 'version': 8},
      'stores': [
        {
          'name': 'dev_vault',
          'state': 'current',
          'source': 'github',
          'notPushed': 0,
        },
        {'name': 'ops', 'state': 'current', 'source': 'github', 'notPushed': 0},
      ],
    };
    service.emit({'op': 'host_state', 'host': 'bigbeast'});
    await wait(tester, 3);
    expect(
      line('bigbeast').data,
      'Key file current; all 2 vaults current (as of '
      '${tomSecretsClockTime(DateTime.utc(2026, 12, 11, 17, 49))}, the link is '
      'closed)',
    );
    expect(line('bigbeast').style, isNull);
  });

  test('the device line says each state of a key file and a vault', () {
    TomSecretsHostState state(Map<String, Object?> keys) =>
        TomSecretsHostState.fromJson({
          'host': 'srv',
          'received': '2026-12-11T17:49:00Z',
          'connected': true,
          'hostKeys': keys,
          'stores': const [],
        });
    String text(TomSecretsHostState s) =>
        inPackage(() => tomSecretsText(tomSecretsHostStateText(s)));
    expect(
      text(state({'state': 'unavailable', 'reason': 'missing'})),
      'Key file unavailable (missing)',
    );
    expect(
      text(state({'state': 'refused', 'reason': 'version'})),
      'Key file refused (version)',
    );
    expect(
      text(
        TomSecretsHostState.fromJson(const {
          'host': 'srv',
          'received': '2026-12-11T17:49:00Z',
          'connected': true,
          'stores': [],
        }),
      ),
      'no vaults open',
    );
  });

  testWidgets('a host whose audit is behind or was changed shows red with '
      'what is wrong, and follows an alert as it comes (protocol.md 7.7)', (
    tester,
  ) async {
    service.pairedDevices.addAll([
      TomSecretsDeviceRecord(device: 'srv', paired: DateTime.utc(2026, 12)),
      TomSecretsDeviceRecord(device: 'ok1', paired: DateTime.utc(2026, 12)),
    ]);
    service.auditHosts['srv'] = {
      'host': 'srv',
      'since': '2026-12-01T00:00:00Z',
      'seq': 10,
      'hash': '0' * 64,
      'signedSeq': 10,
      'alert': {
        'kind': 'lag',
        'message': 'the audit of srv is 30 hours behind',
      },
    };
    service.auditHosts['ok1'] = {
      'host': 'ok1',
      'since': '2026-12-01T00:00:00Z',
      'seq': 3,
      'hash': '0' * 64,
      'signedSeq': 3,
    };
    await pairingScreen(tester);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-paired-audit-srv'))),
          )
          .data,
      'the audit of srv is 30 hours behind',
    );
    expect(find.byKey(const Key('tsm-paired-audit-ok1')), findsNothing);
    // An alert comes for ok1: its line follows.
    service.auditHosts['ok1']!['alert'] = {
      'kind': 'broken',
      'message': 'the audit of ok1 was changed or cut (gap at record 4)',
    };
    service.emit({
      'op': 'audit_alert',
      'host': 'ok1',
      'kind': 'broken',
      'message': 'the audit of ok1 was changed or cut (gap at record 4)',
    });
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-paired-audit-ok1')), findsOneWidget);
  });

  testWidgets('a server group member replaced as cattle says by whom, '
      'without a red line; the new member whom it replaced (protocol.md '
      '6.28)', (tester) async {
    service.pairedDevices.addAll([
      TomSecretsDeviceRecord(
        device: 'web-api-a',
        paired: DateTime.utc(2026, 12),
      ),
      TomSecretsDeviceRecord(
        device: 'web-api-b',
        paired: DateTime.utc(2026, 12, 2),
      ),
    ]);
    service.auditHosts['web-api-a'] = {
      'host': 'web-api-a',
      'since': '2026-12-01T00:00:00Z',
      'seq': 10,
      'hash': '0' * 64,
      'signedSeq': 10,
      'replacedBy': 'web-api-b',
    };
    service.auditHosts['web-api-b'] = {
      'host': 'web-api-b',
      'since': '2026-12-02T00:00:00Z',
      'seq': 2,
      'hash': '0' * 64,
      'signedSeq': 2,
      'replaces': 'web-api-a',
    };
    await pairingScreen(tester);
    String line(String device) => tester
        .widget<Text>(
          inner<Text>(find.byKey(Key('tsm-paired-replaced-$device'))),
        )
        .data!;
    expect(line('web-api-a'), startsWith('Replaced by web-api-b'));
    expect(line('web-api-b'), startsWith('Replaces web-api-a'));
    expect(find.byKey(const Key('tsm-paired-audit-web-api-a')), findsNothing);
  });

  testWidgets('a device\'s security profile: a development profile with the '
      'master password, its badge; production without one', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(device: 'build1', paired: DateTime.utc(2026, 12)),
    );
    await pairingScreen(tester);
    expect(find.byKey(const Key('tsm-paired-profile-build1')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-paired-security-build1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-dev-server')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-security-profile-password')),
      demoPassword,
    );
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await wait(tester, 3);
    expect(service.profiles['build1'], 'dev-server');
    expect(find.byKey(const Key('tsm-paired-profile-build1')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-paired-profile-build1')),
        matching: find.text('dev-server'),
      ),
      findsOneWidget,
    );
    // Back to production: no password asked.
    await tester.tap(find.byKey(const Key('tsm-paired-security-build1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-production')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('tsm-security-profile-password')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await wait(tester, 3);
    expect(service.profiles['build1'], 'production');
    expect(find.byKey(const Key('tsm-paired-profile-build1')), findsNothing);
  });

  testWidgets('a server\'s security profile shows the admin-breach warning '
      'first, stronger for a weak identity key; its line names the level '
      'and flags it (protocol.md 6.11)', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'srv',
        paired: DateTime.utc(2026, 12),
        serverMode: true,
        identityProtection: 'user',
      ),
    );
    service.serverVaults['srv'] = ['team'];
    service.serverKeysVersions['srv'] = 1;
    await pairingScreen(tester);
    Text line() => tester.widget<Text>(
      inner<Text>(find.byKey(const Key('tsm-paired-admin-risk-srv'))),
    );
    expect(line().data, contains('identity protection: user'));
    expect(line().data, contains('only the user\'s account protects'));
    expect(line().data, contains('admin risk not acknowledged'));
    expect(line().style?.fontWeight, FontWeight.w600);
    await tester.tap(find.byKey(const Key('tsm-paired-security-srv')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-production')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-admin-risk-vault-team')), findsOneWidget);
    expect(find.byKey(const Key('tsm-admin-risk-strong')), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-admin-risk-identity_user')),
      findsOneWidget,
    );
    // Cancelled: no profile set, nothing recorded.
    await tester.tap(find.byKey(const Key('tsm-admin-risk-cancel')));
    await tester.pumpAndSettle();
    expect(service.adminRisks, isEmpty);
    await tester.tap(find.byKey(const Key('tsm-paired-security-srv')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-production')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await tester.pumpAndSettle();
    // The admin-breach warning (protocol.md 6.11): Continue only once the
    // checkbox is ticked.
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(
              find.byKey(const Key('tsm-admin-risk-continue')),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await tester.pumpAndSettle();
    await wait(tester, 3);
    final ack = service.adminRisks.single['adminRisk']! as Map;
    expect(ack['level'], 'user');
    expect(ack['warning'], 'strong');
    expect(ack['vaults'], ['team']);
    // Acknowledged: no longer "not acknowledged", still flagged for its
    // weak key.
    expect(line().data, isNot(contains('admin risk not acknowledged')));
    expect(line().data, contains('only the user\'s account protects'));
  });

  testWidgets('a server on a confidential VM: its line names the release to '
      'its launch measurement, the warning says root inside the VM reads its '
      'vaults and the hypervisor gets no key; acknowledged at confidential '
      '(protocol.md 6.11)', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'cvm',
        paired: DateTime.utc(2026, 12),
        serverMode: true,
        identityProtection: 'confidential',
      ),
    );
    service.serverVaults['cvm'] = ['team'];
    service.serverKeysVersions['cvm'] = 1;
    await pairingScreen(tester);
    Text line() => tester.widget<Text>(
      inner<Text>(find.byKey(const Key('tsm-paired-admin-risk-cvm'))),
    );
    expect(line().data, contains('identity protection: confidential'));
    expect(
      line().data,
      contains('slot key released only to its attested launch measurement'),
    );
    await tester.tap(find.byKey(const Key('tsm-paired-security-cvm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-production')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await tester.pumpAndSettle();
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      find.textContaining('inside cvm\'s confidential VM'),
      findsOneWidget,
    );
    expect(find.textContaining('hypervisor'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await tester.pumpAndSettle();
    await wait(tester, 3);
    expect(
      (service.adminRisks.single['adminRisk']! as Map)['level'],
      'confidential',
    );
  });

  testWidgets('a server in a Nitro enclave: its line names the measured '
      'release, the reduced warning names the values its grants give, '
      'acknowledged at the level measured (protocol.md 6.11)', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'enc',
        paired: DateTime.utc(2026, 12),
        serverMode: true,
        identityProtection: 'measured',
      ),
    );
    service.serverVaults['enc'] = ['team'];
    service.serverKeysVersions['enc'] = 1;
    await pairingScreen(tester);
    Text line() => tester.widget<Text>(
      inner<Text>(find.byKey(const Key('tsm-paired-admin-risk-enc'))),
    );
    expect(line().data, contains('identity protection: measured'));
    expect(
      line().data,
      contains('keys released only to the measured enclave image'),
    );
    expect(line().data, contains('admin risk not acknowledged'));
    await tester.tap(find.byKey(const Key('tsm-paired-security-enc')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-production')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await tester.pumpAndSettle();
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    expect(
      find.textContaining('reads the values its grants give the programs'),
      findsOneWidget,
    );
    expect(find.textContaining('can read every secret'), findsNothing);
    expect(find.byKey(const Key('tsm-admin-risk-strong')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await tester.pumpAndSettle();
    await wait(tester, 3);
    final ack = service.adminRisks.single['adminRisk']! as Map;
    expect(ack['level'], 'measured');
    expect(ack['vaults'], ['team']);
    expect(line().data, isNot(contains('admin risk not acknowledged')));
  });

  group('the device list follows the primary (tsm_next23)', () {
    void legiondary01() => service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'legiondary01',
        platform: 'windows',
        paired: DateTime.utc(2026, 11, 2),
        pairedBy: 'mbp',
      ),
    );

    testWidgets('the primary arriving after the unlock fills the list, '
        'without reloading the vaults', (tester) async {
      legiondary01();
      service.primaryHeld = false;
      await pairingScreen(tester);
      expect(find.text('No device is paired yet.'), findsOneWidget);
      // The refresh brings the primary's copy: the service tells it.
      await tester.runAsync(() async {
        service
          ..primaryHeld = true
          ..emit({'op': 'store_changed', 'store': 'primary', 'revision': 'r2'});
      });
      // A burst of events is read once, shortly after.
      await tester.pump(const Duration(milliseconds: 300));
      await wait(tester, 5);
      expect(find.textContaining('legiondary01 · Windows'), findsOneWidget);
      expect(find.text('No device is paired yet.'), findsNothing);
      expect(service.reloads, 0, reason: 'no reload of the vaults needed');
    });

    testWidgets('connected to a service unlocked already: the list fills '
        'when its primary is held', (tester) async {
      legiondary01();
      service
        ..locked = false
        ..primaryHeld = false;
      tester.view.physicalSize = const Size(1700, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inScopePath('tom_secrets_ui', () => TomSecretsApp(host: host)),
      );
      await wait(tester, 10);
      expect(find.byKey(const Key('tsm-unlock-passphrase')), findsNothing);
      await tester.tap(find.text('Pairing'));
      await wait(tester, 3);
      expect(find.text('No device is paired yet.'), findsOneWidget);
      await tester.runAsync(() async {
        service
          ..primaryHeld = true
          ..emit({
            'op': 'store_state',
            'store': 'primary',
            'state': 'current',
          });
      });
      // A burst of events is read once, shortly after.
      await tester.pump(const Duration(milliseconds: 300));
      await wait(tester, 5);
      expect(find.textContaining('legiondary01 · Windows'), findsOneWidget);
    });

    testWidgets("an event of another realm does not read this realm's list",
        (tester) async {
      legiondary01();
      service.primaryHeld = false;
      await pairingScreen(tester);
      await tester.runAsync(() async {
        service
          ..primaryHeld = true
          ..emit({
            'op': 'store_changed',
            'store': 'primary',
            'revision': 'r2',
            'realm': 'work',
          });
      });
      await tester.pump(const Duration(milliseconds: 300));
      await wait(tester, 5);
      expect(find.text('No device is paired yet.'), findsOneWidget);
    });

    testWidgets("the section's reload has the service refresh its stores, "
        'then reads the list again', (tester) async {
      legiondary01();
      service.primaryHeld = false;
      await pairingScreen(tester);
      expect(find.text('No device is paired yet.'), findsOneWidget);
      // No event comes: the reload alone finds the primary.
      await tester.tap(find.byTooltip('Read again'));
      await wait(tester, 5);
      expect(service.reloads, 1);
      expect(find.textContaining('legiondary01 · Windows'), findsOneWidget);
    });

    testWidgets('a store that cannot be reached still lets the reload read '
        'the list from the copy held', (tester) async {
      legiondary01();
      await pairingScreen(tester);
      service.failReloads = TomSecretsAdminException(
        'offline',
        'a store could not be reached',
      );
      service.pairedDevices.add(
        TomSecretsDeviceRecord(
          device: 'pixel',
          platform: 'android',
          paired: DateTime.utc(2026, 11, 3),
          pairedBy: 'mbp',
        ),
      );
      await tester.tap(find.byTooltip('Read again'));
      await wait(tester, 5);
      expect(find.textContaining('pixel · Android'), findsOneWidget);
    });
  });

  testWidgets('locking closes the window', (tester) async {
    await pairingScreen(tester);
    final (_, port) = await openWindow(tester);
    await tester.runAsync(() async {
      await service.request('lock');
    });
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-pairing')), findsNothing);
    expect(lan.adverts, isEmpty, reason: 'the announcement ends too');
    await tester.runAsync(() async {
      await expectLater(
        Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('texts and grades (tsm_i18n7)', () {
    void laptop() => service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'laptop',
        platform: 'linux',
        paired: DateTime.utc(2026, 11, 2),
        pairedBy: 'mbp',
      ),
    );

    testWidgets('the Pairing screen mounted under another scope reads its '
        'texts there', (tester) async {
      installTexts(at: ['a.b']);
      laptop();
      await pairingScreen(tester, scopePath: 'a.b');
      expect(find.text('Pair a device'), findsWidgets);
      expect(find.text('Paired devices'), findsOneWidget);
      expect(find.textContaining('laptop · Linux'), findsOneWidget);
      expect(find.textContaining('paired 2026-11-02 by mbp'), findsOneWidget);
      expect(find.text('This device was compromised…'), findsOneWidget);
    });

    testWidgets('a policy hides "This device was compromised…", makes the '
        'labels read-only and refuses Revoke', (tester) async {
      await installPolicy({
        'tom_secrets_ui.pairing.devices.compromisedButton': 'none',
        'tom_secrets_ui.pairing.labels.labelsField': 'read',
        'tom_secrets_ui.pairing.devices.revokeButton': 'none',
      });
      laptop();
      await pairingScreen(tester);
      expect(find.textContaining('laptop · Linux'), findsOneWidget);
      expect(find.text('This device was compromised…'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-paired-revoke-laptop')),
          matching: find.text('Revoke'),
        ),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('tsm-paired-labels-laptop')));
      await tester.pumpAndSettle();
      expect(
        absorbedAt(find.byKey(const Key('tsm-paired-labels-field'))),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('pairing.devices.revokeButton', () => ran = true)();
      expect(ran, isFalse);
    });
  });
}
