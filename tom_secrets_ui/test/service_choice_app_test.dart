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

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart' show TomInMemorySecretStore;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart' show TomSecretsFirstRun;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

final class _Remotes implements TomSecretsRemoteServices {
  _Remotes(this.hostOf);

  final FakeHost Function() hostOf;
  final Map<String, FakeHost> hosts = {};
  final List<TomSecretsRemoteService> paired = [];
  final List<String> forgotten = [];

  @override
  List<TomSecretsRemoteService> get services => List.of(paired);

  TomSecretsRemoteService add(String service, {DateTime? at}) {
    final r = TomSecretsRemoteService(
      id: 'r${paired.length + 1}',
      service: service,
      address: '10.8.0.${paired.length + 6}:47740',
      words: '$service-harbor-violet',
      pairedAt: at ?? DateTime.utc(2026, 12, 1),
    );
    paired.add(r);
    hosts[r.id] = hostOf();
    return r;
  }

  @override
  Future<TomSecretsRemoteService> pair(String address, String code) async {
    if (code != '7-guitar-orbit') {
      throw const TomSecretsRemotePairingException(
        'wrong code: run tsm remote pair again',
      );
    }
    return add('bigbeast', at: DateTime.utc(2026, 12, 2));
  }

  @override
  Future<void> forget(String id) async {
    forgotten.add(id);
    paired.removeWhere((r) => r.id == id);
  }
}

final class _Hosts implements TomSecretsServiceHosts {
  _Hosts(this.inApp, this.local, {this.setUp = true, _Remotes? remotes})
    : remotes = remotes ?? _Remotes(() => local);

  final FakeHost inApp;
  final FakeHost local;
  bool setUp;

  @override
  final _Remotes remotes;

  @override
  TomSecretsServiceHost hostFor(TomSecretsServiceKind kind) =>
      kind == TomSecretsServiceKind.inApp
      ? inApp
      : kind == TomSecretsServiceKind.local
      ? local
      : remotes.hosts[kind.remoteId]!;

