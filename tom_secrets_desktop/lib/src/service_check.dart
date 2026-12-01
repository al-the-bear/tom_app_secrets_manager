// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's self-check of its own service (`--check-service <data
/// directory>`): the service the app brings started as the app starts it,
/// from the app's own process (on Windows inside its MSIX package, whose
/// job and file system it then runs in), over a data directory the check
/// names, never the user's. It writes what it found as JSON beside the
/// data directory's bootstrap and ends; no window is shown.
library;

import 'dart:convert';
import 'dart:io';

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

/// Runs the self-check for `--check-service <data directory>` in [args]
/// and writes its result there; answers whether [args] asked for it. A
/// password for the unlock is read from `check-password` in the data
/// directory when the check put one there (a demo vault's).
Future<bool> tomSecretsRunServiceCheck(List<String> args) async {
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
