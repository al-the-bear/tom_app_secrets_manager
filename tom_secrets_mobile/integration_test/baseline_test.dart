// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The golden baseline on a real device (tsm_i18n1): the phone app on the
/// iOS Simulator or an Android emulator, over a fake GitHub in the app's
/// own process holding the demo vaults (no network, nothing leaves the
/// device), set up as a pairing leaves it. It shows the setup and unlock
/// screens, unlocks, and visits every tab, each vault, each entry and the
/// health report, taking a screenshot of each (scrolled screens page by
/// page). The driver (`test_driver/integration_test.dart`) writes them on
/// the host. Run by `tom_secrets_build`'s test profiles
/// `simulator-baseline` and `simulator-compare` (`testkit :test --profile
/// <name>`), by
/// hand. Demo data only.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import '../test/support/demo_vaults.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // The texts, the UI authorization and the theme, as main.dart installs
  // them before the first widget (i18n.md § 8).
  setUpAll(() async {
    await tomSecretsInstallAppResources(tomSecretsMobileResourcesApp);
    tomSecretsInstallTheme(await tomSecretsLoadTheme());
  });

  /// Pumps until [finder] shows (real time on a device), at most [seconds].
  Future<void> until(
    WidgetTester tester,
    Finder finder, {
    int seconds = 60,
  }) async {
    for (var i = 0; i < seconds * 4 && finder.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(finder, findsWidgets);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pumpAndSettle();
    for (final m in tester.stateList<ScaffoldMessengerState>(
      find.byType(ScaffoldMessenger),
    )) {
      m.clearSnackBars();
    }
    await tester.pumpAndSettle();
  }

  var converted = false;

  /// Takes the screenshot [name] (the driver writes `<name>.png`).
  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester);
    // Android draws Flutter into a surface the screenshot cannot read until
    // it is converted, once.
    if (Platform.isAndroid && !converted) {
      await binding.convertFlutterSurfaceToImage();
      converted = true;
      await settle(tester);
    }
    await binding.takeScreenshot(name);
  }

  /// [name] page by page down the largest vertical scrollable (under
  /// [scope]): `<name>-1`, `<name>-2`, ...
  Future<void> shotScrolled(
    WidgetTester tester,
    String name, {
    Finder? scope,
  }) async {
    final scrollables =
        (scope == null
                ? find.byType(Scrollable)
                : find.descendant(of: scope, matching: find.byType(Scrollable)))
            .evaluate()
            .where(
              (e) =>
                  ((e as StatefulElement).state as ScrollableState)
                      .position
                      .axis ==
                  Axis.vertical,
            )
            .toList()
          ..sort((a, b) {
            final sa = (a.renderObject! as RenderBox).size;
            final sb = (b.renderObject! as RenderBox).size;
            return (sb.width * sb.height).compareTo(sa.width * sa.height);
          });
    var page = 1;
    await shot(tester, '$name-${page++}');
    final main = scrollables.firstOrNull;
    if (main == null) return;
    final position =
        ((main as StatefulElement).state as ScrollableState).position;
    for (var i = 0; i < 30 && position.pixels < position.maxScrollExtent; i++) {
      position.jumpTo(
        (position.pixels + position.viewportDimension * 0.8).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
      await shot(tester, '$name-${page++}');
    }
  }

  testWidgets('the baseline: every screen of the phone app', (tester) async {
    final server = FakeGitHubServer();
    final demo = DemoVaults(server);
    await demo.seed();
    final platform = Platform.isIOS ? 'ios' : 'android';

    Future<void> pumpApp({required bool setUp}) async {
      final preferences = TomSecretsMemoryPreferences();
      final keychain = TomInMemorySecretStore();
      await preferences.write(
        TomSecretsHealthPreferenceKeys.breachCheck,
        'off',
      );
      if (setUp) {
        await demo.fillKeychain(keychain);
        await preferences.write(TomSecretsMobileKeys.primary, demoPrimary);
        await preferences.write(TomSecretsMobileKeys.device, 'demo-phone');
      }
      await tester.pumpWidget(const SizedBox());
      // Constructed in the app's mount of the package, as main.dart does.
      await tester.pumpWidget(
        tomSecretsMobileScope.runInScope(
          () => TomSecretsMobileApp(
            profileExpiry: () async => null,
            preferences: preferences,
            keychain: keychain,
            platform: platform,
            gated: TomInMemoryGatedSecretStore(),
            httpClient: server.client,
            githubBaseUrl: FakeGitHubServer.baseUrl,
          ),
        ),
      );
    }

    // Not set up: the setup screen.
    await pumpApp(setUp: false);
    await until(tester, find.byType(Scaffold));
    await shotScrolled(tester, 'gate-setup');

    // Set up as a pairing leaves it: the unlock, then the vaults.
    await pumpApp(setUp: true);
    final passphrase = find.byKey(const Key('tsm-unlock-passphrase'));
    await until(tester, passphrase);
    await shot(tester, 'gate-unlock');
    await tester.enterText(passphrase, demoPassword);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    final team = find.byWidgetPredicate(
      (w) =>
          w.key == const Key('tsm-mobile-vault-team') ||
          w.key == const Key('tsm-vault-team'),
    );
    await until(tester, team);
    await shotScrolled(tester, 'screen-vaults');

    Future<void> openVault(String name) async {
      final phone = find.byKey(Key('tsm-mobile-vault-$name'));
      await tester.tap(
        phone.evaluate().isNotEmpty
            ? phone
            : find.byKey(Key('tsm-vault-$name')),
      );
      await settle(tester);
    }

    Future<void> back() async {
      final button = find.byTooltip('Back');
      if (button.evaluate().isNotEmpty) {
        await tester.tap(button.first);
        await settle(tester);
      }
    }

    for (final (vault, title) in const [
      ('primary', 'Main'),
      ('team', 'Api'),
      ('fleet', 'Db'),
    ]) {
      await openVault(vault);
      await shotScrolled(tester, 'vault-$vault');
      final phone = find.byKey(Key('tsm-mobile-entry-$title'));
      await tester.tap(
        phone.evaluate().isNotEmpty ? phone : find.text(title).last,
      );
      await settle(tester);
      await shotScrolled(
        tester,
        'entry-$vault-${title.toLowerCase()}',
        scope: find.byType(TomSecretsEntryEditor),
      );
      await back();
      await back();
    }

    Future<void> tab(String label) async {
      final bar = find.byType(NavigationBar);
      await tester.tap(
        find.descendant(
          of: bar.evaluate().isNotEmpty ? bar : find.byType(NavigationRail),
          matching: find.text(label),
        ),
      );
      await settle(tester);
    }

    for (final label in const ['Search', 'Generator', 'Settings']) {
      await tab(label);
      await shotScrolled(tester, 'screen-${label.toLowerCase()}');
    }
    final health = find.byKey(const Key('tsm-mobile-health'));
    await tester.scrollUntilVisible(
      health,
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await settle(tester);
    await tester.tap(health);
    await settle(tester);
    await shotScrolled(tester, 'screen-health');
  });
}
