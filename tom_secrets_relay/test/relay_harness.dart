// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// Starts a relay in the test's process on a free loopback port, with its
// storage in a temporary directory, and helpers to reach it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import '../bin/tom_secrets_relay.reflection.dart';
import 'store_database_support.dart';
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsPqcIdentityCrypto;

bool _initialised = false;

/// A relay a test talks to over HTTP: [RelayHarness] in the test's process,
/// [RelayProcess] in a process of its own.
abstract interface class RelayEndpoint {
  /// A request: [method] on [path], [body], [headers]; answers the status,
  /// the headers and the body.
  Future<({int status, HttpHeaders headers, List<int> body})> send(
    String method,
    String path, {
    List<int>? body,
    Map<String, String> headers = const {},
  });

  /// Its storage directory.
  Directory get storage;

  /// The port it listens on.
  int get port;

  /// Stops it; its storage is deleted unless [keepStorage].
  Future<void> stop({bool keepStorage = false});
}

/// A relay started for one test.
final class RelayHarness implements RelayEndpoint {
  RelayHarness._(this.app, this.storage);

  /// Starts a relay with [config] (its storage directory replaced by a
  /// fresh one unless [storage] is given), the time read from [clock].
  static Future<RelayHarness> start(
    TomSecretsRelayConfig config, {
    Directory? storage,
    DateTime Function()? clock,
    TomSecretsGitHubClientFactory github = tomSecretsGitHubClient,
    TomSecretsGitHubTokenCheck? githubTokenCheck,
    TomSecretsStoreConfig store = const TomSecretsStoreConfig(enabled: true),
    int port = 0,
    Map<String, String>? environment,
    void Function(TomSecretsRelayServerConfiguration)? configure,
  }) async {
    initialise();
    TomBean.resetBeanContext();
    final dir =
        storage ??
        await Directory.systemTemp.createTemp('tom_secrets_relay_test');
    // On PostgreSQL (TSM_POSTGRES_HOST) each harness has a database of its
    // own, unless the test names one.
    if (store.enabled && store.database.isEmpty && testsOnPostgres) {
      store = store.withDatabase(await freshPostgresDatabase());
    }
    final configuration = TomSecretsRelayServerConfiguration([
      'port=$port',
      'host=127.0.0.1',
    ]);
    configuration
      ..port = port
      ..host = '127.0.0.1'
      ..listenToAnyIp = false
      ..exitOnShutdownSignal = false
      ..relaySettings = config.withStorage(dir.path)
      ..storeSettings = store;
    configure?.call(configuration);
    final app = await TomSecretsRelayApp.start(
      configuration,
      clock: clock,
      github: github,
      githubTokenCheck: githubTokenCheck,
      environment: environment,
    );
    return RelayHarness._(app, dir);
  }

  /// Reflection and the runtime, once per test process.
  static void initialise() {
    if (_initialised) return;
    initializeReflection();
    tomSecretsRelayInitialize();
    _initialised = true;
  }

  final TomSecretsRelayApp app;
  @override
  final Directory storage;

  @override
  int get port => app.port;

  Uri http(String path) => Uri.parse('http://127.0.0.1:$port$path');
  Uri ws(String path) => Uri.parse('ws://127.0.0.1:$port$path');

  @override
  Future<({int status, HttpHeaders headers, List<int> body})> send(
    String method,
    String path, {
    List<int>? body,
    Map<String, String> headers = const {},
  }) => _send(http(path), method, body, headers);

  /// The JSON of a body.
  static Object? json(List<int> body) => jsonDecode(utf8.decode(body));

  @override
  Future<void> stop({bool keepStorage = false}) async {
    await app.stop();
    if (!keepStorage && storage.existsSync()) {
      await storage.delete(recursive: true);
    }
  }
}

/// A relay running as a process of its own
/// (`dart run bin/tom_secrets_relay.dart config=<file>`), for what one
/// process cannot
/// hold twice: two server instances of one store (the tenancy is the
/// process's).
final class RelayProcess implements RelayEndpoint {
  RelayProcess._(this._process, this.storage, this.port, this.log);

  /// Starts the relay of the configuration [yaml] (its `port` and the
  /// storage set here) with its storage in [storage]; waits until it
  /// answers `/health`.
  static Future<RelayProcess> start(
    Directory storage,
    Map<String, Object?> yaml,
  ) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final file = File('${storage.path}/relay-$port.yaml')
      ..writeAsStringSync(
        jsonEncode({
          ...yaml,
          'port': port,
          'host': '127.0.0.1',
          'relay': {
            ...?(yaml['relay'] as Map?)?.cast<String, Object?>(),
            'storage': storage.path,
          },
        }),
      );
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/tom_secrets_relay.dart',
      'config=${file.path}',
    ]);
    final log = StringBuffer();
    process.stdout.transform(utf8.decoder).listen(log.write);
    process.stderr.transform(utf8.decoder).listen(log.write);
    final relay = RelayProcess._(process, storage, port, log);
    var exited = false;
    unawaited(process.exitCode.then((_) => exited = true));
    final until = DateTime.now().add(const Duration(minutes: 3));
    while (DateTime.now().isBefore(until) && !exited) {
      try {
        if ((await relay.send('GET', '/health')).status == 200) return relay;
      } on SocketException {
        // Not listening yet.
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    process.kill();
    throw StateError('the relay process did not start:\n$log');
  }

  final Process _process;
  @override
  final Directory storage;

  /// The port it listens on.
  @override
  final int port;

  /// What it wrote.
  final StringBuffer log;

  @override
  Future<({int status, HttpHeaders headers, List<int> body})> send(
    String method,
    String path, {
    List<int>? body,
    Map<String, String> headers = const {},
  }) => _send(Uri.parse('http://127.0.0.1:$port$path'), method, body, headers);

  @override
  Future<void> stop({bool keepStorage = false}) async {
    await _killTree(_process);
    if (!keepStorage && storage.existsSync()) {
      await storage.delete(recursive: true);
    }
  }
}

Future<({int status, HttpHeaders headers, List<int> body})> _send(
  Uri uri,
  String method,
  List<int>? body,
  Map<String, String> headers,
) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, uri);
    headers.forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = ContentType.binary;
      request.add(body);
    }
    final response = await request.close();
    final bytes = await response.fold<List<int>>([], (a, b) => a..addAll(b));
    return (
      status: response.statusCode,
      headers: response.headers,
      body: bytes,
    );
  } finally {
    client.close(force: true);
  }
}

/// The tests' admin connections check the identity key of the service they
/// started themselves (protocol.md 6.1), and pin it as it presents itself.
void trustTestServices() =>
    TomSecretsServiceTrust.fallbackIdentity ??= TomSecretsIdentityTrust(
      pins: TomSecretsMemoryPins(),
      crypto: const TomSecretsPqcIdentityCrypto(),
      pinOnFirstUse: true,
    );

/// Stops [process] and every process it started: on Windows `dart run`
/// runs the program in a child of its own, which a kill of the launcher
/// leaves running (with its port and its files).
Future<void> _killTree(Process process) async {
  if (Platform.isWindows) {
    await Process.run('taskkill', ['/PID', '${process.pid}', '/T', '/F']);
  } else {
    process.kill();
  }
  await process.exitCode;
}
