// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A rolled-back vault in the app (protocol.md 6.8): the vault and Status
/// say an older file was put back, the app needs attention, and the
/// question keeps this machine's copy or takes the older file; without a
/// newer copy held, keeping is refused and said so. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    service.store('team')
      ..state = 'rolled_back'
      ..rollback = {'known': 5, 'found': 3};
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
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
    tester.view.physicalSize = const Size(1700, 1100);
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

  TomSecretsServiceConnection connection(WidgetTester tester) => tester
      .element(find.byKey(const Key('tsm-rail')))
      .read<TomSecretsServiceConnection>();

  testWidgets('the vault and Status say an older file was put back; keeping '
      'this machine\'s copy answers history.resolve with merge', (
    tester,
  ) async {
    await unlocked(tester);
    expect(find.byKey(const Key('tsm-rolled-back-team')), findsOneWidget);
    expect(connection(tester).needsAttention, isTrue);
    final team = connection(tester).stores['team']!;
    expect(team.rolledBack, isTrue);
    expect((team.rollbackKnown, team.rollbackFound), (5, 3));

    await tester.tap(find.text('Status'));
    await wait(tester);
    expect(find.textContaining('an older file was put back'), findsWidgets);
    await tester.tap(find.byKey(const Key('tsm-status-rolled-back-team')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-rolled-back-question')), findsOneWidget);
    expect(
      find.textContaining('version 3, where this machine knew version 5'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-rolled-back-keep')));
    await wait(tester);
    expect(service.resolutions.single, {'store': 'team', 'take': 'merge'});
    expect(find.byKey(const Key('tsm-rolled-back-question')), findsNothing);
    expect(connection(tester).stores['team']!.rolledBack, isFalse);
  });

  testWidgets('without a newer copy keeping is refused and said so; taking '
      'the older file answers remote', (tester) async {
    service.store('team').rollbackNoCopy = true;
    await unlocked(tester);
    await tester.tap(find.text('Status'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-status-rolled-back-team')));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-rolled-back-keep')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-rolled-back-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-rolled-back-remote')));
    await wait(tester);
    expect(service.resolutions.single['take'], 'remote');
  });
}