  @override
  List<TomSecretsServiceKind> get kinds => [
    TomSecretsServiceKind.inApp,
    TomSecretsServiceKind.local,
    for (final r in remotes.services) r.kind,
  ];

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
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: hosts.inApp,
            serviceHosts: hosts,
            askServiceAtStart: ask,
            preferences: preferences,
          ),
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
            inner<CheckboxListTile>(
              find.byKey(const Key('tsm-service-choice-remember')),
            ),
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

    await tester.pumpWidget(inPackage(() => const SizedBox()));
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

  testWidgets('"Take over the service": "Use another service…" shows the '
      'choice with nothing sent to the found service; the app\'s own service '
      'then attaches without a claim (tsm_ux4)', (tester) async {
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'local');
    hosts.local.claimNeeded = true;
    await pumpApp(tester);
    expect(find.text('Take over the service'), findsOneWidget);
    expect(find.byKey(const Key('tsm-gate-other-service')), findsOneWidget);
    final before = localService.requests.length;

    await tester.tap(find.byKey(const Key('tsm-gate-other-service')));
    await wait(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);
    expect(hosts.local.claims, isEmpty, reason: 'no claim was sent');
    expect(
      localService.requests.length,
      before,
      reason: 'nothing was sent to the found service',
    );

    await tester.tap(find.byKey(const Key('tsm-service-choice-in-app')));
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(find.text('Take over the service'), findsNothing);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(hosts.inApp.claims, isEmpty);
    expect(hosts.local.claims, isEmpty);
  });

  testWidgets('"Take over the service" from a remembered choice: "Use the '
      'app\'s own service" starts it at once and stops remembering the '
      'choice (offered, on by default); left unticked the choice stays', (
    tester,
  ) async {
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'local');
    hosts.local.claimNeeded = true;
    await pumpApp(tester);
    expect(
      tester
          .widget<CheckboxListTile>(
            inner<CheckboxListTile>(
              find.byKey(const Key('tsm-gate-forget-remembered')),
            ),
          )
          .value,
      isTrue,
    );
    expect(
      find.text(
        "Stop starting with this machine's running service (it was "
        'remembered)',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-gate-use-own')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(hosts.local.claims, isEmpty);
    expect(preferences.read(TomSecretsServiceChoice.rememberedKey), isNull);
    // The app's own service in use: only the way to another service.
    expect(find.byKey(const Key('tsm-gate-use-own')), findsNothing);
    expect(find.byKey(const Key('tsm-gate-other-service')), findsOneWidget);

    // Again, the remembered choice kept this time.
    await tester.pumpWidget(inPackage(() => const SizedBox()));
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'local');
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tsm-gate-forget-remembered')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-gate-use-own')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(preferences.read(TomSecretsServiceChoice.rememberedKey), 'local');
  });

  testWidgets('every start-up gate has the way back: the unlock screen, '
      '"Is this your secrets service?", "The service\'s identity changed"', (
    tester,
  ) async {
    // The unlock screen of the remembered running service.
    await preferences.write(TomSecretsServiceChoice.rememberedKey, 'local');
    await pumpApp(tester);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    expect(find.byKey(const Key('tsm-gate-other-service')), findsOneWidget);
    expect(find.byKey(const Key('tsm-gate-use-own')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-gate-other-service')));
    await wait(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);

    // A service this app has not met, chosen (not remembered): its words.
    hosts.local.untrusted = TomSecretsAdminException(
      'service_untrusted',
      'this app has not met the service',
      details: const {'reason': 'unpinned', 'words': 'demo-harbor-violet'},
    );
    await tester.tap(find.byKey(const Key('tsm-service-choice-used-local')));
    await tester.tap(find.byKey(const Key('tsm-service-choice-remember')));
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(find.text('Is this your secrets service?'), findsOneWidget);
    expect(find.byKey(const Key('tsm-gate-other-service')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-gate-other-service')));
    await wait(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);
    expect(hosts.local.trusted, isEmpty);

    // An identity that changed.
    hosts.local.untrusted = TomSecretsAdminException(
      'service_key_changed',
      'the service presents another identity',
      details: const {'pinned': 'a-b', 'presented': 'c-d'},
    );
    await tester.tap(find.byKey(const Key('tsm-service-choice-used-local')));
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(find.text('The service\'s identity changed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-gate-other-service')));
    await wait(tester);
    expect(find.text('Which secrets service?'), findsOneWidget);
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

  testWidgets('remote services are listed by name and address, last used '
      'first; "Pair with a service…" pairs, shows the words and selects it; a '
      'wrong code says why', (tester) async {
    final older = hosts.remotes.add('nas');
    final newer = hosts.remotes.add('fleet', at: DateTime.utc(2026, 11, 20));
    await preferences.write(
      TomSecretsServiceChoice.historyKey,
      jsonEncode([
        {'kind': newer.kind.name, 'lastUsed': '2026-12-02T08:00:00Z'},
        {'kind': older.kind.name, 'lastUsed': '2026-11-25T08:00:00Z'},
      ]),
    );
    await pumpApp(tester);
    expect(find.text('fleet (10.8.0.7:47740)'), findsOneWidget);
    expect(find.text('nas (10.8.0.6:47740)'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('fleet (10.8.0.7:47740)')).dy,
      lessThan(tester.getTopLeft(find.text('nas (10.8.0.6:47740)')).dy),
    );

    await tester.tap(find.byKey(const Key('tsm-service-choice-pair')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-remote-pair-address')),
      '10.8.0.9:47740',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-remote-pair-code')),
      '1-guitar-orbit',
    );
    await tester.tap(find.byKey(const Key('tsm-remote-pair-go')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-remote-pair-error')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('tsm-remote-pair-code')),
      '7-guitar-orbit',
    );
    await tester.tap(find.byKey(const Key('tsm-remote-pair-go')));
    await wait(tester);
    expect(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(
              find.byKey(const Key('tsm-remote-pair-words')),
            ),
          )
          .data,
      'bigbeast-harbor-violet',
    );
    await tester.tap(find.byKey(const Key('tsm-remote-pair-done')));
    await tester.pumpAndSettle();
    final paired = hosts.remotes.paired.last;
    expect(find.text('bigbeast (${paired.address})'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-service-choice-continue')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
    // Used now: first in the history (not remembered: the user asks at
    // every start, as before).
    final history =
        jsonDecode(preferences.read(TomSecretsServiceChoice.historyKey)!)
            as List;
    expect((history.first as Map)['kind'], paired.kind.name);
  });

  testWidgets('remote pairing: words that are not the same forget the '
      'service at once, which revokes this device there', (tester) async {
    await pumpApp(tester, ask: true);
    await tester.tap(find.byKey(const Key('tsm-service-choice-pair')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-remote-pair-address')),
      '10.8.0.9:47740',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-remote-pair-code')),
      '7-guitar-orbit',
    );
    await tester.tap(find.byKey(const Key('tsm-remote-pair-go')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-remote-pair-words')), findsOneWidget);
    final paired = hosts.remotes.paired.last;
    await tester.tap(find.byKey(const Key('tsm-remote-pair-not-same')));
    await wait(tester);
    expect(hosts.remotes.forgotten, [paired.id]);
    expect(find.byKey(const Key('tsm-remote-pair-rejected')), findsOneWidget);
    expect(find.textContaining('revoked this device there'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-remote-pair-close')));
    await tester.pumpAndSettle();
    expect(find.textContaining('bigbeast (${paired.address})'), findsNothing);
    expect(find.byKey(const Key('tsm-service-choice-pair')), findsOneWidget);
  });

  testWidgets('Forget drops a remote service from the choice, its history '
      'and the remembered choice', (tester) async {
    final remote = hosts.remotes.add('nas');
    await preferences.write(
      TomSecretsServiceChoice.rememberedKey,
      remote.kind.name,
    );
    await pumpApp(tester, ask: true);
    await tester.tap(find.byKey(Key('tsm-service-choice-forget-${remote.id}')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('tsm-service-choice-forget-confirm')),
    );
    await wait(tester);
    expect(hosts.remotes.forgotten, [remote.id]);
    expect(find.textContaining('nas ('), findsNothing);
    expect(preferences.read(TomSecretsServiceChoice.rememberedKey), isNull);
  });

  testWidgets('a remembered remote service that does not answer brings the '
      'choice back with the reason', (tester) async {
    final remote = hosts.remotes.add('nas');
    hosts.remotes.hosts[remote.id] = FakeHost(localService)
      ..untrusted = TomSecretsAdminException(
        'service_key_changed',
        'the service at 10.8.0.6:47740 refused the link',
        details: const {'pinned': 'a-b', 'presented': 'c-d'},
      );
    await preferences.write(
      TomSecretsServiceChoice.rememberedKey,
      remote.kind.name,
    );
    await pumpApp(tester);
    expect(find.byKey(const Key('tsm-service-choice-reason')), findsOneWidget);
    expect(find.textContaining('refused the link'), findsOneWidget);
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
      tester.widget<Text>(inner<Text>(state)).data,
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

  group('texts and grades (tsm_i18n4)', () {
    Future<void> pumpIn(WidgetTester tester, String scopePath) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      hosts.remotes.add('nas');
      await tester.pumpWidget(
        inScopePath(
          scopePath,
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: hosts.inApp,
              serviceHosts: hosts,
              preferences: preferences,
            ),
          ),
        ),
      );
      await wait(tester);
    }

    testWidgets('the choice mounted under another scope reads its texts '
        'there', (tester) async {
      installTexts(at: ['a.b']);
      await pumpIn(tester, 'a.b');
      expect(find.text('Which secrets service?'), findsOneWidget);
      expect(find.text('Remember my choice'), findsOneWidget);
      expect(find.byTooltip('Forget this service'), findsOneWidget);
    });

    testWidgets('a policy hides Forget, makes "Remember my choice" read-only '
        'and refuses the action', (tester) async {
      await installPolicy({
        'tom_secrets_ui.serviceChoice.choice.forgetIconButton': 'none',
        'tom_secrets_ui.serviceChoice.choice.rememberCheckbox': 'read',
      });
      await pumpIn(tester, 'tom_secrets_ui');
      expect(find.text('nas (10.8.0.6:47740)'), findsOneWidget);
      expect(find.byTooltip('Forget this service'), findsNothing);
      expect(
        absorbedAt(find.byKey(const Key('tsm-service-choice-remember'))),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('serviceChoice.choice.forgetIconButton', () => ran = true)();
      expect(ran, isFalse);
      expect(hosts.remotes.forgotten, isEmpty);
    });
  });
}
