// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The package's authorization file and its code agree
/// (ui_authorization.md § 8): every interactive element the code names is
/// declared in `lib/resources/tom_secrets_desktop_auth.json`, and every
/// declaration is named by the code.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

import 'support/coverage.dart';

void main() {
  test('authorization declarations and code agree', () {
    expectAuthCoverage('tom_secrets_desktop', carriers: authCarriers);
  });
}
