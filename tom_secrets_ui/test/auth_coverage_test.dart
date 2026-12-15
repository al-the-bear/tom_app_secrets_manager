// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

import 'support/coverage_carriers.dart';

void main() {
  test('authorization declarations and code agree', () {
    expectAuthCoverage('tom_secrets_ui', carriers: tomSecretsUiAuthCarriers);
  });
}
