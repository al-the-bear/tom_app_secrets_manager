// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Which service the desktop app uses (part-app, "Which service"): asked at
/// the first start with the app's own service first and "Remember my
/// choice"; a remembered choice used at the next start; asked again when
/// Shift is held or the remembered service fails; changed in Settings ›
/// This machine; a machine not set up goes to the First run. Demo data
/// only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart' show TomInMemorySecretStore;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart' show TomSecretsFirstRun;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';

final class _Hosts implements TomSecretsServiceHosts {
  _Hosts(this.inApp, this.local, {this.setUp = true});

  final FakeHost inApp;
  final FakeHost local;
  bool setUp;

  @override
  TomSecretsServiceHost hostFor(TomSecretsServiceKind kind) => switch (kind) {
    TomSecretsServiceKind.inApp => inApp,
    TomSecretsServiceKind.local => local,
  };

  @override
  List<TomSecretsServiceKind> get kinds => TomSecretsServiceKind.values;

  @override
  Future<bool> isSetUp() async => setUp;
}

void main() {
  late FakeService inAppService;
  late FakeService localService;
  late _Hosts hosts;
  late TomSecretsMemoryPreferences preferences;

  setUp(() async {
    inAppService = FakeService(await demoStores());
    localService = FakeService(await demoStores());
    hosts = _Hosts(FakeHost(inAppService), FakeHost(localService));
    preferences = TomSecretsMemoryPreferences();
  });

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  Future<void> pumpApp(WidgetTester tester, {bool ask = false}) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TomSecretsApp(
        host: TomSecretsHost(
          service: hosts.inApp,
          serviceHosts: hosts,
          askServiceAtStart: ask,
          preferences: preferences,
        ),
      ),
    );
    await wait(tester);
  }

  testWidgets('the first start asks: the app\'s own service first and '
      'preselected, remembered by default; Continue attaches to it', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);
    expect(find.byKey(const Key('tsm-service-choice-in-app')), findsOneWidget);
    expect(find.byKey(const Key('tsm-service-choice-another')), findsOneWidget);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const Key('tsm-service-choice-remember')),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(preferences.read(TomSecretsServiceChoice.rememberedKey), 'inApp');
    final history =
        jsonDecode(preferences.read(TomSecretsServiceChoice.historyKey)!)
            as List;
    expect((history.single as Map)['kind'], 'inApp');
  });

  testWidgets('a remembered choice is used at the next start without asking; '
      'Shift held at the start asks again, listing the service used before', (
    tester,
  ) async {
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'local');
    await pumpApp(tester);
    expect(find.text('Which secrets service?'), findsNothing);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(hosts.local.starts + (hosts.local.running ? 1 : 0), greaterThan(0));

    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, ask: true);
    expect(find.text('Which secrets service?'), findsOneWidget);
    // Used before: listed with the date it was last used, in place of
    // "another running service".
    expect(
      find.byKey(const Key('tsm-service-choice-used-local')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-service-choice-another')), findsNothing);
    expect(find.textContaining('last used'), findsOneWidget);
  });

  testWidgets('a remembered service that fails brings the choice back with '
      'the reason', (tester) async {
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'local');
    hosts.local.untrusted = TomSecretsAdminException(
      'service_key_changed',
      'the service presents another identity',
      details: const {'pinned': 'a-b', 'presented': 'c-d'},
    );
    await pumpApp(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);
    expect(find.byKey(const Key('tsm-service-choice-reason')), findsOneWidget);
    expect(
      find.textContaining('the service presents another identity'),
      findsOneWidget,
    );
    // The app's own service answers instead.
    await tester.tap(find.byKey(const Key('tsm-service-choice-in-app')));
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
  });

  test('a machine not set up goes to the First run with the app\'s own '
      'service, without asking', () async {
    final dir = Directory.systemTemp.createTempSync('tsm_choice');
    addTearDown(() => dir.deleteSync(recursive: true));
    final firstRun = TomSecretsFirstRun(
      dataDirectory: '${dir.path}/data',
      keychain: TomInMemorySecretStore(),
    );
    hosts = _Hosts(
      FakeHost(inAppService, running: false, setup: firstRun),
      FakeHost(localService, running: false, setup: firstRun),
      setUp: false,
    );
    final switching = TomSecretsSwitchingServiceHost(
      hosts,
      initial: TomSecretsServiceKind.local,
    );
    final connection = TomSecretsServiceConnection(switching);
    final choice = TomSecretsServiceChoice(
      hosts: hosts,
      switching: switching,
      connection: connection,
      preferences: preferences,
    );
    addTearDown(choice.dispose);
    await choice.start();
    expect(choice.asking, isFalse);
    expect(switching.kind, TomSecretsServiceKind.inApp);
    expect(connection.phase, TomSecretsConnectionPhase.notSetUp);
    expect(connection.firstRunOpen, isTrue);
  });

  testWidgets('Settings › This machine changes the service: the choice again, '
      'the app\'s own service closed, the other attached', (tester) async {
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'inApp');
    await pumpApp(tester);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester);
    await tester.tap(find.text('Settings'));
    await wait(tester);
    final state = find.byKey(const Key('tsm-settings-service-choice-state'));
    await tester.ensureVisible(state);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(state).data,
      contains('This app uses the app\'s own service'),
    );
    await tester.tap(
      find.byKey(const Key('tsm-settings-service-choice-change')),
    );
    await wait(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);
    // While a service is attached the choice can be left as it is.
    expect(find.byKey(const Key('tsm-service-choice-cancel')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-service-choice-another')));
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(inAppService.closed, isTrue);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(preferences.read(TomSecretsServiceChoice.rememberedKey), 'local');
  });
}
