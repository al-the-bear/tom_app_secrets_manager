// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The product's own groups in the vault browser (`.tom-secrets`,
/// `tsm.grants`, `tsm.sharing`, each vault's metadata entry): hidden in the
/// tree, the lists, the search and the group pickers; shown read-only by
/// "Show the app's own groups", never a place to move into. Against the
/// fake service; demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;

  setUp(() async {
    final primary = await demoVault('primary', demoPassword, (f) {
      TomSecretsMetadata(
        store: 'primary',
        kind: TomSecretsVaultKind.personal,
      ).writeTo(f);
      addEntry(f, 'Db/Main', password: 'demo-db-pw');
      addEntry(f, 'Bot', password: 'demo-bot-token');
      // What the product keeps for itself, as demo entries.
      addEntry(f, '.tom-secrets/vaults/fleet', password: 'demo-vault-key');
      addEntry(f, '.tom-secrets/devices/demo-device');
      addEntry(f, 'tsm.grants/bomber/demo-grant');
      addEntry(f, 'tsm.sharing/Demo member');
    });
    service = FakeService([FakeStore('primary', demoPassword, primary)]);
  });

  Future<void> wait(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<TomSecretsSession> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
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
    return tester
        .element(find.byType(TomSecretsMainShell))
        .read<TomSecretsSession>();
  }

  /// Opens the primary's menu and taps "Show the app's own groups".
  Future<void> toggleInMenu(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-vault-primary')),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-show-product-primary')));
    await tester.pumpAndSettle();
  }

  Finder group(String name) => find.byKey(Key('tsm-group-primary-$name'));

  /// The titles the entry list shows.
  List<String> listed(WidgetTester tester, TomSecretsSession session) => [
    for (final v in session.browsable)
      if (find.byKey(Key('tsm-entry-${v.ref}')).evaluate().isNotEmpty) v.title,
  ];

  const productTitles = [
    tomSecretsMetadataTitle,
    'fleet',
    'demo-device',
    'demo-grant',
    'Demo member',
  ];

  test('which group paths are the product\'s own', () {
    expect(tomSecretsIsProductPath(const ['.tom-secrets']), isTrue);
    expect(tomSecretsIsProductPath(const ['.tom-secrets', 'vaults']), isTrue);
    expect(tomSecretsIsProductPath(const ['tsm.grants', 'bomber']), isTrue);
    expect(tomSecretsIsProductPath(const ['tsm.sharing']), isTrue);
    expect(tomSecretsIsProductPath(const []), isFalse);
    expect(tomSecretsIsProductPath(const ['Db']), isFalse);
    expect(
      tomSecretsIsProductPath(const ['Db', 'tsm.grants']),
      isFalse,
      reason: 'the grants and the sharing group live at the root only',
    );
    expect(tomSecretsIsProductPath(const ['Db', '.tom-secrets']), isTrue);
  });

  testWidgets('hidden by default: the tree, the root\'s list, the search in '
      'both views and the place to move into show none of them', (
    tester,
  ) async {
    final session = await start(tester);
    expect(session.showProductGroups, isFalse);
    expect(group('Db'), findsOneWidget);
    for (final name in const [
      '.tom-secrets',
      'vaults',
      'devices',
      'tsm.grants',
      'bomber',
      'tsm.sharing',
    ]) {
      expect(group(name), findsNothing, reason: name);
    }
    expect(session.index.map((v) => v.title), unorderedEquals(['Main', 'Bot']));
    expect(session.browsable.map((v) => v.title), isNot(contains('fleet')));

    // The root's own entries: Bot, not the metadata entry.
    await tester.tap(find.byKey(const Key('tsm-vault-primary')));
    await tester.pump();
    expect(listed(tester, session), ['Bot']);

    // The search, in the tree view and in the list view.
    for (final word in const ['fleet', 'demo', 'tom-secrets', 'tsm']) {
      session.query = word;
      await tester.pump();
      expect(session.groupResults, isEmpty, reason: 'tree view: $word');
      expect(session.listResults, isEmpty, reason: 'list view: $word');
    }
    session.query = '';
    session.listView = true;
    await tester.pump();
    expect(listed(tester, session), unorderedEquals(['Main', 'Bot']));
    session.listView = false;
    await tester.pump();

    // The place to move a marked entry into.
    final bot = session.index.firstWhere((v) => v.title == 'Bot');
    session.toggleMarked(bot.ref);
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-move-marked')));
    await tester.pumpAndSettle();
    final options = tester
        .widgetList<SimpleDialogOption>(find.byType(SimpleDialogOption))
        .map((o) => (o.child! as Text).data)
        .toList();
    expect(options, ['primary', 'primary / Db']);
  });

  testWidgets('"Show the app\'s own groups" in a vault\'s menu shows them '
      'read-only: no group menu, no mark, no editing, no share, never a '
      'place to move or create into; off again, the selection leaves them', (
    tester,
  ) async {
    final session = await start(tester);
    await toggleInMenu(tester);
    expect(session.showProductGroups, isTrue);
    for (final name in const [
      '.tom-secrets',
      'vaults',
      'devices',
      'tsm.grants',
      'bomber',
      'tsm.sharing',
    ]) {
      expect(group(name), findsOneWidget, reason: name);
      expect(
        find.byKey(Key('tsm-group-product-primary-$name')),
        findsOneWidget,
        reason: 'marked as the product\'s: $name',
      );
      expect(
        find.descendant(
          of: group(name),
          matching: find.byType(PopupMenuButton<String>),
        ),
        findsNothing,
        reason: 'no rename, move or delete: $name',
      );
    }
    expect(
      find.descendant(
        of: group('Db'),
        matching: find.byType(PopupMenuButton<String>),
      ),
      findsOneWidget,
    );
    expect(
      session.index.map((v) => v.title),
      unorderedEquals(['Main', 'Bot']),
      reason: 'health, autofill and quick access never see them',
    );

    // The metadata entry in the root's list, locked.
    await tester.tap(find.byKey(const Key('tsm-vault-primary')));
    await tester.pump();
    expect(
      listed(tester, session),
      unorderedEquals(['Bot', tomSecretsMetadataTitle]),
    );

    // A further vault's keys: listed, locked, not markable.
    await tester.tap(group('vaults'));
    await tester.pump();
    final fleet = session.browsable.firstWhere((v) => v.title == 'fleet');
    expect(fleet.isProduct, isTrue);
    final row = find.byKey(Key('tsm-entry-${fleet.ref}'));
    expect(row, findsOneWidget);
    expect(find.byKey(Key('tsm-entry-product-${fleet.ref}')), findsOneWidget);
    expect(
      tester
          .widget<Checkbox>(
            inner<Checkbox>(
              find.descendant(of: row, matching: find.byType(Checkbox)),
            ),
          )
          .onChanged,
      isNull,
    );
    session.toggleMarked(fleet.ref);
    expect(session.marked, isEmpty);

    // Opened: read-only, said why.
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-read-only')), findsOneWidget);
    expect(
      find.text(inPackage(() => tomSecretsText(tomSecretsProductReadOnly))),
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
    expect(find.byKey(const Key('tsm-entry-share')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-save-entry')),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('tsm-entry-editor')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(find.byKey(const Key('tsm-save-entry'))),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            inner<TextButton>(find.byKey(const Key('tsm-open-overlays'))),
          )
          .onPressed,
      isNull,
    );

    // No new entry in a product group.
    await tester.tap(find.byKey(const Key('tsm-new-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Login').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-ask')), findsNothing);
    expect(find.textContaining('the app\'s own and read-only'), findsOneWidget);

    // Still never a place to move into.
    await tester.tap(group('Db'));
    await tester.pump();
    final main = session.index.firstWhere((v) => v.title == 'Main');
    session.toggleMarked(main.ref);
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-move-marked')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<SimpleDialogOption>(find.byType(SimpleDialogOption))
          .map((o) => (o.child! as Text).data),
      ['primary', 'primary / Db'],
    );
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    session.clearMarked();

    // Off again: a selection inside the groups goes.
    await tester.tap(group('vaults'));
    session.selectedEntry = fleet.ref;
    await tester.pump();
    await toggleInMenu(tester);
    expect(session.showProductGroups, isFalse);
    expect(group('.tom-secrets'), findsNothing);
    expect(session.selectedGroup, isNull);
    expect(session.selectedEntry, isNull);

    // Nothing was written to the vault by any of it.
    final stored = await tester.runAsync(() {
      final s = service.stores.single;
      return tomSecretsDecodeStored(
        s.location,
        s.stored,
        tomSecretsVaultCredentials(password: s.password),
      );
    });
    expect(
      stored!.body.rootGroup.getAllEntries().map((e) => e.label),
      unorderedEquals(['Main', 'Bot', ...productTitles]),
    );
  });

  testWidgets('the list view\'s filters have the same switch; the search '
      'finds the product\'s entries only while it is on; a lock turns it '
      'off', (tester) async {
    final session = await start(tester);
    session.listView = true;
    await tester.pump();
    expect(listed(tester, session), unorderedEquals(['Main', 'Bot']));
    await tester.tap(find.byKey(const Key('tsm-show-product')));
    await tester.pump();
    expect(session.showProductGroups, isTrue);
    expect(
      listed(tester, session),
      unorderedEquals(['Main', 'Bot', ...productTitles]),
    );
    session.query = 'fleet';
    await tester.pump();
    expect(session.listResults.map((v) => v.title), ['fleet']);
    expect(
      find.textContaining('primary / .tom-secrets / vaults'),
      findsOneWidget,
    );
    session.listView = false;
    await tester.pump();
    expect(session.groupResults.map((v) => v.title), ['fleet']);

    session.clear();
    expect(session.showProductGroups, isFalse);
  });
}
