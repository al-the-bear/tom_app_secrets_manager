// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Who started the host (part-browser, "The caller's origin"): Chromium
/// browsers pass the calling extension's origin (`chrome-extension://<id>/`)
/// as the first argument (on Windows a `--parent-window=` follows); Firefox
/// passes the manifest's path and the extension's id; in Safari the macOS
/// app's extension handler starts it with the extension's origin
/// (`safari-web-extension://<bundle id>`). The host serves only the
/// product's published extensions (`tom_secrets_client`'s
/// [TomSecretsBrowserExtension.admitted]); the development build's id, whose
/// key is public, only when the host is compiled with
/// `-Dtsm.development=true` ([tomSecretsDevelopmentBuild]). The service
/// checks the same from the host's measured arguments (protocol.md 5.5).
library;

import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsBrowserExtension,
        TomSecretsBrowserFamily,
        tomSecretsDevelopmentBuild;

export 'package:tom_secrets_client/admin.dart'
    show TomSecretsBrowserFamily, tomSecretsSafariExtensionId;

/// The origin scheme the Safari handler passes.
const String tomSecretsSafariOriginScheme = 'safari-web-extension://';

/// The extension that started the host.
final class TomSecretsBrowserCaller {
  /// The extension [origin] of [family].
  const TomSecretsBrowserCaller(this.family, this.origin, this.extension);

  /// From the host's command-line [arguments], or null when they name no
  /// extension (the host was started by something other than a browser).
  static TomSecretsBrowserCaller? fromArguments(List<String> arguments) {
    final extension = TomSecretsBrowserExtension.fromArguments(arguments);
    if (extension == null) return null;
    final origin = switch (extension.family) {
      TomSecretsBrowserFamily.firefox => extension.id,
      _ => arguments.firstWhere(
        (a) =>
            a.startsWith('chrome-extension://') ||
            a.startsWith(tomSecretsSafariOriginScheme),
      ),
    };
    return TomSecretsBrowserCaller(extension.family, origin, extension);
  }

  /// The browser family.
  final TomSecretsBrowserFamily family;

  /// The extension's origin (Chromium, Safari) or id (Firefox), as the
  /// browser passed it.
  final String origin;

  /// The extension.
  final TomSecretsBrowserExtension extension;

  /// The extension's id.
  String get extensionId => extension.id;

  /// Whether it is one of the product's extensions this build serves: the
  /// published ones, and the development build's only in a development
  /// build ([development], default [tomSecretsDevelopmentBuild]).
  bool isProducts({bool development = tomSecretsDevelopmentBuild}) =>
      extension.admitted(development: development);

  /// The name `hello` gives the host: shown in the approval prompt, never
  /// trusted (the service matches the measured executable, its parent and
  /// its arguments).
  String get clientName =>
      'Tom Secrets Manager browser extension in ${family.label} ($origin)';
}
