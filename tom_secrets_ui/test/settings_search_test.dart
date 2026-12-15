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
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomSwitch;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'package:tom_secrets_ui/settings_index_check.dart';
import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

/// Settings of the index as they read in English, in full (tsm_i18n8): the
/// anchor's id, the title, the section's key and the keywords.
const _englishSample = [
  (
    'demo-leave',
    'Leave the demo vault',
    'machine',
    ['demo', 'first run', 'own vault'],
  ),
  (
    'refresh-open',
    'While this app is open, check for changes every',
    'machine',
    ['refresh', 'sync', 'interval', 'seconds', 'minutes', 'fetch', 'poll'],
  ),
  (
    'injection',
    'Programs may be started with (injection variables)',
    'machine',
    ['injection', 'LD_PRELOAD', 'PYTHONPATH', 'NODE_OPTIONS', 'DYLD'],
  ),
  (
    'unlock-pin',
    'PIN for the quick unlock',
    'unlock',
    ['pin', 'quick unlock', 'lock', 'set', 'change', 'remove', 'rearm'],
  ),
  (
    'hotkey-quickAccess.hotkey',
    'Quick access hotkey (anywhere)',
    'autoType',
    ['hotkey', 'shortcut', 'quick access', 'keyboard'],
  ),
  (
    'browsers',
    'Browsers',
    'integrations',
    [
      'browser',
      'extension',
      'chrome',
      'chromium',
      'edge',
      'brave',
      'firefox',
      'native messaging',
    ],
  ),
  (
    'shared-config',
    'The shared configuration (tsm.config)',
    'shared',
    ['tsm.config', 'dimensions', 'environments', 'yaml', 'shared'],
  ),
];

/// The sections' names in English, by key.
const _englishSections = {
  'machine': 'This machine',
  'unlock': 'Unlock',
  'app': 'This app',
  'autoType': 'Auto-type and quick access',
  'integrations': 'Integrations',
  'autofill': 'Password AutoFill',
  'windowsPasskeys': 'Windows passkeys',
  'shared': 'Shared by every device',
};

