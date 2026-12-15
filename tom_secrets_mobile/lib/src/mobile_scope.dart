// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scope `tom_secrets_mobile` is mounted under in the phone app
/// (`mobile` in its `buildkit.yaml`; i18n.md § 8, tsm_i18n2): its screens
/// are constructed in it; the screens of `tom_secrets_ui` it shows are
/// constructed in `tomSecretsUiScope`.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The phone package's mount scope, a root scope: entered with
/// `runInScope`, never nested in another package's.
final TomScope tomSecretsMobileScope = TomScopeBase(
  scopeId: 'mobile',
  parentScope: null,
);

/// The phone app's name for its assembled resource files
/// (`assets/resources/tom_secrets_mobile_en.json`, `..._auth.json`).
const String tomSecretsMobileResourcesApp = 'tom_secrets_mobile';
