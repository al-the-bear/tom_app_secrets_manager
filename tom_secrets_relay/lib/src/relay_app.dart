// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Starting and stopping a relay: the server's configuration (its
/// `relay:` section beside `tom_core_server`'s keys), the endpoints and
/// `/health` / `/ready` registered, the guard before every route, the
/// expiry job on the kernel's scheduler (in-memory job store, one node).
library;

import 'dart:async';
import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_github_api/tom_github_api.dart' show GitHubApiClient;
import 'package:tom_secrets_client/hardening.dart'
    show tomSecretsHardenProcess, tomSecretsHardenServer;

import 'config.dart';
import 'relay_api.dart';
import 'relay_state.dart';
import 'store/github_realms.dart';
import 'store/store_config.dart';
import 'store/store_service.dart';
import 'store/tunnel_client.dart';

/// **[D]** The process hardening of a tsm server, as the secrets service
/// applies it (`package:tom_secrets_client/hardening.dart`): no core dumps,
/// not dumpable or attachable, private files, the memory locked where the
/// memory-lock limit allows it, swap checked. Called by the executable
/// before it reads any key; answers what it achieved and the warnings, for
/// the log. Never throws.
({Map<String, bool> achieved, List<String> warnings}) tomSecretsRelayHarden() {
  final achieved = tomSecretsHardenProcess();
  final server = tomSecretsHardenServer();
  return (
    achieved: achieved,
    warnings: [
      for (final e in achieved.entries)
        if (!e.value) 'hardening: ${e.key} could not be set',
      for (final w in server.warnings) 'hardening: ${w['message']}',
    ],
  );
}

/// The port a relay listens on when nothing else is configured.
const int tomSecretsRelayDefaultPort = 47910;

/// The relay's server configuration: `tom_core_server`'s keys (`port`,
/// `host`, `logLevel`, ...) from the configuration file, the environment
/// and the arguments, and the relay's own under `relay`.
@tomReflector
class TomSecretsRelayServerConfiguration extends TomBaseServerConfiguration {
  /// The configuration from [args] (and the configuration file the
  /// resource provider holds). Plain HTTP: the reverse proxy terminates TLS.
  TomSecretsRelayServerConfiguration(super.args) {
    if (appId.isEmpty) appId = 'tom_secrets_relay';
    if (port == 0) port = tomSecretsRelayDefaultPort;
    noSsl = true;
    isolateLogging = false;
    isolateCount = 1;
  }

  /// The `relay:` section of the configuration file, as read.
  Map<String, dynamic> relay = {};

  /// **[D]** The `store:` section of the configuration file, as read.
  Map<String, dynamic> store = {};

  /// **[D]** The `owner:` section of the configuration file, as read.
  Map<String, dynamic> owner = {};

  /// **[D]** The `storage:` section of the configuration file, as read.
  Map<String, dynamic> storage = {};

  /// **[D]** The `tunnel:` section of the configuration file, as read: the
  /// relay this server keeps an outbound tunnel to (protocol.md 6.22).
  Map<String, dynamic> tunnel = {};

  /// **[D]** The `keys:` section of the configuration file, as read: the
  /// KMS the server's key files are wrapped by (`keys.kms`, protocol.md
  /// 6.26, K4).
  Map<String, dynamic> keys = {};

  /// The relay's settings (`relay:`); a test or a program may replace them.
  TomSecretsRelayConfig relaySettings = const TomSecretsRelayConfig();

  /// **[D]** The store's settings (`store:`, `owner:`, `storage:`).
  TomSecretsStoreConfig storeSettings = const TomSecretsStoreConfig();

  /// The relay's own sections of the configuration file.
  static const Set<String> relaySections = {
    'relay',
    'store',
    'owner',
    'storage',
    'tunnel',
    'keys',
  };

  @override
  void setValues(Map<String, dynamic> values) {
    // A section whose entries are all commented out (`storage:` above
    // `# directory: ...`) reads as null: it means its defaults.
    tomReflectionInfo.setValues<TomSecretsRelayServerConfiguration>(this, {
      for (final e in values.entries)
        if (!(e.value == null && relaySections.contains(e.key))) e.key: e.value,
    });
    relaySettings = TomSecretsRelayConfig.fromMap(relay);
    storeSettings = TomSecretsStoreConfig.fromMaps(
      store: store,
      owner: owner,
      storage: storage,
      tunnel: tunnel,
      keys: keys,
    );
  }
}

