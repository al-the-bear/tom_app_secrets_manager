// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The device's realms in the desktop app (protocol.md 6.15), against the
/// fake service holding a further realm:
///
/// - the switcher lists each realm with its lock state; a realm is unlocked
///   on its own from the Unlock screen's strip, and its requests name it;
/// - the All realms view shows every unlocked realm's entries, the realm on
///   every row;
/// - an approval prompt of a further realm names it and is answered there;
/// - "Add a realm" creates one; a realm's menu removes it;
/// - the Pairing screen gives from the realm worked in, offers "Also a
///   client admin" for a realm on a tsm server, joins another realm, leaves
///   one, revokes a device that left, and offers to revoke a device in the
///   other realms too.
///
/// Demo data only.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

const _workPassword = 'work-demo-pw';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

Future<FakeService> _workRealm() async {
  final stored = await demoVault('primary', _workPassword, (f) {
    addEntry(f, 'Deploy/Key', password: 'demo-deploy-key');
  });
  return FakeService([
    FakeStore('primary', _workPassword, stored),
  ], masterPassword: _workPassword);
}

void main() {
  late FakeService service;
  late FakeService work;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    work = await _workRealm();
    service.addRealm('work', work);
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      pairingAddresses: () async => [InternetAddress.loopbackIPv4],
      pairingAllowsLoopback: true,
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

  Future<void> unlock(WidgetTester tester, String password) async {
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      password,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  Future<void> started(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath('tom_secrets_ui', () => TomSecretsApp(host: host)),
    );
    await wait(tester, 1);
    await unlock(tester, demoPassword);
    await until(tester, find.byKey(const Key('tsm-realm-switcher')));
  }

  testWidgets('the switcher lists the realms with their lock state; a realm '
      'is unlocked alone and worked in; the All realms view labels every '
      'row', (tester) async {
    await started(tester);
    expect(find.byKey(const Key('tsm-realm-default')), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-work')), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-locked-work')), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-locked-default')), findsNothing);

    await tester.tap(find.byKey(const Key('tsm-realm-work')));
    await wait(tester, 5);
    // The locked realm's Unlock screen names it; the others stay as they are.
    expect(find.byKey(const Key('tsm-realm-strip')), findsOneWidget);
    expect(find.textContaining('Unlock the realm work'), findsOneWidget);
    await unlock(tester, _workPassword);
    expect(work.locked, isFalse);
    expect(service.locked, isFalse);
    expect(
      service.requests.any((r) => r['op'] == 'unlock' && r['realm'] == 'work'),
      isTrue,
    );
    for (var i = 0; i < 40; i++) {
      if (service.requests.any(
        (r) => r['op'] == 'vaultFile' && r['realm'] == 'work',
      )) {
        break;
      }
      await wait(tester, 1);
    }
    expect(
      service.requests.any(
        (r) => r['op'] == 'vaultKeys' && r['realm'] == 'work',
      ),
      isTrue,
      reason: '${service.requests.map((r) => '${r['op']}:${r['realm']}')}',
    );
    // The realm worked in is named in the top bar.
    expect(find.byKey(const Key('tsm-realm-label-work')), findsWidgets);

    await tester.tap(find.byKey(const Key('tsm-realm-all')));
    await wait(tester, 10);
    expect(find.byKey(const Key('tsm-all-realms')), findsOneWidget);
    // Its header is read under the package's scope (a LayoutBuilder).
    expect(find.text('Search every unlocked realm'), findsOneWidget);
    await until(tester, find.text('Key'));
    expect(find.text('Main'), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-label-work')), findsWidgets);
    expect(find.byKey(const Key('tsm-realm-label-default')), findsWidgets);
    await tester.enterText(
      find.byKey(const Key('tsm-all-realms-search')),
      'deploy',
    );
    await tester.pump();
    expect(find.text('Key'), findsOneWidget);
    expect(find.text('Main'), findsNothing);
  });

  testWidgets('a further realm\'s approval prompt names it and is answered '
      'there', (tester) async {
    await started(tester);
    // The work realm unlocked by tsm meanwhile; its engine asks.
    work.locked = false;
    work.ask({
      'approvalId': 'w-1',
      'host': 'demo-host',
      'identity': {'kind': 'exe', 'exe': '/usr/local/bin/demo-tool'},
      'refs': ['deploy.key'],
      'resolved': [
        {'store': 'primary', 'path': 'Deploy/Key', 'kind': 'login'},
      ],
    });
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-approval-prompt')),
        matching: find.byKey(const Key('tsm-realm-label-work')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester, 5);
    // Answered in the realm that asked, not the default realm worked in.
    expect(work.approvals.single['approvalId'], 'w-1');
    expect(service.approvals, isEmpty);
  });

  testWidgets('Add a realm creates one, worked in afterwards; its menu '
      'removes it again', (tester) async {
    await started(tester);
    await tester.tap(find.byKey(const Key('tsm-realm-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-realm-add')), findsWidgets);
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-name')),
      'home',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-location')),
      'file:/demo/home.kdbx',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-password')),
      'home-demo-pw',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-again')),
      'home-demo-pw',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 10);
    final create = service.requests.lastWhere((r) => r['op'] == 'realm.create');
    expect(create['name'], 'home');
    expect(create['password'], '(sealed)');
    expect(find.byKey(const Key('tsm-realm-add-done')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-realm-add-close')));
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-realm-home')), findsOneWidget);

    await tester.longPress(find.byKey(const Key('tsm-realm-home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-realm-menu-remove')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-realm-form-password')),
      'home-demo-pw',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-realm-form-go')));
    await wait(tester, 5);
    expect(service.realms.containsKey('home'), isFalse);
    expect(find.byKey(const Key('tsm-realm-home')), findsNothing);
  });

  testWidgets('the Pairing screen: the realm it gives from, "Also a client '
      'admin" for a realm on a tsm server, Join another realm, Leave this '
      'realm, a device that left, revoked in the other realms too', (
    tester,
  ) async {
    service.realmKinds['work'] = 'tsm';
    final paired = DateTime.utc(2026, 12, 1);
    service.pairedDevices.add(
      TomSecretsDeviceRecord(device: 'legiondary01', paired: paired),
    );
    service.changeApprovers = ['bomber'];
    work.pairedDevices
      ..add(TomSecretsDeviceRecord(device: 'legiondary01', paired: paired))
      ..add(
        TomSecretsDeviceRecord(
          device: 'bigbeast',
          paired: paired,
          revoked: paired,
          revocation: const {'approver': 'bigbeast'},
        ),
      );
    work.changeApprovers = ['bomber'];
    await started(tester);
    // Worked in the work realm (unlocked by tsm meanwhile).
    work.locked = false;
    work.emit({'op': 'unlocked'});
    await wait(tester, 2);
    await tester.tap(find.byKey(const Key('tsm-realm-work')));
    await wait(tester, 10);
    await tester.tap(find.text('Pairing'));
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-pair-realm')), findsOneWidget);
    expect(find.textContaining('Gives from the realm work'), findsOneWidget);
    expect(find.byKey(const Key('tsm-pair-store-admin')), findsOneWidget);
    // The device that left: its revocation waits for this approver.
    await until(
      tester,
      find.byKey(const Key('tsm-paired-confirm-left-bigbeast')),
    );
    await tester.tap(
      find.byKey(const Key('tsm-paired-confirm-left-bigbeast')),
    );
    await wait(tester, 5);
    expect(work.deviceChanges.last['device'], 'bigbeast');
    expect(work.deviceChanges.last['action'], 'revoke');

    // Revoked here, then offered in the default realm too.
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-legiondary01')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-paired-revoke-go')));
    await wait(tester, 10);
    expect(work.deviceChanges.last['device'], 'legiondary01');
    await until(tester, find.byKey(const Key('tsm-also-realms')));
    expect(find.byKey(const Key('tsm-also-realm-default')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-also-go')));
    await wait(tester, 5);
    expect(service.deviceChanges.last['device'], 'legiondary01');
    expect(find.byKey(const Key('tsm-also-outcome-default')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Join another realm: the giver's name for it proposed from the link.
    await tester.tap(find.byKey(const Key('tsm-pair-join-realm')));
    await tester.pumpAndSettle();
    final invitation = TomSecretsPairingInvitation(
      addresses: const ['127.0.0.1'],
      port: 47900,
      code: TomSecretsPairingCode.generate(),
      realm: 'family',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-pairing')),
      invitation.text,
    );
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-realm-add-name'))),
          )
          .controller!
          .text,
      'family',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-password')),
      'family-demo-pw',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 10);
    final pair = service.requests.lastWhere((r) => r['op'] == 'realm.pair');
    expect(pair['name'], 'family');
    expect(pair['address'], '127.0.0.1');
    expect(pair['port'], 47900);
    expect(pair['code'], '(sealed)');
    expect(service.realms.containsKey('family'), isTrue);
    await tester.tap(find.byKey(const Key('tsm-realm-add-close')));
    await wait(tester, 5);

    // Leave this realm (the family realm, worked in after the pairing).
    await tester.tap(find.text('Pairing'));
    await wait(tester, 5);
    await tester.tap(find.byKey(const Key('tsm-pair-leave-realm')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-realm-form-password')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-realm-form-go')));
    await wait(tester, 5);
    final leave = service.requests.lastWhere((r) => r['op'] == 'realm.leave');
    expect(leave['realm'], 'family');
    expect(service.realms.containsKey('family'), isFalse);
  });
}
