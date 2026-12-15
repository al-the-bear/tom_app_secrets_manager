import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsTextRef, tomSecretsText;

/// The scope a test constructs the package's widgets in: the package name,
/// as an application mounts it (i18n.md § 7). Texts are installed there by
/// `installTexts` (support/texts.dart).
final TomScope packageScope = scopeOf('tom_secrets_ui');

/// The root scope of the dotted [path] (`a.b` nests `b` in `a`).
TomScope scopeOf(String path) {
  TomScope? scope;
  for (final id in path.split('.')) {
    scope = TomScopeBase(scopeId: id, parentScope: scope);
  }
  return scope!;
}

/// [body] run in [packageScope]: what it constructs reads its texts and
/// grades under `tom_secrets_ui`.
T inPackage<T>(T Function() body) => packageScope.runInScope(body);

/// [ref] rendered in [packageScope], as the package's screens show it; null
/// stays null.
String? inPackageText(TomSecretsTextRef? ref) =>
    ref == null ? null : inPackage(() => tomSecretsText(ref));

/// [body] run in the scope of the dotted [path].
T inScopePath<T>(String path, T Function() body) =>
    scopeOf(path).runInScope(body);

/// The [T] at or below [finder]: the Flutter widget a Tom component that
/// carries the finder's key builds (`TomText` builds a `Text`, `TomTextField`
/// a `TextField`), or the widget itself where it is one.
Finder inner<T extends Widget>(Finder finder) => find
    .descendant(of: finder, matching: find.byType(T), matchRoot: true)
    .first;
