// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scope `tom_secrets_desktop` is mounted under in the desktop app
/// (`desktop` in `tom_secrets_app/buildkit.yaml`; i18n.md § 8, tsm_i18n2):
/// its screens are constructed in it.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The desktop package's mount scope, a root scope: code of another package
/// enters it with `runInScope` instead of nesting it in its own.
final TomScope tomSecretsDesktopScope = TomScopeBase(
  scopeId: 'desktop',
  parentScope: null,
);

/// Texts read in [tomSecretsDesktopScope], for the app's calls of this
/// package's functions that run later, outside the scope (leaving the demo,
/// setting the machine up again).
TomTexts tomSecretsDesktopTexts() =>
    tomSecretsDesktopScope.runInScope(TomTexts.new);
