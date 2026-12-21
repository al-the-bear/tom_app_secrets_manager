// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's and the store's credentials as `tom_core_server` request
/// authenticators (`TomRequestAuthenticators`): each resolves the principal
/// (and, for a store client, its tenant) before the handler, so the
/// endpoints declare the roles they need (`@TomRoleAccess`, in
/// `tom_secrets_relay_api`), and refuses a credential that is its but does
/// not hold with the protocol's own error answer (protocol.md 6.17, 6.18;
/// the relay's `{"error": ...}`), byte for byte as the handlers answered it.
///
/// | Credential | Requests | Principal | Roles |
/// | --- | --- | --- | --- |
/// | `Authorization: Tsm <session token>` | `/v1/store/ops`, `/v1/store/blobs/...` | `<device>/<keyId>`, tenant its client | `tsm-device` (and `tsm-client-admin` for an admin's session) |
/// | a signed `store.signed` body | `POST /v1/store/ops` | `<device>/<keyId>`, tenant its client | `tsm-client-admin` |
/// | a signed `owner.request` / `owner.cosign` body | `POST /v1/owner` | `owner:<fingerprints>` | `tsm-owner` |
/// | `Authorization: Bearer <instance token>` | `PUT /v1/mailbox/...` | `instance:<name>` (open mode without a token: `address:<address>`) | `tsm-instance` |
/// | `Authorization: Bearer <recipient proof>` | `GET`, `DELETE /v1/mailbox/<recipient>...` | `recipient:<recipient>` | `tsm-recipient` |
///
/// What a credential proved (the session, the verified request) is kept
/// with the principal for the handler ([tomSecretsRelayProofOf]).
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_relay/tom_core_relay.dart' show TomRelayRoles;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import 'config.dart';
import 'relay_proofs.dart' show tomSecretsRelayIsRecipient;
import 'relay_state.dart';
import 'store/store_database.dart' show tomSecretsTenantIdOf;
import 'store/store_service.dart';

final Expando<Object> _proofs = Expando('tsm credential');

/// What [principal]'s credential proved: a [TomSecretsStoreSession], a
/// [TomSecretsSignedAdminRequest] or a [TomSecretsOwnerProof]; null for
/// another principal or none.
Object? tomSecretsRelayProofOf(TomPrincipal? principal) =>
    principal == null ? null : _proofs[principal];

/// The principal of the current request (resolved by the authenticators).
TomPrincipal? tomSecretsRelayPrincipal() => getFromCurrentZone<TomPrincipal>();

TomRequestAuthenticated _authenticated(
  String user,
  List<String> roles, {
  String? client,
  Object? proof,
}) {
  final principal = TomPrincipal(
    authenticated: true,
    user: TomUser(id: user, username: user),
    aci: TomAccessControlInformation(roles: roles),
  );
  if (client != null) principal.tenant = tomSecretsTenantIdOf(client);
  if (proof != null) _proofs[principal] = proof;
  return TomRequestAuthenticated(principal);
}

/// A refusal answered with the store's error object (protocol.md 6.17).
TomRequestAuthenticationRefused _storeRefusal(TomSecretsStoreError e) =>
    TomRequestAuthenticationRefused(
      status: e.status,
      errorKey: e.kind,
      message: e.message,
      body: e.toJson(),
      headers: _json,
    );

/// A refusal answered with the relay's `{"error": message}`.
TomRequestAuthenticationRefused _relayRefusal(int status, String message) =>
    TomRequestAuthenticationRefused(
      status: status,
      errorKey: 'relay',
      message: message,
      body: {'error': message},
      headers: _json,
    );

/// The relay's and the store's own content type, as their handlers answer.
const Map<String, String> _json = {'content-type': 'application/json'};

const TomSecretsStoreError _noStore = TomSecretsStoreError(
  404,
  'unsupported',
  'this server keeps no vaults (store.enabled is false)',
  reason: 'store',
);

/// The request's JSON object body, or the store's `malformed` refusal.
Future<Object> _jsonOf(TomRequestBody body) async {
  try {
    final json = jsonDecode(await body.text());
    if (json is Map) return json.cast<String, Object?>();
  } on Object {
    // Answered below.
  }
  return const TomSecretsStoreError(
    400,
    'malformed',
    'the body is no JSON object',
    reason: 'frame',
  );
}

/// The store's device sessions and signed client-admin requests.
final class TomSecretsStoreAuthenticator extends TomRequestAuthenticator {
  /// The authenticator of [state]'s store.
  const TomSecretsStoreAuthenticator(this.state);

