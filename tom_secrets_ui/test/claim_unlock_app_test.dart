// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Taking over a locked service (tsm_ux10): one master password entry
/// claims it and unlocks it (the claim proved the password); the password
/// is kept nowhere after the step. An unlock the service refuses after the
/// claim leaves the Unlock screen to ask. Against the fake service; demo
/// data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;
  late FakeHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    host = FakeHost(service)..claimNeeded = true;
  });

  Future<void> wait(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> takeOver(WidgetTester tester, String password) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: host,
            preferences: TomSecretsMemoryPreferences(),
          ),
        ),
      ),
    );
    await wait(tester, 2);
    expect(find.text('Take over the service'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('tsm-claim-passphrase')),
      password,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-claim')));
    await wait(tester, 10);
  }

  List<Map<String, Object?>> unlocks() => [
    for (final r in service.requests)
      if (r['op'] == 'unlock') r,
  ];

  testWidgets('one master password entry takes over the locked service and '
      'unlocks it: no Unlock screen, the vaults shown', (tester) async {
    await takeOver(tester, demoPassword);
    expect(host.claims, [demoPassword]);
    expect(unlocks(), hasLength(1), reason: 'unlocked once, with the claim');
    expect(unlocks().single['password'], demoPassword);
    expect(find.text('Take over the service'), findsNothing);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsNothing);
    expect(find.byType(TomSecretsMainShell), findsOneWidget);
    expect(find.text('primary'), findsWidgets);
  });

  testWidgets('an unlock the service refuses after the claim leaves the '
      'Unlock screen asking, its field empty: the password typed for the '
      'take-over is not kept', (tester) async {
    await takeOver(tester, 'demo-not-the-password');
    expect(host.claims, ['demo-not-the-password']);
    expect(unlocks(), hasLength(1));
    expect(find.text('Take over the service'), findsNothing);
    final field = find.byKey(const Key('tsm-unlock-passphrase'));
    expect(field, findsOneWidget);
    expect(
      tester.widget<TextField>(inner<TextField>(field)).controller!.text,
      isEmpty,
    );
    expect(find.byType(TomSecretsMainShell), findsNothing);
  });
}
