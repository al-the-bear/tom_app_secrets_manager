// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's self-checks, run without a window over a data directory the
/// check names, never the user's; each writes what it found as JSON into
/// that directory and ends:
///
/// - `--check-service <data directory>`: the service the app brings,
///   started as the app starts it, from the app's own process (on Windows
///   inside its MSIX package, whose job and file system it then runs in);
/// - `--check-installed-service <data directory> [--stop]`: the service
///   installed on its own (`tsm install`, its folder `<data
///   directory>/install`), started or attached to as the app does, which
///   checks that it admits this app as its admin (protocol.md 6.1); its
///   admin key kept in the data directory, so a later run (an updated app)
///   attaches to the same service; `--stop` ends it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart'
    show TomTextResourceProvider;
import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'service_host.dart';

/// The argument of the self-check, followed by the data directory.
const String tomSecretsCheckServiceArgument = '--check-service';

/// The file the self-check writes into the data directory.
const String tomSecretsCheckServiceResult = 'check-service.json';

/// Starts the app's own service over [dataDirectory] (its `bootstrap.yaml`;
/// the runtime directory and pins below it), asks its status, checks that
/// it holds the in-app lock and opens no endpoint, stops it, and answers
/// what it found. [password], when given, unlocks it first.
Future<Map<String, Object?>> tomSecretsCheckInAppService(
  String dataDirectory, {
  String? password,
  Map<String, String>? environment,
}) async {
  final sep = Platform.pathSeparator;
  final env = {
    ...(environment ?? Platform.environment),
    'TSM_DATA_DIR': dataDirectory,
    'TSM_RUNTIME_DIR': '$dataDirectory${sep}run',
    'TSM_CONFIG_DIR': '$dataDirectory${sep}config',
  }..remove('TSM_SERVICE');
  final machine = TomSecretsDesktopServiceHost(environment: env);
  final host = TomSecretsInAppServiceHost(machine);
  final result = <String, Object?>{
    'executable': host.serviceExecutable,
    'app': Platform.resolvedExecutable,
  };
  final attached = await host.start();
  if (attached is! TomSecretsAttached) {
    return result
      ..['started'] = false
      ..['answer'] = switch (attached) {
        TomSecretsServiceStartFailed(:final message) => message,
        TomSecretsCannotStart(:final message) => message,
        _ => attached.runtimeType.toString(),
      };
  }
  final channel = attached.channel;
  final runtime = machine.runtime;
  try {
    final status = await channel.request('status');
    result
      ..['started'] = true
      ..['inApp'] = status['inApp'] == true
      ..['identity'] = (status['identity'] as Map?)?['words']
      ..['inAppLock'] = await runtime.inAppRunning()
      ..['endpoints'] = [
        for (final f in [...runtime.endpointFiles, runtime.infoFile])
          if (File(f).existsSync()) f,
      ];
    if (password != null) {
      await channel.request('unlock', {'password': password});
      result['unlocked'] = (await channel.request('status'))['locked'] == false;
    }
  } finally {
    await channel.close();
  }
  var stopped = false;
  for (var i = 0; i < 100; i++) {
    if (!await runtime.inAppRunning()) {
      stopped = true;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return result..['stopped'] = stopped;
}

/// The argument of the installed service's self-check, followed by the
/// data directory.
const String tomSecretsCheckInstalledServiceArgument =
    '--check-installed-service';

/// The file the installed service's self-check writes into the data
/// directory.
const String tomSecretsCheckInstalledServiceResult =
    'check-installed-service.json';

/// Starts the service installed on its own under [dataDirectory] (its
/// `bootstrap.yaml`, the install folder `install` below it), or attaches to
/// it when it runs, with this app's admin key kept in the data directory's
/// `check-keychain.json` (never the user's keychain), and answers whether
/// it admits this app: `attached` true, its status; else what the attach
/// came to. [stop] ends the service afterwards.
///
/// The runtime, configuration and install folders are `run`, `config` and
/// `install` below [dataDirectory] unless named.
Future<Map<String, Object?>> tomSecretsCheckInstalledService(
  String dataDirectory, {
  bool stop = false,
  String? runtimeDirectory,
  String? configDirectory,
  String? installDirectory,
  Map<String, String>? environment,
}) async {
  final sep = Platform.pathSeparator;
  final env = {
    ...(environment ?? Platform.environment),
    'TSM_DATA_DIR': dataDirectory,
    'TSM_RUNTIME_DIR': runtimeDirectory ?? '$dataDirectory${sep}run',
    'TSM_CONFIG_DIR': configDirectory ?? '$dataDirectory${sep}config',
    'TSM_INSTALL_DIR': installDirectory ?? '$dataDirectory${sep}install',
  }..remove('TSM_SERVICE');
  final machine = TomSecretsDesktopServiceHost(
    environment: env,
    keychain: TomSecretsCheckKeychain(
      File('$dataDirectory${sep}check-keychain.json'),
    ),
  );
  final install = machine.userInstall;
  final result = <String, Object?>{
    'app': Platform.resolvedExecutable,
    'installed': install != null,
    'executable': machine.serviceExecutable,
    'admits': install?.apps ?? const <String>[],
  };
  if (install == null) return result..['attached'] = false;
  // As the app does: the running service first, else started.
  var attached = await machine.attach();
  if (attached is TomSecretsNoService) attached = await machine.start();
  result['attached'] = attached is TomSecretsAttached;
  if (attached is! TomSecretsAttached) {
    return result..['answer'] = _describe(attached);
  }
  final channel = attached.channel;
  try {
    final status = await channel.request('status');
    result
      ..['inApp'] = status['inApp'] == true
      ..['locked'] = status['locked']
      ..['identity'] = (status['identity'] as Map?)?['words']
      ..['pid'] = (await machine.runtime.readInfo())?['pid'];
    if (stop) {
      await channel.request('shutdown');
      var stopped = false;
      for (var i = 0; i < 100; i++) {
        if (await machine.runtime.readInfo() == null) {
          stopped = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      result['stopped'] = stopped;
    }
  } finally {
    await channel.close();
  }
  return result;
}

String _describe(TomSecretsAttach attach) => switch (attach) {
  TomSecretsServiceStartFailed(:final message) => message,
  TomSecretsCannotStart(:final message) => message,
  TomSecretsServiceUntrusted(:final reason, :final message) =>
    'untrusted ($reason): $message',
  _ => attach.runtimeType.toString(),
};

/// The admin keys of a self-check: a JSON file in the check's data
/// directory, so a check never writes the user's keychain and a second run
/// of the check (an updated app) finds the key the first one kept.
final class TomSecretsCheckKeychain implements TomSecretStore {
  /// The keys in [file].
  TomSecretsCheckKeychain(this.file);

  /// The JSON object of handles and secrets.
  final File file;

  Map<String, String> _load() {
    if (!file.existsSync()) return {};
    final json = jsonDecode(file.readAsStringSync());
    return {for (final e in (json as Map).entries) '${e.key}': '${e.value}'};
  }

  void _save(Map<String, String> keys) =>
      file.writeAsStringSync(jsonEncode(keys));

  @override
  Future<String?> read(String handle) async => _load()[handle];

  @override
  Future<void> write(String handle, String secret) async =>
      _save(_load()..[handle] = secret);

  @override
  Future<void> delete(String handle) async => _save(_load()..remove(handle));
}

/// Runs the self-check `--check-service <data directory>` or
/// `--check-installed-service <data directory> [--stop]` in [args] and
/// writes its result there; answers whether [args] asked for one. A
/// password for the unlock is read from `check-password` in the data
/// directory when the check put one there (a demo vault's).
///
/// It runs before the app installs its texts: without them an empty
/// provider is installed, so a message the hosts give names its resource
/// path in the result (a developer's file, § 9) instead of failing.
Future<bool> tomSecretsRunServiceCheck(List<String> args) async {
  if (!args.contains(tomSecretsCheckInstalledServiceArgument) &&
      !args.contains(tomSecretsCheckServiceArgument)) {
    return false;
  }
  if (!TomTextResourceProvider.isAppResourceProviderInstalled) {
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(const {}),
    );
  }
  final installedAt = args.indexOf(tomSecretsCheckInstalledServiceArgument);
  if (installedAt >= 0 && installedAt + 1 < args.length) {
    final data = args[installedAt + 1];
    Map<String, Object?> result;
    try {
      result = await tomSecretsCheckInstalledService(
        data,
        stop: args.contains('--stop'),
      );
    } on Object catch (e) {
      result = {'error': '$e'};
    }
    File(
      '$data${Platform.pathSeparator}$tomSecretsCheckInstalledServiceResult',
    ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(result));
    return true;
  }
  final at = args.indexOf(tomSecretsCheckServiceArgument);
  if (at < 0 || at + 1 >= args.length) return false;
  final data = args[at + 1];
  final sep = Platform.pathSeparator;
  final passwordFile = File('$data${sep}check-password');
  Map<String, Object?> result;
  try {
    result = await tomSecretsCheckInAppService(
      data,
      password: passwordFile.existsSync()
          ? passwordFile.readAsStringSync().trim()
          : null,
    );
  } on Object catch (e) {
    result = {'error': '$e'};
  }
  File(
    '$data$sep$tomSecretsCheckServiceResult',
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(result));
  return true;
}