  /// The running relay.
  final TomSecretsRelayState state;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'tsm';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final path = request.requestedUri.path;
    final ops = path == '/v1/store/ops';
    if (!ops &&
        path != '/v1/store/subscribe' &&
        !path.startsWith('/v1/store/blobs/')) {
      return null;
    }
    final store = state.store;
    if (store == null) return _storeRefusal(_noStore);
    try {
      if (ops && request.method == 'POST') {
        final json = await _jsonOf(body);
        if (json is TomSecretsStoreError) return _storeRefusal(json);
        final envelope = json as Map<String, Object?>;
        if (envelope['op'] == 'store.signed') {
          final signed = await store.authenticateSigned(envelope);
          return _authenticated(
            '${signed.device}/${signed.keyId}',
            const [TomSecretsRelayRoles.clientAdmin],
            client: signed.client,
            proof: signed,
          );
        }
      }
      final session = await store.session(
        _sessionToken(request),
        address: state.addressOf(request),
        op: ops
            ? null
            : path == '/v1/store/subscribe'
            ? 'store.subscribe'
            : request.method == 'PUT'
            ? 'store.put'
            : 'store.get',
      );
      return _authenticated(
        '${session.device}/${session.keyId}',
        [
          TomSecretsRelayRoles.device,
          if (session.admin) TomSecretsRelayRoles.clientAdmin,
        ],
        client: session.client,
        proof: session,
      );
    } on TomSecretsStoreError catch (e) {
      return _storeRefusal(e);
    }
  }

  static String? _sessionToken(Request request) {
    final h = request.headers['authorization'];
    return h == null
        ? null
        : RegExp(r'^\s*Tsm\s+(\S+)\s*$').firstMatch(h)?.group(1);
  }
}

/// The owner's signed requests and cosignatures (K3's threshold stays the
/// store's proposals).
final class TomSecretsOwnerAuthenticator extends TomRequestAuthenticator {
  /// The authenticator of [state]'s store.
  const TomSecretsOwnerAuthenticator(this.state);

  /// The running relay.
  final TomSecretsRelayState state;

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    if (request.requestedUri.path != '/v1/owner') return null;
    final store = state.store;
    if (store == null) return _storeRefusal(_noStore);
    final json = await _jsonOf(body);
    if (json is TomSecretsStoreError) return _storeRefusal(json);
    try {
      final proof = await store.authenticateOwner(
        json as Map<String, Object?>,
        loopback: state.isLoopback(request),
      );
      return _authenticated('owner:${proof.signers.keys.join(',')}', const [
        TomSecretsRelayRoles.owner,
      ], proof: proof);
    } on TomSecretsStoreError catch (e) {
      return _storeRefusal(e);
    }
  }
}

/// The relay's instance tokens on mailbox puts.
final class TomSecretsInstanceTokenAuthenticator
    extends TomRequestAuthenticator {
  /// The authenticator of [state]'s instance tokens.
  const TomSecretsInstanceTokenAuthenticator(this.state);

  /// The running relay.
  final TomSecretsRelayState state;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'bearer';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    if (request.method != 'PUT' ||
        !request.requestedUri.path.startsWith('/v1/mailbox/')) {
      return null;
    }
    final token = state.tokenOf(request);
    if (token != null) {
      return _authenticated('instance:$token', const [TomRelayRoles.instance]);
    }
    if (state.config.mode == TomSecretsRelayMode.open) {
      return _authenticated('address:${state.addressOf(request)}', const [
        TomRelayRoles.instance,
      ]);
    }
    return _relayRefusal(
      401,
      'this relay accepts mailbox items only from holders of an '
      'instance token: add the token to the relay in the app\'s relay '
      'settings (the operator sets the tokens under relay.tokens, or '
      'relay.mode: open)',
    );
  }

  /// The instance token's name of [principal], or null (open mode).
  static String? tokenOf(TomPrincipal? principal) {
    final user = principal?.username ?? '';
    return user.startsWith('instance:') ? user.substring(9) : null;
  }
}

/// A recipient's proof on mailbox reads (a token good for one request).
final class TomSecretsRecipientProofAuthenticator
    extends TomRequestAuthenticator {
  /// The authenticator of [state]'s proofs.
  const TomSecretsRecipientProofAuthenticator(this.state);

  /// The running relay.
  final TomSecretsRelayState state;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'bearer';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    if (request.method != 'GET' && request.method != 'DELETE') return null;
    final segments = request.requestedUri.pathSegments;
    if (segments.length < 3 ||
        segments.length > 4 ||
        segments[0] != 'v1' ||
        segments[1] != 'mailbox') {
      return null;
    }
    final recipient = segments[2];
    if (!tomSecretsRelayIsRecipient(recipient)) {
      return _relayRefusal(400, 'not a recipient id');
    }
    if (!state.proofs.verify(
      recipient,
      TomSecretsRelayState.bearerOf(request),
    )) {
      return _relayRefusal(
        401,
        'the mailbox needs the recipient\'s proof: POST '
        '/v1/mailbox/<recipient>/challenge, then the decrypted token as '
        'Authorization: Bearer (a token is good for one request)',
      );
    }
    return _authenticated('recipient:$recipient', const [
      TomRelayRoles.recipient,
    ]);
  }

  /// The recipient [principal] proved, or null.
  static String? recipientOf(TomPrincipal? principal) {
    final user = principal?.username ?? '';
    return user.startsWith('recipient:') ? user.substring(10) : null;
  }
}

/// The relay's authenticators, in the order the server asks them.
List<TomRequestAuthenticator> tomSecretsRelayAuthenticators(
  TomSecretsRelayState state,
) => [
  TomSecretsStoreAuthenticator(state),
  TomSecretsOwnerAuthenticator(state),
  TomSecretsInstanceTokenAuthenticator(state),
  TomSecretsRecipientProofAuthenticator(state),
];
