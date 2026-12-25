// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A restrictive policy (ui_authorization.md § 5): the role `viewer` gets
/// `destructive: none` and `admin: read`, everything else its package
/// default. The desktop app unlocked on the demo data is walked through
/// every rail destination, the open entry, the vault and group menus and the
/// dialogs reachable without side effects: no element tagged `destructive`
/// shows, the `admin` elements shown are read-only, and no destructive
/// action runs. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomWidgetSurface;
import 'package:tom_resource_testing/tom_resource_testing.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/auth.dart';
import 'support/fake_service.dart';
import 'support/scope.dart';

const _package = 'tom_secrets_ui';

/// The viewer's policy: destructive elements hidden, admin ones read-only.
const Map<String, dynamic> viewerPolicy = {
  'roles': {
    'viewer': {
      'fallback': 'default',
      'tags': {'destructive': 'none', 'admin': 'read'},
    },
  },
};

/// The element ids (relative to the package) of the package's authorization
/// file whose node carries [tag], or inherits it from a declared ancestor.
Set<String> taggedIds(String tag) {
  final json =
      jsonDecode(File('lib/resources/${_package}_auth.json').readAsStringSync())
          as Map<String, dynamic>;
  final out = <String>{};
  void walk(Object? node, List<String> path, bool inherited) {
    if (node is! Map<String, dynamic>) return;
    final tags = node['tags'];
    final tagged = inherited || (tags is List && tags.contains(tag));
    if (tagged && path.isNotEmpty) out.add(path.join('.'));
    for (final entry in node.entries) {
      if (entry.key == 'tags' || entry.key == 'default') continue;
      walk(entry.value, [...path, entry.key], tagged);
    }
  }

  walk(json[_package], const [], false);
  return out;
}

final Set<String> destructiveIds = taggedIds('destructive');
final Set<String> adminIds = taggedIds('admin');