/// The expiry job's body.
final class _ExpireCommand extends TomCommand {
  _ExpireCommand(this.state);

  final TomSecretsRelayState state;

  @override
  Future<Object?> execute() async {
    await state.expire();
    return null;
  }
}

/// The paths whose `Authorization` header is the relay's own credential.
const String tomSecretsRelayCredentialPath = '/v1/';

/// A running relay.
final class TomSecretsRelayApp {
  TomSecretsRelayApp._(
    this.state,
    this.server,
    this.http,
    this._scheduler,
    this.tunnel,
  );

  /// **[D]** The outbound tunnel to `tunnel.relay`, or null.
  final TomSecretsTunnelClient? tunnel;

  /// Starts a relay with [configuration] (reflection initialised by the
  /// caller), the time read from [clock]. [github] builds the GitHub API
  /// client of a `github` realm's token (a test's fake).
  static Future<TomSecretsRelayApp> start(
    TomSecretsRelayServerConfiguration configuration, {
    DateTime Function()? clock,
    TomSecretsGitHubClientFactory github = tomSecretsGitHubClient,
    Map<String, String>? environment,
  }) async {
    final settings = configuration.relaySettings;
    final storeSettings = configuration.storeSettings;
    // GitHub Enterprise Server (store.githubApi): the realms' tokens reach
    // that API instead of api.github.com.
    final api = storeSettings.githubApi;
    if (api != null && identical(github, tomSecretsGitHubClient)) {
      github = (token) => GitHubApiClient(token: token, baseUrl: api);
    }
    final store = storeSettings.enabled
        ? await TomSecretsStoreService.open(
            storeSettings,
            defaultDirectory: tomSecretsStoreDirectory(settings),
            github: tomSecretsGitHubStorage(github),
            checkToken: tomSecretsGitHubTokenCheck(github),
            githubClients: github,
            clock: clock,
            publicUrl: settings.publicUrl,
            warn: tomLog.warn,
            environment: environment,
          )
        : null;
    final state = TomSecretsRelayState(settings, clock: clock, store: store);
    TomBean.withType<TomSecretsRelayServer>(TomSecretsRelayServer(state));
    TomBean.withType<TomHealthServer>(TomHealthServer());
    configuration.authenticationMiddleware = state.guardMiddleware();
    // Every relay endpoint declares its access (public); anything the
    // framework would mount without a declaration stays closed (the guard
    // answers 404 for it besides).
    TomResourceKeyProtection.globalSettingProtectionDefault = true;
    // `Authorization: Bearer` under /v1 is the relay's own credential (an
    // instance token or a recipient's proof), never a framework JWT: claimed,
    // so the framework does not try to verify it and warn on every request.
    TomEndpointCredentials.claim(tomSecretsRelayCredentialPath);
    if (settings.mode == TomSecretsRelayMode.token && settings.tokens.isEmpty) {
      tomLog.warn(
        'relay: token mode without instance tokens: every mailbox put and '
        'approval link is refused. Set relay.tokens (one token per team or '
        'user), or relay.mode: open.',
      );
    }
    final scheduler = TomScheduler(
      store: TomMemoryJobStore(),
      dispatcher: const TomInlineJobDispatcher(),
      ownerId: 'tom_secrets_relay',
    );
    scheduler.register(
      TomJobDefinition(
        name: 'relay.expire',
        schedule: TomIntervalSchedule(settings.expiryInterval),
        body: (_) => _ExpireCommand(state),
      ),
    );
    await scheduler.start();
    final server = TomServer(configuration);
    final HttpServer http;
    try {
      http = await server.start();
    } on Object {
      await scheduler.close();
      rethrow;
    }
    tomLog.info(
      'relay: listening on port ${http.port} (${settings.mode.name} mode, '
      '${settings.tokens.length} instance tokens)',
    );
    if (store != null) {
      tomLog.info(
        'store: identity ${store.keys.identity.fingerprint} '
        '(${store.keys.identity.words}); owner key '
        '${store.keys.owner.fingerprint} (${store.keys.owner.words}); '
        '${store.tenancy.clients.length} clients, '
        '${store.tenancy.realms.length} realms',
      );
      if (store.objectStore case final o?) {
        tomLog.info('store: object storage ${o.bucket} at ${o.endpoint}');
      }
    }
    TomSecretsTunnelClient? tunnel;
    if (store != null && store.config.tunnelRelay != null) {
      // R3 (protocol.md 6.22): no inbound access; the devices come through
      // the relay this server keeps a tunnel to.
      tunnel = TomSecretsTunnelClient(store, localPort: http.port, clock: clock)
        ..start();
    }
    return TomSecretsRelayApp._(state, server, http, scheduler, tunnel);
  }

