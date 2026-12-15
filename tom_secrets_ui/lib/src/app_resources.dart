// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The apps' texts and UI authorization through Tom Core (i18n.md,
/// ui_authorization.md; tsm_i18n2). Each app assembles one texts file per
/// language and one authorization file from the packages it mounts
/// (`buildkit :tom-resources`, its `buildkit.yaml`), and at start, before
/// its first widget, [tomSecretsInstallAppResources] installs both:
///
/// - the texts as the application's `TomTextResourceProvider`;
/// - the authorization as a `TomCatalogueAuthorizationAdapter` over the
///   assembled catalogue and the app's policy. Nobody signs in to the app,
///   so the principal is none and resolves as the role `*`, which the
///   policy gives the package defaults: everything `full`.
///
/// [TomSecretsAppResourcesRoot] is the root above the first Tom widget: it
/// rebuilds the whole app when the texts change (`appResourcesRevision`, a
/// language switch, tsm_i18n12) and holds a `TomAuthorizationScope`, so a new policy shows at
/// once, and a `TomThemeScope` with the theme resource's read-only and
/// disabled looks (`tomSecretsTomTheme`, tsm_i18n3). The packages' mount scopes are root scopes held here
/// ([tomSecretsUiScope], and the apps' own), so a screen is constructed in
/// its package's scope by `runInScope`, also from code of another package,
/// instead of nesting one mount inside another.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart'
    show TomAuthorizationScope, TomThemeScope;

import 'state/text_ref.dart';
import 'widgets/style.dart' show tomSecretsTomTheme;

/// The scope `tom_secrets_ui` is mounted under in both apps (`ui` in their
/// `buildkit.yaml`): its screens are constructed in it.
final TomScope tomSecretsUiScope = TomScopeBase(
  scopeId: 'ui',
  parentScope: null,
);

/// [ref] rendered under [tomSecretsUiScope]: for an app's own code that
/// shows a text of tom_secrets_ui outside the package's widgets.
String tomSecretsUiText(TomSecretsTextRef ref) =>
    tomSecretsUiScope.runInScope(() => tomSecretsText(ref));

/// The assembled texts file of [app] in [language], as the app's assets
/// hold it.
String tomSecretsAppTextsAsset(String app, {String language = 'en'}) =>
    'assets/resources/${app}_$language.json';

/// The assembled authorization file of [app].
String tomSecretsAppAuthAsset(String app) =>
    'assets/resources/${app}_auth.json';

/// Loads [app]'s assembled texts in [language] and its authorization file
/// with [read] (default: the app's asset bundle) and installs them: the
/// texts provider (bumping `appResourcesRevision`) and the authorization
/// adapter, whose principal is none (the role `*`).
Future<void> tomSecretsInstallAppResources(
  String app, {
  String language = 'en',
  Future<String> Function(String path)? read,
}) async {
  final load = read ?? rootBundle.loadString;
  final texts =
      jsonDecode(await load(tomSecretsAppTextsAsset(app, language: language)))
          as Map<String, dynamic>;
  final authorization = await TomCatalogueAuthorization.load(
    tomSecretsAppAuthAsset(app),
    load,
  );
  TomAuthorization.adapter = TomCatalogueAuthorizationAdapter(
    authorization,
    principal: () => null,
  );
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from(texts),
  );
}

/// The app's root above its first Tom widget: builds [app] in [scope]
/// again whenever the installed texts change, under a
/// `TomAuthorizationScope` and the theme's `TomThemeScope`.
class TomSecretsAppResourcesRoot extends StatefulWidget {
  /// The root that builds [app] in [scope].
  const TomSecretsAppResourcesRoot({
    super.key,
    required this.scope,
    required this.app,
  });

  /// The mount scope the app's root widget is constructed in.
  final TomScope scope;

  /// Constructs the app's root widget (called in [scope], again after a
  /// language change).
  final Widget Function() app;

  @override
  State<TomSecretsAppResourcesRoot> createState() => _AppResourcesRootState();
}

class _AppResourcesRootState extends State<TomSecretsAppResourcesRoot> {
  // Held here: the revision holds its observers weakly.
  TomObserver? _observer;

  @override
  void initState() {
    super.initState();
    _observer =
        TomTextResourceProvider.appResourcesRevision >>
        (_) {
          if (mounted) _rebuildAll();
        };
  }

  /// Every widget built again in the new language (a language switch):
  /// each element marked from the root down, the routes of open dialogs
  /// and menus included, so a widget that depends on nothing that changed
  /// reads its texts again too. Elements and their states stay, so nothing
  /// typed is lost.
  void _rebuildAll() {
    setState(() {});
    void mark(Element element) {
      element.markNeedsBuild();
      element.visitChildren(mark);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) mark(root);
  }

  @override
  void dispose() {
    final observer = _observer;
    if (observer != null) {
      TomTextResourceProvider.appResourcesRevision.removeObserver(observer);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TomThemeScope(
    // The platform's brightness: the apps follow the system's light or dark.
    theme: tomSecretsTomTheme(
      MediaQuery.maybePlatformBrightnessOf(context) ??
          View.of(context).platformDispatcher.platformBrightness,
    ),
    child: TomAuthorizationScope(child: widget.scope.runInScope(widget.app)),
  );
}
