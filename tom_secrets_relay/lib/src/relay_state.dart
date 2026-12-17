// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** What a running relay holds: its settings, the address guard, the
/// rendezvous, the mailboxes and the proofs, the per-token limits, and the
/// guard that runs before every route (the server's authentication
/// middleware, `tom_core_server`'s own inside it).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'address_guard.dart';
import 'config.dart';
import 'mailbox.dart';
import 'rendezvous.dart';
import 'tunnel_relay.dart';
import 'store/store_service.dart';

/// A running relay's state.
final class TomSecretsRelayState {
  /// The state of a relay with [config], its address blocks kept in
  /// [blockStore] (in memory when none), the time read from [clock].
  TomSecretsRelayState(
    this.config, {
    DateTime Function()? clock,
    this.store,
    TomAddressBlockStore? blockStore,
  }) : clock = clock ?? DateTime.now {
    final dir = Directory(config.storageDirectory);
    limits = tomSecretsRelayRateLimits(
      config,
      blockStore: blockStore ?? TomMemoryAddressBlockStore(),
      clock: this.clock,
    );
    _proxies = tomSecretsRelayRanges(config.trustedProxies);
    rendezvous = TomSecretsRelayRendezvous(config, clock: this.clock);
    tunnels = TomSecretsTunnelRelay(
      streamsPerServer: config.tunnelStreamsPerServer,
      clock: this.clock,
    );
    mailbox = TomSecretsRelayMailbox(
      TomDirectoryBlobStore(Directory(p.join(dir.path, 'mailbox'))),
      config,
      clock: this.clock,
    );
    proofs = TomSecretsRelayProofs(config, clock: this.clock);
    _limiter = TomMemoryRateLimiter(clock: this.clock);
  }

  /// The settings.
  final TomSecretsRelayConfig config;

  /// **[D]** The store and its administration, or null when it is off.
  final TomSecretsStoreService? store;

  /// The time.
  final DateTime Function() clock;

  /// The denial-of-service rules, the address filters and the blocks, on
  /// `tom_core_server`'s rate limiting (installed by the app).
  late final TomRateLimits limits;

  /// The escalating blocks.
  TomAddressBlocks get blocks => limits.blocks!;

  late final List<TomCidrRange> _proxies;

  bool _trusted(String? peer) =>
      peer != null && _proxies.any((r) => r.containsText(peer));

  /// The nameplates and links.
  late final TomSecretsRelayRendezvous rendezvous;

  /// **[D]** The tunnels of servers without inbound access (protocol.md
  /// 6.22).
  late final TomSecretsTunnelRelay tunnels;

  /// The mailboxes.
  late final TomSecretsRelayMailbox mailbox;

  /// The recipients' proofs.
  late final TomSecretsRelayProofs proofs;

  late final TomMemoryRateLimiter _limiter;

  /// The client address of [request] (the trusted proxy's
  /// `X-Forwarded-For` read), or `unknown`.
  String addressOf(Request request) =>
      TomClientAddress.of(request, trustedProxies: _proxies) ?? 'unknown';

  /// The relay's authority as the client reached it (`host`, or
  /// `host:port` for a port that is not 80 or 443): `relay.publicUrl`'s
  /// when set, else the trusted proxy's `X-Forwarded-Host`, else the
  /// request's `Host`. A proof challenge names it ([TomSecretsRelayProofs]).
  String authorityOf(Request request) {
    final configured = config.publicAuthority;
    if (configured != null) return tomSecretsRelayAuthority(configured);
    final info = request.context['shelf.io.connection_info'];
    final peer = info is HttpConnectionInfo ? info.remoteAddress.address : null;
    final forwarded = request.headers['x-forwarded-host'];
    if (_trusted(peer) && forwarded != null && forwarded.trim().isNotEmpty) {
      return tomSecretsRelayAuthority(forwarded.split(',').first);
    }
    return tomSecretsRelayAuthority(request.requestedUri.authority);
  }

