// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The login items of the product's other builds (part-app, "Tray and menu
/// bar"): every build registers itself to start at login, so an old
/// development build, or one from before a rename of its bundle id, stays a
/// login item and starts next to (or instead of) the installed app. At
/// start the app finds them and offers to remove them:
///
/// - macOS: the user's Background Task Management records
///   (`sfltool dumpbtm`, the user's own block; macOS asks for an
///   administrator's password, so only when the user asks in Settings) of
///   the product's bundle ids
///   at another path. A build removes only its own `SMAppService`
///   registration: a build that knows `--remove-login-item`
///   ([tomSecretsRemoveLoginItemArgument], from
///   [tomSecretsRemoveLoginItemSince] on) is started with it; an older one
///   is switched off in System Settings › General › Login Items, which the
///   app opens.
/// - Windows: the user's `Run` value of the app naming another executable.
/// - Linux: the app's XDG autostart entry naming another executable.
library;

import 'dart:io';

import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsStaleLoginItem, TomSecretsStaleLoginItems;
import 'package:win32_registry/win32_registry.dart';

import 'platform_channels.dart';

/// The argument that makes a build remove its own login item and end.
const String tomSecretsRemoveLoginItemArgument = '--remove-login-item';

/// The first version that knows [tomSecretsRemoveLoginItemArgument].
const String tomSecretsRemoveLoginItemSince = '0.1.36';

/// The bundle ids the product's macOS app had: today's and the one before
/// the rename.
const List<String> tomSecretsAppBundleIds = [
  'de.kyaw.tomSecretsApp',
  'com.althebear.tomSecretsApp',
];

/// Runs a program; answers its exit code and output.
typedef TomSecretsRun =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// The login items of the product's other builds, found and removed.
final class TomSecretsOtherLoginItems implements TomSecretsStaleLoginItems {
  /// The other builds' login items of the app named [appName] whose own
  /// executable is [ownPath] (default this one); [run], [operatingSystem],
  /// [environment] and [uid] for tests.
  TomSecretsOtherLoginItems({
    required this.appName,
    String? ownPath,
    String? operatingSystem,
    Map<String, String>? environment,
    TomSecretsRun? run,
    int? uid,
  }) : _os = operatingSystem ?? Platform.operatingSystem,
       _own = ownPath ?? Platform.resolvedExecutable,
       _environment = environment ?? Platform.environment,
       _run = run ?? Process.run,
       _uid = uid;

  /// The app's name: the Run value's, the autostart entry's.
  final String appName;

  final String _os;
  final String _own;
  final Map<String, String> _environment;
  final TomSecretsRun _run;
  final int? _uid;

  late final TomSecretsDesktopLoginItem _ownItem = TomSecretsDesktopLoginItem(
    appName: appName,
    appPath: _own,
    operatingSystem: _os,
    environment: _environment,
  );

  /// This build's app bundle on macOS (`…/Name.app`), its executable's
  /// path elsewhere.
  String get _ownApp {
    final at = _own.indexOf('.app/');
    return at < 0 ? _own : _own.substring(0, at + 4);
  }

  /// macOS: `sfltool dumpbtm` needs an administrator's authorization, so
  /// the records are read only when the user asks.
  @override
  bool get asksForPassword => _os == 'macos';

  @override
  Future<List<TomSecretsStaleLoginItem>> find() async {
    try {
      switch (_os) {
        case 'macos':
          return await _findMacOS();
        case 'windows':
          final key = CURRENT_USER.open(
            r'Software\Microsoft\Windows\CurrentVersion\Run',
          );
          try {
            final command = key.getString(appName);
            return command == null || command == _ownItem.command
                ? const []
                : [TomSecretsStaleLoginItem(path: _executableOf(command))];
          } finally {
            key.close();
          }
        default:
          final file = _ownItem.autostartFile;
          if (!file.existsSync()) return const [];
          final exec = file
              .readAsLinesSync()
              .where((l) => l.startsWith('Exec='))
              .map((l) => l.substring(5))
              .firstOrNull;
          return exec == null || exec == _ownItem.command
              ? const []
              : [TomSecretsStaleLoginItem(path: _executableOf(exec))];
      }
    } on Object {
      // A platform that does not tell: nothing is offered.
      return const [];
    }
  }

  /// The executable a command starts: its first, quoted, word.
  static String _executableOf(String command) {
    final c = command.trim();
    if (c.startsWith('"')) {
      final end = c.indexOf('"', 1);
      if (end > 0) return c.substring(1, end);
    }
    return c.split(' ').first;
  }

