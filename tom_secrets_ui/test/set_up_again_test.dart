// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Set this machine up again…" (tsm_ux16): in Settings › This machine and
/// on the Unlock screen once the primary does not open with the keys this
/// machine holds; asked first (the setup moved aside, nothing deleted, the
/// keychain items removed, what becomes of the device record), then the
/// service stopped, the host's port given the relays to clean, and the
/// First run opens (pair, or the emergency sheet). Never offered for a
/// plain wrong password or where the host cannot move a setup. Demo data
/// only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/auth.dart';
import 'support/fake_service.dart';
import 'support/scope.dart';
import 'support/texts.dart';

const _relay = 'tsm:https://relay.example.test';

void main() {
  late Directory dir;
  late FakeService service;
  late FakeHost host;
  late TomSecretsFirstRun firstRun;
  late TomSecretsMemoryPreferences preferences;
  late List<List<String>> calls;

  Future<void> prepare() async {
    final root = Directory('.dart_tool/set_up_again_test')
      ..createSync(recursive: true);
    dir = root.createTempSync('run');
    firstRun = TomSecretsFirstRun(
      dataDirectory: '${dir.path}/data',
      keychain: TomInMemorySecretStore(),
      argon2: testArgon2,
    );
    File(firstRun.bootstrapPath)
      ..createSync(recursive: true)
      ..writeAsStringSync('primary: "file:/demo/primary.kdbx"\n');
    service = FakeService(await demoStores());
    host = FakeHost(service, setup: firstRun);
    preferences = TomSecretsMemoryPreferences();
    await preferences.write(
      TomSecretsRelaySettings.listKey,
      jsonEncode([_relay]),
    );
    calls = [];
  }

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// What the desktop does: the data folder moved aside.
  Future<String> setUpAgain(List<String> relays) async {
    calls.add(relays);
    final data = File(firstRun.bootstrapPath).parent.path;
    final aside = '$data.aside-20261214';
    Directory(data).renameSync(aside);
    host.running = false;
    return aside;
  }

  Future<void> start(WidgetTester tester, {bool port = true}) async {
    tester.view.physicalSize = const Size(1500, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: host,
            preferences: preferences,
            setUpAgain: port ? setUpAgain : null,
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester, Finder until) async {
    for (var i = 0; i < 100 && until.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlock(WidgetTester tester, String password) async {
    await settle(tester, find.byKey(const Key('tsm-unlock-passphrase')));
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      password,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> confirmAndExpectFirstRun(WidgetTester tester) async {
    await tester.pumpAndSettle();
    expect(find.text('Set this machine up again?'), findsOneWidget);
    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.textContaining(text),
    );
    expect(inDialog('nothing is deleted'), findsOneWidget);
    expect(
      inDialog('keychain items of this setup are removed'),
      findsOneWidget,
    );
    expect(
      inDialog('the new record replaces the old one'),
      findsOneWidget,
      reason: 'what becomes of the device record',
    );
    await tester.tap(find.byKey(const Key('tsm-set-up-again-confirm')));
    await settle(tester, find.byKey(const Key('tsm-fr-pair')));
    expect(service.shutdowns, 1);
    expect(host.stoppedReports, 1);
    expect(calls, [
      [_relay],
    ], reason: 'the relays whose tokens go');
    expect(File(firstRun.bootstrapPath).existsSync(), isFalse);
    expect(Directory('${dir.path}/data.aside-20261214').existsSync(), isTrue);
    expect(find.byKey(const Key('tsm-fr-pair')), findsOneWidget);
    expect(find.byKey(const Key('tsm-rail')), findsNothing);
    expect(
      find.textContaining(
        'This machine\'s setup was moved to ${dir.path}/data.aside-20261214',
      ),
      findsOneWidget,
    );
  }

  testWidgets('Settings › This machine: cancelled nothing happens; '
      'confirmed the setup goes aside and the First run opens', (tester) async {
    await tester.runAsync(prepare);
    await start(tester);
    await unlock(tester, demoPassword);
    await tester.tap(find.text('Settings'));
    final button = find.byKey(const Key('tsm-settings-set-up-again'));
    await settle(tester, button);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(service.shutdowns, 0);

    await tester.tap(button);
    await confirmAndExpectFirstRun(tester);
  });

  testWidgets('the Unlock screen offers it once the primary does not open '
      'with the keys held (needs_key), not for a wrong password', (
    tester,
  ) async {
    await tester.runAsync(prepare);
    await start(tester);
    await unlock(tester, 'demo-wrong-password');
    expect(find.byKey(const Key('tsm-unlock-error')), findsOneWidget);
    expect(find.byKey(const Key('tsm-unlock-set-up-again')), findsNothing);

    service.missingRepositoryKey = 'demo-repository-key';
    await unlock(tester, demoPassword);
    expect(find.byKey(const Key('tsm-unlock-keys-lost')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-unlock-set-up-again')));
    await confirmAndExpectFirstRun(tester);
  });

  testWidgets('not offered where the host cannot move a setup', (tester) async {
    await tester.runAsync(prepare);
    service.missingRepositoryKey = 'demo-repository-key';
    await start(tester, port: false);
    await unlock(tester, demoPassword);
    expect(find.byKey(const Key('tsm-unlock-error')), findsOneWidget);
    expect(find.byKey(const Key('tsm-unlock-set-up-again')), findsNothing);
    service.missingRepositoryKey = null;
    await unlock(tester, demoPassword);
    await tester.tap(find.text('Settings'));
    await settle(tester, find.text('This machine'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(find.text('This machine'), findsWidgets);
    expect(find.byKey(const Key('tsm-settings-set-up-again')), findsNothing);
  });

  group('texts and grades (tsm_i18n4)', () {
    Future<void> needsKey(WidgetTester tester, String scopePath) async {
      tester.view.physicalSize = const Size(1500, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inScopePath(
          scopePath,
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: host,
              preferences: preferences,
              setUpAgain: setUpAgain,
            ),
          ),
        ),
      );
      service.missingRepositoryKey = 'demo-repository-key';
      await unlock(tester, demoPassword);
    }

    testWidgets('the unlock screen mounted under another scope reads its '
        'texts there', (tester) async {
      await tester.runAsync(prepare);
      installTexts(at: ['a.b']);
      await needsKey(tester, 'a.b');
      expect(find.text('Unlock'), findsWidgets);
      expect(find.text('Repository key (or recovery key)'), findsOneWidget);
      expect(find.text('Set this machine up again…'), findsOneWidget);
    });

    testWidgets('a policy hides "Set this machine up again", makes the '
        'repository key read-only and refuses the action', (tester) async {
      await tester.runAsync(prepare);
      await installPolicy({
        'tom_secrets_ui.gate.unlock.setUpAgainButton': 'none',
        'tom_secrets_ui.gate.unlock.repositoryKeyField': 'read',
      });
      await needsKey(tester, 'tom_secrets_ui');
      expect(find.byKey(const Key('tsm-unlock-keys-lost')), findsOneWidget);
      // `none`: the element builds nothing.
      expect(find.text('Set this machine up again\u2026'), findsNothing);
      expect(
        absorbedAt(find.byKey(const Key('tsm-unlock-repository-key'))),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('gate.unlock.setUpAgainButton', () => ran = true)();
      expect(ran, isFalse);
      expect(calls, isEmpty);
    });
  });
}
