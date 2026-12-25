// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A save that waits for GitHub (tsm_ux17): the entry editor says it was
/// saved on this device only, the banner shows the vault and since when
/// until the service wrote it, Status counts it with the time of the save,
/// and a notice says when it was written; the Refresh button names why a
/// fetch failed. The check while open runs on a desktop also behind other
/// windows. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;
  late FakeHost fake;

  setUp(() async {
    service = FakeService(await demoStores());
    fake = FakeHost(service);
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: fake,
            preferences: TomSecretsMemoryPreferences(),
          ),
        ),
      ),
    );
    await wait(tester, 2);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  testWidgets('saved while GitHub cannot be reached: said in the editor, '
      'shown in the banner and Status until written, then when it was '
      'written', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('List'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main').first);
    await tester.pumpAndSettle();
    service.store('primary').waitsForGitHub = true;

    await tester.enterText(
      find.byKey(const Key('tsm-field-user')),
      'demo-offline-user',
    );
    await tester.pump();
    // Saved with the shortcut, as from the field (the Save button sits at
    // the end of the lazily built editor).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await wait(tester, 5);
    expect(
      find.text(
        'Saved on this device; GitHub cannot be reached. It is written '
        'there when GitHub answers.',
      ),
      findsOneWidget,
    );
    expect(find.text('Saved'), findsNothing);
    final banner = find.byKey(const Key('tsm-waiting-save'));
    expect(banner, findsOneWidget);
    expect(
      find.descendant(
        of: banner,
        matching: find.textContaining('primary (since '),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: banner,
        matching: find.textContaining('a lock loses it'),
      ),
      findsOneWidget,
    );
    // The editor keeps the change.
    expect(find.text('demo-offline-user'), findsOneWidget);

    // Status counts it, with the time of the save.
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Status'),
      ),
    );
    await wait(tester, 3);
    expect(
      find.textContaining(
        RegExp(r'1 change not yet on GitHub \(saved \d\d:\d\d\)'),
      ),
      findsOneWidget,
    );

    // GitHub answers: written, the banner goes, the notice says when.
    service.writeWaiting('primary');
    await wait(tester, 5);
    expect(banner, findsNothing);
    // After the editor's notice (shown its time), the notice of the write.
    final notice = find.textContaining(
      RegExp(
        r'primary: the change saved at \d\d:\d\d was written to GitHub '
        r'at \d\d:\d\d\.',
      ),
    );
    for (var i = 0; i < 20 && notice.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(notice, findsOneWidget);
    expect(find.textContaining('change not yet on GitHub'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a lock loses a waiting change: the banner goes without a '
      '"written" notice', (tester) async {
    await start(tester);
    final session = tester
        .element(find.byType(NavigationRail))
        .read<TomSecretsSession>();
    service.store('primary').waitsForGitHub = true;
    final outcome = await tester.runAsync(() => session.save('primary'));
    await wait(tester, 3);
    expect(outcome, TomSecretsSaveOutcome.waiting);
    expect(session.waitingSince.keys, ['primary']);
    final written = <String>[];
    final sub = session.written.listen((w) => written.add(w.store));
    addTearDown(sub.cancel);
    await tester.tap(find.byKey(const Key('tsm-lock')));
    await wait(tester, 5);
    expect(session.waitingSince, isEmpty);
    expect(written, isEmpty);
  });

  testWidgets('a save GitHub took answers written; nothing waits', (
    tester,
  ) async {
    await start(tester);
    final session = tester
        .element(find.byType(NavigationRail))
        .read<TomSecretsSession>();
    final outcome = await tester.runAsync(() => session.save('primary'));
    await wait(tester, 2);
    expect(outcome, TomSecretsSaveOutcome.written);
    expect(session.waitingSince, isEmpty);
    expect(find.byKey(const Key('tsm-waiting-save')), findsNothing);
  });

  testWidgets('the Refresh button names why the last fetch failed', (
    tester,
  ) async {
    await start(tester);
    service.failReloads = TomSecretsAdminException(
      'offline',
      'GitHub could not be reached',
      details: const {
        'stores': ['primary'],
      },
    );
    await tester.tap(find.byKey(const Key('tsm-refresh')));
    await wait(tester, 3);
    expect(find.text('GitHub cannot be reached'), findsOneWidget);
    expect(find.text('fetch failed'), findsNothing);
  });

  test('the check while open: a desktop window also when hidden, a phone '
      'only in front', () {
    for (final handheld in [false, true]) {
      expect(
        tomSecretsChecksWhileOpen(
          AppLifecycleState.resumed,
          handheld: handheld,
        ),
        isTrue,
      );
      expect(
        tomSecretsChecksWhileOpen(
          AppLifecycleState.inactive,
          handheld: handheld,
        ),
        isTrue,
      );
      expect(
        tomSecretsChecksWhileOpen(AppLifecycleState.paused, handheld: handheld),
        isFalse,
      );
    }
    expect(
      tomSecretsChecksWhileOpen(AppLifecycleState.hidden, handheld: false),
      isTrue,
    );
    expect(
      tomSecretsChecksWhileOpen(AppLifecycleState.hidden, handheld: true),
      isFalse,
    );
  });

  test('the editor names a refused token', () {
    expect(
      inPackage(
        () => tomSecretsText(tomSecretsWaitingSaveMessage('token_expired')),
      ),
      contains('GitHub refused the token'),
    );
    expect(
      inPackage(() => tomSecretsText(tomSecretsWaitingSaveMessage('offline'))),
      contains('GitHub cannot be reached'),
    );
  });
}
