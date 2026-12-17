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
import 'package:tom_core_server/tom_core_server.dart';

import 'config.dart';
import 'store/store_database.dart' show tomSecretsStoreSqliteDriver;

/// The names of the three denial-of-service rules, shortest window first.
const List<String> tomSecretsRelayDosRules = ['second', 'minute', 'day'];

/// The path the denial-of-service rules count: the relay's endpoints, not
/// `/health` and `/ready`.
const String tomSecretsRelayCountedPath = '/v1/';

/// The rate limits of [config]: the three `address` rules (`/v1` only, signed
/// in or not), the deny and allow ranges, and the escalating blocks kept in
/// [blockStore], the time read from [clock].
TomRateLimits tomSecretsRelayRateLimits(
  TomSecretsRelayConfig config, {
  required TomAddressBlockStore blockStore,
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
