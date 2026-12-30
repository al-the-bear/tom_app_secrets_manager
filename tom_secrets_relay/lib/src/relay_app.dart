// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Starting and stopping a relay: the server's configuration (its
/// `relay:` section beside `tom_core_server`'s keys), the endpoints and
/// `/health` / `/ready` registered, the guard before every route, the
/// expiry job on the kernel's scheduler (in-memory job store, one node).
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_core_relay/tom_core_relay.dart' show TomRelayServer;
import 'package:tom_core_relay_client/tom_core_relay_client.dart'
    show TomRelayTunnelHost;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_github_api/tom_github_api.dart' show GitHubApiClient;
import 'package:tom_secrets_client/hardening.dart'
    show tomSecretsHardenProcess, tomSecretsHardenServer;

import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import 'address_guard.dart';
import 'config.dart';
import 'relay_api.dart';
import 'relay_authenticators.dart';
import 'relay_health.dart';
import 'relay_state.dart';
import 'store/github_realms.dart';
import 'store/store_config.dart';
import 'store/store_audit.dart';
import 'store/store_service.dart';
import 'store/tunnel_host.dart';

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

/// The relay's parsed settings of a [TomSecretsRelayServerConfiguration]
/// (the configuration class is the API package's, which does not know their
/// types): read from its sections at first use, or set by a test or a
/// program.
extension TomSecretsRelaySettings on TomSecretsRelayServerConfiguration {
  static final Expando<TomSecretsRelayConfig> _relay = Expando();
  static final Expando<TomSecretsStoreConfig> _store = Expando();

  /// The relay's settings (`relay:`).
  TomSecretsRelayConfig get relaySettings =>
      _relay[this] ??= TomSecretsRelayConfig.fromMap(relay);

  set relaySettings(TomSecretsRelayConfig settings) => _relay[this] = settings;

  /// **[D]** The store's settings (`store:`, `owner:`, `storage:`, `tunnel:`,
  /// `keys:`).
  TomSecretsStoreConfig get storeSettings =>
      _store[this] ??= TomSecretsStoreConfig.fromMaps(
        store: store,
        owner: owner,
        storage: storage,
        tunnel: tunnel,
        keys: keys,
        database: database,
      );

  set storeSettings(TomSecretsStoreConfig settings) => _store[this] = settings;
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
  final TomRelayTunnelHost? tunnel;

