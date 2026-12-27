// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Unlock screen after an unlock that succeeds: the gate replaces it
/// (and disposes its fields) before the unlock's status refresh returns,
/// and the screen touches none of its disposed fields then. Demo data only.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  testWidgets('unlocked, the gate replaces the Unlock screen before the '
      'unlock returns: no disposed field is used', (tester) async {
    final service = FakeService(await demoStores());
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> wait([int rounds = 3]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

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
    await wait(6);
    expect(find.byKey(const Key('tsm-unlock')), findsOneWidget);

    // The refresh that ends the unlock waits: the gate is rebuilt first.
    final status = service.holdStatus = Completer<void>();
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(4);
    expect(
      find.byKey(const Key('tsm-unlock')),
      findsNothing,
      reason: 'the gate replaced the Unlock screen',
    );
    status.complete();
    service.holdStatus = null;
    await wait(4);
    expect(tester.takeException(), isNull);
    expect(service.locked, isFalse);
  });
}
