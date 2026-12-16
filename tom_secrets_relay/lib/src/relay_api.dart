// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** The relay's endpoints under `/v1` (part-relay):
///
/// | Endpoint | Purpose |
/// | --- | --- |
/// | `POST /v1/pair` | a nameplate for 10 minutes: `{nameplate, ticket, expires}` |
/// | `GET /v1/pair/<nameplate><ticket>` | WebSocket: the pairing channel |
/// | `GET /v1/link/<link-id>` | WebSocket: the approval link (a token in token mode) |
/// | `PUT /v1/mailbox/<recipient>/<item-id>` | stores a package; `Tsm-Expires` |
/// | `POST /v1/mailbox/<recipient>/challenge` | the recipient's proof (one request) |
/// | `GET /v1/mailbox/<recipient>` | the items waiting (with the proof) |
/// | `GET` / `DELETE /v1/mailbox/<recipient>/<item-id>` | one item (with the proof) |
/// | `GET /v1/invite/<invitation>` | **[D]** WebSocket: an invitation's redemption (protocol.md 6.19) |
/// | `GET /v1/server-key` | **[D]** the identity key and the server link key's statement |
/// | `GET /v1/tunnel/<server>` | **[D]** WebSocket: a device's stream through a server's tunnel |
/// | `GET /v1/tunnel/<server>/serve` | **[D]** WebSocket: a server's tunnel (an instance token) |
///
/// Every endpoint is public in `tom_core_server`'s sense: the relay has no
/// users. An instance token and a proof travel as `Authorization: Bearer`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'package:tom_secrets_age/tom_secrets_age.dart'
    show TomSecretsHandshakeChannel;

import 'config.dart';
import 'mailbox.dart';
import 'relay_state.dart';
import 'rendezvous.dart';
import 'store/store_service.dart';

/// The relay's API.
@tomReflector
@TomService(version: 1)
abstract class TomSecretsRelayService {
  /// Allocates a nameplate.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/pair',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> allocate(Request request);

  /// A pairing channel under [nameplate] (`<number><ticket>`).
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/pair/{nameplate}')
  Future<void> pair(TomWebSocketConnection socket, String nameplate);

  /// An approval link under [linkId].
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/link/{linkId}')
  Future<void> link(
    TomWebSocketConnection socket,
    Request request,
    String linkId,
  );

  /// Stores a package for [recipient] as [itemId].
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.put],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> put(Request request, String recipient, String itemId);

  /// The proof's challenge for [recipient].
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/mailbox/{recipient}/challenge',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.octetStream,
  )
  Future<Response> challenge(Request request, String recipient);

  /// The items waiting for [recipient].
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/mailbox/{recipient}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> list(Request request, String recipient);

  /// One item.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.octetStream,
  )
  Future<Response> fetch(Request request, String recipient, String itemId);

  /// Deletes one item.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.delete],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> delete(Request request, String recipient, String itemId);

  /// **[D]** The server's identity key (protocol.md 6.16).
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/identity',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> identity(Request request);

  /// **[D]** A store challenge (`?clientNonce=`, protocol.md 6.17).
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/store/challenge',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> storeChallenge(Request request);

  /// **[D]** A store session from a signed `store.auth`.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/store/session',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> storeSession(Request request);

  /// **[D]** One store operation or client-admin request.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/store/ops',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> storeOps(Request request);

  /// **[D]** Uploads a blob of the session's realm.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.put],
    uri: '/store/blobs/{client}/{realm}/{blob}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> storePut(
    Request request,
    String client,
    String realm,
    String blob,
  );

  /// **[D]** Fetches a blob of the session's realm.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/store/blobs/{client}/{realm}/{blob}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.octetStream,
  )
  Future<Response> storeGet(
    Request request,
    String client,
    String realm,
    String blob,
  );

  /// **[D]** An owner request signed with the owner key (protocol.md 6.18).
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/owner',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> owner(Request request);

  /// **[D]** The identity key and the server link key's statement
  /// (protocol.md 6.22).
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/server-key',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> serverKey(Request request);

  /// **[D]** A device's stream to the server [server] through its tunnel.
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/tunnel/{server}')
  Future<void> tunnel(TomWebSocketConnection socket, String server);

  /// **[D]** A server's tunnel, registered under [server].
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/tunnel/{server}/serve')
  Future<void> tunnelServe(
    TomWebSocketConnection socket,
    Request request,
    String server,
  );

  /// **[D]** An invitation's redemption (protocol.md 6.19).
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/invite/{invitation}')
  Future<void> invite(
    TomWebSocketConnection socket,
    Request request,
    String invitation,
  );
}

