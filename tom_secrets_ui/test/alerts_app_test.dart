// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Clients › Alerts (protocol.md 7.8) against the fake service: the alerts
/// on unusual use computed from a host's shipped audit, told as
/// notifications, listed with their records and answered with "Expected",
/// "Revoke this grant" and "This device was compromised…"; the alert
/// settings on the Settings screen. Demo data only.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final class _Notifier implements TomSecretsNotifier {
  final List<(String, String)> shown = [];
  @override
  Future<void> notify({
    required String title,
    required String body,
    void Function()? onClick,
    List<TomSecretsNotificationAction> actions = const [],
  }) async => shown.add((title, body));
}

void main() {
  late FakeService service;
  late _Notifier notifier;
  late Directory dir;
  late File stateFile;
  late DateTime now;

  setUp(() async {
    service = FakeService(await demoStores());
    notifier = _Notifier();
    dir = Directory.systemTemp.createTempSync('tsm_alerts_app_');
    stateFile = File('${dir.path}/alerts.json');
    now = DateTime.now().toUtc();
    service.auditHosts['srv'] = {
      'host': 'srv',
      'since': '2026-12-01T00:00:00Z',
      'baseSeq': 0,
      'seq': 0,
      'hash': '0' * 64,
      'signedSeq': 0,
      'signedTime': now.toIso8601String(),
    };
    service.hostAudit['srv'] = [];
    service.grants.add({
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

  Map<String, Object?> record(
    int seq,
    Duration ago, {
    String ref = 'fleet/Db/main',
    String outcome = 'allowed',
    String? grantId = 'g-srv',
  }) => {
    'seq': seq,
    'time': now.subtract(ago).toIso8601String(),
    'host': 'srv',
    'identity': {'kind': 'exe', 'exe': '/usr/bin/deploy'},
    'refs': [ref],
    'outcome': outcome,
    'grantId': ?grantId,
  };

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<TomSecretsUsageAlerts> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            notifier: notifier,
            alertState: TomSecretsAlertState(stateFile),
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    final alerts = Provider.of<TomSecretsUsageAlerts?>(
      tester.element(find.byType(TomSecretsMainShell)),
      listen: false,
    )!;
    // Watching begins at the records held now (none).
    await tester.runAsync(alerts.poll);
    return alerts;
  }

  Future<void> poll(WidgetTester tester, TomSecretsUsageAlerts alerts) async {
    await tester.runAsync(alerts.poll);
    await tester.pump();
  }

  Future<void> openAlerts(WidgetTester tester) async {
    await tester.tap(find.text('Clients'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-alerts-tab')).first);
    await tester.pumpAndSettle();
  }

  testWidgets('a first use is told once and listed with its records; '
      '"Expected" and "Revoke this grant" answer an alert', (tester) async {
    final alerts = await unlocked(tester);
    expect(notifier.shown, isEmpty);
    service.hostAudit['srv']!.addAll([
      record(1, const Duration(minutes: 5)),
      record(2, const Duration(minutes: 3), ref: 'fleet/Db/replica'),
    ]);
    await poll(tester, alerts);
    expect(notifier.shown, hasLength(2));
    expect(notifier.shown.first.$1, 'A secret served for the first time');
    expect(
      notifier.shown.first.$2,
      'srv served `fleet/Db/main` to `/usr/bin/deploy` for the first time '
      '(store grant). Clients › Alerts.',
    );
    // Told once.
    await poll(tester, alerts);
    expect(notifier.shown, hasLength(2));

    await openAlerts(tester);
    expect(find.byKey(const Key('tsm-alert-srv:firstUse:1')), findsOneWidget);
    expect(find.byKey(const Key('tsm-alert-srv:firstUse:2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-alert-records-srv:firstUse:1')));
    await tester.pumpAndSettle();
    expect(find.text('fleet/Db/main  ←  /usr/bin/deploy'), findsOneWidget);
    expect(find.textContaining('#1, '), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-alert-compromised-srv:firstUse:1')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('tsm-alert-expected-srv:firstUse:1')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-alert-srv:firstUse:1')), findsNothing);
    expect(stateFile.readAsStringSync(), contains('"expected"'));

    await tester.tap(find.byKey(const Key('tsm-alert-revoke-srv:firstUse:2')));
    await tester.pumpAndSettle();
    expect(find.text('Revoke this grant on srv?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-alert-revoke-go')));
    await wait(tester);
    final revoked = service.requests.lastWhere(
      (r) => r['op'] == 'grants.revokeMany',
    );
    expect(revoked['grants'], [
      {'host': 'srv', 'grantId': 'g-srv'},
    ]);
    expect(find.text('No alert waits for an answer.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tsm-alerts-answered')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            inner<Text>(
              find.byKey(const Key('tsm-alert-decision-srv:firstUse:1')),
            ),
          )
          .data,
      'Expected',
    );
    expect(
      tester
          .widget<Text>(
            inner<Text>(
              find.byKey(const Key('tsm-alert-decision-srv:firstUse:2')),
            ),
          )
          .data,
      'Grant revoked',
    );
  });

  testWidgets('repeated refusals and a burst are told; the records before '
      'watching began are not', (tester) async {
    // Held before the app watched: learnt from, never alerted.
    service.hostAudit['srv']!.add(record(1, const Duration(minutes: 30)));
    service.auditHosts['srv']!['seq'] = 1;
    final alerts = await unlocked(tester);
    expect(notifier.shown, isEmpty);
    service.hostAudit['srv']!.addAll([
      for (var i = 0; i < 5; i++)
        record(
          2 + i,
          Duration(minutes: 9 - i),
          outcome: 'denied:not_granted',
          grantId: null,
        ),
      // The same secret again: known.
      record(7, const Duration(minutes: 4)),
    ]);
    await poll(tester, alerts);
    expect(notifier.shown.single.$1, 'A program refused again and again');
    expect(
      notifier.shown.single.$2,
      'srv refused `/usr/bin/deploy` 5 times in 10 minutes. Clients › '
      'Alerts.',
    );
    notifier.shown.clear();
    service.hostAudit['srv']!.addAll([
      for (var i = 0; i < 11; i++)
        record(8 + i, const Duration(minutes: 2), ref: 'fleet/burst/$i'),
    ]);
    await poll(tester, alerts);
    expect(
      notifier.shown.map((s) => s.$1),
      containsAll([
        'A secret served for the first time',
        'Unusually many secrets read',
      ]),
    );
    await openAlerts(tester);
    expect(find.byKey(const Key('tsm-alert-srv:volume:17')), findsOneWidget);
    expect(find.byKey(const Key('tsm-alert-srv:refusals:6')), findsOneWidget);
  });

  testWidgets('the alert settings on the Settings screen are only stricter '
      'and kept in security.alerts', (tester) async {
    await unlocked(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await wait(tester);
    await tester.ensureVisible(
      find.byKey(const Key('tsm-settings-alerts-firstUse')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-settings-alerts-firstUse')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-settings-alerts-refusals')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3').last);
    // Applied as chosen (tsm_ux2): past the coalescing pause, written.
    await tester.pump(const Duration(seconds: 1));
    await wait(tester);
    final set = service.requests.lastWhere((r) => r['op'] == 'settings.set');
    expect(((set['device']! as Map)['security']! as Map)['alerts'], {
      'firstUse': true,
      'refusals': 3,
    });
  });

  testWidgets('a tsm server realm\'s revoked device and new vault are '
      'alerted from its audit; Clients › Audit shows the realm\'s records '
      '(protocol.md 6.17)', (tester) async {
    const realm = 'https://tsm.example.org/acme/main';
    Map<String, Object?> store(
      int seq,
      String event,
      String device, {
      String? vault,
      String? reason,
      List<String>? removed,
    }) => {
      'seq': seq,
      'at': now.subtract(Duration(minutes: 30 - seq)).toIso8601String(),
      'event': event,
      'device': device,
      'keyId': 'k1',
      'vault': ?vault,
      'version': vault == null ? null : '3',
      'reason': ?reason,
      'op': event == 'refused' ? 'store.session' : null,
      'removed': ?removed,
      'address': '192.0.2.7',
    };
    service.storeAudit[realm] = [store(1, 'fetched', 'phone', vault: 'p.kdbx')];
    final alerts = await unlocked(tester);
    expect(notifier.shown, isEmpty, reason: 'the baseline raises nothing');
    service.storeAudit[realm]!.addAll([
      store(2, 'devices_set', 'mbp', vault: 'p.kdbx', removed: ['phone']),
      store(3, 'refused', 'phone', reason: 'not_listed'),
      store(4, 'fetched', 'laptop', vault: 'q.kdbx'),
    ]);
    await poll(tester, alerts);
    expect(
      notifier.shown.map((n) => n.$1),
      containsAll([
        'A revoked device tried again',
        'A vault fetched by a device for the first time',
      ]),
    );
    expect(
      notifier.shown
          .firstWhere((n) => n.$1 == 'A revoked device tried again')
          .$2,
      '$realm refused the revoked device `phone/k1` '
      '(store.session: not_listed). Clients › Alerts.',
    );
    await openAlerts(tester);
    expect(
      find.byKey(const Key('tsm-alert-$realm:revokedDevice:3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tsm-alert-compromised-$realm:revokedDevice:3')),
      findsNothing,
      reason: 'a device of the server, not of this user\'s pairing',
    );

    await tester.tap(find.text('Audit log'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-audit-device')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('tsm-audit-store-tsm.example.org/acme/main')).last,
    );
    await wait(tester);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Records 1 to 4 the server sent'),
      findsOneWidget,
    );
    expect(find.textContaining('q.kdbx v3'), findsWidgets);
    expect(find.textContaining('refused: not_listed'), findsWidgets);
  });
}