/// The id of the element [widget] stands for, when it is a Tom widget of
/// one of [ids]: its `tomId`, or its base path under the package.
String? elementOf(Widget widget, Set<String> ids) {
  if (widget is! TomWidgetSurface) return null;
  final surface = widget as TomWidgetSurface;
  final id = surface.tomId;
  if (id != null && ids.contains(id)) return id;
  final path = surface.basePath;
  if (path != null && path.startsWith('$_package.')) {
    final relative = path.substring(_package.length + 1);
    if (ids.contains(relative)) return relative;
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

/// The destructive elements a Tom widget on screen shows.
List<String> shownDestructive() => [
  for (final element
      in find
          .byWidgetPredicate((w) => elementOf(w, destructiveIds) != null)
          .evaluate())
    if (shown(element)) elementOf(element.widget, destructiveIds)!,
];

/// The admin elements shown on screen that take input: no absorbing
/// `AbsorbPointer` at or above them.
List<String> editableAdmin() {
  final out = <String>[];
  for (final element
      in find
          .byWidgetPredicate((w) => elementOf(w, adminIds) != null)
          .evaluate()) {
    if (!shown(element)) continue;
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
    if (!absorbed) out.add(elementOf(element.widget, adminIds)!);
  }
  return out;
}

/// How many admin elements are shown on screen.
int shownAdmin() => find
    .byWidgetPredicate((w) => elementOf(w, adminIds) != null)
    .evaluate()
    .where(shown)
    .length;

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Login implements TomSecretsLoginItem {
  bool enabled = true;
  @override
  Future<bool> isEnabled() async => enabled;
  @override
  Future<void> setEnabled(bool on) async => enabled = on;
}

final class _Capture implements TomSecretsCaptureGuard {
  @override
  bool get supported => true;
  @override
  Future<bool> setExcluded(bool excluded) async => true;
}

void main() {
  late FakeService service;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      loginItem: _Login(),
      captureGuard: _Capture(),
    );
    final before = TomAuthorization.adapter;
    addTearDown(() => TomAuthorization.adapter = before);
    TomAuthorization.adapter = PackageAuth.load(
      _package,
    ).adapterFor(['viewer'], policy: viewerPolicy);
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    expect(find.byKey(const Key('tsm-rail')), findsOneWidget);
  }

  /// What is on screen at [where]: no destructive element, the admin
  /// elements read-only. Answers how many admin elements were shown.
  int check(String where) {
    expect(shownDestructive(), isEmpty, reason: 'destructive on $where');
    expect(editableAdmin(), isEmpty, reason: 'admin editable on $where');
    return shownAdmin();
  }

  /// [check] on what is shown, then again after every step down each
  /// scrollable, so lazily built content is looked at too. Answers how many
  /// admin elements were shown at most.
  Future<int> sweep(WidgetTester tester, String where) async {
    var admin = check(where);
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
      for (var step = 0; step < 40; step++) {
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
        admin = math.max(admin, check('$where (scrolled)'));
      }
      if (scrollable.mounted && scrollable.position.hasContentDimensions) {
        scrollable.position.jumpTo(scrollable.position.minScrollExtent);
        await tester.pump();
      }
    }
    return admin;
  }

  Future<void> go(WidgetTester tester, TomSecretsDestination to) async {
    tester
        .widget<NavigationRail>(find.byKey(const Key('tsm-rail')))
        .onDestinationSelected!(to.index);
    await wait(tester, 4);
  }

  Future<void> dismiss(WidgetTester tester) async {
    await tester.tapAt(const Offset(5, 1095));
    await tester.pumpAndSettle();
  }

  Future<void> openMenu(WidgetTester tester, Finder row) async {
    await tester.tap(
      find.descendant(of: row, matching: find.byType(PopupMenuButton<String>)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the viewer walks every screen: nothing destructive shows, '
      'the admin elements are read-only', (tester) async {
    expect(destructiveIds, isNotEmpty);
    await unlocked(tester);
    final session = tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();

    // Vaults: the tree, an entry open in the editor.
    await sweep(tester, 'vaults');
    await tester.tap(find.byTooltip('List'));
    await tester.pump();
    for (final title in ['Main', 'Bot', 'Recovery codes', 'Token']) {
      final entry = session.index.where((v) => v.title == title).firstOrNull;
      if (entry == null) continue;
      final row = find.byKey(Key('tsm-entry-${entry.ref}'));
      if (row.evaluate().isEmpty) continue;
      await tester.tap(row);
      await wait(tester, 2);
      expect(find.byType(TomSecretsEntryEditor), findsOneWidget);
      await sweep(tester, 'the entry $title');
    }
    await tester.tap(find.byTooltip('Tree'));
    await tester.pump();

    // The vault menu of a vault that is not the first: Remove is hidden.
    await openMenu(tester, find.byKey(const Key('tsm-vault-team')));
    check('the vault menu');
    expect(find.byKey(const Key('tsm-vault-export-team')), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-vault-remove-team')).evaluate().where(shown),
      isEmpty,
    );
    await dismiss(tester);

    // A group's menu: Delete is hidden.
    final group = find.byKey(const Key('tsm-group-primary-Db'));
    expect(group, findsOneWidget);
    await openMenu(tester, group);
    check('the group menu');
    expect(
      find.byKey(const Key('tsm-group-delete')).evaluate().where(shown),
      isEmpty,
    );
    await dismiss(tester);

    // New vault: a dialog without side effects until Create.
    await tester.tap(find.byKey(const Key('tsm-new-vault')));
    await tester.pumpAndSettle();
    check('New vault');
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();

    // Every other destination.
    for (final to in TomSecretsDestination.values.skip(1)) {
      await go(tester, to);
      final admin = await sweep(tester, to.name);
      if (to == TomSecretsDestination.settings) {
        expect(admin, greaterThan(0), reason: 'admin elements on Settings');
      }
      if (to == TomSecretsDestination.clients) {
        final tabs = find.descendant(
          of: find.byKey(const Key('tsm-clients-tabs')),
          matching: find.byType(Tab),
        );
        final count = tabs.evaluate().length;
        expect(count, greaterThan(1));
        for (var i = 0; i < count; i++) {
          await tester.tap(tabs.at(i), warnIfMissed: false);
          await wait(tester, 2);
          await tester.pumpAndSettle();
          await sweep(tester, 'clients tab $i');
        }
      }
    }

    // An approval prompt, shown on top: its refusing choice is hidden.
    service.ask({
      'approvalId': 'viewer-1',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/usr/local/bin/demo-tool',
        'args': ['--sync'],
        'cwd': '/home/demo/work',
        'parent': {'exe': '/bin/zsh'},
      },
      'refs': ['telegram.bot_token'],
      'resolved': [
        {'store': 'primary', 'path': 'Bot', 'kind': 'api-token'},
      ],
    });
    await wait(tester);
    expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
    await sweep(tester, 'the approval prompt');
    expect(
      find
          .byKey(const Key('tsm-approval-decision-never'))
          .evaluate()
          .where(shown),
      isEmpty,
    );
  });

  test('no destructive action runs for the viewer', () {
    expect(destructiveIds, isNotEmpty);
    final ran = <String>[];
    for (final id in destructiveIds) {
      inPackage(TomSecretsActions.new).trigger(id, () => ran.add(id))();
    }
    expect(ran, isEmpty);
  });

  test('under the package defaults every destructive action runs', () {
    TomAuthorization.adapter = PackageAuth.load(
      _package,
    ).adapterFor(['viewer']);
    final ran = <String>[];
    for (final id in destructiveIds) {
      inPackage(TomSecretsActions.new).trigger(id, () => ran.add(id))();
    }
    expect(ran, unorderedEquals(destructiveIds));
  });
}
