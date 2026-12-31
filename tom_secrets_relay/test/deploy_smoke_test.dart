// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The smoke test of a deployed tsm server (the Compose kit, the
/// Helm chart in kind): run by `buildkit -p tom_secrets_build :pipeline ci -- :compose` and
/// `:helm` against the server they started, skipped otherwise.
///
/// - `TSM_SMOKE_URL`: where the server answers (plain HTTP on loopback);
/// - `TSM_SMOKE_KEYS`: a copy of its `store/keys` folder (the owner key
///   signs the owner's requests);
/// - `TSM_SMOKE_STORAGE`: the realm's storage kind (`local`, `object`).
///
/// The owner creates a client and invites it; a device redeems the
/// invitation, its first realm is created and the primary written; the
/// device reads it back and only the master password opens it; the owner
/// writes a backup. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

final Map<String, String> _env = Platform.environment;
final String? _url = _env['TSM_SMOKE_URL'];

void main() {
  test(
    'invite, realm, write, read and a backup on the deployed server',
    () async {
      final base = Uri.parse(_url!);
      final storage = _env['TSM_SMOKE_STORAGE'] ?? 'local';
      final http = HttpClient();
      addTearDown(() => http.close(force: true));

      Future<({int status, List<int> body})> send(
        String method,
        String path, {
        List<int>? body,
        Map<String, String> headers = const {},
      }) async {
        final request = await http.openUrl(method, base.resolve(path));
        headers.forEach(request.headers.set);
        if (body != null) request.add(body);
        final response = await request.close();
        final bytes = await response.fold<List<int>>(
          [],
          (a, b) => a..addAll(b),
        );
        return (status: response.statusCode, body: bytes);
      }

      final identity =
          jsonDecode(utf8.decode((await send('GET', '/v1/identity')).body))
              as Map;
      final server = identity['fingerprint']! as String;
      final owner = (await TomSecretsServerKeys.loadOwner(
        _env['TSM_SMOKE_KEYS']!,
      ))!;
      addTearDown(owner.dispose);

      Future<Map<String, Object?>> ownerRequest(
        Map<String, Object?> request,
      ) async {
        final env = await TomSecretsStoreService.signOwnerRequest(
          owner,
          server,
          request,
          now: DateTime.now().toUtc(),
        );
        final r = await send(
          'POST',
          '/v1/owner',
          body: utf8.encode(jsonEncode(env)),
        );
        return (jsonDecode(utf8.decode(r.body)) as Map).cast();
      }

      final client = 'smoke${DateTime.now().millisecondsSinceEpoch % 100000}';
      final created = await ownerRequest({
        'op': 'owner.client.create',
        'client': client,
        'name': 'Smoke Demo',
        'policy': {
          'maxRealms': 1,
          'storageKinds': [storage],
        },
      });
      expect(created['op'], 'owner.clientInfo', reason: '$created');
      final invitation = await ownerRequest({
        'op': 'owner.invite.create',
        'client': client,
      });
      expect(invitation['op'], 'owner.invitation', reason: '$invitation');

      final admission = await tomSecretsAdmitByInvitation(
        link: TomSecretsInvitationLink.parse(invitation['link']! as String),
        code: invitation['code']! as String,
        device: 'smoke-device',
        platform: 'linux',
        create: TomSecretsInvitationCreate(storage: storage),
        address: base.toString(),
        timeout: const Duration(seconds: 30),
      );
      expect(admission.client, client);
      const password = 'demo smoke password, not a secret';
      final realm = await tomSecretsWriteInvitedPrimary(
        admission,
        password: password,
      );
      expect(realm.version, greaterThan(0));

      final store = TomSecretsStoreClient(
        base,
        admission.server.identity,
        origin: Uri.parse(
          TomSecretsInvitationLink.parse(invitation['link']! as String).address,
        ),
      );
      final session = await store.open(
        client: client,
        realm: admission.realm,
        device: 'smoke-device',
        key: admission.keys.approver,
      );
      final blob = await send(
        'GET',
        '/v1/store/blobs/$client/${admission.realm}/${realm.blob}',
        headers: {'authorization': 'Tsm ${session.token}'},
      );
      expect(blob.status, 200);
      final file = await KdbxFormat().read(
        Uint8List.fromList(blob.body),
        Credentials(ProtectedValue.fromString(password)),
      );
      expect(
        (await tomSecretsRealmDeviceKeysOf(file))!.approver.keyId,
        admission.keys.approver.keyId,
      );

      final backup = await ownerRequest({'op': 'owner.backup.run'});
      expect(backup['op'], 'owner.backupInfo', reason: '$backup');
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: _url == null
        ? 'TSM_SMOKE_URL is not set (buildkit -p tom_secrets_build :pipeline ci -- :compose, :helm)'
        : null,
  );
}
