// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop app at its minimum window width (tsm_ux18): below 900 px
/// beside the rail the vault browser shows two panes (the entries, or the
/// tree or the list view's filters in their place, beside the editor), and
/// below a 1200 px window the top bar's search keeps its room (a short
/// hint, the last fetch's time in the Refresh tooltip). The layout review
/// checks every screen and dialog at 960 x 600. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;

  setUp(() async => service = FakeService(await demoStores()));

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> start(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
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
  }

  testWidgets('at 960 x 600: two panes, the tree in place of the entries '
      'on request, back to the entries once a vault is chosen; the search '
      'keeps its room', (tester) async {
    await start(tester, const Size(960, 600));
    expect(find.byKey(const Key('tsm-narrow-side')), findsOneWidget);
    expect(find.byKey(const Key('tsm-pane-tree')), findsNothing);
    expect(find.byKey(const Key('tsm-pane-side')), findsOneWidget);
    expect(find.byKey(const Key('tsm-entry-list')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('tsm-pane-editor'))).width,
      greaterThanOrEqualTo(360),
    );
    // The top bar: a short hint, no "fetched hh:mm" beside Refresh.
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Search every vault'), findsNothing);
    expect(find.byKey(const Key('tsm-last-fetch')), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('Refresh:'),
      ),
      findsOneWidget,
      reason: 'the last fetch is in the tooltip',
    );

    await tester.tap(find.text('Groups'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-entry-list')), findsNothing);
    expect(find.byKey(const Key('tsm-vault-team')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-vault-team')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-entry-list')), findsOneWidget);
    expect(find.byKey(const Key('tsm-vault-team')), findsNothing);

    // The list view's filters stand in the same place.
    await tester.tap(find.byTooltip('List'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-entry-list')), findsNothing);
    await tester.tap(find.text('Entries'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-field-user')), findsOneWidget);
  });

  testWidgets('at 1600 x 1000: the three panes and the full top bar', (
    tester,
  ) async {
    await start(tester, const Size(1600, 1000));
    expect(find.byKey(const Key('tsm-narrow-side')), findsNothing);
    expect(find.byKey(const Key('tsm-pane-tree')), findsOneWidget);
    expect(find.byKey(const Key('tsm-pane-list')), findsOneWidget);
    expect(find.text('Search every vault'), findsOneWidget);
    expect(find.byKey(const Key('tsm-last-fetch')), findsOneWidget);
  });
}
