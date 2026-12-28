// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** The address filters and the denial-of-service protection
/// (part-relay, DP-65), on `tom_core_server`'s rate limiting: checked
/// before anything else, for every request and every WebSocket opened.
///
/// - **Filters:** an address in a deny range is refused (403); when allow
///   ranges are set, only addresses inside one are served
///   (`TomAddressFilters`, which the server's outermost middleware applies).
/// - **Blocks:** an address that makes more requests to `/v1` than any of
///   three `address` rules allows (10 in a second, 120 in a minute, 2,000 in
///   a day) is blocked (`TomAddressBlocks`): 24 hours the first time, 48
///   the second, a week the third, each further block twice the one before,
///   at most a year. A blocked address is ignored: its connection closed
///   without an answer, the request that crossed the limit included. The
///   block list is kept in the relay's datasource (`tom_rate_limit_block`),
///   so a restart lifts no block, and instances sharing the store's
///   database share it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'config.dart';
import 'store/store_config.dart';
import 'store/store_database.dart' show tomSecretsStoreSqliteDriver;

/// The names of the three denial-of-service rules, shortest window first.
const List<String> tomSecretsRelayDosRules = ['second', 'minute', 'day'];

/// The path the denial-of-service rules count: the relay's endpoints, not
/// `/health` and `/ready`.
const String tomSecretsRelayCountedPath = '/v1/';

/// **[D]** Enrollment requests and status questions per address per minute
/// (`POST /v1/enroll`, `/v1/enroll/status`, protocol.md 6.27): a waiting
/// machine asks about once a minute.
const int tomSecretsEnrollRequestsPerMinute = 12;

/// **[D]** A confidential server's challenges and release requests per
/// address and minute (`/v1/confidential`, protocol.md 6.11).
const int tomSecretsConfidentialRequestsPerMinute = 20;

/// **[D]** Tenant key service requests per address per minute (`POST
/// /v1/keys`, protocol.md 6.33): a key service's callers ask a few times
/// per tenant every 15 minutes, and several of them may share an address.
const int tomSecretsKeyRequestsPerMinute = 600;

/// One of the relay's limits that refuses without blocking: its
/// `tom_core_server` [rule], which requests it counts ([matches]), and how
/// its refusal reads ([message], `at most <n> <what>`) — in the store's
/// error object for the store's limits ([store]), else the relay's
/// `{"error": ...}`.
final class TomSecretsRelayLimit {
  /// A limit.
  const TomSecretsRelayLimit(
    this.rule,
    this.matches,
    this.message, {
    this.store = false,
  });

  /// The rule.
  final TomRateLimitRule rule;

  /// Whether the rule counts [Request].
  final bool Function(Request) matches;

  /// The refusal's text for a request.
  final String Function(Request) message;

  /// Whether the refusal is the store's (protocol.md 6.17).
  final bool store;
}

String? _addressOf(Request r, List<TomCidrRange> proxies) =>
    TomClientAddress.of(r, trustedProxies: proxies);

bool _under(Request r, String prefix) => r.requestedUri.path.startsWith(prefix);

