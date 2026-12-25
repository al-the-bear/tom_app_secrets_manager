// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's language (tsm_i18n12): the system's when it is one of the
/// four, else English; kept in the preferences; switched at once from the
/// picker, open dialogs included and nothing typed lost; the choice holds
/// after a restart. Every language file has every entry of the English one
/// (the coverage test checks the same, i18n.md § 9 point 6).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show TomTextResourceProvider;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';
import 'support/texts.dart';

/// A language over [preferences] whose texts are the package's own files,
/// installed under the package's scope; [installed] records each language.
TomSecretsLanguage _language(
  TomSecretsPreferences preferences, {
  List<Locale> system = const [Locale('en', 'US')],
  List<String>? installed,
}) => TomSecretsLanguage(
  app: 'demo_app',
  preferences: preferences,
  preferenceKey: TomSecretsLanguage.desktopPreferenceKey,
  systemLocales: system,
  install: (app, language) async {
    installed?.add(language);
    installTexts(at: const [packageName], language: language);
  },
);

/// The plural forms a count's text has (CLDR): which of them a language
/// writes is its own, so they count as one entry.
const _pluralForms = {'zero', 'one', 'two', 'few', 'many', 'other'};

/// Every entry of [node] (`a.b.c`): its leaf paths, a count's forms as one.
Set<String> _leaves(Object? node, [String at = '']) => switch (node) {
  final Map<String, dynamic> map
      when map.isNotEmpty && map.keys.every(_pluralForms.contains) =>
    {at},
  final Map<String, dynamic> map => {
    for (final e in map.entries)
      ..._leaves(e.value, at.isEmpty ? e.key : '$at.${e.key}'),
  },
  _ => {at},
};

void main() {
  tearDown(() {
    TomSecretsLanguage.current?.uninstall();
    clearTexts();
  });

  group('the system language', () {
    test('the first of the four the platform prefers', () {
      expect(
        tomSecretsSystemLanguage(const [Locale('ja'), Locale('fr', 'CA')]),
        'fr',
      );
      expect(tomSecretsSystemLanguage(const [Locale('de', 'AT')]), 'de');
      expect(tomSecretsSystemLanguage(const [Locale('ES')]), 'es');
    });

    test('English when none of them is offered', () {
      expect(tomSecretsSystemLanguage(const [Locale('ja')]), 'en');
      expect(tomSecretsSystemLanguage(const []), 'en');
    });
  });

  group('the choice', () {
    test('without one the system language is installed and nothing is '
        'written', () async {
      final preferences = TomSecretsMemoryPreferences();
      final installed = <String>[];
      final language = _language(
        preferences,
        system: const [Locale('es', 'MX')],
        installed: installed,
      );
      await language.start();
      expect(language.code, 'es');
      expect(language.chosen, isNull);
      expect(installed, ['es']);
      expect(TomSecretsLanguage.current, same(language));
      expect(preferences.read('app.language'), isNull);
    });

    test('a choice is installed, kept and holds after a restart', () async {
      final preferences = TomSecretsMemoryPreferences();
      final first = _language(preferences);
      await first.start();
      var notified = 0;
      first.addListener(() => notified++);
      await first.choose('de');
      expect(first.code, 'de');
      expect(notified, 1);
      expect(preferences.read('app.language'), 'de');
      first.uninstall();

      // The next start, on a system in another language.
      final installed = <String>[];
      final again = _language(
        preferences,
        system: const [Locale('fr')],
        installed: installed,
      );
      await again.start();
      expect(again.code, 'de');
      expect(installed, ['de']);
    });

    test('the system language chosen is kept too; an unknown one is '
        'refused', () async {
      final preferences = TomSecretsMemoryPreferences();
      final language = _language(preferences);
      await language.start();
      await language.choose('en');
      expect(preferences.read('app.language'), 'en');
      expect(() => language.choose('ja'), throwsArgumentError);
      expect(language.code, 'en');
    });

    test('a kept value that is no language is passed over', () async {
      final preferences = TomSecretsMemoryPreferences();
      await preferences.write('app.language', 'klingon');
      final language = _language(preferences, system: const [Locale('fr')]);
      await language.start();
      expect(language.code, 'fr');
    });
  });

  test('each language file has every entry of the English one', () {
    final english = _leaves(packageTexts()[packageName]);
    for (final language in tomSecretsLanguages.skip(1)) {
      final other = _leaves(packageTexts(language: language)[packageName]);
      expect(
        english.difference(other),
        isEmpty,
        reason: '$language lacks entries',
      );
      expect(
        other.difference(english),
        isEmpty,
        reason: '$language has entries English has not',
      );
    }
  });

  testWidgets('choosing a language switches the texts without a restart: '
      'the page, the open dialog and the menu; what was typed stays', (
    tester,
  ) async {
    final preferences = TomSecretsMemoryPreferences();
    final language = _language(preferences);
    await language.start();
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    await tester.pumpWidget(
      TomSecretsAppResourcesRoot(
        scope: packageScope,
        app: () => MaterialApp(
          locale: tomSecretsLocale,
          supportedLocales: tomSecretsLocales,
          localizationsDelegates: tomSecretsLocalizationsDelegates,
          home: Scaffold(
            body: Column(
              children: [
                TomSecretsLanguagePicker(),
                TomText(tomId: 'common.cancelButton', key: const Key('page')),
                Builder(
                  builder: (context) => TextButton(
                    key: const Key('open'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => packageScope.runInScope(
                        () => AlertDialog(
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TomText(
                                tomId: 'common.cancelButton',
                                key: const Key('dialog'),
                              ),
                              TextField(
                                key: const Key('typed'),
                                controller: typed,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    String shown(String key) =>
        tester.widget<Text>(inner<Text>(find.byKey(Key(key)))).data!;
    expect(shown('page'), 'Cancel');
    expect(find.text('English'), findsOneWidget);

    // A dialog over the page, with something typed into it.
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('typed')), 'half a note');
    expect(shown('dialog'), 'Cancel');

    // Settings' choice, made while the dialog is open.
    await tester.runAsync(() => language.choose('de'));
    await tester.pumpAndSettle();
    final german = TomTextResourceProvider.getAppResources().getText(
      '$packageName.common.cancelButton.label',
    );
    expect(german, isNot('Cancel'));
    expect(shown('page'), german);
    expect(shown('dialog'), german);
    expect(typed.text, 'half a note');
    expect(
      Localizations.localeOf(tester.element(find.byKey(const Key('page')))),
      const Locale('de'),
    );
    expect(preferences.read('app.language'), 'de');
  });

  testWidgets('the picker shows the language installed and chooses '
      'another', (tester) async {
    final preferences = TomSecretsMemoryPreferences();
    final language = _language(preferences, system: const [Locale('fr')]);
    await language.start();
    await tester.pumpWidget(
      TomSecretsAppResourcesRoot(
        scope: packageScope,
        app: () => MaterialApp(
          locale: tomSecretsLocale,
          supportedLocales: tomSecretsLocales,
          localizationsDelegates: tomSecretsLocalizationsDelegates,
          home: Scaffold(body: TomSecretsLanguagePicker()),
        ),
      ),
    );
    expect(find.text('Français'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-language-es')).last);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(language.code, 'es');
    expect(find.text('Español'), findsOneWidget);
    expect(preferences.read('app.language'), 'es');
  });
}
