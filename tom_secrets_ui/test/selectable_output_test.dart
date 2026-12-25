// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The screens' output is selectable and copyable (tsm_ux15): an error on
/// the claim screen is selected and copied, and its Copy button copies it;
/// "Copy details" copies a paired device's lines and a Status block's; a
/// selection over the entry editor never picks up the revealed password or
/// the one-time code. Demo data only.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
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

void main() {
  late FakeService service;
  late FakeHost fake;
  // The system clipboard.
  String? system;

  setUp(() async {
    service = FakeService(await demoStores());
    fake = FakeHost(service);
    system = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.setData':
              system = (call.arguments as Map)['text'] as String?;
              return null;
            case 'Clipboard.getData':
              return system == null ? null : {'text': system};
            case 'Clipboard.hasStrings':
              return {'value': system != null};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> app(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: fake,
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
          ),
        ),
      ),
    );
    await wait(tester, 2);
  }

  Future<void> unlock(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  /// Selects everything of the selection area by the keyboard after a
  /// click on [at], and copies it.
  Future<void> selectAllAndCopy(WidgetTester tester, Finder at) async {
    await tester.tap(at);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }

  testWidgets(
    'an error on the claim screen is selected and copied with the screen; '
    'its Copy button copies the message alone',
    (tester) async {
      fake
        ..claimNeeded = true
        ..claimRefused = TomSecretsAdminException(
          'denied',
          'the demo master password is wrong',
          details: const {'reason': 'bad_password'},
        );
      await app(tester);
      await tester.enterText(
        find.byKey(const Key('tsm-claim-passphrase')),
        'demo-wrong',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-claim')));
      await wait(tester, 3);
      final error = find.byKey(const Key('tsm-claim-error'));
      final message = tester.widget<Text>(inner<Text>(error)).data!;
      expect(message, isNotEmpty);

      await selectAllAndCopy(tester, error);
      expect(system, contains(message));
      expect(system, contains('Take over the service'));
      expect(system, isNot(contains('demo-wrong')), reason: 'the field');

      system = null;
      await tester.tap(find.byTooltip('Copy the message'));
      await tester.pump();
      expect(system, message);
      await tester.pump(const Duration(seconds: 3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a selection over the entry editor never copies the revealed password',
    (tester) async {
      await app(tester);
      await unlock(tester);
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Main').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-reveal-password')));
      await tester.pump();
      expect(find.text('demo-db-pw'), findsOneWidget, reason: 'revealed');

      await selectAllAndCopy(tester, find.text('Sign-in').first);
      expect(system, isNotNull);
      expect(system, contains('Sign-in'), reason: 'the screen was copied');
      expect(system, isNot(contains('demo-db-pw')));
      await tester.pump(const Duration(seconds: 31));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('"Copy details" copies a paired device\'s lines and a Status '
      'block\'s', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'bigbeast',
        paired: DateTime.utc(2026, 12, 2),
        platform: 'linux',
        keyIds: const ['0a1b2c3d'],
      ),
    );
    await app(tester);
    await unlock(tester);
    await tester.tap(find.text('Pairing'));
    await wait(tester, 3);
    await tester.tap(find.byKey(const Key('tsm-paired-copy-bigbeast')));
    await tester.pump();
    expect(system, isNotNull);
    final lines = system!.split('\n');
    expect(lines.first, 'bigbeast · Linux');
    expect(system, contains('paired 2026-12-02'));
    expect(system, contains('keys received: 0a1b2c3d'));
    expect(system, isNot(contains('Revoke')), reason: 'no button labels');
    await tester.pump(const Duration(seconds: 3));

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Status'),
      ),
    );
    await wait(tester, 3);
    system = null;
    await tester.tap(find.byKey(const Key('tsm-status-copy-vaults')));
    await tester.pump();
    expect(system, startsWith('Vaults\n'));
    expect(system, contains('primary'));
    expect(system, contains('team'));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a one-time code on screen never joins a selection', (
    tester,
  ) async {
    final totp = TomSecretsTotp(
      Uint8List.fromList(utf8.encode('demo-totp-secret')),
    );
    final at = DateTime.utc(2026, 12, 14, 12);
    await tester.pumpWidget(
      inPackage(
        () => MaterialApp(
          builder: tomSecretsSelectableApp,
          home: Scaffold(
            body: Column(
              children: [
                const Text('One-time code'),
                TomSecretsTotpView(
                  totp: totp,
                  clipboard: TomProtectedClipboard(port: _Clipboard()),
                  clock: () => at,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await selectAllAndCopy(tester, find.text('One-time code'));
    final code = totp.code(at);
    expect(system, contains('One-time code'));
    expect(system, isNot(contains(code.substring(0, 3))));
    await tester.pumpWidget(inPackage(() => const SizedBox()));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
