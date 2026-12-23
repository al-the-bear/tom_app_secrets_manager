// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay server: `tom_secrets_relay [config=<file>] [port=<n>] ...`.
///
/// `tom_secrets_relay health [config=<file>] ...` is the container's health
/// check instead: it asks the running relay's `/health` (on the configured
/// host and port) and exits 0 when it answers 200, else 1.
///
/// The configuration file (`config=`, `TSM_RELAY_CONFIG`, or `relay.yaml`
/// in the working directory) holds `tom_core_server`'s keys and the
/// relay's own under `relay:`; the environment and `key=value` arguments
/// override it.
///
/// **[D]** `tom_secrets_relay owner show`, `clients ...`, `realms ...` and
/// `invitations ...` are the owner's command line (protocol.md 6.18): each
/// request signed with the owner key in the store's directory and sent to
/// the running server; `health` also prints the store's clients, realms and
/// last backup. `backup` writes an export now (protocol.md 6.25), and
/// `restore` puts one back into a stopped server's empty store.
///
/// **[D]** `tom_secrets_relay keyharness [host=<a>] [port=<n>]
/// [control=<n>]` starts the tenant key service's test harness instead
/// (protocol.md 6.33, the operator guide): a throwaway server with a test
/// tenant, key and issuer, its state printed as one JSON line, running
/// until it is interrupted. Demo data only.
///
/// This file is the reflection root (`buildkit.yaml`): regenerate
/// `tom_secrets_relay.reflection.dart` with `buildkit :reflectiongenerator`
/// after changing a reflected type.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'tom_secrets_relay.reflection.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args.first == 'keyharness') {
    await _keyHarness(args.sublist(1));
    return;
  }
  final health = args.isNotEmpty && args.first == 'health';
  if (health) args = args.sublist(1);
  final owner = args.isNotEmpty && tomSecretsOwnerCommands.contains(args.first);
  // Before any key is read (the server's, or the owner tool's): no core
  // dumps, no debugger, the memory locked where allowed (protocol.md 6.26).
  final hardening = health ? null : tomSecretsRelayHarden();
  initializeReflection();
  tomSecretsRelayInitialize(configFile: tomSecretsRelayConfigFile(args));
  final configuration = TomSecretsRelayServerConfiguration(
    owner ? tomSecretsConfigurationArgs(args) : args,
  );
  if (owner) {
    exit(await tomSecretsOwnerCommand(args, configuration));
  }
  if (health) {
    final code = await tomSecretsRelayHealthCheck(
      tomSecretsRelayHealthUrl(configuration),
      err: stderr,
    );
    // The health check prints its lines only, not the data source's log.
    tomLog.setLogLevelByName('ERRORS');
    final store = code == 0
        ? await tomSecretsStoreHealthLine(
            tomSecretsStoreDirectoryOf(configuration),
            database: configuration.database,
            backupDirectory: tomSecretsStoreBackupDirectoryOf(configuration),
          )
        : null;
    if (store != null) stdout.writeln(store);
    exit(code);
  }
  tomLog.setLogLevelByName(configuration.logLevel);
  if (hardening != null) {
    tomLog.info('relay: hardening ${hardening.achieved}');
    hardening.warnings.forEach(tomLog.warn);
  }
  await TomSecretsRelayApp.start(configuration);
}

/// The key service's test harness until SIGINT or SIGTERM.
Future<void> _keyHarness(List<String> args) async {
  String? value(String name) => args
      .where((a) => a.startsWith('$name='))
      .map((a) => a.substring(name.length + 1))
      .lastOrNull;
  initializeReflection();
  tomSecretsRelayInitialize();
  tomLog.setLogLevelByName('ERRORS');
  final harness = await TomSecretsKeyHarness.start(
    host: value('host') ?? '127.0.0.1',
    port: int.parse(value('port') ?? '0'),
    controlPort: int.parse(value('control') ?? '0'),
  );
  stdout.writeln(jsonEncode(harness.state));
  final done = Completer<void>();
  for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    signal.watch().listen((_) {
      if (!done.isCompleted) done.complete();
    });
  }
  await done.future;
  await harness.stop();
  exit(0);
}
