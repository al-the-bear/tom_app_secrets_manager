// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Overlay groups in the vault browser (tsm_ux8): a group created or renamed
/// to an overlay name (`@host:…`) leaves the tree with a notice that says
/// what it is and where its entries are edited, offering "Show overlay
/// groups"; shown, the overlay groups can be renamed and deleted, nothing
/// else; off again, they leave the tree and the selection. Against the fake
/// service; demo data only.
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
      addEntry(f, 'Db/@host:demo-box/Main', password: 'demo-box-pw');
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

  Finder group(String name) => find.byKey(Key('tsm-group-primary-$name'));

  Finder menuOf(Finder row) =>
      find.descendant(of: row, matching: find.byType(PopupMenuButton<String>));

  Future<void> answer(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('tsm-ask')), text);
    await tester.tap(find.byKey(const Key('tsm-ask-ok')));
    await tester.pumpAndSettle();
    await wait(tester);
  }

  String notice(WidgetTester tester) => tester
      .widget<Text>(
        inner<Text>(
          find
              .descendant(
                of: find.byKey(const Key('tsm-overlay-group-notice')),
                matching: find.byType(Text),
              )
              .first,
        ),
      )
      .data!;

  testWidgets('a new group with an overlay name: the notice says what it is '
      'and where its entries are edited; "Show overlay groups" shows it, '
      'marked, with Rename and Delete only; off again, it leaves the tree '
      'and the selection', (tester) async {
    final session = await start(tester);
    expect(session.showOverlayGroups, isFalse);
    expect(group('@host:demo-box'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-vault-primary')),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New group'));
    await tester.pumpAndSettle();
    await answer(tester, '@host:bigbeast');

    expect(group('@host:bigbeast'), findsNothing, reason: 'hidden');
    expect(
      notice(tester),
      inPackage(
        () => tomSecretsText(tomSecretsOverlayGroupNotice('@host:bigbeast')),
      ),
    );
    expect(notice(tester), contains("an entry's overlay editor"));
    await tester.tap(find.byKey(const Key('tsm-overlay-group-show')));
    await tester.pumpAndSettle();
    expect(session.showOverlayGroups, isTrue);
    expect(group('@host:bigbeast'), findsOneWidget);
    expect(group('@host:demo-box'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-group-overlay-primary-@host:bigbeast')),
      findsOneWidget,
      reason: 'marked as an overlay group',
    );

    // Its menu: Rename and Delete only.
    await tester.tap(menuOf(group('@host:demo-box')));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete…'), findsOneWidget);
    expect(find.text('New group in it'), findsNothing);
    expect(find.text('Move…'), findsNothing);
    expect(find.text('Export…'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // Selected, then the switch off: it leaves the tree and the selection.
    await tester.tap(group('@host:bigbeast'));
    await tester.pump();
    expect(session.selectedGroup, isNotNull);
    session.showOverlayGroups = false;
    await tester.pumpAndSettle();
    expect(group('@host:bigbeast'), findsNothing);
    expect(session.selectedGroup, isNull);
  });

  testWidgets('a group renamed to an overlay name says so; shown, an overlay '
      'group is deleted from its menu; the vault menu has the switch', (
    tester,
  ) async {
    final session = await start(tester);
    await tester.tap(menuOf(group('Db')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New group in it'));
    await tester.pumpAndSettle();
    await answer(tester, 'Staging');
    expect(find.byKey(const Key('tsm-overlay-group-notice')), findsNothing);

    await tester.tap(menuOf(group('Staging')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await answer(tester, '@environment:staging');
    expect(group('@environment:staging'), findsNothing);
    expect(
      notice(tester),
      inPackage(
        () => tomSecretsText(
          tomSecretsOverlayGroupNotice('@environment:staging'),
        ),
      ),
    );

    // The vault menu's switch.
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-vault-primary')),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-show-overlays-primary')));
    await tester.pumpAndSettle();
    expect(session.showOverlayGroups, isTrue);
    expect(group('@environment:staging'), findsOneWidget);

    await tester.tap(menuOf(group('@environment:staging')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-group-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete the group'));
    await tester.pumpAndSettle();
    await wait(tester);
    expect(group('@environment:staging'), findsNothing);
    expect(group('@host:demo-box'), findsOneWidget);
  });

  testWidgets('the list view\'s filters have the switch', (tester) async {
    final session = await start(tester);
    await tester.tap(find.byTooltip('List'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-show-overlays')));
    await tester.pumpAndSettle();
    expect(session.showOverlayGroups, isTrue);
  });
}