/// The relay's and the store's request limits that refuse (`429`) and never
/// block, counted by the server's rate-limit middleware after the request's
/// principal is known:
///
/// - nameplates per address (`POST /v1/pair`);
/// - mailbox puts per instance token, per address without one;
/// - proof challenges per address;
/// - with the [store]: its challenges per address, its requests per device
///   (the session's or the signed request's principal), owner requests
///   per address.
List<TomSecretsRelayLimit> tomSecretsRelayLimits(
  TomSecretsRelayConfig config, {
  TomSecretsStoreConfig? store,
}) {
  final proxies = tomSecretsRelayRanges(config.trustedProxies);
  String? token(Request r) {
    final h = r.headers['authorization'];
    final m = h == null
        ? null
        : RegExp(r'^\s*Bearer\s+(\S+)\s*$', caseSensitive: false).firstMatch(h);
    return config.tokenName(m?.group(1));
  }

  bool nameplate(Request r) =>
      r.method == 'POST' && r.requestedUri.path == '/v1/pair';
  bool put(Request r) => r.method == 'PUT' && _under(r, '/v1/mailbox/');
  bool proof(Request r) =>
      r.method == 'POST' &&
      RegExp(r'^/v1/mailbox/[^/]+/challenge$').hasMatch(r.requestedUri.path);
  TomRateLimitRule keyed(
    String name,
    int limit,
    Duration window,
    bool Function(Request) matches,
    String? Function(Request) keyOf,
  ) => TomRateLimitRule(
    name: name,
    scope: TomRateLimitScope.key,
    limit: limit,
    window: window,
    blocks: false,
    keyOf: (r) => matches(r) ? keyOf(r) : null,
  );
  return [
    TomSecretsRelayLimit(
      keyed(
        'nameplates',
        config.nameplatesPerHour,
        const Duration(hours: 1),
        nameplate,
        (r) => _addressOf(r, proxies),
      ),
      nameplate,
      (_) =>
          'at most ${config.nameplatesPerHour} nameplates per address per '
          'hour',
    ),
    TomSecretsRelayLimit(
      keyed(
        'puts',
        config.putsPerHour,
        const Duration(hours: 1),
        put,
        (r) => switch (token(r)) {
          final t? => 'token:$t',
          null => 'address:${_addressOf(r, proxies)}',
        },
      ),
      put,
      (r) => token(r) == null
          ? 'at most ${config.putsPerHour} puts per address per hour'
          : 'at most ${config.putsPerHour} puts per instance token per hour',
    ),
    TomSecretsRelayLimit(
      keyed(
        'proofChallenges',
        config.challengesPerHour,
        const Duration(hours: 1),
        proof,
        (r) => _addressOf(r, proxies),
      ),
      proof,
      (_) =>
          'at most ${config.challengesPerHour} challenges per address per '
          'hour',
    ),
    if (store != null) ...[
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: 'storeChallenges',
          scope: TomRateLimitScope.address,
          limit: store.challengesPerMinute,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/store/challenge'],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => _under(r, '/v1/store/challenge'),
        (_) =>
            'at most ${store.challengesPerMinute} store challenges per '
            'address per minute',
        store: true,
      ),
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: 'storeRequests',
          scope: TomRateLimitScope.principal,
          limit: store.requestsPerMinute,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/store/ops', '/v1/store/blobs/'],
        ),
        (r) => _under(r, '/v1/store/ops') || _under(r, '/v1/store/blobs/'),
        (_) =>
            'at most ${store.requestsPerMinute} store requests per device '
            'per minute',
        store: true,
      ),
      // [D] A machine's enrollment request and its state (protocol.md
      // 6.27): public, so counted per address like the challenges.
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: 'enrollRequests',
          scope: TomRateLimitScope.address,
          limit: tomSecretsEnrollRequestsPerMinute,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/enroll'],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => _under(r, '/v1/enroll'),
        (_) =>
            'at most $tomSecretsEnrollRequestsPerMinute enrollment requests '
            'per address per minute',
        store: true,
      ),
      // [D] The tenant key service (protocol.md 6.33): public, the
      // principal proved per request, so counted per address.
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: 'keyRequests',
          scope: TomRateLimitScope.address,
          limit: tomSecretsKeyRequestsPerMinute,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/keys'],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => _under(r, '/v1/keys'),
        (_) =>
            'at most $tomSecretsKeyRequestsPerMinute key service requests '
            'per address per minute',
        store: true,
      ),
      // [D] A confidential server's challenges and release requests
      // (protocol.md 6.11): public, its evidence checked per request, so
      // counted per address.
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: 'confidentialRequests',
          scope: TomRateLimitScope.address,
          limit: tomSecretsConfidentialRequestsPerMinute,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/confidential'],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => _under(r, '/v1/confidential'),
        (_) =>
            'at most $tomSecretsConfidentialRequestsPerMinute confidential '
            'release requests per address per minute',
        store: true,
      ),
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: 'ownerRequests',
          scope: TomRateLimitScope.address,
          limit: tomSecretsOwnerRequestsPerMinute,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/owner'],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => r.requestedUri.path == '/v1/owner',
        (_) =>
            'at most $tomSecretsOwnerRequestsPerMinute owner requests per '
            'address per minute',
        store: true,
      ),
    ],
  ];
}

/// Owner requests per address per minute.
const int tomSecretsOwnerRequestsPerMinute = 60;