  Future<List<TomSecretsStaleLoginItem>> _findMacOS() async {
    final dump = await _run('sfltool', ['dumpbtm']);
    if (dump.exitCode != 0) return const [];
    final uid = _uid ?? await _currentUid();
    final found = <TomSecretsStaleLoginItem>[];
    for (final item in tomSecretsParseLoginItems('${dump.stdout}', uid: uid)) {
      if (!tomSecretsAppBundleIds.contains(item.bundleId)) continue;
      if (item.path == _ownApp) continue;
      final version = await _bundleValue(
        item.path,
        'CFBundleShortVersionString',
      );
      found.add(
        TomSecretsStaleLoginItem(
          path: item.path,
          version: version,
          removable:
              version != null &&
              tomSecretsVersionAtLeast(version, tomSecretsRemoveLoginItemSince),
        ),
      );
    }
    return found;
  }

  Future<int?> _currentUid() async {
    final r = await _run('id', ['-u']);
    return int.tryParse('${r.stdout}'.trim());
  }

  Future<String?> _bundleValue(String app, String key) async {
    final r = await _run('plutil', [
      '-extract',
      key,
      'raw',
      '-o',
      '-',
      '$app/Contents/Info.plist',
    ]);
    final value = '${r.stdout}'.trim();
    return r.exitCode == 0 && value.isNotEmpty ? value : null;
  }

  @override
  Future<bool> remove(TomSecretsStaleLoginItem item) async {
    try {
      switch (_os) {
        case 'macos':
          if (!item.removable) return false;
          final executable = await _bundleValue(
            item.path,
            'CFBundleExecutable',
          );
          if (executable == null) return false;
          await _run('${item.path}/Contents/MacOS/$executable', [
            tomSecretsRemoveLoginItemArgument,
          ]);
          return !(await find()).any((i) => i.path == item.path);
        case 'windows':
          final key = CURRENT_USER.create(
            r'Software\Microsoft\Windows\CurrentVersion\Run',
          );
          try {
            final command = key.getString(appName);
            if (command != null && _executableOf(command) == item.path) {
              key.removeValue(appName);
            }
          } finally {
            key.close();
          }
          return true;
        default:
          final file = _ownItem.autostartFile;
          if (file.existsSync()) file.deleteSync();
          return true;
      }
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> openSettings() async {
    if (_os != 'macos') return false;
    final r = await _run('open', [
      'x-apple.systempreferences:com.apple.LoginItems-Settings.extension',
    ]);
    return r.exitCode == 0;
  }
}

/// A login item of a Background Task Management dump: the app's bundle
/// path and bundle id.
typedef TomSecretsBtmItem = ({String path, String bundleId});

/// The app items of user [uid]'s block of `sfltool dumpbtm` [text] (every
/// block when [uid] is null): each item's `URL` (a `file://` URL, its
/// trailing slash dropped) with its `Bundle Identifier`.
List<TomSecretsBtmItem> tomSecretsParseLoginItems(String text, {int? uid}) {
  final items = <TomSecretsBtmItem>[];
  var inBlock = uid == null;
  String? url;
  String? bundle;
  void finish() {
    final u = url;
    final b = bundle;
    if (u != null && b != null && u.startsWith('file://')) {
      var path = Uri.decodeFull(Uri.parse(u).path);
      if (path.endsWith('/')) path = path.substring(0, path.length - 1);
      items.add((path: path, bundleId: b));
    }
    url = null;
    bundle = null;
  }

  for (final raw in text.split('\n')) {
    final line = raw.trim();
    final block = RegExp(r'^Records for UID (-?\d+)').firstMatch(line);
    if (block != null) {
      if (inBlock) finish();
      inBlock = uid == null || int.parse(block.group(1)!) == uid;
      continue;
    }
    if (!inBlock) continue;
    if (RegExp(r'^#\d+:$').hasMatch(line)) {
      finish();
    } else if (line.startsWith('URL: ')) {
      url = line.substring(5).trim();
    } else if (line.startsWith('Bundle Identifier: ')) {
      bundle = line.substring('Bundle Identifier: '.length).trim();
    }
  }
  if (inBlock) finish();
  return items;
}

/// Whether version [version] is [least] or later (dotted numbers; a
/// pre-release or build suffix ignored).
bool tomSecretsVersionAtLeast(String version, String least) {
  List<int> parts(String v) => [
    for (final p in v.split(RegExp(r'[-+]')).first.split('.'))
      int.tryParse(p) ?? 0,
  ];
  final a = parts(version);
  final b = parts(least);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return true;
}
