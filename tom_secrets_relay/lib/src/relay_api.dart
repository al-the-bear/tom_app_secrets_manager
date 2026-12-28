// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's own endpoints under `/v1`: the store, its owner,
/// invitations, the identity and the server key (`TomSecretsRelayService`).
/// The relay's endpoints — nameplates, pairing channels, approval links,
/// the mailbox and the tunnels — are `tom_core_relay`'s `TomRelayServer`
/// over the state's `TomRelayState`, mounted beside these.
///
/// The annotated interface `TomSecretsRelayService` is in
/// `tom_secrets_relay_api`; this library implements it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:tom_core_relay/tom_core_relay.dart' show TomRelayRefused;
import 'package:tom_core_relay_client/tom_core_relay_client.dart'
    show TomRelayTunnelException, TomRelayTunnelSession;
import 'package:tom_core_server/tom_core_server.dart';

import 'package:tom_secrets_age/tom_secrets_age.dart'
    show TomSecretsHandshakeChannel, tomSecretsTunnelProtocolName;

import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import 'relay_authenticators.dart';
import 'relay_state.dart';
import 'store/store_service.dart';
import 'store/tenancy.dart' show TomSecretsTenancyMovedException;

/// The relay's API over a [TomSecretsRelayState].
@tomReflector
@tomComponent
class TomSecretsRelayServer implements TomSecretsRelayService {
  /// The API of [state].
  TomSecretsRelayServer(this.state);

  /// The relay's state.
  final TomSecretsRelayState state;

