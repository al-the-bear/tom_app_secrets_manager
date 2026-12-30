// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The setup assistant in the shell (tsm_next11b): Help › "Set up Tom
/// Secrets Manager…" opens it, and a step that the app does opens its
/// screen (Pairing). Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;

  setUp(() async {
    service = FakeService(await demoStores());
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('Help opens the assistant; a step opens Pairing', (
    tester,
  ) async {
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

    await tap(tester, 'tsm-help');
    await tap(tester, 'tsm-help-setup');
    expect(find.byKey(const Key('tsm-setup-assistant')), findsOneWidget);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-setup-new-name'))),
      'Fleet',
    );
    await tap(tester, 'tsm-setup-new');
    await tap(tester, 'tsm-setup-answer-purpose-people');
    await tap(tester, 'tsm-setup-answer-server-none');
    await tap(tester, 'tsm-setup-to-steps');
    await tap(tester, 'tsm-setup-open-2');
    await wait(tester);
    expect(find.byKey(const Key('tsm-setup-assistant')), findsNothing);
    expect(find.byType(TomSecretsPairingView), findsOneWidget);
  });
}