/// The entry at the dotted [id] of the package's English texts, or null.
Object? _textEntry(String id) {
  Object? node = packageTexts()[packageName];
  for (final part in id.split('.')) {
    if (node is! Map<String, dynamic>) return null;
    node = node[part];
  }
  return node;
}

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

  Future<void> settings(
    WidgetTester tester, {
    String scopePath = 'tom_secrets_ui',
  }) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(
        scopePath,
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
      tomSecretsUnknownSettingIds(
        source,
        tomSecretsDesktopSettingsIndex.map((e) => e.id),
      ),
      isEmpty,
      reason: 'TomSecretsSetting ids without an index entry',
    );
    final ids = tomSecretsDesktopSettingsIndex.map((e) => e.id).toList();
    expect(ids.toSet(), hasLength(ids.length), reason: 'ids are unique');
    final elements = tomSecretsDesktopSettingsIndex.map((e) => e.element);
    expect(
      elements.toSet(),
      hasLength(ids.length),
      reason: 'elements are unique',
    );
  });

  test('the source check finds the Tom wrappers too: a Tom control outside '
      'a TomSecretsSetting is reported, inside one or in a TomAlertDialog it '
      'is not', () {
    const loose = """
Widget a() => TomSwitchListTile(tomId: 'x.ySwitch', value: true);
Widget b() => TomDropdownButton<String>(tomId: 'x.zSelect', items: []);
""";
    expect(tomSecretsLooseSettingWidgets(loose), [
      '1: TomSwitchListTile',
      '2: TomDropdownButton',
    ]);
    const anchored = """
Widget a() => TomSecretsSetting(
  id: 'a',
  child: TomSwitchListTile(tomId: 'x.ySwitch', value: true),
);
Widget b() => TomAlertDialog(
  tomId: 'x.wDialog',
  actions: [TomTextButton(tomId: 'x.okButton', onPressed: null)],
);
""";
    expect(tomSecretsLooseSettingWidgets(anchored), isEmpty);
  });

  test('the run-time check counts the Tom wrappers as setting controls', () {
    // A switch reads no text: no element needed.
    final control = inPackage(() => TomSwitch(value: true, onChanged: (_) {}));
    expect(tomSecretsIsSettingControl(control), isTrue);
    expect(tomSecretsIsSettingControl(const SizedBox()), isFalse);
  });

  test('every setting of the index has its title and keywords in the '
      'English texts, and every section its name', () {
    for (final ref in tomSecretsDesktopSettingsIndex) {
      final entry = _textEntry(ref.element);
      expect(entry, isA<Map<String, dynamic>>(), reason: ref.element);
      final map = entry! as Map<String, dynamic>;
      expect(map['title'], isA<String>(), reason: '${ref.element}.title');
      expect(map['keywords'], isA<String>(), reason: '${ref.element}.keywords');
    }
    for (final section in _englishSections.keys) {
      final id = tomSecretsSettingsSectionTitleId(section);
      expect(_textEntry('$id.title'), isA<String>(), reason: id);
    }
  });

  test('the index resolved in English reads as it did before its texts '
      'moved to resources', () {
    final entries = inPackage(tomSecretsDesktopSettingsEntries);
    expect(entries, hasLength(56));
    expect(
      entries.map((e) => e.id),
      tomSecretsDesktopSettingsIndex.map((r) => r.id),
    );
    for (final (id, title, section, keywords) in _englishSample) {
      final e = entries.singleWhere((e) => e.id == id);
      expect(e.title, title, reason: id);
      expect(e.section, section, reason: id);
      expect(e.sectionTitle, _englishSections[section], reason: id);
      expect(e.keywords, keywords, reason: id);
    }
    for (final e in entries) {
      expect(e.sectionTitle, _englishSections[e.section], reason: e.id);
      expect(e.keywords, isNotEmpty, reason: e.id);
    }
  });

  test('a search finds the settings of a section by its shown name', () {
    final search = TomSecretsSettingsSearch(
      inPackage(tomSecretsDesktopSettingsEntries),
    )..query = 'integrations';
    expect(search.matching.map((e) => e.id), [
      'integration-ssh',
      'integration-ssh-hosts',
      'integration-git',
      'integration-aws',
      'integration-aws-profiles',
      'integration-aws-add',
      'integration-docker',
      'integration-docker-registries',
      'integration-docker-add',
      'integration-docker-every',
      'browser-development-extension',
      'browsers',
    ]);
    expect(
      search.showsSection(TomSecretsSettingsSections.integrations),
      isTrue,
    );
    expect(search.showsSection(TomSecretsSettingsSections.machine), isFalse);
    // The key is no shown name: it finds nothing by itself.
    search.query = 'windowsPasskeys';
    expect(search.matching, isEmpty);
  });

  group('texts and grades (tsm_i18n8)', () {
    testWidgets('the Settings screen mounted under another scope reads its '
        'texts there, and its search finds a setting by its title and by '
        'its section name', (tester) async {
      installTexts(at: ['a.b']);
      await settings(tester, scopePath: 'a.b');
      expect(find.text('This machine'), findsWidgets);
      expect(find.text('Lock when the system sleeps'), findsOneWidget);
      expect(find.text('Stop the service'), findsOneWidget);
      expect(find.textContaining(' (default)'), findsWidgets);
      expect(hint(tester), 'Search settings');

      // By its title: words only the title holds.
      await tester.enterText(
        find.byKey(const Key('tsm-search')),
        'fetched vault files',
      );
      await tester.pumpAndSettle();
      expect(shown(tester, 'cache'), isTrue);
      expect(shown(tester, 'capture'), isFalse);
      expect(
        find.byKey(const Key('tsm-settings-search-result-cache')),
        findsOneWidget,
      );

      // By its section's shown name.
      await tester.enterText(find.byKey(const Key('tsm-search')), 'This app');
      await tester.pumpAndSettle();
      expect(shown(tester, 'capture'), isTrue);
      expect(shown(tester, 'breach-check'), isTrue);
      expect(shown(tester, 'cache'), isFalse);
    });

    testWidgets('a policy hides "Stop the service", makes the injection '
        'variables read-only and refuses setting the machine up again', (
      tester,
    ) async {
      await installPolicy({
        'tom_secrets_ui.settings.app.stopButton': 'none',
        'tom_secrets_ui.settings.machine.injectionField': 'read',
        'tom_secrets_ui.settings.machine.setUpAgainButton': 'none',
      });
      await settings(tester);
      expect(find.text('Lock when the system sleeps'), findsOneWidget);
      expect(
        find.descendant(
          of: setting('stop'),
          matching: find.text('Stop the service'),
        ),
        findsNothing,
      );
      expect(
        absorbedAt(find.byKey(const Key('tsm-settings-injection'))),
        findsWidgets,
      );
      expect(
        absorbedAt(find.byKey(const Key('tsm-settings-link'))),
        findsNothing,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('settings.machine.setUpAgainButton', () => ran = true)();
      expect(ran, isFalse);
    });
  });
}
