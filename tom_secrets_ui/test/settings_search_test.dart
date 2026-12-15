// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The settings search (tsm_ux5): on Settings the top bar searches the
/// settings; typing filters them to the matches (highlighted), Enter or a
/// result goes to a setting and focuses it, Esc clears, no match offers the
/// user guide; the index has an entry for every setting widget. Demo data
/// only.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'package:tom_secrets_ui/settings_index_check.dart';
import 'support/scope.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Login implements TomSecretsLoginItem {
  @override
  Future<bool> isEnabled() async => true;

  @override
  Future<void> setEnabled(bool on) async {}
}

final class _Capture implements TomSecretsCaptureGuard {
  @override
  bool get supported => true;

  @override
  Future<bool> setExcluded(bool excluded) async => true;
}

void main() {
  late FakeService service;
  late List<Uri> opened;

  setUp(() async {
    service = FakeService(await demoStores());
    opened = [];
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> settings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
            loginItem: _Login(),
            captureGuard: _Capture(),
            openUrl: (url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await wait(tester);
  }

  Finder setting(String id) =>
      find.byKey(Key('tsm-setting-$id'), skipOffstage: false);

  /// Whether the setting [id] is shown (a search hides it offstage).
  bool shown(WidgetTester tester, String id) =>
      tester.widget<Visibility>(setting(id)).visible;

  bool highlighted(WidgetTester tester, String id) {
    final tint = tester.widget<Material>(
      find.descendant(of: setting(id), matching: find.byType(Material)).first,
    );
    return tint.color != Colors.transparent;
  }

  bool focusedIn(WidgetTester tester, String id) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    final anchor = tester.element(setting(id));
    var inside = false;
    focused.visitAncestorElements((e) {
      if (e == anchor) inside = true;
      return !inside;
    });
    return inside;
  }

  String hint(WidgetTester tester) => tester
      .widget<TextField>(inner<TextField>(find.byKey(const Key('tsm-search'))))
      .decoration!
      .hintText!;

  testWidgets('on Settings the top bar searches the settings: a keyword '
      'shows only the matching settings, highlighted; Enter goes to the first '
      'and focuses it; a result goes to its setting; Esc shows everything '
      'again', (tester) async {
    await settings(tester);
    expect(hint(tester), 'Search settings');
    expect(shown(tester, 'cache'), isTrue);
    expect(highlighted(tester, 'cache'), isFalse);

    await tester.enterText(find.byKey(const Key('tsm-search')), 'idle');
    await tester.pumpAndSettle();
    // "idle" names the idle minutes and is a keyword of the lock mode.
    expect(shown(tester, 'idle'), isTrue);
    expect(shown(tester, 'lock'), isTrue);
    expect(highlighted(tester, 'idle'), isTrue);
    expect(shown(tester, 'cache'), isFalse);
    expect(shown(tester, 'capture'), isFalse);
    expect(find.text('This app'), findsNothing, reason: 'no match there');
    expect(
      find.byKey(const Key('tsm-settings-search-result-idle')),
      findsOneWidget,
    );

    // Enter: the first match, the lock mode, scrolled to and focused.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(focusedIn(tester, 'lock'), isTrue);

    // A result: the idle minutes.
    await tester.tap(find.byKey(const Key('tsm-settings-search-result-idle')));
    await tester.pumpAndSettle();
    expect(focusedIn(tester, 'idle'), isTrue);

    // Esc in the field: every setting again, nothing highlighted.
    await tester.tap(find.byKey(const Key('tsm-search')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-search'))),
          )
          .controller!
          .text,
      isEmpty,
    );
    expect(shown(tester, 'cache'), isTrue);
    expect(shown(tester, 'capture'), isTrue);
    expect(highlighted(tester, 'idle'), isFalse);
    expect(find.byKey(const Key('tsm-settings-search-results')), findsNothing);
  });

  testWidgets('a search finds a setting by its section and by several words; '
      'no match says so and offers searching the user guide; leaving '
      'Settings brings the vault search back', (tester) async {
    await settings(tester);
    await tester.enterText(find.byKey(const Key('tsm-search')), 'breach');
    await tester.pumpAndSettle();
    expect(shown(tester, 'breach-check'), isTrue);
    expect(shown(tester, 'capture'), isFalse);

    await tester.enterText(
      find.byKey(const Key('tsm-search')),
      'approval code',
    );
    await tester.pumpAndSettle();
    expect(shown(tester, 'code-timeout'), isTrue);
    expect(shown(tester, 'approval-timeout'), isFalse);

    await tester.enterText(find.byKey(const Key('tsm-search')), 'zebra');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-settings-search-none')), findsOneWidget);
    expect(find.text('No setting matches "zebra".'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-settings-search-guide')));
    await tester.pump();
    expect(opened.single.host, 'github.com');
    expect(opened.single.queryParameters['q'], contains('zebra'));
    expect(
      opened.single.queryParameters['q'],
      contains('tom_secrets_app/doc/user_guide.md'),
    );

    await tester.tap(find.text('Vaults').first);
    await tester.pumpAndSettle();
    expect(hint(tester), 'Search every vault');
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-search'))),
          )
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('every setting widget on the Settings screen is inside a '
      'setting of the index (the index test at run time)', (tester) async {
    await settings(tester);
    final list = find.byKey(const Key('tsm-settings'));
    final controls = find.descendant(
      of: list,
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

  test('the index test over the source: every setting widget of the desktop '
      'Settings is inside a TomSecretsSetting whose id is in the index', () {
    final source = File(
      'lib/src/screens/settings_view.dart',
    ).readAsStringSync();
    expect(
      tomSecretsLooseSettingWidgets(source),
      isEmpty,
      reason: 'setting widgets outside a TomSecretsSetting',
    );
    expect(
      tomSecretsUnknownSettingIds(source, tomSecretsDesktopSettingsIndex),
      isEmpty,
      reason: 'TomSecretsSetting ids without an index entry',
    );
    final ids = tomSecretsDesktopSettingsIndex.map((e) => e.id).toList();
    expect(ids.toSet(), hasLength(ids.length), reason: 'ids are unique');
  });
}