  /// Starts a relay with [configuration] (reflection initialised by the
  /// caller), the time read from [clock]. [github] builds the GitHub API
  /// client of a `github` realm's token and [githubTokenCheck] checks such a
  /// token (a test's fakes; by default GitHub's, or `store.githubApi`).
  static Future<TomSecretsRelayApp> start(
    TomSecretsRelayServerConfiguration configuration, {
    DateTime Function()? clock,
    TomSecretsGitHubClientFactory github = tomSecretsGitHubClient,
    TomSecretsGitHubTokenCheck? githubTokenCheck,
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
            checkToken:
                githubTokenCheck ??
                tomSecretsGitHubTokenCheck(
                  baseUrl: api ?? 'https://api.github.com',
                ),
            githubClients: github,
            clock: clock,
            publicUrl: settings.publicUrl,
            warn: tomLog.warn,
            environment: environment,
            auditWriter: TomSecretsStoreAudit.writerOf(configuration.port),
          )
        : null;
    // The subscriptions are pinged as the links are (link.pingSeconds).
    store?.pushPingEvery = settings.keepaliveInterval;
    // Instances sharing a MariaDB or PostgreSQL database hand each other
    // the subscriptions' events over tom_core's cluster invalidation bus,
    // through that database (protocol.md 6.17); one SQLite file is one
    // instance, which needs none.
    if (store != null && store.tenancy.database.engine != 'sqlite') {
      await TomCacheInvalidator.install(
        TomSqlInvalidationChannel(store.tenancy.database.datasource),
      );
    }
    // The address blocks live in the store's database, shared by instances
    // that share it; a relay without the store keeps them in its own
    // SQLite file. A block list of an older relay is taken in once.
    final blockStore = TomSqlAddressBlockStore(
      store?.tenancy.database.datasource ??
          await tomSecretsRelayOpenDatasource(settings.storageDirectory),
    );
    final migratedBlocks = await tomSecretsRelayMigrateBlockFile(
      File(p.join(settings.storageDirectory, 'blocks.json')),
      blockStore,
    );
    if (migratedBlocks > 0) {
      tomLog.warn(
        'relay: blocks.json taken into the datasource ($migratedBlocks '
        'addresses); kept as blocks.json.migrated',
      );
    }
    final state = TomSecretsRelayState(
      settings,
      clock: clock,
      store: store,
      blockStore: blockStore,
    );
    // The denial-of-service rules, address filters and blocks: tom_core's
    // rate limiting, which the server applies (the address guard outermost).
    TomRateLimits.install(state.limits);
    TomBean.withType<TomSecretsRelayServer>(TomSecretsRelayServer(state));
    // The relay's endpoints: tom_core_relay's server over tsm's relay state.
    TomBean.withType<TomRelayServer>(TomRelayServer(state.relay));
    TomBean.withType<TomHealthServer>(TomHealthServer());
    // /ready: the framework's checks (data sources, migrations) and the
    // relay's own (storage, the bucket, the last backup).
    TomHealthServer.installReadinessAnalyzer(TomSecretsRelayReadiness(state));
    configuration.authenticationMiddleware = state.guardMiddleware();
    // Every relay endpoint declares its access (a role, or public by
    // design); anything the framework would mount without a declaration
    // stays closed (the guard answers 404 for it besides).
    TomResourceKeyProtection.globalSettingProtectionDefault = true;
    // The relay's and the store's own credentials (`Authorization: Tsm`,
    // an instance token or a recipient's proof as `Bearer`, signed store and
    // owner bodies) resolve the principal and tenant before the handler,
    // refusals in the protocol's words.
    TomRequestAuthenticators.install(tomSecretsRelayAuthenticators(state));
    // The tenant key service (protocol.md 6.33) takes OIDC identity tokens
    // of other issuers as `Authorization: Bearer` and verifies them itself
    // against the tenant's trusts: the server leaves the header unread (no
    // principal, no warning per request). The prefix covers only
    // `POST /v1/keys`; every other path keeps the framework's bearer check.
    TomEndpointCredentials.claim('/v1/keys');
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
      TomRateLimits.reset();
      TomRequestAuthenticators.reset();
      TomHealthServer.resetHealthChecks();
      await tomSecretsRelayCloseDatasource();
      rethrow;
    }
    // The streams of R3 and R4 (protocol.md 6.22) carry their plaintext to
    // this listener.
    state.localPort = http.port;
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
      if ((store.objectStore, store.config.object) case (final o?, final c?)) {
        tomLog.info(
          'store: object storage ${o.bucket} at ${c.endpoint} '
          '(credentials: ${c.credentials.name})',
        );
      }
    }
    TomRelayTunnelHost? tunnel;
    if (store != null && store.config.tunnelRelay != null) {
      // R3 (protocol.md 6.22): no inbound access; the devices come through
      // the relay this server keeps a tunnel to.
      tunnel =
          await tomSecretsTunnelHost(
              store,
              onStream: (session) =>
                  state.carryStream(session, TomSecretsStreamVia.tunnel),
              clock: clock,
            )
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
    TomRequestAuthenticators.reset();
    // The cluster channel stops before the database it polls closes.
    if (TomCacheInvalidator.channel is TomSqlInvalidationChannel) {
      await TomCacheInvalidator.reset();
    }
    state.close();
    await http.close(force: true);
    TomRateLimits.reset();
    TomHealthServer.resetHealthChecks();
    await state.store?.close();
    await tomSecretsRelayCloseDatasource();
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
