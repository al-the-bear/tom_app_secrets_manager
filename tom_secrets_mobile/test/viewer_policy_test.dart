// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A restrictive policy over the app's assembled authorization catalogue
/// (ui_authorization.md § 5): the role `viewer` gets `destructive: none` and
/// `admin: read`, everything else its package default. The phone, set up by
/// a pairing and started again under the policy, is walked through its
/// shell tabs (the vaults with an entry open, search, the generator,
/// Settings with every section, the shares page): no element tagged
/// `destructive` shows, the `admin` elements shown are read-only, and no
/// destructive action of `ui` or `mobile` runs. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomWidgetSurface;
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/auth.dart';
import 'support/demo_vaults.dart';
import 'support/fake_documents.dart';
import 'support/net_switch.dart';
import 'support/scope.dart';

/// The viewer's policy: destructive elements hidden, admin ones read-only.
const Map<String, dynamic> viewerPolicy = {
  'roles': {
    'viewer': {
      'fallback': 'default',
      'tags': {'destructive': 'none', 'admin': 'read'},
    },
  },
};

/// The app's assembled catalogue: tom_secrets_ui under `ui`, this package
/// under `mobile`.
final Map<String, dynamic> catalogue =
    (jsonDecode(
              File(
                'assets/resources/tom_secrets_mobile_auth.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>)['catalogue']
        as Map<String, dynamic>;

/// The application paths (`ui.<id>`, `mobile.<id>`) of the catalogue's
/// elements whose node carries [tag], or inherits it from a declared
/// ancestor.
Set<String> taggedPaths(String tag) {
  final out = <String>{};
  void walk(Object? node, List<String> path, bool inherited) {
    if (node is! Map<String, dynamic>) return;
    final tags = node['tags'];
    final tagged = inherited || (tags is List && tags.contains(tag));
    if (tagged && path.length > 1) out.add(path.join('.'));
    for (final entry in node.entries) {
      if (entry.key == 'tags' || entry.key == 'default') continue;
      walk(entry.value, [...path, entry.key], tagged);
    }
  }

  walk(catalogue, const [], false);
  return out;
}

final Set<String> destructivePaths = taggedPaths('destructive');
final Set<String> adminPaths = taggedPaths('admin');

const _mounts = ['ui', 'mobile'];

/// The application path of the element [widget] stands for, when it is a
/// Tom widget of one of [paths]: its base path, or (a widget that resolves
/// its path when asked, outside the scope it was built in) its `tomId`
/// under either mount.
String? elementOf(Widget widget, Set<String> paths) {
  if (widget is! TomWidgetSurface) return null;
  final surface = widget as TomWidgetSurface;
  final path = surface.basePath;
  if (path != null && paths.contains(path)) return path;
  final id = surface.tomId;
  if (id == null) return null;
  if (path != null && _mounts.any((m) => path.startsWith('$m.'))) return null;
  for (final mount in _mounts) {
    if (paths.contains('$mount.$id')) return '$mount.$id';
  }
  return null;
}

/// Whether [element] puts anything on screen: a render box with an area.
bool shown(Element element) {
  final render = element.renderObject;
  return render is RenderBox &&
      render.hasSize &&
      render.size.width > 0 &&
      render.size.height > 0;
}

Iterable<Element> _elements(Set<String> paths) => find
    .byWidgetPredicate((w) => elementOf(w, paths) != null)
    .evaluate()
    .where(shown);

/// The destructive elements a Tom widget on screen shows.
List<String> shownDestructive() => [
  for (final e in _elements(destructivePaths))
    elementOf(e.widget, destructivePaths)!,
];

/// The admin elements shown that take input: no absorbing `AbsorbPointer`
/// at or above them.
List<String> editableAdmin() {
  final out = <String>[];
  for (final element in _elements(adminPaths)) {
    final at = find.byElementPredicate((e) => identical(e, element));
    final absorbed =
        absorbedAt(at).evaluate().isNotEmpty ||
        find
            .ancestor(
              of: at,
              matching: find.byWidgetPredicate(
                (w) => w is AbsorbPointer && w.absorbing,
              ),
            )
            .evaluate()
            .isNotEmpty;
    if (!absorbed) out.add(elementOf(element.widget, adminPaths)!);
  }
  return out;
}

/// The catalogue under [policy], for a principal holding the role `viewer`.
final class _ViewerAdapter implements TomAuthorizationAdapter {
  _ViewerAdapter(Map<String, dynamic>? policy)
    : _auth = TomCatalogueAuthorization.fromJson({
        'catalogue': catalogue,
        'policy': ?policy,
      });

  final TomCatalogueAuthorization _auth;

  @override
  TomAuthState resolveAuth(String resourceKeyPath) =>
      _auth.resolve(resourceKeyPath, const ['viewer']);
}

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Scanner implements TomSecretsCodeScanner {
  @override
  Future<String?> scan(BuildContext context, {required String title}) async =>
      null;
}

final class _Discovery implements TomSecretsPairingDiscovery {
  @override
  Future<TomSecretsPairingAdvertising> advertise(
    TomSecretsPairingAdvert advert,
  ) => throw UnsupportedError('a phone does not give');

  @override
  Future<List<TomSecretsPairingAdvert>> browse({
    Duration timeout = const Duration(seconds: 4),
  }) async => const [];
}

void main() {
  late FakeGitHubServer server;
  late DemoVaults demo;
  late TomInMemorySecretStore keychain;
  late TomInMemoryGatedSecretStore gated;
  late TomSecretsMemoryPreferences preferences;
  late NetSwitch net;
  late TomSecretsPairingPeerKeys giverKeys;

  setUpAll(() async {
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      approverKey: (await giver.approverKey()).publicKey,
    );
  });

  setUp(() async {
    server = FakeGitHubServer();
    demo = DemoVaults(server);
    await demo.seed();
    keychain = TomInMemorySecretStore();
    gated = TomInMemoryGatedSecretStore();
    preferences = TomSecretsMemoryPreferences();
    net = NetSwitch(server.client);
    final before = TomAuthorization.adapter;
    addTearDown(() => TomAuthorization.adapter = before);
  });

  Future<TomSecretsMobileReceived> receive({
    String? address,
    int? port,
    TomSecretsRelayId? relay,
    String? relayToken,
    required TomSecretsPairingCode code,
    required String device,
  }) async => (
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
      tokens: const [
        TomSecretsPairingToken(repository: demoRepo, token: demoToken),
      ],
    ),
    ownTokens: const <String, String>{},
    slotSecret: base64.encode(List.filled(32, 9)),
    serverRealm: null,
  );

  Widget app() => inPackage(
    () => TomSecretsMobileApp(
      profileExpiry: () async => null,
      preferences: preferences,
      keychain: keychain,
      platform: 'ios',
      gated: gated,
      biometricLabel: 'Face ID',
      clipboard: _Clipboard(),
      httpClient: net,
      githubBaseUrl: FakeGitHubServer.baseUrl,
      receive: receive,
      scanner: _Scanner(),
      documents: FakeDocuments(),
      discovery: _Discovery(),
      ownAddresses: () async => [InternetAddress('10.8.0.6')],
      demoToken: () async => 'demo-vault-token',
    ),
  );

  Future<void> wait(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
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

  /// Set up by a pairing under the app's own policy (the setup is the
  /// administrator's), then started again under the viewer's and unlocked.
  Future<void> viewerUnlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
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
    await tester.tap(find.byKey(const Key('tsm-mobile-setup-pair')));
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-unlock-passphrase')), findsOneWidget);

    TomAuthorization.adapter = _ViewerAdapter(viewerPolicy);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await wait(tester, 6);
    if (find.byKey(const Key('tsm-unlock-passphrase')).evaluate().isNotEmpty) {
      await unlock(tester);
    }
    expect(find.byKey(const Key('tsm-mobile-tabs')), findsOneWidget);
  }

  void check(String where) {
    expect(shownDestructive(), isEmpty, reason: 'destructive on $where');
    expect(editableAdmin(), isEmpty, reason: 'admin editable on $where');
  }

  /// [check] on what is shown, then after every step down each vertical
  /// scrollable, so lazily built rows are looked at too.
  Future<void> sweep(WidgetTester tester, String where) async {
    check(where);
    final scrollables = find
        .byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.vertical,
        )
        .evaluate()
        .map((e) => (e as StatefulElement).state as ScrollableState)
        .toList();
    for (final scrollable in scrollables) {
      for (var step = 0; step < 60; step++) {
        if (!scrollable.mounted) break;
        final position = scrollable.position;
        if (!position.hasContentDimensions ||
            position.pixels >= position.maxScrollExtent) {
          break;
        }
        position.jumpTo(
          math.min(
            position.pixels + position.viewportDimension * 0.8,
            position.maxScrollExtent,
          ),
        );
        await tester.pump();
        check('$where (scrolled)');
      }
      if (scrollable.mounted && scrollable.position.hasContentDimensions) {
        scrollable.position.jumpTo(scrollable.position.minScrollExtent);
        await tester.pump();
      }
    }
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-mobile-tabs')),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
    await wait(tester, 2);
  }

  testWidgets('the viewer walks the phone: nothing destructive shows, the '
      'admin elements are read-only', (tester) async {
    expect(destructivePaths.where((p) => p.startsWith('ui.')), isNotEmpty);
    expect(destructivePaths.where((p) => p.startsWith('mobile.')), isNotEmpty);
    await viewerUnlocked(tester);

    // The vaults, a vault, an entry open.
    await sweep(tester, 'vaults');
    await tester.tap(find.byKey(const Key('tsm-mobile-vault-team')));
    await tester.pumpAndSettle();
    await sweep(tester, 'the team vault');
    await tester.tap(find.byKey(const Key('tsm-mobile-entry-Api')));
    await tester.pumpAndSettle();
    expect(find.byType(TomSecretsEntryEditor), findsOneWidget);
    await sweep(tester, 'the entry Api');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tab(tester, 'Search');
    await sweep(tester, 'search');
    await tab(tester, 'Generator');
    await sweep(tester, 'the generator');

    // Settings, every section; "Set this device up again" hidden.
    await tab(tester, 'Settings');
    expect(find.byKey(const Key('tsm-mobile-settings')), findsOneWidget);
    await sweep(tester, 'settings');
    final settings = find
        .descendant(
          of: find.byKey(const Key('tsm-mobile-settings')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Kept on this device'),
      100,
      scrollable: settings,
    );
    await tester.pumpAndSettle();
    expect(find.text('Set this device up again'), findsNothing);
    check('settings, This device');

    // The shares page.
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-mobile-shares')),
      -200,
      scrollable: settings,
    );
    await tester.tap(find.byKey(const Key('tsm-mobile-shares')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-mobile-shares-page')), findsOneWidget);
    await sweep(tester, 'the shares page');
  });

  test('the app\'s own policy (auth_policy.yaml, as assembled) grades every '
      'element of the catalogue full', () {
    final assembled =
        jsonDecode(
              File(
                'assets/resources/tom_secrets_mobile_auth.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final auth = TomCatalogueAuthorization.fromJson(assembled);
    final paths = <String>[];
    void walk(Object? node, List<String> path) {
      if (node is! Map<String, dynamic>) return;
      if (path.length > 1) paths.add(path.join('.'));
      for (final entry in node.entries) {
        if (entry.key == 'tags' || entry.key == 'default') continue;
        walk(entry.value, [...path, entry.key]);
      }
    }

    walk(assembled['catalogue'], const []);
    expect(paths.length, greaterThan(1000));
    expect([
      for (final path in paths)
        if (auth.resolve(path, const []) != TomAuthState.full) path,
      for (final path in paths)
        if (auth.resolve(path, const ['viewer']) != TomAuthState.full) path,
    ], isEmpty);
  });

  test('no destructive action of ui or mobile runs for the viewer', () {
    TomAuthorization.adapter = _ViewerAdapter(viewerPolicy);
    final ran = <String>[];
    for (final path in destructivePaths) {
      final dot = path.indexOf('.');
      final mount = path.substring(0, dot);
      inScopePath(
        mount,
        TomSecretsActions.new,
      ).trigger(path.substring(dot + 1), () => ran.add(path))();
    }
    expect(ran, isEmpty);
  });

  test('under the catalogue defaults every destructive action runs', () {
    TomAuthorization.adapter = _ViewerAdapter(null);
    final ran = <String>[];
    for (final path in destructivePaths) {
      final dot = path.indexOf('.');
      inScopePath(
        path.substring(0, dot),
        TomSecretsActions.new,
      ).trigger(path.substring(dot + 1), () => ran.add(path))();
    }
    expect(ran, unorderedEquals(destructivePaths));
  });
}
