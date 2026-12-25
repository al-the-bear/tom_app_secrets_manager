// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The Tom UI modules' own scopes (i18n.md, mounts): a module's
/// component reads its texts and grades under the scope it is constructed
/// in, and both apps mount each module this package uses under its package
/// name (`tom_credentials_ui`, `tom_sync_ui`). This package constructs a
/// module's component inside that scope, whatever scope it is in itself,
/// so the module's own words are read.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_credentials_ui/tom_credentials_ui.dart'
    show tomCredentialsUiScope;

/// The packages whose scope a module exports itself.
final Map<String, TomScope> _scopes = {
  'tom_credentials_ui': tomCredentialsUiScope,
};

/// The top-level scope of [package]: `<package>`, directly under the root.
/// One instance per name, so running in it inside itself does not nest.
TomScope tomSecretsPackageScope(String package) => _scopes.putIfAbsent(
  package,
  () => TomScopeBase(scopeId: package, parentScope: TomScope.defaultScope),
);

/// [body] run in [package]'s top-level scope: a module's component it
/// constructs reads its texts and grades under `<package>`.
T tomSecretsInPackageScope<T>(String package, T Function() body) =>
    tomSecretsPackageScope(package).runInScope(body);
