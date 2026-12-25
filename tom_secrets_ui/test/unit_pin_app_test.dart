// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The approval of a program a systemd unit started (protocol.md 7.3,
/// tsm_vuln28) against the fake service: the unit shown, "Only when started
/// by `unit`" preselected for a lasting answer and sent as `unit`, unticked
/// on request, and not offered for a program outside a unit. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Window implements TomSecretsWindowHost {
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> quit() async {}
}

Map<String, Object?> _prompt(String id, {String? unit}) => {
  'approvalId': id,
  'host': 'demo-host',
  'identity': {
    'kind': 'exe',
    'exe': '/opt/demo/bin/deploy',
    'exeHash': '3f2a9c1be04d7a55e1c0',
    'args': ['--once'],
    'cwd': '/srv/deploy',
    'parent': {'exe': '/usr/lib/systemd/systemd'},
    'unit': ?unit,
  },
  'refs': ['team/Api/Token'],
};

void main() {
  late FakeService service;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      window: _Window(),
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

  Future<void> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  final unitBox = find.byKey(const Key('tsm-approval-unit'));

  testWidgets('a program a unit started: the unit shown, "Only when started '
      'by" preselected and sent with a lasting answer', (tester) async {
    await unlocked(tester);
    service.ask(_prompt('a-1', unit: 'deploy.service'));
    await wait(tester);
    expect(find.text('deploy.service'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(unitBox, findsOneWidget);
    expect(find.text('Only when started by deploy.service'), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(inner<CheckboxListTile>(unitBox)).value,
      isTrue,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, containsPair('unit', true));
    expect(service.approvals.single['decision'], 'always');
  });

  testWidgets('unticked, the grant names no unit; once and never send none', (
    tester,
  ) async {
    await unlocked(tester);
    service.ask(_prompt('a-2', unit: 'deploy.service'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    await tester.tap(unitBox);
    await tester.pump();
    expect(
      tester.widget<CheckboxListTile>(inner<CheckboxListTile>(unitBox)).value,
      isFalse,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.last.containsKey('unit'), isFalse);

    service.ask(_prompt('a-3', unit: 'deploy.service'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-never')));
    await tester.pump();
    expect(unitBox, findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.last['decision'], 'never');
    expect(service.approvals.last.containsKey('unit'), isFalse);
  });

  testWidgets('a program outside a unit is not offered the choice', (
    tester,
  ) async {
    await unlocked(tester);
    service.ask(_prompt('a-4'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(unitBox, findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single.containsKey('unit'), isFalse);
  });

  test('a server\'s hardening warnings in words', () {
    String text(List<String> warnings) => inPackage(
      () => tomSecretsText(tomSecretsHardeningWarningText(warnings)),
    );
    expect(
      text(['memory_lock', 'swap']),
      'Hardening: memory not locked (LimitMEMLOCK=infinity), unencrypted '
      'swap',
    );
    expect(
      text(['core_dumps', 'attach', 'other']),
      'Hardening: core dumps on, other processes may attach, other',
    );
  });
}
