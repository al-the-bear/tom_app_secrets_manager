// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Every test of this package runs with the package's English texts
/// installed (tsm_i18n2): set up before each test, taken away after it, as
/// an application installs its texts before its first widget.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomThemeResources;
import 'package:tom_secrets_ui/tom_secrets_ui.dart' show tomSecretsInstallTheme;

import 'support/texts.dart';
import 'support/theme.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(installTexts);
  // The shipped theme resource, as the apps install it at start
  // (tsm_i18n3).
  tomSecretsInstallTheme(TomThemeResources.fromJson(shippedThemeSource()));
  tearDown(clearTexts);
  await testMain();
}