/// The relay's API over a [TomSecretsRelayState].
@tomReflector
@tomComponent
class TomSecretsRelayServer implements TomSecretsRelayService {
  /// The API of [state].
  TomSecretsRelayServer(this.state);

  /// The relay's state.
  final TomSecretsRelayState state;

  TomSecretsRelayConfig get _config => state.config;

  static Response _json(Object body, {int status = 200}) => Response(
    status,
    body: jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

  Future<Response> _answer(Future<Response> Function() body) async {
    try {
      return await body();
    } on TomSecretsRelayRefused catch (e) {
      return jsonError(e.status, e.message, retryAfter: e.retryAfter);
    }
  }

  @override
  Future<Response> allocate(Request request) => _answer(() async {
    await state.limit(
      'nameplates',
      state.addressOf(request),
      _config.nameplatesPerHour,
      const Duration(hours: 1),
      'nameplates per address per hour',
    );
    final TomSecretsRelayNameplate n;
    try {
      n = state.rendezvous.allocate();
    } on StateError {
      return jsonError(
        503,
        'every nameplate is taken',
        retryAfter: const Duration(minutes: 1),
      );
    }
    return _json({
      'nameplate': n.nameplate,
      'ticket': n.ticket,
      'expires': n.expires.toUtc().toIso8601String(),
    });
  });

  @override
  Future<void> pair(TomWebSocketConnection socket, String nameplate) async {
    final peer = _SocketPeer(socket);
    final TomSecretsRelayChannel channel;
    try {
      channel = state.rendezvous.joinPair(nameplate, peer);
    } on TomSecretsRelayRefusal catch (e) {
      await socket.close(e.code, e.message);
      return;
    }
    await _carry(socket, peer, channel);
    state.rendezvous.leavePair(channel, peer);
  }

  @override
  Future<void> link(
    TomWebSocketConnection socket,
    Request request,
    String linkId,
  ) async {
    final peer = _SocketPeer(socket);
    final token = state.tokenOf(request);
    final TomSecretsRelayChannel channel;
    try {
      channel = state.rendezvous.joinLink(linkId, token, peer);
    } on TomSecretsRelayRefusal catch (e) {
      await socket.close(e.code, e.message);
      return;
    }
    await _carry(socket, peer, channel);
    state.rendezvous.leaveLink(channel, token, peer);
  }

  /// Forwards [socket]'s binary frames through [channel] until either side
  /// ends.
  Future<void> _carry(
    TomWebSocketConnection socket,
    _SocketPeer peer,
    TomSecretsRelayChannel channel,
  ) async {
    // A keepalive frame at the configured interval (`link.pingSeconds`):
    // a link carries nothing between prompts, and a reverse proxy closes a
    // connection idle longer than its timeout. Clients ignore text frames.
    final every = _config.keepaliveInterval;
    final keepalive = every > Duration.zero
        ? Timer.periodic(every, (_) => peer.keepalive())
        : null;
    try {
      await for (final message in socket.messages) {
        if (peer.closed || channel.ended) break;
        if (message is List<int>) {
          channel.forward(peer, message);
        } else {
          await peer.close(
            TomSecretsRelayClose.notBinary,
            'the relay carries binary frames only',
          );
          break;
        }
      }
    } on Object {
      // A connection that broke is a side that left.
    } finally {
      keepalive?.cancel();
    }
  }

  @override
  Future<Response> put(
    Request request,
    String recipient,
    String itemId,
  ) => _answer(() async {
    final token = state.tokenOf(request);
    if (_config.mode == TomSecretsRelayMode.token && token == null) {
      return jsonError(
        401,
        'this relay accepts mailbox items only from holders of an '
        'instance token: add the token to the relay in the app\'s relay '
        'settings (the operator sets the tokens under relay.tokens, or '
        'relay.mode: open)',
      );
    }
    final expiresText = request.headers['tsm-expires'];
    final expires = expiresText == null ? null : DateTime.tryParse(expiresText);
    if (expires == null) {
      return jsonError(400, 'Tsm-Expires is missing or no ISO 8601 date-time');
    }
    final length = request.contentLength;
    if (length != null && length > _config.itemBytes) {
      await _discardBody(request, 4 * _config.itemBytes);
      return jsonError(413, 'an item has at most ${_config.itemBytes} bytes');
    }
    await state.limit(
      'puts',
      token ?? state.addressOf(request),
      _config.putsPerHour,
      const Duration(hours: 1),
      token == null
          ? 'puts per address per hour'
          : 'puts per instance token per hour',
    );
    final bytes = await _readBody(request, _config.itemBytes);
    await state.mailbox.put(
      recipient,
      itemId,
      bytes,
      expires.toUtc(),
      sender: tomSecretsRelaySender(
        token: token,
        address: state.addressOf(request),
      ),
    );
    tomLog.info(
      'relay: put ${bytes.length} bytes for '
      '${tomSecretsRelayShortRecipient(recipient)}'
      '${token == null ? '' : ' (token $token)'}',
    );
    return _json({'id': itemId}, status: 201);
  });

  @override
  Future<Response> challenge(Request request, String recipient) =>
      _answer(() async {
        final body = await _readBody(request, 8 * 1024);
        final file = await state.proofs.challenge(
          recipient,
          utf8.decode(body, allowMalformed: true),
          caller: state.addressOf(request),
          relay: state.authorityOf(request),
        );
        return Response.ok(
          file,
          headers: {'content-type': 'application/octet-stream'},
        );
      });

  Future<Response> _proven(
    Request request,
    String recipient,
    Future<Response> Function() body,
  ) => _answer(() async {
    if (!tomSecretsRelayIsRecipient(recipient)) {
      return jsonError(400, 'not a recipient id');
    }
    if (!state.proofs.verify(
      recipient,
      TomSecretsRelayState.bearerOf(request),
    )) {
      return jsonError(
        401,
        'the mailbox needs the recipient\'s proof: POST '
        '/v1/mailbox/<recipient>/challenge, then the decrypted token as '
        'Authorization: Bearer (a token is good for one request)',
      );
    }
    return body();
  });

  @override
  Future<Response> list(Request request, String recipient) =>
      _proven(request, recipient, () async {
        final items = await state.mailbox.list(recipient);
        return _json({
          'items': [for (final i in items) i.toJson()],
        });
      });

  @override
  Future<Response> fetch(Request request, String recipient, String itemId) =>
      _proven(request, recipient, () async {
        final bytes = await state.mailbox.fetch(recipient, itemId);
        if (bytes == null) return jsonError(404, 'no item $itemId');
        return Response.ok(
          bytes,
          headers: {'content-type': 'application/octet-stream'},
        );
      });

  @override
  Future<Response> delete(Request request, String recipient, String itemId) =>
      _proven(request, recipient, () async {
        if (!await state.mailbox.delete(recipient, itemId)) {
          return jsonError(404, 'no item $itemId');
        }
        tomLog.info(
          'relay: ${tomSecretsRelayShortRecipient(recipient)} deleted an item',
        );
        return Response(204);
      });

  // --- [D] the store (protocol.md 6.16-6.18) --------------------------------

  TomSecretsStoreService get _store {
    final store = state.store;
    if (store == null) {
      throw const TomSecretsStoreError(
        404,
        'unsupported',
        'this server keeps no vaults (store.enabled is false)',
        reason: 'store',
      );
    }
    return store;
  }

  Future<Response> _storeAnswer(Future<Object> Function() body) async {
    try {
      final answer = await body();
      if (answer is Response) return answer;
      return _json(answer);
    } on TomSecretsStoreError catch (e) {
      return _json(e.toJson(), status: e.status);
    } on TomSecretsRelayRefused catch (e) {
      return Response(
        e.status,
        body: jsonEncode({
          'op': 'error',
          'kind': 'rate_limited',
          'message': e.message,
          'details': {
            'retryAfterMs':
                (e.retryAfter ?? const Duration(seconds: 1)).inMilliseconds,
          },
        }),
        headers: {
          'content-type': 'application/json',
          if (e.retryAfter != null)
            'retry-after':
                '${e.retryAfter!.inSeconds < 1 ? 1 : e.retryAfter!.inSeconds}',
        },
      );
    }
  }

  Future<Map<String, Object?>> _jsonBody(Request request) async {
    final bytes = await _readBody(request, 1024 * 1024);
    try {
      return (jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>();
    } on Object {
      throw const TomSecretsStoreError(
        400,
        'malformed',
        'the body is no JSON object',
        reason: 'frame',
      );
    }
  }

  TomSecretsStoreSession _session(Request request) {
    final h = request.headers['authorization'];
    final m = h == null ? null : RegExp(r'^\s*Tsm\s+(\S+)\s*$').firstMatch(h);
    return _store.session(m?.group(1));
  }

  Future<void> _limitSession(TomSecretsStoreSession s) => state.limit(
    'storeRequests',
    s.token,
    _store.config.requestsPerMinute,
    const Duration(minutes: 1),
    'store requests per session per minute',
  );

  @override
  Future<Response> identity(Request request) =>
      _storeAnswer(() async => _store.identity());

  @override
  Future<Response> serverKey(Request request) =>
      _storeAnswer(() => _store.serverKey());

  @override
  Future<void> tunnel(TomWebSocketConnection socket, String server) =>
      state.tunnels.join(socket, server);

  @override
  Future<void> tunnelServe(
    TomWebSocketConnection socket,
    Request request,
    String server,
  ) => state.tunnels.serve(socket, server, state.originOf(request));

  @override
  Future<void> invite(
    TomWebSocketConnection socket,
    Request request,
    String invitation,
  ) async {
    final store = state.store;
    if (store == null) {
      await socket.close(4404, 'no store');
      return;
    }
    final channel = _InviteChannel(socket);
    try {
      await store.serveInvitation(
        channel,
        invitation,
        state.addressOf(request),
      );
    } finally {
      await channel.close();
    }
  }

  @override
  Future<Response> storeChallenge(Request request) => _storeAnswer(() async {
    await state.limit(
      'storeChallenges',
      state.addressOf(request),
      _store.config.challengesPerMinute,
      const Duration(minutes: 1),
      'store challenges per address per minute',
    );
    return _store.challenge(
      request.url.queryParameters['clientNonce'] ?? '',
      _store.challengeAddress(state.originOf(request)),
    );
  });

  @override
  Future<Response> storeSession(Request request) =>
      _storeAnswer(() async => _store.auth(await _jsonBody(request)));

  @override
  Future<Response> storeOps(Request request) => _storeAnswer(() async {
    final body = await _jsonBody(request);
    if (body['op'] == 'store.signed') return _store.op(null, body);
    final session = _session(request);
    await _limitSession(session);
    return _store.op(session, body);
  });

  @override
  Future<Response> storePut(
    Request request,
    String client,
    String realm,
    String blob,
  ) => _storeAnswer(() async {
    final session = _session(request);
    await _limitSession(session);
    final bytes = await _readBody(request, _store.config.maxBlobBytes);
    await _store.putBlob(session, client, realm, blob, bytes);
    return {'op': 'store.uploaded', 'blob': blob};
  });

  @override
  Future<Response> storeGet(
    Request request,
    String client,
    String realm,
    String blob,
  ) => _storeAnswer(() async {
    final session = _session(request);
    await _limitSession(session);
    if (request.headers['if-none-match'] == '"$blob"') {
      // Why: a blob's name is its hash; the client holds this blob.
      await _store.getBlob(session, client, realm, blob);
      return Response(304);
    }
    final bytes = await _store.getBlob(session, client, realm, blob);
    return Response.ok(
      bytes,
      headers: {'content-type': 'application/octet-stream', 'etag': '"$blob"'},
    );
  });

  @override
  Future<Response> owner(Request request) => _storeAnswer(() async {
    await state.limit(
      'ownerRequests',
      state.addressOf(request),
      60,
      const Duration(minutes: 1),
      'owner requests per address per minute',
    );
    return _store.owner(
      await _jsonBody(request),
      loopback: state.isLoopback(request),
    );
  });

  /// Reads and drops [request]'s body when it is at most [limit] bytes, so
  /// the client, still sending, reads the refusal instead of a closed
  /// connection; a larger one is left (the connection is closed with the
  /// answer).
  static Future<void> _discardBody(Request request, int limit) async {
    final length = request.contentLength;
    if (length == null || length > limit) return;
    await request.read().drain<void>();
  }

  /// The body of [request], at most [limit] bytes (413 past it).
  ///
  /// Past the limit the rest is read and dropped, up to four times the
  /// limit, so a client still sending reads the refusal rather than a
  /// closed connection; past that the connection is closed with it.
  static Future<Uint8List> _readBody(Request request, int limit) async {
    final builder = BytesBuilder(copy: false);
    var seen = 0;
    await for (final chunk in request.read()) {
      seen += chunk.length;
      if (seen <= limit) {
        builder.add(chunk);
      } else if (seen > 4 * limit) {
        break;
      }
    }
    if (seen > limit) {
      throw TomSecretsRelayRefused(413, 'at most $limit bytes');
    }
    return builder.takeBytes();
  }
}

/// A redemption's WebSocket as a frame channel: each binary message one
/// approval-link frame (a 4-byte length, then the frame).
final class _InviteChannel implements TomSecretsHandshakeChannel {
  _InviteChannel(this.socket) {
    _subscription = socket.messages.listen(
      (m) {
        if (m is! List<int>) return;
        final bytes = Uint8List.fromList(m);
        if (bytes.length < 4 ||
            ByteData.sublistView(bytes).getUint32(0) != bytes.length - 4) {
          _end();
          return;
        }
        _frames.add(bytes.sublist(4));
        _wake();
      },
      onDone: _end,
      onError: (Object _) => _end(),
      cancelOnError: true,
    );
  }

  final TomWebSocketConnection socket;
  late final StreamSubscription<Object?> _subscription;
  final List<Uint8List> _frames = [];
  Completer<void>? _waiting;
  bool _ended = false;

  void _end() {
    _ended = true;
    _wake();
  }

  void _wake() {
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  @override
  void send(Uint8List frame) {
    if (_ended) return;
    final out = Uint8List(4 + frame.length);
    ByteData.sublistView(out).setUint32(0, frame.length);
    out.setRange(4, out.length, frame);
    try {
      socket.sendBytes(out);
    } on Object {
      _end();
    }
  }

  @override
  Future<Uint8List?> next(Duration timeout) async {
    while (_frames.isEmpty) {
      if (_ended) return null;
      final w = _waiting = Completer<void>();
      try {
        await w.future.timeout(timeout);
      } on TimeoutException {
        return null;
      }
    }
    return _frames.removeAt(0);
  }

  Future<void> close() async {
    await _subscription.cancel();
    try {
      await socket.close(1000, 'done');
    } on Object {
      // Gone already.
    }
  }
}

/// The keepalive frame the relay sends on every channel at
/// `link.pingSeconds`: a text frame, which clients ignore.
const String tomSecretsRelayKeepalive = 'ping';

/// A WebSocket connection as a side of a channel.
final class _SocketPeer implements TomSecretsRelayPeer {
  _SocketPeer(this.socket);

  final TomWebSocketConnection socket;
  bool closed = false;

  @override
  void send(List<int> bytes) {
    if (closed) return;
    try {
      socket.sendBytes(bytes);
    } on Object {
      closed = true;
    }
  }

  /// The keepalive frame: the text [tomSecretsRelayKeepalive].
  void keepalive() {
    if (closed) return;
    try {
      socket.sendText(tomSecretsRelayKeepalive);
    } on Object {
      closed = true;
    }
  }

  @override
  Future<void> close(int code, String reason) async {
    if (closed) return;
    closed = true;
    try {
      await socket.close(code, reason);
    } on Object {
      // Gone already.
    }
  }
}
