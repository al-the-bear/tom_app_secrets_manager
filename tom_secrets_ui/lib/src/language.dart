// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's language (tsm_i18n12): English, German, French or Spanish,
/// chosen in the First run and in Settings › This app, kept in the device's
/// preferences (`app.language` on the desktop, `mobile.language` on the
/// phone) and applied at once: [TomSecretsLanguage.choose] installs that
/// language's assembled texts, and the app's root rebuilds every widget,
/// open dialogs included, which keeps what was typed.
///
/// Without a choice the app follows the system language when it is one of
/// the four, else English ([tomSecretsSystemLanguage]).
library;

import 'package:flutter/widgets.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

import 'app_resources.dart' show tomSecretsInstallAppResources;
import 'ports/desktop_ports.dart' show TomSecretsPreferences;

/// The languages the apps are written in, English first.
const List<String> tomSecretsLanguages = ['en', 'de', 'fr', 'es'];

/// The locales of [tomSecretsLanguages], for a `MaterialApp`'s
/// `supportedLocales`.
final List<Locale> tomSecretsLocales = [
  for (final code in tomSecretsLanguages) Locale(code),
];

/// The delegates of Material's, Cupertino's and the widgets' own texts
/// (a date picker's, a text field's menu) in [tomSecretsLocales]: every
/// `MaterialApp` of the apps names them with [tomSecretsLocale].
const List<LocalizationsDelegate<Object?>> tomSecretsLocalizationsDelegates = [
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];

/// The locale of the language shown ([TomSecretsLanguage.current]; English
/// before one is installed).
Locale get tomSecretsLocale => Locale(TomSecretsLanguage.current?.code ?? 'en');

/// Each language's name in itself, as the pickers show it (a language is
/// found by its own name, whatever the app shows now).
const Map<String, String> tomSecretsLanguageNames = {
  'en': 'English',
  'de': 'Deutsch',
  'fr': 'Français',
  'es': 'Español',
};

/// The first of [locales] (default: the platform's, in its order of
/// preference) whose language is one of [tomSecretsLanguages], else `en`.
String tomSecretsSystemLanguage([List<Locale>? locales]) {
  final preferred =
      locales ?? WidgetsBinding.instance.platformDispatcher.locales;
  for (final locale in preferred) {
    final code = locale.languageCode.toLowerCase();
    if (tomSecretsLanguages.contains(code)) return code;
  }
  return 'en';
}

/// The app's language: the one shown, the one kept, and the switch.
///
/// One per app, made by its composition root before the first widget
/// ([TomSecretsLanguage.start]) and installed as [current]; the First run's
/// picker and Settings read and change it there.
final class TomSecretsLanguage extends ChangeNotifier {
  /// A language for [app] (its assembled texts' name) whose choice is kept
  /// in [preferences] under [preferenceKey]; [install] installs a language's
  /// texts (default: [tomSecretsInstallAppResources] from the app's assets).
  TomSecretsLanguage({
    required this.app,
    required this.preferences,
    required this.preferenceKey,
    Future<void> Function(String app, String language)? install,
    this._systemLocales,
  }) : _install =
           install ??
           ((app, language) =>
               tomSecretsInstallAppResources(app, language: language));

  /// The language installed now, read by the First run and Settings; null
  /// before an app made one (a test of a screen alone).
  static TomSecretsLanguage? current;

  /// The preference key of the desktop app's choice.
  static const desktopPreferenceKey = 'app.language';

  /// The preference key of the phone's choice.
  static const mobilePreferenceKey = 'mobile.language';

  /// The name of the app's assembled texts.
  final String app;

  /// Where the choice is kept.
  final TomSecretsPreferences preferences;

  /// The key it is kept under.
  final String preferenceKey;

  final Future<void> Function(String app, String language) _install;
  final List<Locale>? _systemLocales;
  String _code = 'en';

  /// The language shown now.
  String get code => _code;

  /// The language kept in the preferences, or null when none was chosen
  /// (the system's is shown then).
  String? get chosen {
    final kept = preferences.read(preferenceKey);
    return tomSecretsLanguages.contains(kept) ? kept : null;
  }

  /// The language without a choice: the system's, when it is one of the
  /// four, else English.
  String get systemDefault => tomSecretsSystemLanguage(_systemLocales);

  /// Installs the language kept (else [systemDefault]) and makes this one
  /// [current]; called once, before the app's first widget.
  Future<void> start() async {
    _code = chosen ?? systemDefault;
    await _install(app, _code);
    current = this;
  }

  /// Shows [language] from now on and keeps it: its texts installed (the
  /// root rebuilds), the choice written. An unknown language is refused.
  Future<void> choose(String language) async {
    if (!tomSecretsLanguages.contains(language)) {
      throw ArgumentError.value(language, 'language', 'not offered');
    }
    if (language != _code) {
      await _install(app, language);
      _code = language;
      notifyListeners();
    }
    await preferences.write(preferenceKey, language);
  }

  /// Ends [current] when it is this one (a test's tear-down).
  @visibleForTesting
  void uninstall() {
    if (identical(current, this)) current = null;
  }
}
