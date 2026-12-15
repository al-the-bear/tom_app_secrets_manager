// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Every test of this package runs with the package's English texts
/// installed (tsm_i18n2): set up before each test, taken away after it, as
/// an application installs its texts before its first widget.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'support/texts.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(installTexts);
  tearDown(clearTexts);
  await testMain();
}
