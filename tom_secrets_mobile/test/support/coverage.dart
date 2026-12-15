// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The carriers the package's coverage checks find ids by (i18n.md § 7,
/// ui_authorization.md § 8).
library;

import 'package:tom_resource_testing/tom_resource_testing.dart';

/// The calls that name a text of the package family (tom_secrets_ui's text
/// references and Tom Core's `TomTexts`).
const carriers = [
  TextIdCarrier.call(r'\btomSecretsId'),
  TextIdCarrier.call(r'\btomSecretsRef', paramsArgument: 'params'),
  TextIdCarrier.call(
    r'\b(?:texts|_texts|_tomTexts|t|TomTexts\(\))\.text',
    includesKey: true,
    paramsArgument: 'params',
  ),
  TextIdCarrier.call(
    r'\b(?:texts|_texts|_tomTexts|t|TomTexts\(\))\.count',
    paramsArgument: 'params',
    implicitParams: {'count'},
  ),
];

/// The text carriers, plus the calls that name an element only for its
/// grade.
const authCarriers = [
  ...carriers,
  TextIdCarrier.call(r'\.trigger'),
  TextIdCarrier.call(r'\btomSecretsGraded'),
];
