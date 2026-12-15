// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The carriers of the package's coverage checks (i18n.md § 7,
/// ui_authorization.md § 8): the calls that name its elements besides
/// `tomId:` and `TomCtr.resolvePath`.
library;

import 'package:tom_resource_testing/tom_resource_testing.dart';

/// The calls that name the package's texts besides `tomId:` and
/// `TomCtr.resolvePath` (i18n.md § 7): its text references
/// (`tomSecretsRef`, `tomSecretsId`, text_ref.dart) and the `TomTexts` of a
/// component (`texts.text('<id>.<key>')`, `texts.count('<id>', n)`).
const tomSecretsUiTextCarriers = [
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

/// The text carriers, and the calls that name an element only for its
/// grade: an action triggered by its element's id
/// (`TomSecretsActions.trigger`) and a graded element
/// (`tomSecretsGraded('<id>', context, ...)`).
const tomSecretsUiAuthCarriers = [
  ...tomSecretsUiTextCarriers,
  TextIdCarrier.call(r'\.trigger'),
  TextIdCarrier.call(r'\btomSecretsGraded'),
];
