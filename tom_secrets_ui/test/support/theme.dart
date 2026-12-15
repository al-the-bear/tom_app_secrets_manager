import 'dart:io';

/// The theme resource as the package ships it (run from the package root).
String shippedThemeSource() =>
    File('lib/resources/tom_secrets_ui_theme.json').readAsStringSync();
