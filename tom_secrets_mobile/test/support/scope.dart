// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scopes the phone's widgets are constructed in, in tests: the app's
/// mount `mobile` (as `main.dart` constructs the app), or another path to
/// check that a widget reads its texts where it is mounted (i18n.md § 7).
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart'
    show tomSecretsMobileScope;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsTextRef, tomSecretsText;

/// A chain of scopes for [path] (`a.b`).
TomScope scopeOf(String path) {
  TomScope? scope;
  for (final id in path.split('.')) {
    scope = TomScopeBase(scopeId: id, parentScope: scope);
  }
  return scope!;
}

/// [body] run in the app's mount of the package, `mobile`.
T inPackage<T>(T Function() body) => tomSecretsMobileScope.runInScope(body);

/// [body] run in the scope chain [path].
T inScopePath<T>(String path, T Function() body) =>
    scopeOf(path).runInScope(body);

/// [ref] (a text of tom_secrets_mobile) rendered under its mount; null
/// passes through.
String? inPackageText(TomSecretsTextRef? ref) =>
    ref == null ? null : inPackage(() => tomSecretsText(ref));
