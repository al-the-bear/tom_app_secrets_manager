// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The All realms view of Keys, Clients and Pairing (protocol.md 6.15),
/// against the fake service holding a further realm, both unlocked: each
/// tab lists the rows of both realms, each with its realm's chip, and each
/// action (renew a token, revoke a grant, revoke an alert's grant, revoke a
/// device) is sent in its row's realm; the rail's Keys, Clients and Pairing
/// keep the All realms view; an alert names its realm on Clients › Alerts.
/// Demo data only.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_client/admin.dart';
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

Map<String, Object?> _token(String repository, int days) => {
  'kind': 'github_token',
  'key': 'github-token:$repository',
  'expiresAt': DateTime.now()
      .toUtc()
      .add(Duration(days: days, hours: 2))
      .toIso8601String(),
  'daysLeft': days,
  'reminding': true,
};

void main() {
  late FakeService service;
  late FakeService work;
  late Directory dir;
  late DateTime now;

  setUp(() async {
    now = DateTime.now().toUtc();
    dir = Directory.systemTemp.createTempSync('tsm_all_realms_tabs_');
    service = FakeService(await demoStores());
    final stored = await demoVault('primary', _workPassword, (f) {
      addEntry(f, 'Deploy/Key', password: 'demo-deploy-key');
    });
    work = FakeService([
      FakeStore('primary', _workPassword, stored),
    ], masterPassword: _workPassword);
    service.addRealm('work', work);

    // Keys: a token due in each realm.
    service.keys = [_token('al-the-bear/demo-vaults', 5)];
    work.keys = [
      _token('acme/work-vaults', 3),
      {
        'kind': 'vault_keys',
        'key': 'vault-keys:primary',
        'vault': 'primary',
        'expiresAt': now.add(const Duration(days: 20)).toIso8601String(),
        'daysLeft': 20,
        'reminding': true,
      },
    ];
    // Clients: a grant and an audit record of each realm.
    service.grants.removeWhere((g) => g['id'] != 'g-1');
    work.grants
      ..clear()
      ..add({
        'id': 'g-w1',
        'host': 'workbox',
        'subject': 'exe /usr/bin/work-app',
        'secret': 'store primary',
        'decision': 'allow',
        'created': '2026-12-01T00:00:00Z',
        'accepted': true,
      });
    service.audit.removeRange(1, service.audit.length);
    work.audit
      ..clear()
      ..add({
        'time': '2026-12-20T07:00:00Z',
        'host': 'workbox',
        'identity': {'kind': 'exe', 'exe': '/usr/bin/work-app'},
        'refs': ['primary/Deploy/Key'],
        'outcome': 'allowed',
        'grantId': 'g-w1',
      });
    // Pairing: a device of each realm; the work realm has an approver.
    service.pairedDevices.add(
      TomSecretsDeviceRecord(device: 'bomber', paired: DateTime.utc(2026)),
    );
    work.pairedDevices.add(
      TomSecretsDeviceRecord(device: 'workbox', paired: DateTime.utc(2026)),
    );
    work.changeApprovers = ['work-laptop'];
    // Alerts: the work realm approves for the host srv.
    work.auditHosts['srv'] = {
      'host': 'srv',
      'since': '2026-12-01T00:00:00Z',
      'baseSeq': 0,
      'seq': 0,
      'hash': '0' * 64,
      'signedSeq': 0,
      'signedTime': now.toIso8601String(),
    };
    work.hostAudit['srv'] = [];
    work.grants.add({
      'id': 'g-srv',
      'host': 'srv',
      'subject': 'exe /usr/bin/deploy',
      'secret': 'store fleet',
      'decision': 'allow',
      'created': '2026-12-01T08:00:00Z',
      'accepted': true,
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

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

  /// The app with both realms unlocked, in the All realms view.
  Future<void> started(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(
        'tom_secrets_ui',
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
            alertState: TomSecretsAlertState(File('${dir.path}/alerts.json')),
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await unlock(tester, demoPassword);
    await until(tester, find.byKey(const Key('tsm-realm-switcher')));
    await tester.tap(find.byKey(const Key('tsm-realm-work')));
    await wait(tester, 5);
    await unlock(tester, _workPassword);
    await tester.tap(find.byKey(const Key('tsm-realm-all')));
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-all-realms')), findsOneWidget);
  }

  Finder rail(String label) => find.descendant(
    of: find.byType(NavigationRail),
    matching: find.text(label),
  );

  Finder labelOf(String rowKey, String realm) => find.descendant(
    of: find.byKey(Key(rowKey)),
    matching: find.byKey(Key('tsm-realm-label-$realm')),
  );

  testWidgets('Keys: the keys due of both realms, each labelled; a token is '
      'renewed in its realm; another key opens its realm\'s Keys screen; the '
      'rail keeps the All realms view', (tester) async {
    await started(tester);
    await tester.tap(rail('Keys'));
    await wait(tester, 5);
    // The rail kept the All realms view, on its Keys tab.
    expect(find.byKey(const Key('tsm-all-realms')), findsOneWidget);
    await until(tester, find.byKey(const Key('tsm-all-realms-keys')));
    const home = 'tsm-all-key-default-github-token:al-the-bear/demo-vaults';
    const away = 'tsm-all-key-work-github-token:acme/work-vaults';
    await until(tester, find.byKey(const Key(away)));
    expect(find.byKey(const Key(home)), findsOneWidget);
    expect(labelOf(home, 'default'), findsOneWidget);
    expect(labelOf(away, 'work'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-all-key-work-vault-keys:primary')),
      findsOneWidget,
    );
    expect(
      service.requests.where((r) => r['op'] == 'keys').map((r) => r['realm']),
      containsAll(<Object?>['default', 'work']),
    );

    // Renew the work realm's token: kept in the work realm.
    await tester.tap(
      find.byKey(
        const Key('tsm-all-key-renew-work-github-token:acme/work-vaults'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-renew-token')),
      'github_pat_demo_work',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-renew-send')));
    await wait(tester, 5);
    expect(work.tokenRequests.single['repository'], 'acme/work-vaults');
    expect(service.tokenRequests, isEmpty);
    await tester.tap(find.byKey(const Key('tsm-renew-done')));
    await wait(tester, 3);

    // Another key: its realm's Keys screen, worked in.
    await tester.tap(
      find.byKey(const Key('tsm-all-key-open-work-vault-keys:primary')),
    );
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-all-realms')), findsNothing);
    final c = Provider.of<TomSecretsServiceConnection>(
      tester.element(find.byType(TomSecretsMainShell)),
      listen: false,
    );
    expect(c.realmName, 'work');
    expect(c.allRealms, isFalse);
  });

  testWidgets('Clients: the grants, audit and alerts of both realms, each '
      'labelled; a grant and an alert\'s grant are revoked in their realm; '
      'Clients › Alerts names the realm', (tester) async {
    await started(tester);
    final alerts = Provider.of<TomSecretsUsageAlerts?>(
      tester.element(find.byType(TomSecretsMainShell)),
      listen: false,
    )!;
    // Watching begins at the records held now; then a first use in work.
    await tester.runAsync(alerts.poll);
    work.hostAudit['srv']!.add({
      'seq': 1,
      'time': now.subtract(const Duration(minutes: 3)).toIso8601String(),
      'host': 'srv',
      'identity': {'kind': 'exe', 'exe': '/usr/bin/deploy'},
      'refs': ['fleet/Db/main'],
      'outcome': 'allowed',
      'grantId': 'g-srv',
    });
    await tester.runAsync(alerts.poll);
    expect(alerts.open.map(alerts.realmOf), ['work']);
    expect(File('${dir.path}/alerts.work.json').existsSync(), isTrue);

    await tester.tap(rail('Clients'));
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-all-realms')), findsOneWidget);
    await until(
      tester,
      find.byKey(const Key('tsm-all-grant-work-workbox/g-w1')),
    );
    expect(
      labelOf('tsm-all-grant-default-demo-host/g-1', 'default'),
      findsOneWidget,
    );
    expect(labelOf('tsm-all-grant-work-workbox/g-w1', 'work'), findsOneWidget);
    expect(find.text('/usr/bin/work-app'), findsOneWidget);
    expect(find.text('/usr/bin/demo-app'), findsOneWidget);
    expect(labelOf('tsm-all-alert-srv:firstUse:1', 'work'), findsOneWidget);

    // Revoke the work realm's grant: in the work realm.
    await tester.tap(find.byKey(const Key('tsm-all-grant-revoke-work-g-w1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-all-grant-revoke-go')));
    await wait(tester, 5);
    final revoked = service.requests.lastWhere(
      (r) => r['op'] == 'grants.revoke',
    );
    expect(revoked['realm'], 'work');
    expect(work.grants.any((g) => g['id'] == 'g-w1'), isFalse);
    expect(service.grants.any((g) => g['id'] == 'g-1'), isTrue);

    // The alert's grant: in the work realm.
    await tester.tap(
      find.byKey(const Key('tsm-all-alert-revoke-srv:firstUse:1')),
    );
    await wait(tester, 5);
    final many = service.requests.lastWhere(
      (r) => r['op'] == 'grants.revokeMany',
    );
    expect(many['realm'], 'work');
    expect(many['grants'], [
      {'host': 'srv', 'grantId': 'g-srv'},
    ]);
  });

  testWidgets('Pairing: the devices of both realms, each labelled; a device '
      'is revoked in its realm', (tester) async {
    await started(tester);
    await tester.tap(rail('Pairing'));
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-all-realms')), findsOneWidget);
    await until(tester, find.byKey(const Key('tsm-all-device-work-workbox')));
    expect(labelOf('tsm-all-device-default-bomber', 'default'), findsOneWidget);
    expect(labelOf('tsm-all-device-work-workbox', 'work'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('tsm-all-device-revoke-work-workbox')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Revoke workbox in the realm work?'), findsOneWidget);
    expect(find.byKey(const Key('tsm-also-realm-work')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-also-go')));
    await wait(tester, 5);
    expect(work.deviceChanges.single, containsPair('device', 'workbox'));
    expect(service.deviceChanges, isEmpty);
    final change = service.requests.lastWhere(
      (r) => r['op'] == 'device.change',
    );
    expect(change['realm'], 'work');
    expect(find.byKey(const Key('tsm-also-outcome-work')), findsOneWidget);
  });

  testWidgets('Pairing: a realm\'s devices appear once its primary arrives '
      'after the unlock, without a reload', (tester) async {
    service.primaryHeld = false;
    await started(tester);
    await tester.tap(rail('Pairing'));
    await wait(tester, 5);
    await until(tester, find.byKey(const Key('tsm-all-device-work-workbox')));
    expect(
      find.byKey(const Key('tsm-all-device-default-bomber')),
      findsNothing,
    );
    await tester.runAsync(() async {
      service
        ..primaryHeld = true
        ..emit({'op': 'store_changed', 'store': 'primary', 'revision': 'r2'});
    });
    // A burst of events is read once, shortly after.
    await tester.pump(const Duration(milliseconds: 300));
    await until(tester, find.byKey(const Key('tsm-all-device-default-bomber')));
    expect(service.reloads, 0);
  });
}
