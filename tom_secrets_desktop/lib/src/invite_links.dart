// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Invitation links of a tsm server (`tsm-invite:`, protocol.md
/// 6.19) opened by the OS, on every desktop:
///
/// - **macOS:** the app's Info.plist names the scheme; macOS hands an
///   opened link to the running app (starting it first), which takes it
///   from this package's `links` channel ([TomSecretsDesktopLinks]);
/// - **Windows:** the MSIX package names the protocol in its manifest; a
///   plain install has it in the user's registry
///   (`HKCU\Software\Classes\tsm-invite`, [TomSecretsLinkRegistration]),
///   written at every start when it differs;
/// - **Linux:** the deb's `.desktop` file names
///   `x-scheme-handler/tsm-invite`; a plain install writes a hidden entry
///   of its own (`$XDG_DATA_HOME/applications/<appId>-links.desktop`) and
///   makes it the default with `xdg-mime`.
///
/// On Windows and Linux the link comes as the app's argument
/// ([tomSecretsInviteLinkArgument]); a running app takes it over the
/// one-instance channel.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:win32_registry/win32_registry.dart';

/// The first argument of [args] that is an invitation link, or null.
String? tomSecretsInviteLinkArgument(List<String> args) {
  for (final a in args) {
    if (a.trim().startsWith('tsm-invite:')) return a.trim();
  }
  return null;
}

/// The channel the macOS plugin hands opened links to.
const MethodChannel tomSecretsLinksChannel = MethodChannel(
  'tom_secrets_desktop/links',
);

/// **[D]** The links macOS opened (the scheme in the Info.plist): those
/// that came before the app asked, then each one as it comes.
abstract final class TomSecretsDesktopLinks {
  /// Calls [onLink] with every link the OS opens; on macOS only (Windows
  /// and Linux pass it as the argument).
  static Future<void> listen(
    void Function(String link) onLink, {
    String? operatingSystem,
    MethodChannel channel = tomSecretsLinksChannel,
  }) async {
    if ((operatingSystem ?? Platform.operatingSystem) != 'macos') return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'link' && call.arguments is String) {
        onLink(call.arguments as String);
      }
    });
    try {
      final taken = await channel.invokeListMethod<String>('take') ?? const [];
      taken.forEach(onLink);
    } on MissingPluginException {
      // A build without the plugin's channel (tests).
    } on PlatformException {
      // Nothing to take.
    }
  }
}

/// **[D]** The scheme `tsm-invite:` registered for a plain install of the
/// app at [appPath] (default this executable): the user's registry on
/// Windows, a handler entry and `xdg-mime` on Linux; nothing on macOS (the
/// Info.plist), in an MSIX package (its manifest) or a deb install (its
/// `.desktop` file).
final class TomSecretsLinkRegistration {
  /// The registration of the app [appId] (its `.desktop` name on Linux).
  TomSecretsLinkRegistration({
    required this.appId,
    String? appPath,
    String? operatingSystem,
    Map<String, String>? environment,
    Future<ProcessResult> Function(String, List<String>)? run,
  }) : _path = appPath ?? Platform.resolvedExecutable,
       _os = operatingSystem ?? Platform.operatingSystem,
       _environment = environment ?? Platform.environment,
       _run = run ?? Process.run;

  /// The app's id (Linux: `de.kyaw.tomSecretsApp`).
  final String appId;

  final String _path;
  final String _os;
  final Map<String, String> _environment;
  final Future<ProcessResult> Function(String, List<String>) _run;

  static const String _classes = r'Software\Classes\tsm-invite';

  /// The command Windows runs for a link: the app with the link.
  String get windowsCommand => '"$_path" "%1"';

  /// Whether the app is installed where the OS registers the scheme for it
  /// (an MSIX package, the deb's `/usr/lib`).
  bool get registeredByInstall =>
      (_os == 'windows' && _path.toLowerCase().contains(r'\windowsapps\')) ||
      (_os == 'linux' && _path.startsWith('/usr/'));

  /// The Linux handler entry.
  File get linuxEntryFile {
    final data = _environment['XDG_DATA_HOME'];
    final base = data != null && data.isNotEmpty
        ? data
        : '${_environment['HOME'] ?? ''}/.local/share';
    return File('$base/applications/$appId-links.desktop');
  }

  /// The Linux handler entry's text.
  String get linuxEntry =>
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Tom Secrets Manager\n'
      'Exec="$_path" %u\n'
      'NoDisplay=true\n'
      'MimeType=x-scheme-handler/tsm-invite;\n';

  /// Writes the registration where it differs; whether anything was
  /// written. A failure is left to the next start.
  Future<bool> ensure() async {
    if (registeredByInstall) return false;
    try {
      switch (_os) {
        case 'windows':
          return _ensureWindows();
        case 'linux':
          return await _ensureLinux();
      }
    } on Object {
      return false;
    }
    return false;
  }

  bool _ensureWindows() {
    final key = CURRENT_USER.create(_classes);
    try {
      final command = CURRENT_USER.create('$_classes\\shell\\open\\command');
      try {
        if (key.getString('URL Protocol') != null &&
            command.getString('') == windowsCommand) {
          return false;
        }
        key
          ..setValue(
            '',
            const RegistryValue.string('URL:Tom Secrets Manager invitation'),
          )
          ..setValue('URL Protocol', const RegistryValue.string(''));
        command.setValue('', RegistryValue.string(windowsCommand));
        return true;
      } finally {
        command.close();
      }
    } finally {
      key.close();
    }
  }

  Future<bool> _ensureLinux() async {
    final file = linuxEntryFile;
    if (file.existsSync() && file.readAsStringSync() == linuxEntry) {
      return false;
    }
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(linuxEntry);
    await _run('xdg-mime', [
      'default',
      '$appId-links.desktop',
      'x-scheme-handler/tsm-invite',
    ]);
    return true;
  }
}
