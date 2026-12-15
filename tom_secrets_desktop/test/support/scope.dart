// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The scopes a test constructs the package's components in (i18n.md § 7).
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The scope a test constructs the package's components in: the package
/// name, as an application mounts it. Texts are installed there by
/// `installTexts` (support/texts.dart).
final TomScope packageScope = scopeOf('tom_secrets_desktop');

/// The root scope of the dotted [path] (`a.b` nests `b` in `a`).
TomScope scopeOf(String path) {
  TomScope? scope;
  for (final id in path.split('.')) {
    scope = TomScopeBase(scopeId: id, parentScope: scope);
  }
  return scope!;
}

/// [body] run in [packageScope]: what it constructs reads its texts under
/// `tom_secrets_desktop`.
T inPackage<T>(T Function() body) => packageScope.runInScope(body);

/// [body] run in the scope of the dotted [path].
T inScopePath<T>(String path, T Function() body) =>
    scopeOf(path).runInScope(body);