  static Response _json(Object body, {int status = 200}) => Response(
    status,
    body: jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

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
    } on TomSecretsTenancyMovedException catch (e) {
      final error = TomSecretsStoreError(
        503,
        'unavailable',
        '$e',
        reason: 'retry',
      );
      return _json(error.toJson(), status: error.status);
    } on TomRelayRefused catch (e) {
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

  @override
  Future<Response> identity(Request request) =>
      _storeAnswer(() async => _store.identity());

  @override
  Future<Response> serverKey(Request request) =>
      _storeAnswer(() => _store.serverKey());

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
    return _store.challenge(
      request.url.queryParameters['clientNonce'] ?? '',
      _store.challengeAddress(
        state.originOf(request),
        via: state.streamViaOf(request),
      ),
    );
  });

  // The end-to-end streams open now (R4), at most
  // `relay.tunnels.streamsPerServer` at once.
  int _e2eStreams = 0;

  @override
  Future<void> e2e(TomWebSocketConnection socket, Request request) async {
    final store = state.store;
    if (store == null || store.publicUrl == null || state.localPort == null) {
      // R4 needs the store and the public URL the device knows it by.
      await socket.close(4404, 'no end-to-end streams here');
      return;
    }
    if (_e2eStreams >= state.config.tunnelStreamsPerServer) {
      await socket.close(4429, 'too many streams');
      return;
    }
    _e2eStreams++;
    try {
      final link = await store.linkKey();
      final TomRelayTunnelSession session;
      try {
        session = await TomRelayTunnelSession.accept(
          incoming: socket.messages
              .where((m) => m is List<int>)
              .cast<List<int>>(),
          send: socket.sendBytes,
          close: () => unawaited(socket.close()),
          key: link.key.key,
          server: store.server,
          protocolName: tomSecretsTunnelProtocolName,
        );
      } on TomRelayTunnelException {
        await socket.close(4400, 'the handshake failed');
        return;
      }
      await state.carryStream(session, TomSecretsStreamVia.e2e);
    } finally {
      _e2eStreams--;
      await socket.close();
    }
  }

  @override
  Future<Response> enroll(Request request) => _storeAnswer(
    () async => _store.enroll(
      await _jsonBody(request),
      address: state.addressOf(request),
    ),
  );

  @override
  Future<Response> keys(Request request) => _storeAnswer(() async {
    final authorization = request.headers['authorization'];
    final space = authorization?.indexOf(' ') ?? -1;
    return _store.keyRequest(
      await _jsonBody(request),
      credential: authorization == null || space <= 0
          ? null
          : (
              scheme: authorization.substring(0, space),
              value: authorization.substring(space + 1).trim(),
            ),
      requestId: request.headers['x-request-id'],
      address: state.addressOf(request),
    );
  });

  @override
  Future<Response> confidentialChallenge(Request request) =>
      _storeAnswer(() async => _store.confidentialChallenge());

  @override
  Future<Response> confidentialRelease(Request request) => _storeAnswer(
    () async => _store.confidentialRelease(
      await _jsonBody(request),
      address: state.addressOf(request),
    ),
  );

  @override
  Future<Response> enrollStatus(Request request) =>
      _storeAnswer(() async => _store.enrollStatus(await _jsonBody(request)));

  @override
  Future<Response> storeSession(Request request) => _storeAnswer(
    () async => _store.auth(
      await _jsonBody(request),
      address: state.addressOf(request),
    ),
  );

  @override
  Future<void> storeSubscribe(
    TomWebSocketConnection socket,
    Request request,
  ) async {
    final store = state.store;
    if (store == null) {
      await socket.close(4404, 'no store');
      return;
    }
    // The device signed in from its session token (`Authorization: Tsm`,
    // TomSecretsStoreAuthenticator); its refusals are answered before this.
    final session = tomSecretsRelayProofOf(tomSecretsRelayPrincipal());
    if (session is! TomSecretsStoreSession) {
      await socket.close(4401, 'no session');
      return;
    }
    await store.subscribe(socket, session, state.addressOf(request));
  }

  @override
  Future<Response> storeOps(Request request) => _storeAnswer(() async {
    final body = await _jsonBody(request);
    return switch (tomSecretsRelayProofOf(tomSecretsRelayPrincipal())) {
      final TomSecretsSignedAdminRequest signed => _store.op(
        null,
        body,
        signed: signed,
        address: state.addressOf(request),
      ),
      final TomSecretsStoreSession session => _store.op(
        session,
        body,
        address: state.addressOf(request),
      ),
      _ => throw _noCredential,
    };
  });

  /// The session of the current request (TomSecretsStoreAuthenticator).
  TomSecretsStoreSession _session() {
    final proof = tomSecretsRelayProofOf(tomSecretsRelayPrincipal());
    if (proof is TomSecretsStoreSession) return proof;
    throw _noCredential;
  }

  static const TomSecretsStoreError _noCredential = TomSecretsStoreError(
    401,
    'denied',
    'no session: ask for a challenge and authenticate',
    reason: 'session',
  );

  @override
  Future<Response> storePut(
    Request request,
    String client,
    String realm,
    String blob,
  ) => _storeAnswer(() async {
    final session = _session();
    final bytes = await _readBody(request, _store.config.maxBlobBytes);
    await _store.putBlob(
      session,
      client,
      realm,
      blob,
      bytes,
      address: state.addressOf(request),
    );
    return {'op': 'store.uploaded', 'blob': blob};
  });

  @override
  Future<Response> storeGet(
    Request request,
    String client,
    String realm,
    String blob,
  ) => _storeAnswer(() async {
    final session = _session();
    if (request.headers['if-none-match'] == '"$blob"') {
      // Why: a blob's name is its hash; the client holds this blob.
      await _store.getBlob(
        session,
        client,
        realm,
        blob,
        address: state.addressOf(request),
      );
      return Response(304);
    }
    final bytes = await _store.getBlob(
      session,
      client,
      realm,
      blob,
      address: state.addressOf(request),
    );
    return Response.ok(
      bytes,
      headers: {'content-type': 'application/octet-stream', 'etag': '"$blob"'},
    );
  });

  @override
  Future<Response> owner(Request request) => _storeAnswer(() async {
    final proof = tomSecretsRelayProofOf(tomSecretsRelayPrincipal());
    if (proof is! TomSecretsOwnerProof) throw _noCredential;
    return _store.ownerProven(proof);
  });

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
      throw TomRelayRefused(413, 'at most $limit bytes');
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
