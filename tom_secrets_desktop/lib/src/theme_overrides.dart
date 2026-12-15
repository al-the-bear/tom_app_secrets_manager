// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop's theme overrides file (tsm_i18n3): `theme.json` beside the
/// service pins `tsm` and the app share (`~/.config/tsm/theme.json`,
/// `%APPDATA%\tsm\theme.json` on Windows, `$TSM_CONFIG_DIR/theme.json` when
/// that is set). Read once at start and laid over the shipped theme
/// resource; an advanced setting the user guide describes, with nothing in
/// Settings.
library;

import 'dart:io';

import 'package:tom_secrets_client/admin.dart' show tomSecretsPinFile;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show tomSecretsThemeOverrides;

/// The theme overrides file of this user.
File tomSecretsThemeOverridesFile({Map<String, String>? environment}) => File(
  '${File(tomSecretsPinFile(environment: environment)).parent.path}'
  '${Platform.pathSeparator}theme.json',
);

/// The overrides in [file] (default [tomSecretsThemeOverridesFile]), or
/// `null` when there is none or it holds no JSON object: the app then starts
/// with the shipped theme.
Future<Map<String, dynamic>?> tomSecretsReadThemeOverrides({File? file}) async {
  final overrides = file ?? tomSecretsThemeOverridesFile();
  try {
    return tomSecretsThemeOverrides(await overrides.readAsString());
  } on FileSystemException {
    return null;
  }
}