  /// What it holds.
  final TomSecretsRelayState state;

  /// The `tom_core_server` server.
  final TomServer server;

  /// The bound socket.
  final HttpServer http;

  final TomScheduler _scheduler;

  /// The port it listens on.
  int get port => http.port;

  /// Stops it: the channels closed, the socket closed.
  Future<void> stop() async {
    await tunnel?.stop();
    await _scheduler.close();
    TomEndpointCredentials.release(tomSecretsRelayCredentialPath);
    state.close();
    await http.close(force: true);
    state.store?.keys.dispose();
  }
}

/// **[D]** The store's directory when `storage.directory` names none:
/// `store` below the relay's storage directory.
String tomSecretsStoreDirectory(TomSecretsRelayConfig settings) =>
    '${settings.storageDirectory}${Platform.pathSeparator}store';

/// The relay's environment, the root of its one-level hierarchy.
const TomEnvironment tomSecretsRelayEnvironment = TomEnvironment('prod');

/// Sets the platform and the runtime environment up (once per process,
/// after `initializeReflection()`), and installs the configuration file
/// [configFile] (null: none) as the server's configuration resources.
void tomSecretsRelayInitialize({String? configFile}) {
  TomPlatformUtils.setCurrentPlatform(standalonePlatformUtils);
  TomRuntime.addEnvironment(tomSecretsRelayEnvironment);
  TomRuntime.setRootEnvironment(tomSecretsRelayEnvironment);
  TomRuntime.setCurrentEnvironment('prod', 'prod');
  TomRuntime.getCurrentEnvironment().initialize();
  TomRuntime.initializePlatform();
  final resources = <String, dynamic>{};
  if (configFile != null) {
    final file = File(configFile);
    if (!file.existsSync()) {
      throw StateError(
        'relay: the configuration file ${file.absolute.path} does not exist',
      );
    }
    mergeMapsOneSided(resources, TomYaml.loadYamlFile(configFile));
  }
  tomSecretsRelayInstallConfiguration(resources);
}

/// Installs [resources] (a configuration file's content, its `relay:`
/// section included) as the server's configuration resources.
void tomSecretsRelayInstallConfiguration(Map<String, dynamic> resources) {
  TomServerConfigResourceProvider.setServerConfigProvider(
    TomServerConfigResourceProvider.from(resources),
  );
}

/// The configuration file [args] name (`config=<path>`), else the
/// environment's `TSM_RELAY_CONFIG`, else `relay.yaml` when it exists.
String? tomSecretsRelayConfigFile(List<String> args) {
  for (final a in args) {
    if (a.startsWith('config=')) return a.substring('config='.length);
  }
  final env = Platform.environment['TSM_RELAY_CONFIG'];
  if (env != null && env.isNotEmpty) return env;
  return File('relay.yaml').existsSync() ? 'relay.yaml' : null;
}

/// The address a health check asks: `/health` on [configuration]'s port,
/// on its host (the loopback when it listens on every address).
Uri tomSecretsRelayHealthUrl(TomSecretsRelayServerConfiguration configuration) {
  final host = configuration.host;
  final any =
      host.isEmpty ||
      host == '0.0.0.0' ||
      host == '::' ||
      configuration.listenToAnyIp == true;
  return Uri(
    scheme: 'http',
    host: any ? '127.0.0.1' : host,
    port: configuration.port,
    path: '/health',
  );
}

/// The container's health check (`tom_secrets_relay health`): asks [url]
/// and answers 0 when it says 200 within [timeout], else 1, saying why on
/// [err]. A container image on `scratch` has no curl, so the executable
/// checks itself; `/health` is not counted against the address limits.
Future<int> tomSecretsRelayHealthCheck(
  Uri url, {
  Duration timeout = const Duration(seconds: 5),
  StringSink? err,
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(url).timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    if (response.statusCode == HttpStatus.ok) return 0;
    err?.writeln('relay health: $url answered ${response.statusCode}');
    return 1;
  } on Object catch (e) {
    err?.writeln('relay health: $url: $e');
    return 1;
  } finally {
    client.close(force: true);
  }
}