  /// **[D]** The server's origin as the client reached it
  /// (`https://host[:port]`), which a store challenge signs:
  /// `relay.publicUrl`'s when set, else the trusted proxy's
  /// `X-Forwarded-Proto` and host, else the request's.
  String originOf(Request request) {
    final configured = config.publicUrl;
    if (configured != null) {
      final u = Uri.parse(configured);
      return '${u.scheme}://${tomSecretsRelayAuthority(u.authority)}';
    }
    final info = request.context['shelf.io.connection_info'];
    final peer = info is HttpConnectionInfo ? info.remoteAddress.address : null;
    final proto = request.headers['x-forwarded-proto'];
    final scheme = _trusted(peer) && proto != null
        ? proto.split(',').first.trim().toLowerCase()
        : request.requestedUri.scheme;
    return '$scheme://${authorityOf(request)}';
  }

  /// **[D]** Whether [request] came from the loopback address (owner
  /// requests may be limited to it).
  bool isLoopback(Request request) {
    final info = request.context['shelf.io.connection_info'];
    return info is HttpConnectionInfo && info.remoteAddress.isLoopback;
  }

  /// The name of the instance token [request] carries
  /// (`Authorization: Bearer <token>`), or null.
  String? tokenOf(Request request) => config.tokenName(bearerOf(request));

  /// The bearer credential of [request], or null.
  static String? bearerOf(Request request) {
    final h = request.headers['authorization'];
    if (h == null) return null;
    final m = RegExp(
      r'^\s*Bearer\s+(\S+)\s*$',
      caseSensitive: false,
    ).firstMatch(h);
    return m?.group(1);
  }

  /// Counts one use of [bucket] against at most [limit] per [window];
  /// throws [TomSecretsRelayRefused] (429) past it.
  Future<void> limit(
    String rule,
    String bucket,
    int limit,
    Duration window,
    String what,
  ) async {
    final d = await _limiter.hit(
      '$rule|$bucket',
      TomRateLimitRule(
        name: rule,
        scope: TomRateLimitScope.address,
        limit: limit,
        window: window,
      ),
    );
    if (!d.allowed) {
      throw TomSecretsRelayRefused(
        429,
        'at most $limit $what',
        retryAfter: d.retryAfter,
      );
    }
  }

  /// Whether [segments] (a request's path) is one of the relay's routes:
  /// `/health`, `/ready` and the `/v1` endpoints. Everything else the
  /// framework would mount (its own services) is answered 404.
  static bool isRelayPath(List<String> segments) {
    if (segments.length == 1) {
      return segments[0] == 'health' || segments[0] == 'ready';
    }
    if (segments.isEmpty || segments[0] != 'v1') return false;
    return switch (segments.length) {
      2 => const {
        'pair',
        'identity',
        'owner',
        'server-key',
      }.contains(segments[1]),
      3 =>
        const {
              'pair',
              'link',
              'mailbox',
              'invite',
              'tunnel',
            }.contains(segments[1]) ||
            (segments[1] == 'store' &&
                const {'challenge', 'session', 'ops'}.contains(segments[2])),
      4 =>
        segments[1] == 'mailbox' ||
            (segments[1] == 'tunnel' && segments[3] == 'serve'),
      6 => segments[1] == 'store' && segments[2] == 'blobs',
      _ => false,
    };
  }

