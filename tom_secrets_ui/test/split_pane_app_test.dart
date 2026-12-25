// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The draggable dividers (tsm_ux13): the vault browser's two dividers drag
/// within the panes' minimums (tree or filters 180, list 240, editor 360),
/// a double-click restores the default, the arrow keys move a focused
/// divider, the widths survive a restart through the preferences (one set
/// per layout) and are clamped on a smaller window; the Environments
/// screen's key column drags the same way. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;
  late TomSecretsMemoryPreferences preferences;

  setUp(() async {
    service = FakeService(await demoStores());
    preferences = TomSecretsMemoryPreferences();
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => const SizedBox()));
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: preferences,
          ),
        ),
      ),
    );
    await wait(tester, 1);
    // A restart finds the service unlocked already.
    final field = find.byKey(const Key('tsm-unlock-passphrase'));
    if (field.evaluate().isEmpty) {
      await wait(tester, 5);
      return;
    }
    await tester.enterText(field, demoPassword);
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  double width(WidgetTester tester, String pane) =>
      tester.getSize(find.byKey(Key('tsm-pane-$pane'))).width;

  Future<void> drag(WidgetTester tester, String after, double dx) async {
    await tester.drag(find.byKey(Key('tsm-divider-$after')), Offset(dx, 0));
    await tester.pumpAndSettle();
  }

  testWidgets('both dividers drag within the minimums; a double-click '
      'restores the default; the widths survive a restart', (tester) async {
    await start(tester);
    expect(width(tester, 'tree'), 260);
    expect(width(tester, 'list'), 360);

    await drag(tester, 'tree', 100);
    expect(width(tester, 'tree'), closeTo(360, 1));
    expect(width(tester, 'list'), 360, reason: 'the list keeps its width');
    await drag(tester, 'tree', -1000);
    expect(width(tester, 'tree'), 180, reason: 'the tree minimum');

    await drag(tester, 'list', -1000);
    expect(width(tester, 'list'), 240, reason: 'the list minimum');
    await drag(tester, 'list', 5000);
    expect(width(tester, 'editor'), 360, reason: 'the editor minimum');
    final wide = width(tester, 'list');
    expect(wide, greaterThan(360));

    // A double-click on the list's divider: its default again.
    final divider = find.byKey(const Key('tsm-divider-list'));
    await tester.tap(divider);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(divider);
    await tester.pumpAndSettle();
    expect(width(tester, 'list'), 360);

    await drag(tester, 'tree', 60);
    expect(width(tester, 'tree'), closeTo(240, 1));
    expect(
      preferences.read(TomSecretsLayoutPreferences.vaultsTree),
      contains('tree=240'),
    );

    // A restart reads them back.
    await start(tester);
    expect(width(tester, 'tree'), closeTo(240, 1));
    expect(width(tester, 'list'), 360);
  });

  testWidgets('a focused divider moves with the arrow keys (Shift: further) '
      'and reads as an adjustable value', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    await tester.tap(find.byKey(const Key('tsm-divider-tree')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(width(tester, 'tree'), 276);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(width(tester, 'tree'), 212);
    expect(
      tester.getSemantics(find.byKey(const Key('tsm-divider-tree'))),
      matchesSemantics(
        label: 'Divider after tree',
        value: '212 pixels',
        increasedValue: '228 pixels',
        decreasedValue: '196 pixels',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        isFocusable: true,
        isFocused: true,
        hasFocusAction: true,
      ),
    );
    semantics.dispose();
    // The double-click's timer of the tap that focused it.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('the list view keeps widths of its own; a smaller window '
      'clamps them, keeping the editor at its minimum', (tester) async {
    await preferences.write(
      TomSecretsLayoutPreferences.vaultsTree,
      'tree=500,list=600',
    );
    await start(tester, size: const Size(1280, 800));
    // 1280 less the rail: the stored widths do not fit beside the editor.
    expect(width(tester, 'editor'), 360);
    // The list gives way first, down to its minimum, then the tree.
    expect(width(tester, 'list'), 240);
    expect(width(tester, 'tree'), lessThan(500));
    expect(width(tester, 'tree'), greaterThanOrEqualTo(180));
    expect(
      preferences.read(TomSecretsLayoutPreferences.vaultsTree),
      'tree=500,list=600',
      reason: 'the stored widths stay for a larger window',
    );

    await tester.tap(find.byTooltip('List'));
    await tester.pumpAndSettle();
    expect(width(tester, 'filters'), 260, reason: 'its own default');
    await drag(tester, 'filters', -40);
    expect(width(tester, 'filters'), closeTo(220, 1));
    expect(
      preferences.read(TomSecretsLayoutPreferences.vaultsList),
      contains('filters=220'),
    );
    expect(
      preferences.read(TomSecretsLayoutPreferences.vaultsTree),
      'tree=500,list=600',
    );
  });

  testWidgets('the Environments key column drags, is remembered and resets '
      'on a double-click', (tester) async {
    await start(tester);
    await tester.tap(find.text('Environments').first);
    await tester.pumpAndSettle();
    double keyColumn() =>
        tester.getTopLeft(find.byKey(const Key('tsm-divider-key'))).dx -
        tester.getTopLeft(find.text('Key')).dx;
    expect(keyColumn(), closeTo(208, 1));
    await drag(tester, 'key', 100);
    expect(keyColumn(), closeTo(308, 1));
    expect(
      preferences.read(TomSecretsLayoutPreferences.environments),
      'key=308',
    );
    await drag(tester, 'key', -1000);
    expect(keyColumn(), closeTo(140, 1), reason: 'its minimum');
    final divider = find.byKey(const Key('tsm-divider-key'));
    await tester.tap(divider);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(divider);
    await tester.pumpAndSettle();
    expect(keyColumn(), closeTo(208, 1));
    expect(preferences.read(TomSecretsLayoutPreferences.environments), isNull);
  });

  test('fit: the stored widths within the minimums and the room', () {
    const panes = [
      TomSecretsPane(
        name: 'a',
        minWidth: 180,
        defaultWidth: 260,
        child: SizedBox(),
      ),
      TomSecretsPane(
        name: 'b',
        minWidth: 240,
        defaultWidth: 360,
        child: SizedBox(),
      ),
      TomSecretsPane(name: 'c', minWidth: 360, child: SizedBox()),
    ];
    expect(TomSecretsSplitPane.fit(panes, const {}, 2000), [260, 360]);
    expect(TomSecretsSplitPane.fit(panes, const {'a': 10}, 2000), [180, 360]);
    // 900 wide: 900 - 360 - 16 = 524 for a and b; b gives way first.
    expect(TomSecretsSplitPane.fit(panes, const {}, 900), [260, 264]);
    expect(TomSecretsSplitPane.fit(panes, const {}, 700), [180, 240]);
  });
}