/// The connection openings the relay counts whether it then refuses them
/// or not (a nameplate is one of 999, so one address may not sweep them):
/// pairing, approval-link, tunnel and invitation connections per address
/// an hour. The relay's guard counts them before it answers a refusal of
/// its own, through `tom_core_server`'s rate limiting ([TomRateLimits.check]
/// of these rules), so they never block an address.
List<TomSecretsRelayLimit> tomSecretsRelayConnectionLimits(
  TomSecretsRelayConfig config, {
  TomSecretsStoreConfig? store,
}) {
  TomSecretsRelayLimit opens(String name, String path, int n, String what) =>
      TomSecretsRelayLimit(
        TomRateLimitRule(
          name: name,
          scope: TomRateLimitScope.address,
          limit: n,
          window: const Duration(hours: 1),
          pathPrefixes: [path],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => _under(r, path),
        (_) => 'at most $n $what per address per hour',
      );
  return [
    opens(
      'pairJoins',
      '/v1/pair/',
      config.pairJoinsPerHour,
      'pairing connections',
    ),
    opens(
      'linkOpens',
      '/v1/link/',
      config.linkOpensPerHour,
      'approval link connections',
    ),
    opens(
      'tunnelOpens',
      '/v1/tunnel/',
      config.tunnelOpensPerHour,
      'tunnel connections',
    ),
    // R4's end-to-end streams count as tunnel connections do.
    opens(
      'e2eOpens',
      '/v1/e2e',
      config.tunnelOpensPerHour,
      'end-to-end connections',
    ),
    if (store != null)
      opens(
        'invitationOpens',
        '/v1/invite/',
        store.invitationOpensPerHour,
        'invitation connections',
      ),
  ];
}

/// The rate limits of [config]: the three `address` rules (`/v1` only, signed
/// in or not) that block, the deny and allow ranges, the escalating blocks
/// kept in [blockStore], and the [limits] that refuse without blocking
/// ([tomSecretsRelayLimits]), the time read from [clock].
TomRateLimits tomSecretsRelayRateLimits(
  TomSecretsRelayConfig config, {
  required TomAddressBlockStore blockStore,
  List<TomSecretsRelayLimit> limits = const [],
  DateTime Function()? clock,
}) {
  TomRateLimitRule rule(String name, int limit, Duration window) =>
      TomRateLimitRule(
        name: name,
        scope: TomRateLimitScope.address,
        limit: limit,
        window: window,
        pathPrefixes: const [tomSecretsRelayCountedPath],
        anonymousOnly: false,
      );
  return TomRateLimits(
    rules: [
      rule('second', config.requestsPerSecond, const Duration(seconds: 1)),
      rule('minute', config.requestsPerMinute, const Duration(minutes: 1)),
      rule('day', config.requestsPerDay, const Duration(days: 1)),
      for (final l in limits) l.rule,
    ],
    limiter: TomMemoryRateLimiter(clock: clock),
    trustedProxies: tomSecretsRelayRanges(config.trustedProxies),
    addressFilters: config.deny.isEmpty && config.allow.isEmpty
        ? null
        : TomAddressFilters(
            deny: tomSecretsRelayRanges(config.deny),
            allow: tomSecretsRelayRanges(config.allow),
          ),
    blocks: TomAddressBlocks(
      policy: TomAddressBlockPolicy(
        durations: config.blockDurations,
        memory: config.blockMemory,
      ),
      store: blockStore,
      clock: clock,
    ),
  );
}

/// The ranges of [texts] (CIDR, or a bare address for itself).
List<TomCidrRange> tomSecretsRelayRanges(List<String> texts) => [
  for (final t in texts) TomCidrRange.parse(t),
];

/// Takes the block list a relay before tom_core's blocks kept in [file]
/// (`blocks.json`: address → `{count, until, last}`) into [store] and keeps
/// the file as `blocks.json.migrated`; answers how many. Nothing when the
/// file is not there; an unreadable file is kept as it is and logged.
Future<int> tomSecretsRelayMigrateBlockFile(
  File file,
  TomAddressBlockStore store,
) async {
  if (!file.existsSync()) return 0;
  final Object? json;
  try {
    json = jsonDecode(file.readAsStringSync());
  } on FormatException {
    tomLog.warn(
      'relay: the block list ${file.path} cannot be read; it is not taken in',
    );
    return 0;
  }
  var taken = 0;
  if (json is Map) {
    for (final e in json.entries) {
      final v = e.value;
      if (v is! Map) continue;
      final until = DateTime.tryParse('${v['until']}');
      final last = DateTime.tryParse('${v['last']}');
      final count = v['count'];
      final address = TomAddressBlocks.keyOf('${e.key}');
      if (until == null || last == null || count is! int || address == null) {
        continue;
      }
      await store.put(
        TomAddressBlock(
          address: address,
          count: count,
          until: until.toUtc(),
          blockedAt: last.toUtc(),
          rule: 'dos',
        ),
      );
      taken++;
    }
  }
  file.renameSync('${file.path}.migrated');
  return taken;
}

/// The name of the relay's own datasource, where a relay without the store
/// keeps its address blocks.
const String tomSecretsRelayDatasource = 'tsm_relay';

/// Opens the relay's own datasource: the SQLite file `relay.sqlite` in
/// [storageDirectory] (driver [tomSecretsStoreSqliteDriver]); a relay
/// without the store keeps its address blocks there.
Future<TomSqlDatasource> tomSecretsRelayOpenDatasource(
  String storageDirectory,
) async {
  Directory(storageDirectory).createSync(recursive: true);
  final info = TomDataSourceInfo(tomSecretsRelayDatasource, {
    'type': 'sqlite',
    'databaseName': p.join(storageDirectory, 'relay.sqlite'),
  });
  await info.initialize();
  return info.datasource as TomSqlDatasource;
}

/// Closes and unregisters the relay's own datasource, if open.
Future<void> tomSecretsRelayCloseDatasource() async {
  final info = TomDataSourceInfo.datasources.remove(tomSecretsRelayDatasource);
  await info?.datasource.close();
}
