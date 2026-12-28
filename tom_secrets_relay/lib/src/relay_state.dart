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
import 'package:tom_core_relay/tom_core_relay.dart'
    show
        TomRelayMailbox,
        TomRelayProofs,
        TomRelayRefusal,
        TomRelayRendezvous,
        TomRelayState,
        TomRelayTunnels;
import 'package:tom_core_relay_client/tom_core_relay_client.dart'
    show TomRelayTunnelSession;
import 'package:tom_core_server/tom_core_server.dart';

import 'address_guard.dart';
import 'config.dart';
import 'relay_proofs.dart';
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
    requestLimits = tomSecretsRelayLimits(config, store: store?.config);
    limits = tomSecretsRelayRateLimits(
      config,
      blockStore: blockStore ?? TomMemoryAddressBlockStore(),
      limits: requestLimits,
      clock: this.clock,
    );
    connectionLimits = tomSecretsRelayConnectionLimits(
      config,
      store: store?.config,
    );
    _connections = TomRateLimits(
      rules: [for (final l in connectionLimits) l.rule],
      limiter: TomMemoryRateLimiter(clock: this.clock),
      trustedProxies: tomSecretsRelayRanges(config.trustedProxies),
    );
    _proxies = tomSecretsRelayRanges(config.trustedProxies);
    relay = TomRelayState(
      config.toRelayConfig(),
      clock: this.clock,
      mailboxStore: TomDirectoryBlobStore(
        Directory(p.join(dir.path, 'mailbox')),
      ),
      proof: const TomSecretsAgeRecipientProof(),
      isRecipient: tomSecretsRelayIsRecipient,
      registrar: const TomSecretsTunnelRegistrar(),
    );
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

  /// The limits that refuse without blocking, in [limits].
  late final List<TomSecretsRelayLimit> requestLimits;

  /// The connection openings counted refused or not, checked by
  /// [guardMiddleware] through [_connections].
  late final List<TomSecretsRelayLimit> connectionLimits;

  late final TomRateLimits _connections;

  /// The escalating blocks.
  TomAddressBlocks get blocks => limits.blocks!;

  late final List<TomCidrRange> _proxies;

  bool _trusted(String? peer) =>
      peer != null && _proxies.any((r) => r.containsText(peer));

  /// The relay's own state: its rendezvous, tunnels, mailbox and proofs
  /// (`tom_core_relay`), served by its `TomRelayServer`; tsm's limits,
  /// guard and authenticators stand in front of it.
  late final TomRelayState relay;

  /// The nameplates and links.
  TomRelayRendezvous get rendezvous => relay.rendezvous;

  /// **[D]** The tunnels of servers without inbound access (protocol.md
  /// 6.22).
  TomRelayTunnels get tunnels => relay.tunnels;

  /// The mailboxes.
  TomRelayMailbox get mailbox => relay.mailbox;

  /// The recipients' proofs.
  TomRelayProofs get proofs => relay.proofs;

  /// The client address of [request] (the trusted proxy's
  /// `X-Forwarded-For` read), or `unknown`.
  String addressOf(Request request) =>
      TomClientAddress.of(request, trustedProxies: _proxies) ?? 'unknown';

  /// The relay's authority as the client reached it (`host`, or
  /// `host:port` for a port that is not 80 or 443): `relay.publicUrl`'s
  /// when set, else the trusted proxy's `X-Forwarded-Host`, else the
  /// request's `Host`. A proof challenge names it ([TomRelayProofs]).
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
  /// requests may be limited to it). A stream carried in from a tunnel
  /// (R3) or through `/v1/e2e` (R4) reaches the listener from the loopback
  /// address too, but comes from a device outside: it is not loopback.
  bool isLoopback(Request request) {
    final info = request.context['shelf.io.connection_info'];
    return info is HttpConnectionInfo &&
        info.remoteAddress.isLoopback &&
        !_streams.containsKey(info.remotePort);
  }

  /// **[D]** The port this server's own listener is bound to, once it
  /// listens: where the streams of R3 and R4 carry their plaintext.
  int? localPort;

  // The loopback ports of the connections that carry a stream's plaintext,
  // by the reach mode it came in by.
  final Map<int, TomSecretsStreamVia> _streams = {};

  /// **[D]** The reach mode [request] came in by when it arrived through a
  /// stream (protocol.md 6.22: R3 `tunnel`, R4 `e2e`), else null.
  TomSecretsStreamVia? streamViaOf(Request request) {
    final info = request.context['shelf.io.connection_info'];
    if (info is! HttpConnectionInfo || !info.remoteAddress.isLoopback) {
      return null;
    }
    return _streams[info.remotePort];
  }

  /// **[D]** Carries the plaintext of [session], a stream that came in by
  /// [via], to this server's own listener on the loopback address until
  /// either side ends; the connection is known as that stream's meanwhile
  /// ([isLoopback], [streamViaOf]).
  Future<void> carryStream(
    TomRelayTunnelSession session,
    TomSecretsStreamVia via,
  ) async {
    final port = localPort;
    if (port == null) {
      await session.close();
      return;
    }
    final local = await Socket.connect(InternetAddress.loopbackIPv4, port);
    final ownPort = local.port;
    _streams[ownPort] = via;
    final done = Completer<void>();
    void end() {
      if (!done.isCompleted) done.complete();
      local.destroy();
      unawaited(session.close());
    }

    session.plaintext.listen(
      local.add,
      onError: (Object _) => end(),
      onDone: end,
    );
    local.listen(
      (bytes) => unawaited(session.write(bytes)),
      onError: (Object _) => end(),
      onDone: end,
    );
    try {
      await done.future;
    } finally {
      _streams.remove(ownPort);
    }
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

  /// Counts a connection opening of [request] against
  /// [connectionLimits]; the relay's 429 when one refuses, else null.
  Future<Response?> _countConnection(Request request) async {
    final (decision, rule) = await _connections.check(request);
    if (decision == null || decision.allowed || rule == null) return null;
    final limit = connectionLimits.firstWhere((l) => l.rule == rule);
    return jsonError(
      429,
      limit.message(request),
      retryAfter: decision.retryAfter,
    );
  }

  /// The protocol's answer for a `429` `tom_core_server`'s rate-limit
  /// middleware gave [request]: the relay's `{"error": "at most ..."}` or
  /// the store's `rate_limited` error object, `Retry-After` kept.
  Response _limitAnswer(Request request, Response refused) {
    final limit = requestLimits.where((l) => l.matches(request)).firstOrNull;
    final retry = int.tryParse(refused.headers['retry-after'] ?? '') ?? 1;
    final message = limit?.message(request) ?? 'too many requests';
    if (limit == null || !limit.store) {
      return jsonError(429, message, retryAfter: Duration(seconds: retry));
    }
    return Response(
      429,
      body: jsonEncode({
        'op': 'error',
        'kind': 'rate_limited',
        'message': message,
        'details': {'retryAfterMs': retry * 1000},
      }),
      headers: {'content-type': 'application/json', 'retry-after': '$retry'},
    );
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
        'e2e',
        'enroll',
        'keys',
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
                const {
                  'challenge',
                  'session',
                  'ops',
                  'subscribe',
                }.contains(segments[2])) ||
            (segments[1] == 'enroll' && segments[2] == 'status') ||
            // [D] A confidential server's challenge and release request
            // (protocol.md 6.11).
            (segments[1] == 'confidential' &&
                const {'challenge', 'release'}.contains(segments[2])),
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
          final refused = await _countConnection(request);
          if (refused != null) return refused;
        }
        if (segments.length == 2 && segments[1] == 'e2e') {
          // Every end-to-end connection counts, refused or not (R4).
          final refused = await _countConnection(request);
          if (refused != null) return refused;
        }
        if (segments.length >= 3 && segments[1] == 'tunnel') {
          // Every tunnel connection counts, refused or not.
          final refused = await _countConnection(request);
          if (refused != null) return refused;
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
          if (store == null) return jsonError(404, 'not found');
          final refused = await _countConnection(request);
          if (refused != null) return refused;
        }
        final upgrade =
            request.headers['upgrade']?.toLowerCase() == 'websocket';
        if (upgrade && segments.length == 3) {
          try {
            if (segments[1] == 'pair') rendezvous.checkPair(segments[2]);
            if (segments[1] == 'link') {
              rendezvous.checkLink(segments[2], tokenOf(request));
            }
          } on TomRelayRefusal catch (e) {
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
        // tom_core's rate-limit middleware answered: in the protocol's
        // words (the relay's own 429s carry no x-tom-error).
        if (response.statusCode == 429 &&
            response.headers['x-tom-error'] == 'true') {
          return _limitAnswer(request, response);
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
