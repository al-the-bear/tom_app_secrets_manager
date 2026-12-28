// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's own endpoints under `/v1` (protocol.md 6.16 to
/// 6.21): the store, its owner and invitations. The relay's endpoints —
/// the pairing nameplates and channels, the approval links, the mailbox,
/// the tunnels — are `tom_core_relay`'s `TomRelayService`, served beside
/// these on the same server.
///
/// | Endpoint | Purpose |
/// | --- | --- |
/// | `GET /v1/identity` | the server's identity, owner and owner set |
/// | `GET /v1/store/challenge`, `POST /v1/store/session` | a device's sign-in |
/// | `POST /v1/store/ops` | the store's requests |
/// | `PUT` / `GET /v1/store/blobs/<client>/<realm>/<blob>` | a vault's blobs |
/// | `GET /v1/store/subscribe` | WebSocket: a device's subscription to its realm (protocol.md 6.17) |
/// | `POST /v1/owner` | the owner's requests |
/// | `POST /v1/keys` | the tenant key service: wrap, unwrap, version, status, rotate, import (protocol.md 6.33) |
/// | `POST /v1/confidential/challenge`, `POST /v1/confidential/release` | a confidential server's slot key released by the server (protocol.md 6.11) |
/// | `POST /v1/enroll`, `POST /v1/enroll/status` | a workload machine's enrollment request and its state (protocol.md 6.27) |
/// | `GET /v1/invite/<invitation>` | WebSocket: an invitation's redemption (protocol.md 6.19) |
/// | `GET /v1/server-key` | the identity key and the server link key's statement |
/// | `GET /v1/e2e` | WebSocket: one end-to-end stream to the server link key behind a third-party tunnel (protocol.md 6.22, R4) |
///
/// The credentials are resolved by the relay's `tom_core_server` request
/// authenticators before the handler, and each endpoint declares the role
/// it needs ([TomSecretsRelayRoles]): a device session (`Authorization:
/// Tsm`) or a signed client-admin request on the store, the owner's
/// signatures on owner requests. The identity and server keys, the store's
/// challenge and sign-in and the invitation's WebSocket are public by
/// design; so is the end-to-end stream, whose device authenticates inside
/// it as on any other path.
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
}

/// The relay's API.
@tomReflector
@TomService(version: 1)
abstract class TomSecretsRelayService {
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

  /// **[D]** A workload machine's enrollment request (`enroll.request`,
  /// protocol.md 6.27): public, the request signed by the key it names.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/enroll',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> enroll(Request request);

  /// **[D]** A request of the tenant key service (protocol.md 6.33):
  /// public at this level, the principal proved by its workload identity
  /// (`Authorization: Bearer <OIDC token>` or `TSM-AWS <proof>`) against the
  /// tenant's trusts.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/keys',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> keys(Request request);

  /// **[D]** A single-use challenge for a confidential server's release
  /// request (protocol.md 6.11): public, the release's evidence is what
  /// authorizes it.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/confidential/challenge',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> confidentialChallenge(Request request);

  /// **[D]** A confidential server's release request (protocol.md 6.11):
  /// public, its evidence checked against the expectation its client's
  /// admins escrowed; answered with the slot key sealed to the guest's
  /// one-time key.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/confidential/release',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> confidentialRelease(Request request);

  /// **[D]** Where an enrollment request stands (`enroll.status`).
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/enroll/status',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> enrollStatus(Request request);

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

  /// **[D]** A device's subscription to its realm (protocol.md 6.17): the
  /// server pushes new heads of the vaults it may read, new device lists,
  /// its revocation (the connection then closed), alerts and, to a client
  /// admin, the realm's audit; a keepalive `ping` every interval.
  @TomRoleAccess([TomSecretsRelayRoles.device])
  @TomWebSocketEndpoint(uri: '/store/subscribe')
  Future<void> storeSubscribe(TomWebSocketConnection socket, Request request);

  /// **[D]** An invitation's redemption (protocol.md 6.19).
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/invite/{invitation}')
  Future<void> invite(
    TomWebSocketConnection socket,
    Request request,
    String invitation,
  );

  /// **[D]** R4 (protocol.md 6.22): one end-to-end stream to the server
  /// link key, for a device behind a third-party tunnel that terminates
  /// TLS; its plaintext is the store API on this server.
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/e2e')
  Future<void> e2e(TomWebSocketConnection socket, Request request);
}