  /// The guard around the routes (with `tom_core_server`'s authentication
  /// and rate-limit middlewares inside it): a path that is not the relay's
  /// answered 404, the refusals a WebSocket would get answered before the
  /// upgrade, and the request that got its address blocked ignored (its
  /// connection closed without an answer, as every request of a blocked
  /// address is by the server's address guard, which also applies the
  /// address filters).
  Middleware guardMiddleware() {
    final authentication = tomDefaultAuthenticationMiddleware(
      'tom_secrets_relay',
    );
    return (inner) {
      final authenticated = authentication(inner);
      return (request) async {
        final segments = request.url.pathSegments;
        if (!isRelayPath(segments)) return jsonError(404, 'not found');
        if (segments.length == 1) return authenticated(request);
        if (segments.length == 3 &&
            (segments[1] == 'pair' || segments[1] == 'link')) {
          // Every pairing or link connection counts, refused or not: a
          // nameplate is one of 999, so one address may not sweep them.
          final pair = segments[1] == 'pair';
          try {
            await limit(
              pair ? 'pairJoins' : 'linkOpens',
              addressOf(request),
              pair ? config.pairJoinsPerHour : config.linkOpensPerHour,
              const Duration(hours: 1),
              pair
                  ? 'pairing connections per address per hour'
                  : 'approval link connections per address per hour',
            );
          } on TomSecretsRelayRefused catch (e) {
            return jsonError(e.status, e.message, retryAfter: e.retryAfter);
          }
        }
        if (segments.length >= 3 && segments[1] == 'tunnel') {
          // Every tunnel connection counts, refused or not.
          try {
            await limit(
              'tunnelOpens',
              addressOf(request),
              config.tunnelOpensPerHour,
              const Duration(hours: 1),
              'tunnel connections per address per hour',
            );
          } on TomSecretsRelayRefused catch (e) {
            return jsonError(e.status, e.message, retryAfter: e.retryAfter);
          }
          // A server registers with an instance token (token mode); a
          // device needs none: it is authenticated end to end.
          if (segments.length == 4 &&
              config.mode == TomSecretsRelayMode.token &&
              tokenOf(request) == null) {
            return jsonError(
              401,
              'a server registers its tunnel with an instance token of this '
              'relay (tunnel.token)',
            );
          }
        }
        if (segments.length == 3 && segments[1] == 'invite') {
          // Every redemption connection counts, refused or not: the
          // fifth wrong code burns an invitation, and an address may not
          // try many.
          final store = this.store;
          if (store == null) return jsonError(404, 'not found');
          try {
            await limit(
              'invitationOpens',
              addressOf(request),
              store.config.invitationOpensPerHour,
              const Duration(hours: 1),
              'invitation connections per address per hour',
            );
          } on TomSecretsRelayRefused catch (e) {
            return jsonError(e.status, e.message, retryAfter: e.retryAfter);
          }
        }
        final upgrade =
            request.headers['upgrade']?.toLowerCase() == 'websocket';
        if (upgrade && segments.length == 3) {
          try {
            if (segments[1] == 'pair') rendezvous.checkPair(segments[2]);
            if (segments[1] == 'link') {
              rendezvous.checkLink(segments[2], tokenOf(request));
            }
          } on TomSecretsRelayRefusal catch (e) {
            return jsonError(e.status, e.message);
          }
        }
        final response = await authenticated(request);
        // A request past a denial-of-service rule got its address blocked
        // (tom_core's rate limits answer it 429): ignored like the requests
        // after it.
        if (response.statusCode == 429 &&
            await blocks.blockedUntil(addressOf(request)) != null) {
          request.hijack((channel) => channel.sink.close());
        }
        return response;
      };
    };
  }

  /// Closes every channel (the server stops).
  void close() {
    rendezvous.closeAll();
    unawaited(tunnels.closeAll());
  }

  /// The expiry job: expired mailbox items, nameplates, proofs and old block
  /// records.
  Future<void> expire() async {
    final items = await mailbox.expire();
    final nameplates = rendezvous.expire();
    proofs.expire();
    await blocks.expire();
    await store?.expire();
    if (items > 0 || nameplates > 0) {
      tomLog.info(
        'relay: expired $items mailbox items and $nameplates nameplates',
      );
    }
  }
}

/// [authority] (`host[:port]`) as a proof names it: lower case, without
/// the port 80 or 443.
String tomSecretsRelayAuthority(String authority) {
  var a = authority.trim().toLowerCase();
  for (final port in const [':443', ':80']) {
    if (a.endsWith(port)) a = a.substring(0, a.length - port.length);
  }
  return a;
}

/// A JSON error answer `{"error": message}` with [status] (and
/// `Retry-After` for a 429).
Response jsonError(int status, String message, {Duration? retryAfter}) =>
    Response(
      status,
      body: jsonEncode({'error': message}),
      headers: {
        'content-type': 'application/json',
        if (retryAfter != null)
          'retry-after':
              '${retryAfter.inSeconds < 1 ? 1 : retryAfter.inSeconds}',
      },
    );
