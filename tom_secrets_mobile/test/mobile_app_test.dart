// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mobile app against a fake GitHub (part-mobile): set up by a pairing,
/// unlocked with the master password (the key file from the pairing), the
/// phone layout (bottom bar, vaults, entries, the entry), the system vault
/// read-only, the tablet layouts (rail, two and three panes), the
/// biometric unlock after the first password, the background lock and the
/// lock button. Demo data only.
library;

import 'dart:convert';

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart'
    show TomClipboardPort, TomClipboardReceipt;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show TomTextResourceProvider;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/layout_check.dart';
import 'package:tom_secrets_ui/settings_index_check.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/demo_vaults.dart';
import 'support/fake_documents.dart';
import 'support/net_switch.dart';
import 'support/auth.dart';
import 'support/finders.dart';
import 'support/scope.dart';
import 'support/texts.dart';

final class _Clipboard implements TomClipboardPort {
  String? held;

  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async {
    held = text;
    return TomClipboardReceipt(text);
  }

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async {
    if (held != receipt.text) return false;
    held = null;
    return true;
  }
}

void main() {
  late FakeGitHubServer server;
  late DemoVaults demo;
  late TomInMemorySecretStore keychain;
  late TomInMemoryGatedSecretStore gated;
  late TomSecretsMemoryPreferences preferences;
  late _Clipboard clipboard;
  final paired = <String>[];
  final codes = <String>[];
  DateTime? expiry;
  late _Scanner scanner;
  late _Discovery lan;
  late NetSwitch net;
  TomSecretsBreachCheck? breach;
  late FakeDocuments documents;
  late TomSecretsPairingPeerKeys giverKeys;

  setUpAll(() async {
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      approverKey: (await giver.approverKey()).publicKey,
    );
  });

  setUp(() async {
    breach = null;
    server = FakeGitHubServer();
    demo = DemoVaults(server);
    await demo.seed();
    keychain = TomInMemorySecretStore();
    gated = TomInMemoryGatedSecretStore();
    preferences = TomSecretsMemoryPreferences();
    clipboard = _Clipboard();
    paired.clear();
    codes.clear();
    expiry = null;
    scanner = _Scanner();
    lan = _Discovery();
    net = NetSwitch(server.client);
    documents = FakeDocuments();
  });

  Future<TomSecretsMobileReceived> receive({
    String? address,
    int? port,
    TomSecretsRelayId? relay,
    String? relayToken,
    required TomSecretsPairingCode code,
    required String device,
  }) async {
    paired.add(
      address != null ? '$device@$address:$port' : '$device@${relay!.text}',
    );
    codes.add(code.text);
    // Through the relay the desktop pasted no token: the phone's own is
    // kept for the repository.
    return (
      giver: 'mbp',
      bundle: TomSecretsPairingBundle(
        vaults: [
          TomSecretsPairingVault(
            name: 'primary',
            locator: demoPrimary,
            primary: true,
            keyFile: demo.keyFile.toBytes(),
          ),
        ],
        giverKeys: giverKeys,
        tokens: relay != null
            ? const []
            : const [
                TomSecretsPairingToken(repository: demoRepo, token: demoToken),
              ],
      ),
      ownTokens: relay == null
          ? const <String, String>{}
          : {relay.address: relayToken!},
      slotSecret: base64.encode(List.filled(32, 9)),
      serverRealm: null,
    );
  }

  /// The app, constructed in its mount `mobile` (as `main.dart` does), or
  /// in the scope chain [at] (`a.b`).
  Widget app({String? at}) {
    Widget build() => TomSecretsMobileApp(
      profileExpiry: () async => expiry,
      preferences: preferences,
      keychain: keychain,
      platform: 'ios',
      gated: gated,
      biometricLabel: 'Face ID',
      clipboard: clipboard,
      httpClient: net,
      githubBaseUrl: FakeGitHubServer.baseUrl,
      receive: receive,
      scanner: scanner,
      documents: documents,
      discovery: lan,
      ownAddresses: () async => [InternetAddress('10.8.0.6')],
      demoToken: () async => 'demo-vault-token',
      breachCheck: breach,
    );
    return at == null ? inPackage(build) : inScopePath(at, build);
  }

  Future<void> wait(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  /// Until [finder] shows, while a save goes to GitHub: the GitHub client
  /// spaces its writes on a timer, so the fake clock moves too.
  Future<void> writing(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await wait(tester, 1);
    }
  }

  /// Until the saves on their way to GitHub are written ("Saving…" gone):
  /// an edit shows at once, its commit comes after.
  Future<void> saved(WidgetTester tester) async {
    // The shell's bar may be behind the open entry: offstage counts.
    final saving = find.byKey(const Key('tsm-saving'), skipOffstage: false);
    for (var i = 0; i < 60 && saving.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await wait(tester, 1);
    }
    expect(saving, findsNothing);
  }

  void size(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> setUpByPairing(
    WidgetTester tester, {
    String? at,
    Widget? root,
  }) async {
    await tester.pumpWidget(root ?? app(at: at));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-device')),
      'iphone',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-address')),
      '10.8.0.2:47900',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-code')),
      TomSecretsPairingCode.generate().toString(),
    );
    // Below the fields; a language with longer texts puts it further down.
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-mobile-setup-pair')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('tsm-mobile-setup-pair')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 6);
  }

  Future<void> unlock(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 14);
  }

  testWidgets('set up by a pairing, unlocked with the password: the phone '
      'layout lists the vaults; an entry opens; the system vault is '
      'read-only', (tester) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    expect(paired, ['iphone@10.8.0.2:47900']);
    expect(preferences.read(TomSecretsMobileKeys.primary), demoPrimary);
    expect(
      await keychain.read(
        tomSecretsGitHubTokenHandle('al-the-bear', 'demo-vaults'),
      ),
      demoToken,
    );
    expect(
      await keychain.read(
        TomSecretsVaultLocator.parse(demoPrimary).keyFileHandle,
      ),
      base64.encode(demo.keyFile.toBytes()),
    );
    // The phone's slot secret (tsm_d15): format-2 vaults open with it.
    expect(
      await keychain.read(tomSecretsSlotKeyHandle('iphone')),
      base64.encode(List.filled(32, 9)),
    );
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);

    await unlock(tester);
    expect(find.byKey(const Key('tsm-mobile-tabs')), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byKey(const Key('tsm-mobile-vault-team')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-mobile-vault-fleet')),
        matching: find.textContaining('read-only on this device'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('tsm-mobile-vault-team')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-mobile-entry-Api')), findsOneWidget);
    final api = find.byKey(const Key('tsm-mobile-entry-Api'));
    expect(
      tester.widget<ListTile>(inner<ListTile>(api)).selected,
      isFalse,
      reason: 'one pane: nothing is open beside the list',
    );
    await tester.tap(api);
    await tester.pumpAndSettle();
    expect(find.byType(TomSecretsEntryEditor), findsOneWidget);
    // A phone types into no other window: the editor has no Auto-type.
    await tester.scrollUntilVisible(
      find.text('History'),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('tsm-entry-editor')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.byKey(const Key('tsm-auto-type-on')), findsNothing);
    expect(find.text('Auto-type'), findsNothing);
    expect(find.text('Type into the window behind'), findsNothing);
  });

  testWidgets('the setup screen: no debug banner; every text field stands '
      'clear of the one above it, pairing and by hand', (tester) async {
    size(tester, const Size(400, 860));
    await tester.pumpWidget(app());
    await wait(tester, 1);
    expect(find.byType(CheckedModeBanner), findsNothing);
    // A floating label sits on its field's top edge: half a line above it
    // must stay free of the field before.
    void clear(String above, String below) {
      final a = tester.getRect(find.byKey(Key('tsm-mobile-setup-$above')));
      final b = tester.getRect(find.byKey(Key('tsm-mobile-setup-$below')));
      expect(
        b.top - a.bottom,
        greaterThanOrEqualTo(10),
        reason: '$below below $above: $a, $b',
      );
    }

    clear('address', 'code');
    clear('code', 'relay');
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-relay')),
      'github:demo-owner/demo-relay',
    );
    await tester.pump();
    clear('relay', 'relay-token');
    await tester.tap(find.text('By hand'));
    await tester.pumpAndSettle();
    clear('locator', 'token');
  });

  Future<void> byHand(
    WidgetTester tester, {
    required String locator,
    String token = demoToken,
    String? at,
  }) async {
    await tester.pumpWidget(app(at: at));
    await wait(tester, 1);
    await tester.tap(find.text('By hand'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-device')),
      'iphone',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-locator')),
      locator,
    );
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-token')),
      token,
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-save')));
    await wait(tester, 6);
  }

  String? setupError(WidgetTester tester) {
    final error = find.byKey(const Key('tsm-mobile-setup-error'));
    return error.evaluate().isEmpty
        ? null
        : tester.widget<Text>(inner<Text>(error)).data;
  }

  testWidgets('by hand at a free place: a new vault is offered, its master '
      'password typed twice, made on GitHub and unlocked at once', (
    tester,
  ) async {
    // Tall enough that the whole form is built (the list builds lazily).
    size(tester, const Size(400, 1600));
    const repo = 'al-the-bear/phone-vaults';
    server.commitFiles(repo, {'README.md': '# vaults'});
    await byHand(tester, locator: 'github:$repo/primary.kdbx');
    expect(find.byKey(const Key('tsm-mobile-setup-free')), findsOneWidget);
    expect(preferences.read(TomSecretsMobileKeys.primary), isNull);

    Future<void> create(String password, String repeat) async {
      await tester.enterText(
        find.byKey(const Key('tsm-mobile-setup-password')),
        password,
      );
      await tester.enterText(
        find.byKey(const Key('tsm-mobile-setup-repeat')),
        repeat,
      );
      await tester.ensureVisible(
        find.byKey(const Key('tsm-mobile-setup-create')),
      );
      await tester.tap(find.byKey(const Key('tsm-mobile-setup-create')));
      await wait(tester, 2);
    }

    await create('short', 'short');
    expect(setupError(tester), contains('at least 10 characters'));
    await create('phone-primary-pw', 'phone-primary-px');
    expect(setupError(tester), 'The two passwords differ.');
    expect(server.bytesAt(repo, 'primary.kdbx'), isNull);

    await create('phone-primary-pw', 'phone-primary-pw');
    for (
      var i = 0;
      i < 60 && find.byKey(const Key('tsm-mobile-tabs')).evaluate().isEmpty;
      i++
    ) {
      await wait(tester, 1);
    }
    expect(find.byKey(const Key('tsm-mobile-tabs')), findsOneWidget);
    expect(server.bytesAt(repo, 'primary.kdbx'), isNotNull);
    expect(
      preferences.read(TomSecretsMobileKeys.primary),
      'github:$repo/primary.kdbx',
    );
    // The phone's device record goes to GitHub after the unlock, on the
    // GitHub client's timer.
    await tester.pump(const Duration(seconds: 10));
    await wait(tester, 4);
  });

  testWidgets('by hand at a vault: the phone is set up and the unlock screen '
      'opens it', (tester) async {
    size(tester, const Size(400, 860));
    const plain = 'github:$demoRepo/plain.kdbx';
    await tester.runAsync(
      () => demo.put(
        plain,
        DemoVaults.vault(
          'primary',
          Credentials(ProtectedValue.fromString('plain-demo-pw')),
          const {},
        ),
      ),
    );
    await byHand(tester, locator: plain);
    expect(setupError(tester), isNull);
    expect(preferences.read(TomSecretsMobileKeys.primary), plain);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
  });

  testWidgets('"Try the demo vault": one tap writes a demo vault of the '
      'user\'s own into the demo repository, sets the phone up with it, '
      'unlocks it with the public password and shows the demo banner', (
    tester,
  ) async {
    // Tall enough that the card under the form is built (a lazy list).
    size(tester, const Size(400, 1600));
    const slug = '$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository';
    server.commitFiles(slug, {'README.md': '# The demo vault'});
    await tester.pumpWidget(app());
    await wait(tester, 1);
    await tester.ensureVisible(find.byKey(const Key('tsm-mobile-setup-demo')));
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-demo')));
    for (
      var i = 0;
      i < 60 && find.byKey(const Key('tsm-mobile-tabs')).evaluate().isEmpty;
      i++
    ) {
      await wait(tester, 1);
    }
    expect(setupError(tester), isNull);
    final own = preferences.read(TomSecretsMobileKeys.primary)!;
    expect(own, startsWith('github:$slug/demos/demo-'));
    expect(
      server.bytesAt(slug, own.substring('github:$slug/'.length)),
      isNotNull,
      reason: 'written to the demo repository',
    );
    expect(
      await tester.runAsync(
        () => keychain.read(
          tomSecretsGitHubTokenHandle(
            tomSecretsDemoVaultOwner,
            tomSecretsDemoVaultRepository,
          ),
        ),
      ),
      'demo-vault-token',
    );
    expect(find.byKey(const Key('tsm-mobile-tabs')), findsOneWidget);
    expect(find.byKey(const Key('tsm-demo-banner')), findsOneWidget);
    expect(
      find.textContaining('Demo vault: anything you store here is public.'),
      findsOneWidget,
    );
  });

  testWidgets('"Try the demo vault" when the demo cannot be fetched: it '
      'says why and sets nothing up', (tester) async {
    // Tall enough that the error below the form is built (a lazy list).
    size(tester, const Size(400, 1600));
    var setUp = false;
    await tester.pumpWidget(
      MaterialApp(
        home: inPackage(
          () => TomSecretsMobileSetupScreen(
            setup: TomSecretsMobileSetup(
              preferences: preferences,
              keychain: keychain,
              httpClient: net,
              githubBaseUrl: FakeGitHubServer.baseUrl,
            ),
            demoToken: () async => throw const TomSecretsDemoVaultException(
              'GitHub cannot be reached to fetch the demo vault.',
            ),
            onSetUp: ({unlockWith}) => setUp = true,
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.byKey(const Key('tsm-mobile-setup-demo')));
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-demo')));
    await wait(tester, 2);
    expect(
      setupError(tester),
      'GitHub cannot be reached to fetch the demo vault.',
    );
    expect(setUp, isFalse);
    expect(preferences.read(TomSecretsMobileKeys.primary), isNull);
  });

  testWidgets('by hand at a place that cannot be used: it says why, and '
      'nothing is set up', (tester) async {
    size(tester, const Size(400, 860));
    server.commitFiles(demoRepo, {'notes.kdbx': 'a note'});
    await byHand(tester, locator: 'github:$demoRepo/notes.kdbx');
    expect(setupError(tester), contains('is not a vault'));

    await byHand(tester, locator: 'github:al-the-bear/no-such/primary.kdbx');
    expect(
      setupError(tester),
      contains('GitHub knows no repository al-the-bear/no-such'),
    );

    server.canned.add(
      http.Response(jsonEncode({'message': 'Bad credentials'}), 401),
    );
    await byHand(tester, locator: demoPrimary, token: 'wrong-token');
    expect(setupError(tester), contains('GitHub refused the token'));

    net.down = true;
    await byHand(tester, locator: demoPrimary);
    expect(setupError(tester), contains('check the network'));

    expect(preferences.read(TomSecretsMobileKeys.primary), isNull);
    expect(find.byKey(const Key('tsm-mobile-setup-save')), findsOneWidget);
    expect(find.byKey(const Key('tsm-mobile-setup-free')), findsNothing);
  });

  testWidgets('the app\'s own groups (.tom-secrets, the metadata entries) '
      'are in no list and no search; Settings › "Show the app\'s own '
      'groups" lists them with a lock, read-only', (tester) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await unlock(tester);
    final session = Provider.of<TomSecretsSession>(
      tester.element(find.byKey(const Key('tsm-mobile-tabs'))),
      listen: false,
    );
    List<TomSecretsEntryView> product() => [
      for (final v in session.browsable)
        if (v.isProduct) v,
    ];
    // The lock an entry of the product's own carries in a list.
    final row = find.byWidgetPredicate(
      (w) =>
          w is Icon &&
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'tsm-mobile-entry-product-',
          ),
    );
    expect(session.showProductGroups, isFalse);
    expect(product(), isEmpty);
    expect(session.index.where((v) => v.isProduct), isEmpty);

    // The search lists every entry: none of the product's.
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('tsm-mobile-entry-$tomSecretsMetadataTitle')),
      findsNothing,
    );
    expect(row, findsNothing);
    for (final word in const ['tom-secrets', 'team', 'fleet']) {
      await tester.enterText(find.byKey(const Key('tsm-mobile-search')), word);
      await tester.pump();
      expect(
        session.listResults.where((v) => v.groups.isNotEmpty),
        isEmpty,
        reason: 'nothing out of a product group: $word',
      );
      expect(
        session.listResults.map((v) => v.title),
        isNot(contains(tomSecretsMetadataTitle)),
      );
    }
    await tester.enterText(find.byKey(const Key('tsm-mobile-search')), '');

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('tsm-mobile-show-product'));
    await tester.dragUntilVisible(
      toggle,
      find.byKey(const Key('tsm-mobile-settings')),
      const Offset(0, -100),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(inner<SwitchListTile>(toggle)).value,
      isFalse,
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(session.showProductGroups, isTrue);
    final shown = product();
    expect(shown, isNotEmpty);
    expect(
      shown.map((v) => v.title),
      contains(tomSecretsMetadataTitle),
      reason: 'each vault\'s metadata entry',
    );
    expect(
      shown.where((v) => v.groups.firstOrNull == tomSecretsProductGroup),
      isNotEmpty,
      reason: 'the further vaults\' keys in the primary',
    );
    expect(session.index.where((v) => v.isProduct), isEmpty);

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-search')),
      tomSecretsProductGroup,
    );
    await tester.pumpAndSettle();
    expect(row, findsWidgets);
    await tester.tap(row.first);
    await tester.pumpAndSettle();
    expect(find.byType(TomSecretsEntryEditor), findsOneWidget);
    expect(
      find.text(tomSecretsUiText(tomSecretsProductReadOnly)),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-field-title'))),
          )
          .readOnly,
      isTrue,
    );
  });

  testWidgets('the breach check runs at the unlock and says so with "Turn '
      'off breach check"; Settings opens Health and has the switch', (
    tester,
  ) async {
    var asked = 0;
    breach = TomSecretsBreachCheck(
      client: MockClient((request) async {
        asked++;
        expect(request.url.host, 'api.pwnedpasswords.com');
        expect(request.url.pathSegments.last, hasLength(5));
        expect(request.headers['Add-Padding'], 'true');
        return http.Response('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA:0', 200);
      }),
    );
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await unlock(tester);
    expect(asked, greaterThan(0));
    expect(find.byKey(const Key('tsm-mobile-breach-run')), findsOneWidget);
    expect(find.textContaining('Breach check: nothing found'), findsOneWidget);
    expect(find.text('Turn off breach check'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('tsm-mobile-breach-check'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(inner<SwitchListTile>(toggle)).value,
      isTrue,
    );
    final health = find.byKey(const Key('tsm-mobile-health'));
    // The settings list builds lazily: scroll back up to the row.
    await tester.dragUntilVisible(
      health,
      find.byKey(const Key('tsm-mobile-settings')),
      const Offset(0, 100),
    );
    await tester.pumpAndSettle();
    await tester.tap(health);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-health')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-health-breach-switch')));
    await wait(tester);
    expect(preferences.read(TomSecretsHealthPreferenceKeys.breachCheck), 'off');
  });

  testWidgets('the Settings search (tsm_ux5): a keyword shows only the '
      'matching settings, Enter goes to the first and focuses it, clearing '
      'shows everything; no match offers the user guide', (tester) async {
    size(tester, const Size(400, 900));
    await setUpByPairing(tester);
    await unlock(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    Finder setting(String id) =>
        find.byKey(Key('tsm-setting-$id'), skipOffstage: false);
    bool shown(String id) => tester.widget<Visibility>(setting(id)).visible;
    final field = find.byKey(const Key('tsm-settings-search-field'));
    expect(
      tester.widget<TextField>(inner<TextField>(field)).decoration!.hintText,
      'Search settings',
    );

    await tester.enterText(field, 'clipboard');
    await tester.pumpAndSettle();
    expect(shown(TomSecretsMobileKeys.clipboardSeconds), isTrue);
    expect(shown('breach-check'), isFalse);
    expect(shown('biometric'), isFalse);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus!.context!;
    final anchor = tester.element(
      setting(TomSecretsMobileKeys.clipboardSeconds),
    );
    var inside = false;
    focused.visitAncestorElements((e) {
      if (e == anchor) inside = true;
      return !inside;
    });
    expect(inside, isTrue, reason: 'the setting has the focus');

    await tester.tap(find.byKey(const Key('tsm-settings-search-clear')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(inner<TextField>(field)).controller!.text,
      isEmpty,
    );
    expect(shown('breach-check'), isTrue);
    expect(shown('biometric'), isTrue);

    await tester.enterText(field, 'zebra');
    await tester.pumpAndSettle();
    expect(find.text('No setting matches "zebra".'), findsOneWidget);
  });

  testWidgets('every setting widget of the phone\'s Settings is inside a '
      'setting of the index (the index test at run time)', (tester) async {
    // Tall enough that the lazy list builds every row.
    size(tester, const Size(400, 4000));
    await setUpByPairing(tester);
    await unlock(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final controls = find.descendant(
      of: find.byKey(const Key('tsm-mobile-settings')),
      matching: find.byWidgetPredicate(tomSecretsIsSettingControl),
    );
    final loose = <String>[];
    for (final element in controls.evaluate()) {
      var anchored = false;
      element.visitAncestorElements((e) {
        if (e.widget is TomSecretsSetting) anchored = true;
        return !anchored;
      });
      if (!anchored) loose.add('${element.widget.key ?? element.widget}');
    }
    expect(controls.evaluate(), isNotEmpty);
    expect(loose, isEmpty, reason: 'settings without an index entry: $loose');
  });

  test('the index test over the source: every setting widget of the '
      'phone\'s Settings is inside a TomSecretsSetting of the index', () {
    final source = File('lib/src/mobile_settings_view.dart').readAsStringSync();
    expect(tomSecretsLooseSettingWidgets(source), isEmpty);
    expect(
      tomSecretsUnknownSettingIds(
        source,
        tomSecretsMobileSettingsIndex.map((e) => e.id),
      ),
      isEmpty,
    );
    final ids = tomSecretsMobileSettingsIndex.map((e) => e.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    final elements = tomSecretsMobileSettingsIndex.map((e) => e.title);
    expect(
      elements.toSet(),
      hasLength(ids.length),
      reason: 'elements are unique',
    );
  });

  // The layout check (tsm_ux6): every tab and an open entry at a phone's
  // and a tablet's size, scrolled through: no controls closer than 8 px,
  // no cut label, no overflow.
  // In every language the app is written in (tsm_i18n12): the assembled
  // texts of that language and Material's in its locale.
  for (final language in tomSecretsLanguages) {
    for (final layout in const [Size(400, 860), Size(800, 1100)]) {
      final at = '$language ${layout.width.toInt()} x ${layout.height.toInt()}';
      testWidgets('the layout at $at: no crowded controls, no cut label, no '
          'overflow (tsm_ux6)', (tester) async {
        size(tester, layout);
        final texts = appTexts(language: language);
        TomTextResourceProvider.setAppResourceProvider(
          TomTextResourceProvider.from(texts),
        );
        addTearDown(
          () => TomTextResourceProvider.setAppResourceProvider(
            TomTextResourceProvider.from(appTexts()),
          ),
        );
        final shown = TomSecretsLanguage(
          app: tomSecretsMobileResourcesApp,
          preferences: TomSecretsMemoryPreferences(),
          preferenceKey: TomSecretsLanguage.mobilePreferenceKey,
          systemLocales: [Locale(language)],
          install: (_, _) async {},
        );
        await shown.start();
        addTearDown(shown.uninstall);
        final tabs =
            (texts['mobile'] as Map<String, dynamic>)['shell']['tabs']
                as Map<String, dynamic>;
        String tab(String name) =>
            (tabs['${name}Text'] as Map<String, dynamic>)['label'] as String;
        await setUpByPairing(tester);
        await unlock(tester);
        final screen = Offset.zero & layout;
        final found = <String>{};
        void check(String where) {
          final root = tester.binding.rootElement!;
          found.addAll([
            for (final c in tomSecretsCrowdedControls(root, screen))
              '$at $where: crowded: $c',
            for (final t in tomSecretsCutTexts(root, screen))
              '$at $where: cut: $t',
          ]);
        }

        Future<void> scrolled(String where) async {
          check(where);
          final scrollables = find.byType(Scrollable).evaluate().toList()
            ..sort((a, b) {
              final sa = (a.renderObject! as RenderBox).size;
              final sb = (b.renderObject! as RenderBox).size;
              return (sb.width * sb.height).compareTo(sa.width * sa.height);
            });
          final main = scrollables.firstOrNull;
          if (main != null) {
            final position =
                ((main as StatefulElement).state as ScrollableState).position;
            for (
              var i = 0;
              i < 30 && position.pixels < position.maxScrollExtent;
              i++
            ) {
              position.jumpTo(
                (position.pixels + position.viewportDimension * 0.7).clamp(
                  0,
                  position.maxScrollExtent,
                ),
              );
              await tester.pumpAndSettle();
              check(where);
            }
          }
          final error = tester.takeException();
          if (error != null) found.add('$at $where: overflow or error: $error');
        }

        for (final name in const [
          'vaults',
          'search',
          'generator',
          'settings',
        ]) {
          final label = tab(name);
          final destination = find.text(label).last;
          if (destination.evaluate().isEmpty) continue;
          await tester.tap(destination);
          await tester.pumpAndSettle();
          await wait(tester, 2);
          await scrolled(label);
        }
        // An open entry.
        await tester.tap(find.text(tab('search')).last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('tsm-mobile-search')),
          'Api',
        );
        await tester.pumpAndSettle();
        final api = find.byKey(const Key('tsm-mobile-entry-Api'));
        if (api.evaluate().isNotEmpty) {
          await tester.tap(api.first);
          await tester.pumpAndSettle();
          await wait(tester, 2);
          await scrolled('entry');
        }
        expect(found, isEmpty, reason: found.join('\n'));
      });
    }
  }

  testWidgets('Settings › Language switches the texts at once, the open '
      'screen included; the choice holds after a restart (tsm_i18n12)', (
    tester,
  ) async {
    size(tester, const Size(400, 860));
    final language = TomSecretsLanguage(
      app: tomSecretsMobileResourcesApp,
      preferences: preferences,
      preferenceKey: TomSecretsLanguage.mobilePreferenceKey,
      systemLocales: const [Locale('en', 'GB')],
    );
    await tester.runAsync(language.start);
    addTearDown(() {
      language.uninstall();
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from(appTexts()),
      );
    });
    await setUpByPairing(
      tester,
      root: TomSecretsAppResourcesRoot(scope: tomSecretsMobileScope, app: app),
    );
    await unlock(tester);
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    final picker = find.byKey(const Key('tsm-language'));
    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-language-fr')).last);
    for (var i = 0; i < 5 && language.code != 'fr'; i++) {
      await wait(tester, 1);
    }
    await tester.pumpAndSettle();
    expect(language.code, 'fr');
    expect(preferences.read('mobile.language'), 'fr');
    // The bottom bar and the open Settings read French now, no restart.
    expect(find.text('Réglages'), findsWidgets);
    expect(find.text('Settings'), findsNothing);
    expect(find.text('Français'), findsOneWidget);

    // The next start, on a phone in German: the choice holds.
    language.uninstall();
    final again = TomSecretsLanguage(
      app: tomSecretsMobileResourcesApp,
      preferences: preferences,
      preferenceKey: TomSecretsLanguage.mobilePreferenceKey,
      systemLocales: const [Locale('de', 'DE')],
      install: (_, _) async {},
    );
    await again.start();
    addTearDown(again.uninstall);
    expect(again.code, 'fr');
  });

  testWidgets('the setup page offers the language first, the system '
      'language preselected (tsm_i18n12)', (tester) async {
    size(tester, const Size(400, 860));
    final language = TomSecretsLanguage(
      app: tomSecretsMobileResourcesApp,
      preferences: preferences,
      preferenceKey: TomSecretsLanguage.mobilePreferenceKey,
      systemLocales: const [Locale('ja'), Locale('es', 'MX')],
      install: (_, _) async {},
    );
    await language.start();
    addTearDown(language.uninstall);
    await tester.pumpWidget(app());
    await wait(tester, 1);
    expect(find.byKey(const Key('tsm-language')), findsOneWidget);
    expect(find.text('Español'), findsOneWidget);
    expect(preferences.read('mobile.language'), isNull);
  });

  testWidgets('tablet widths: a rail with the list and the entry side by '
      'side; above 900 the three panes', (tester) async {
    size(tester, const Size(800, 1100));
    await setUpByPairing(tester);
    await unlock(tester);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byKey(const Key('tsm-mobile-tabs')), findsNothing);
    expect(find.text('Pick an entry'), findsOneWidget);
    final api = find.byKey(const Key('tsm-mobile-entry-Api'));
    expect(tester.widget<ListTile>(inner<ListTile>(api)).selected, isFalse);
    await tester.tap(api);
    await tester.pumpAndSettle();
    expect(find.byType(TomSecretsEntryEditor), findsOneWidget);
    // The list marks the entry that is open beside it, and no other.
    expect(tester.widget<ListTile>(inner<ListTile>(api)).selected, isTrue);
    expect(
      tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byKey(const Key('tsm-mobile-entries')),
              matching: find.byType(ListTile),
            ),
          )
          .where((t) => t.selected),
      hasLength(1),
    );

    tester.view.physicalSize = const Size(1300, 900);
    await tester.pumpAndSettle();
    expect(find.byType(TomSecretsVaultBrowser), findsOneWidget);
  });

  testWidgets('the first password keeps a saved item; the next unlock is '
      'by Face ID; the switch turns it off for good', (tester) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await unlock(tester);
    final handle = TomSecretsOsUnlock.handleOf('primary');
    expect(gated.lifetimeOf(handle), TomGatedLifetime.saved);

    // Locked, the unlock screen asks Face ID at once and the vaults open
    // again without the password.
    final prompts = gated.prompts.length;
    await tester.tap(find.byKey(const Key('tsm-mobile-lock')));
    await wait(tester, 16);
    expect(gated.prompts.length, prompts + 1);
    expect(find.byKey(const Key('tsm-mobile-vault-team')), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-setting-biometric')));
    await wait(tester, 4);
    expect(gated.lifetimeOf(handle), isNull);
    expect(preferences.read(TomSecretsMobileKeys.biometric), 'off');

    await tester.tap(find.byKey(const Key('tsm-mobile-lock')));
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-unlock-os')), findsNothing);
    await unlock(tester);
    expect(gated.lifetimeOf(handle), isNull);
  });

  testWidgets('in the background past the lock timeout the app locks', (
    tester,
  ) async {
    size(tester, const Size(400, 860));
    await preferences.write(TomSecretsMobileKeys.lockSeconds, '0');
    // Without the biometric unlock, so the lock shows the password screen
    // (with it, the screen asks Face ID at once).
    await preferences.write(TomSecretsMobileKeys.biometric, 'off');
    await setUpByPairing(tester);
    await unlock(tester);
    expect(find.byKey(const Key('tsm-mobile-vault-team')), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await wait(tester, 4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
  });

  testWidgets('a copied password goes through the mobile clipboard and is '
      'cleared after the clipboard timeout', (tester) async {
    size(tester, const Size(400, 860));
    await preferences.write(TomSecretsMobileKeys.clipboardSeconds, '1');
    await setUpByPairing(tester);
    await unlock(tester);
    await tester.tap(find.text('Generator'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-generate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-use-generated')));
    await tester.pumpAndSettle();
    final made = tester
        .widget<SelectableText>(
          inner<SelectableText>(find.byKey(const Key('tsm-mobile-generated'))),
        )
        .data!;
    await tester.tap(find.text('Copy'));
    await wait(tester, 1);
    expect(clipboard.held, made);
    await tester.pump(const Duration(seconds: 2));
    await wait(tester, 1);
    expect(clipboard.held, isNull);
  });

  testWidgets('"Set this device up again" goes back to the setup screen', (
    tester,
  ) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await unlock(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-mobile-forget')),
      100,
      // The settings list, not the search field above it.
      scrollable: find
          .descendant(
            of: find.byKey(const Key('tsm-mobile-settings')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Clear of the bottom bar before the tap.
    await tester.ensureVisible(find.byKey(const Key('tsm-mobile-forget')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-forget')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up again'));
    await wait(tester, 4);
    expect(find.byKey(const Key('tsm-mobile-setup-pair')), findsOneWidget);
    expect(preferences.read(TomSecretsMobileKeys.primary), isNull);
  });

  testWidgets('two days before the iOS build stops starting, the shell asks '
      'for a reinstall', (tester) async {
    size(tester, const Size(400, 860));
    expiry = DateTime.now().add(const Duration(days: 5));
    await setUpByPairing(tester);
    await unlock(tester);
    expect(find.byKey(const Key('tsm-mobile-reinstall')), findsNothing);

    expiry = DateTime.now().add(const Duration(hours: 30));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    // The next start unlocks with the item kept behind Face ID.
    await wait(tester, 16);
    expect(find.byKey(const Key('tsm-mobile-reinstall')), findsOneWidget);
    expect(find.textContaining('install it again from Xcode'), findsOneWidget);
  });

  Future<void> nameDevice(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-device')),
      'iphone',
    );
  }

  testWidgets('the desktop\'s QR code fills the address nearest the phone '
      'and the code; Pair receives from there', (tester) async {
    size(tester, const Size(400, 860));
    await nameDevice(tester);
    final code = TomSecretsPairingCode.generate();
    scanner.next = TomSecretsPairingInvitation(
      addresses: ['192.168.1.20', '10.8.0.2'],
      port: 47900,
      code: code,
    ).text;
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-scan')));
    await wait(tester, 2);
    expect(scanner.titles, ['Scan the desktop\'s code']);
    expect(find.byKey(const Key('tsm-mobile-setup-scanned')), findsOneWidget);
    String field(String key) => tester
        .widget<TextField>(inner<TextField>(find.byKey(Key(key))))
        .controller!
        .text;
    expect(field('tsm-mobile-setup-address'), '10.8.0.2:47900');
    expect(field('tsm-mobile-setup-code'), code.text);
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 6);
    expect(paired, ['iphone@10.8.0.2:47900']);
    expect(codes, [code.text]);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
  });

  testWidgets('a desktop\'s QR code for a pairing on a GitHub relay alone '
      '(part-relay): the code and relay filled, the phone\'s own token asked '
      'for, the pairing through the relay, that token kept', (tester) async {
    // Tall enough for the relay's token field, the button and the
    // refusal below it (the list builds lazily).
    size(tester, const Size(400, 1100));
    await nameDevice(tester);
    final code = TomSecretsPairingCode(42, ['guitar', 'orbit']);
    scanner.next = TomSecretsPairingInvitation(
      addresses: const [],
      port: 0,
      code: code,
      relay: TomSecretsRelayId.parse('github:$demoRepo'),
    ).text;
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-scan')));
    await wait(tester, 2);
    String field(String key) => tester
        .widget<TextField>(inner<TextField>(find.byKey(Key(key))))
        .controller!
        .text;
    expect(field('tsm-mobile-setup-address'), isEmpty);
    expect(field('tsm-mobile-setup-code'), code.text);
    expect(field('tsm-mobile-setup-relay'), 'github:$demoRepo');
    expect(find.textContaining('also pairs through github:'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-mobile-setup-relay-token')),
      findsOneWidget,
    );
    // Below the fold with the relay's token field: the list builds lazily.
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-mobile-setup-pair')),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 2);
    expect(find.textContaining('needs this device\'s token'), findsOneWidget);
    expect(paired, isEmpty);

    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-relay-token')),
      'github_pat_demo_phone',
    );
    await tester.ensureVisible(find.byKey(const Key('tsm-mobile-setup-pair')));
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 6);
    expect(paired, ['iphone@github:$demoRepo']);
    expect(codes, [code.text]);
    final [owner, repository] = demoRepo.split('/');
    expect(
      await keychain.read(tomSecretsGitHubTokenHandle(owner, repository)),
      'github_pat_demo_phone',
    );
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);
  });

  testWidgets('another QR code is refused; closing the camera changes '
      'nothing', (tester) async {
    size(tester, const Size(400, 860));
    await nameDevice(tester);
    scanner.next = 'otpauth://totp/x?secret=JBSWY3DPEHPK3PXP';
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-scan')));
    await wait(tester, 2);
    expect(
      find.textContaining('That is not a desktop\'s pairing code'),
      findsOneWidget,
    );
    scanner.next = null;
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-scan')));
    await wait(tester, 2);
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-mobile-setup-address'))),
          )
          .controller!
          .text,
      isEmpty,
    );
    expect(paired, isEmpty);
  });

  testWidgets('on the same network the code alone finds the desktop by its '
      'announcement', (tester) async {
    size(tester, const Size(400, 860));
    final code = TomSecretsPairingCode.generate();
    lan.adverts.add(
      TomSecretsPairingAdvert(
        device: 'mbp',
        number: code.number,
        port: 47911,
        addresses: const ['192.168.1.20', '10.8.0.2'],
      ),
    );
    await nameDevice(tester);
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-code')),
      code.text,
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 6);
    expect(paired, ['iphone@10.8.0.2:47911']);
  });

  testWidgets('no window with that number on the network: the address is '
      'asked for', (tester) async {
    size(tester, const Size(400, 860));
    await nameDevice(tester);
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-setup-code')),
      TomSecretsPairingCode.generate().text,
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 4);
    expect(lan.browsed, 1);
    expect(find.textContaining('No machine on this network'), findsOneWidget);
    expect(paired, isEmpty);
  });

  testWidgets('the entry editor on the phone scans a TOTP code', (
    tester,
  ) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await unlock(tester);
    await tester.tap(find.byKey(const Key('tsm-mobile-vault-team')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-entry-Api')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-otp-scan')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    scanner.next = 'otpauth://totp/Demo?secret=JBSWY3DPEHPK3PXP';
    await tester.tap(find.byKey(const Key('tsm-otp-scan')));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-field-otp'))),
          )
          .controller!
          .text,
      'otpauth://totp/Demo?secret=JBSWY3DPEHPK3PXP',
    );
  });

  testWidgets('Settings lists the vaults with their locators and adds a file '
      'as a vault; the vault list shows each fetch\'s size', (tester) async {
    size(tester, const Size(400, 860));
    documents.files['doc-1'] = (await tester.runAsync(
      () => DemoVaults.vault(
        'notes',
        Credentials(ProtectedValue.fromString('notes-pw')),
        {'Wifi': 'demo-wifi'},
      ).save(),
    ))!;
    documents.nextVault = const TomSecretsPickedDocument(
      id: 'doc-1',
      name: 'Notes.kdbx',
    );
    await setUpByPairing(tester);
    await unlock(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-mobile-vault-team')),
        matching: find.textContaining(RegExp(r'fetched just now \(\d+ KB\)')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    // Below the search field: scrolled to.
    await tester.dragUntilVisible(
      find.byKey(const Key('tsm-mobile-vault-locator-team')),
      find.byKey(const Key('tsm-mobile-settings')),
      const Offset(0, -100),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-mobile-vault-locator-team')),
        matching: find.text(demoTeam),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-mobile-add-file-vault')),
      100,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('tsm-mobile-settings')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Clear of the bottom bar before the tap.
    await tester.ensureVisible(
      find.byKey(const Key('tsm-mobile-add-file-vault')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-add-file-vault')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(
              find.byKey(const Key('tsm-mobile-file-vault-name')),
            ),
          )
          .controller!
          .text,
      'notes',
    );
    expect(
      tester
              .getRect(find.byKey(const Key('tsm-mobile-file-vault-password')))
              .top -
          tester
              .getRect(find.byKey(const Key('tsm-mobile-file-vault-name')))
              .bottom,
      greaterThanOrEqualTo(10),
      reason: 'the password field stands clear of the name field',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-mobile-file-vault-password')),
      'notes-pw',
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-file-vault-add')));
    await tester.pumpAndSettle();
    await writing(tester, find.textContaining('Notes.kdbx is'));
    expect(find.text('Notes.kdbx is the vault notes.'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-mobile-tabs')),
        matching: find.text('Vaults'),
      ),
    );
    await tester.pumpAndSettle();
    await wait(tester, 4);
    expect(find.byKey(const Key('tsm-mobile-vault-notes')), findsOneWidget);
  });

  testWidgets('attachments: added from the documents, handed to the share '
      'sheet', (tester) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await unlock(tester);
    await tester.tap(find.byKey(const Key('tsm-mobile-vault-team')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-entry-Api')));
    await tester.pumpAndSettle();
    documents.nextFile = (
      name: 'cert.pem',
      bytes: Uint8List.fromList(utf8.encode('demo certificate')),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-attachment-add')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(TomSecretsEntryEditor),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('tsm-attachment-add')));
    final share = find.byKey(const Key('tsm-attachment-save-cert.pem'));
    await writing(tester, share);
    expect(share, findsOneWidget);
    expect(
      tester.widget<IconButton>(inner<IconButton>(share)).tooltip,
      'Share…',
    );
    await tester.tap(share);
    await wait(tester, 1);
    expect(documents.shared.single.$1, 'cert.pem');
    expect(utf8.decode(documents.shared.single.$2), 'demo certificate');
    await saved(tester);
  });

  testWidgets('the GitHub token\'s reminder two weeks ahead opens Settings', (
    tester,
  ) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    await TomSecretsMobileSettings(preferences).setPairedTokenExpiries({
      demoRepo: DateTime.now().add(const Duration(days: 9)),
    });
    await unlock(tester);
    expect(find.byKey(const Key('tsm-reminder-banner')), findsOneWidget);
    expect(
      find.textContaining('the GitHub token for $demoRepo'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-reminder-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-mobile-settings')), findsOneWidget);
  });

  testWidgets('no network at the unlock: the screen says the unlock is tried '
      'again, and opens by itself once the network is back', (tester) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    net.down = true;
    await unlock(tester);
    expect(
      find.textContaining('tried again by itself when the network is back'),
      findsOneWidget,
    );
    net.down = false;
    // The engine tries again every 15 seconds (on the fake clock).
    for (
      var i = 0;
      i < 40 && find.byKey(const Key('tsm-mobile-tabs')).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(seconds: 1));
      await wait(tester, 1);
    }
    expect(find.byKey(const Key('tsm-mobile-tabs')), findsOneWidget);
  });

  testWidgets('a refused GitHub token: the unlock screen sets the device up '
      'again', (tester) async {
    size(tester, const Size(400, 860));
    await setUpByPairing(tester);
    expect(
      find.byKey(const Key('tsm-mobile-unlock-setup-again')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-unlock-setup-again')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-mobile-unlock-setup-again-go')));
    await wait(tester, 4);
    expect(find.byKey(const Key('tsm-mobile-setup-pair')), findsOneWidget);
    expect(preferences.read(TomSecretsMobileKeys.primary), isNull);
  });

  group('texts and grades (tsm_i18n10)', () {
    // The settings list, not the search field above it.
    Finder settingsList() => find
        .descendant(
          of: find.byKey(const Key('tsm-mobile-settings')),
          matching: find.byType(Scrollable),
        )
        .first;

    Future<void> openSettings(WidgetTester tester) async {
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
    }

    Future<void> scrollTo(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(finder, 100, scrollable: settingsList());
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    bool shown(WidgetTester tester, String id) => tester
        .widget<Visibility>(
          find.byKey(Key('tsm-setting-$id'), skipOffstage: false),
        )
        .visible;

    /// A change of the team vault's Api entry saved while GitHub cannot be
    /// reached: it waits, not written.
    Future<void> unwrittenChange(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('tsm-mobile-vault-team')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-mobile-entry-Api')));
      await tester.pumpAndSettle();
      net.down = true;
      await tester.enterText(
        find.byKey(const Key('tsm-field-notes')),
        'Rotated on Monday.',
      );
      await tester.pump();
      final save = find.byKey(const Key('tsm-save-entry'));
      await tester.scrollUntilVisible(
        save,
        200,
        scrollable: find
            .descendant(
              of: find.byType(TomSecretsEntryEditor),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(save);
      await wait(tester, 6);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await writing(tester, find.textContaining('not written to GitHub'));
    }

    testWidgets('the setup screen mounted under another scope reads its '
        'texts there, by hand and pairing', (tester) async {
      installTexts(at: ['a.b'], onlyThere: true);
      size(tester, const Size(400, 860));
      server.commitFiles(demoRepo, {'notes.kdbx': 'a note'});
      await byHand(tester, locator: 'github:$demoRepo/notes.kdbx', at: 'a.b');
      expect(find.text('Set up Tom Secrets Manager'), findsOneWidget);
      expect(find.text('Pair with a desktop'), findsOneWidget);
      expect(find.text('By hand'), findsOneWidget);
      expect(find.text('Primary vault'), findsOneWidget);
      expect(find.text('Set up'), findsOneWidget);
      expect(
        setupError(tester),
        startsWith('The file at github:$demoRepo/notes.kdbx is not a vault'),
      );
      expect(shownIds(), isEmpty);

      await tester.tap(find.text('Pair with a desktop'));
      await tester.pumpAndSettle();
      expect(find.text("Scan the desktop's code"), findsOneWidget);
      expect(find.text('Pair'), findsOneWidget);
      expect(shownIds(), isEmpty);
      scanner.next = TomSecretsPairingInvitation(
        addresses: ['10.8.0.2'],
        port: 47900,
        code: TomSecretsPairingCode.generate(),
      ).text;
      await tester.tap(find.byKey(const Key('tsm-mobile-setup-scan')));
      await wait(tester, 2);
      expect(scanner.titles, ["Scan the desktop's code"]);
    });

    testWidgets('a policy hides the setup\'s scan button, makes the device '
        'name read-only and refuses Pair', (tester) async {
      await installPolicy({
        'mobile.setup.pair.scanButton': 'none',
        'mobile.setup.page.deviceField': 'read',
      });
      size(tester, const Size(400, 860));
      await tester.pumpWidget(app());
      await wait(tester, 1);
      expect(find.byKey(const Key('tsm-mobile-setup-pair')), findsOneWidget);
      expect(find.text("Scan the desktop's code"), findsNothing);
      expect(
        absorbedAt(find.byKey(const Key('tsm-mobile-setup-device'))),
        findsWidgets,
      );
      expect(
        absorbedAt(find.byKey(const Key('tsm-mobile-setup-address'))),
        findsNothing,
      );
      await installPolicy({'mobile.setup.pair.pairButton': 'none'});
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('setup.pair.pairButton', () => ran = true)();
      expect(ran, isFalse);
    });

    testWidgets('the shell mounted under another scope reads its texts '
        'there: the bar, the tabs, a vault\'s fetch, the generator, the '
        'count of changes not written and the lock\'s question', (
      tester,
    ) async {
      installTexts(at: ['a.b'], onlyThere: true);
      size(tester, const Size(400, 860));
      await setUpByPairing(tester, at: 'a.b');
      await unlock(tester);
      expect(find.byKey(const Key('tsm-mobile-tabs')), findsOneWidget);
      expect(find.text('Tom Secrets'), findsOneWidget);
      for (final tab in ['Vaults', 'Search', 'Generator', 'Settings']) {
        expect(find.text(tab), findsWidgets, reason: tab);
      }
      expect(find.byTooltip('Lock'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-mobile-vault-team')),
          matching: find.textContaining('fetched just now'),
        ),
        findsOneWidget,
      );
      expect(shownIds(), isEmpty);

      await unwrittenChange(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-mobile-vault-team')),
          matching: find.textContaining('1 change not written to GitHub'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tsm-mobile-lock')));
      await tester.pumpAndSettle();
      expect(find.text('Not written to GitHub'), findsOneWidget);
      expect(
        find.textContaining('1 change is not written to GitHub yet.'),
        findsOneWidget,
      );
      expect(find.text('Discard'), findsOneWidget);
      expect(find.text('Write now'), findsOneWidget);
      expect(shownIds(), isEmpty);
      await tester.tap(find.byKey(const Key('tsm-mobile-lock-discard')));
      await wait(tester, 4);
      net.down = false;

      await unlock(tester);
      await tester.tap(find.text('Generator'));
      await tester.pumpAndSettle();
      expect(
        find.text('A password for something outside the vaults.'),
        findsOneWidget,
      );
      expect(find.text('Generate'), findsWidgets);
      expect(shownIds(), isEmpty);
    });

    testWidgets('a policy hides the lock\'s Discard, makes the search '
        'field read-only and refuses Lock', (tester) async {
      await installPolicy({
        'mobile.shell.lock.discardButton': 'none',
        'mobile.shell.search.vaultsSearchField': 'read',
      });
      size(tester, const Size(400, 860));
      await setUpByPairing(tester);
      await unlock(tester);
      await unwrittenChange(tester);
      await tester.tap(find.byKey(const Key('tsm-mobile-lock')));
      await tester.pumpAndSettle();
      expect(find.text('Not written to GitHub'), findsOneWidget);
      expect(find.text('Write now'), findsOneWidget);
      expect(find.text('Discard'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      net.down = false;

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(
        absorbedAt(find.byKey(const Key('tsm-mobile-search'))),
        findsWidgets,
      );
      await installPolicy({'mobile.shell.top.lockIconButton': 'none'});
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('shell.top.lockIconButton', () => ran = true)();
      expect(ran, isFalse);
    });

    testWidgets('Settings mounted under another scope reads its texts '
        'there; the search finds a setting by its title and its section\'s '
        'name', (tester) async {
      installTexts(at: ['a.b'], onlyThere: true);
      // Tall enough that the lazy list builds every row.
      size(tester, const Size(400, 4000));
      await setUpByPairing(tester, at: 'a.b');
      await unlock(tester);
      await openSettings(tester);
      expect(find.text('Unlock with Face ID'), findsOneWidget);
      expect(find.text('Clear the clipboard after'), findsOneWidget);
      expect(shownIds(), isEmpty);
      await scrollTo(tester, find.byKey(const Key('tsm-mobile-show-product')));
      expect(find.text("Show the app's own groups"), findsOneWidget);
      await scrollTo(tester, find.text('This device'));
      expect(find.text('iphone · the primary $demoPrimary'), findsOneWidget);

      final field = find.byKey(const Key('tsm-settings-search-field'));
      await tester.enterText(field, "Show the app's own groups");
      await tester.pumpAndSettle();
      expect(shown(tester, 'show-product'), isTrue);
      expect(shown(tester, 'breach-check'), isFalse);
      expect(shown(tester, 'biometric'), isFalse);

      await tester.enterText(field, 'Refresh and lock');
      await tester.pumpAndSettle();
      expect(shown(tester, TomSecretsMobileKeys.lockSeconds), isTrue);
      expect(shown(tester, TomSecretsMobileKeys.clipboardSeconds), isTrue);
      expect(shown(tester, 'show-product'), isFalse);
      expect(shown(tester, 'biometric'), isFalse);
      expect(shownIds(), isEmpty);
    });

    testWidgets('a policy hides "Set this device up again", makes "Show the '
        'app\'s own groups" read-only and refuses the confirmation', (
      tester,
    ) async {
      await installPolicy({
        'mobile.settings.device.forgetTile': 'none',
        'mobile.settings.vaults.showProductSwitch': 'read',
      });
      size(tester, const Size(400, 4000));
      await setUpByPairing(tester);
      await unlock(tester);
      await openSettings(tester);
      expect(find.text('Kept on this device'), findsOneWidget);
      expect(find.text('Set this device up again'), findsNothing);
      expect(
        absorbedAt(find.byKey(const Key('tsm-mobile-show-product'))),
        findsWidgets,
      );
      expect(
        absorbedAt(find.byKey(const Key('tsm-mobile-breach-check'))),
        findsNothing,
      );
      await installPolicy({
        'mobile.settings.device.forgetConfirmButton': 'none',
      });
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('settings.device.forgetConfirmButton', () => ran = true)();
      expect(ran, isFalse);
    });
  });
}

final class _Scanner implements TomSecretsCodeScanner {
  String? next;
  final List<String> titles = [];

  @override
  Future<String?> scan(BuildContext context, {required String title}) async {
    titles.add(title);
    return next;
  }
}

final class _Discovery implements TomSecretsPairingDiscovery {
  final List<TomSecretsPairingAdvert> adverts = [];
  int browsed = 0;

  @override
  Future<TomSecretsPairingAdvertising> advertise(
    TomSecretsPairingAdvert advert,
  ) => throw UnsupportedError('a phone does not give');

  @override
  Future<List<TomSecretsPairingAdvert>> browse({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    browsed++;
    return List.of(adverts);
  }
}
