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
/// The credentials are resolved by the relay's `tom_core_server` request
/// authenticators before the handler, and each endpoint declares the role
/// it needs ([TomSecretsRelayRoles]): an instance token on a mailbox put, a
/// recipient's proof on a mailbox read (both `Authorization: Bearer`), a
/// device session (`Authorization: Tsm`) or a signed client-admin request
/// on the store, the owner's signatures on owner requests. The pairing,
/// link and tunnel WebSockets, a nameplate, a proof's challenge, the
/// identity and server keys and the store's challenge and sign-in are
/// public by design.
///
/// The interface only: `tom_secrets_relay`'s `TomSecretsRelayServer`
/// implements it.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// The roles the relay's authenticators give and its endpoints need.
abstract final class TomSecretsRelayRoles {
  /// A device with a store session.
  static const String device = 'tsm-device';

  /// A client admin: a signed client-admin request, or an admin's session.
  static const String clientAdmin = 'tsm-client-admin';

  /// The owner (owner-key signatures).
  static const String owner = 'tsm-owner';

  /// A sender with an instance token (or anyone, in open mode).
  static const String instance = 'tsm-instance';

  /// A mailbox's recipient (its proof).
  static const String recipient = 'tsm-recipient';
}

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
  @TomRoleAccess([TomSecretsRelayRoles.instance])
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
  @TomRoleAccess([TomSecretsRelayRoles.recipient])
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/mailbox/{recipient}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> list(Request request, String recipient);

  /// One item.
  @TomRoleAccess([TomSecretsRelayRoles.recipient])
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.octetStream,
  )
  Future<Response> fetch(Request request, String recipient, String itemId);

  /// Deletes one item.
  @TomRoleAccess([TomSecretsRelayRoles.recipient])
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
  @TomRoleAccess([
    TomSecretsRelayRoles.device,
    TomSecretsRelayRoles.clientAdmin,
  ])
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/store/ops',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> storeOps(Request request);

  /// **[D]** Uploads a blob of the session's realm.
  @TomRoleAccess([TomSecretsRelayRoles.device])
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
  @TomRoleAccess([TomSecretsRelayRoles.device])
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
  @TomRoleAccess([TomSecretsRelayRoles.owner])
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
