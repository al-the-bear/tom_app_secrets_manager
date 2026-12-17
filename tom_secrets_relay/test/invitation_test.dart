// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Invitations end to end (protocol.md 6.19): the owner invites a
/// client, the device redeems the link with the code over the real
/// WebSocket (`tom_secrets_core`'s side against this server's), is
/// admitted as the client's first admin and writes the first realm's
/// primary. Wrong codes, the burn, expiry, revocation, a used link, a link
/// naming another server, what the server keeps, and the isolation between
/// clients.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show
        TomSecretsInvitationHandover,
        tomSecretsInvitationWrongCode,
        tomSecretsInvitedRealmsFile,
        tomSecretsRunInvitationMode;

import 'relay_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
  publicUrl: 'https://tsm.example.org',
);

void main() {
  late RelayHarness relay;
  late String server;
  late TomSecretsCompositeKey owner;
  late DateTime now;

  String address() => 'http://127.0.0.1:${relay.port}';

  Future<Map<String, Object?>> ownerRequest(
    Map<String, Object?> request,
  ) async {
    final env = await TomSecretsStoreService.signOwnerRequest(
      owner,
      server,
      request,
      now: now,
    );
    final r = await relay.send(
      'POST',
      '/v1/owner',
      body: utf8.encode(jsonEncode(env)),
    );
    return (RelayHarness.json(r.body)! as Map).cast<String, Object?>();
  }

  Future<Map<String, Object?>> invite(
    String client, {
    Map<String, Object?> extra = const {},
  }) => ownerRequest({'op': 'owner.invite.create', 'client': client, ...extra});

  Future<Map<String, Object?>> invitation(String id) async {
    final list = await ownerRequest({'op': 'owner.invites'});
    return (list['invitations']! as List)
        .cast<Map<String, Object?>>()
        .firstWhere((i) => i['invitation'] == id);
  }

  Future<TomSecretsInvitationAdmission> admit(
    Map<String, Object?> created, {
    String? code,
    String device = 'mbp',
    TomSecretsInvitationCreate? create = const TomSecretsInvitationCreate(),
  }) => tomSecretsAdmitByInvitation(
    link: TomSecretsInvitationLink.parse(created['link']! as String),
    code: code ?? created['code']! as String,
    device: device,
    platform: 'macos',
    create: create,
    address: address(),
    timeout: const Duration(seconds: 10),
  );

  setUp(() async {
    now = DateTime.now().toUtc();
    relay = await RelayHarness.start(_relay, clock: () => now);
    final identity =
        (RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
                as Map)
            .cast<String, Object?>();
    server = identity['fingerprint']! as String;
    owner = (await TomSecretsServerKeys.loadOwner(
      p.join(relay.storage.path, 'store', 'keys'),
    ))!;
    for (final c in const ['acme', 'globex']) {
      final created = await ownerRequest({
        'op': 'owner.client.create',
        'client': c,
        'name': c.toUpperCase(),
        'policy': {
          'maxRealms': 2,
          'storageKinds': ['local'],
        },
      });
      expect(created['op'], 'owner.clientInfo', reason: '$created');
    }
  });

  tearDown(() async {
    owner.dispose();
    await relay.stop();
  });

  test('the right link and code admit the device and create the first '
      'realm, whose primary the device writes', () async {
    final created = await invite('acme', extra: {'note': 'Alice'});
    expect(created['op'], 'owner.invitation', reason: '$created');
    final link = TomSecretsInvitationLink.parse(created['link']! as String);
    expect(link.address, 'https://tsm.example.org');
    expect(link.fingerprint, server);
    expect(created['words'], isA<String>());
    final admission = await admit(created);
    expect(admission.client, 'acme');
    expect(admission.realm, 'main');
    expect(admission.enrolled['clientName'], 'ACME');
    final admins = (admission.enrolled['admins']! as Map)['admins']! as List;
    expect(
      (admins.single as Map)['approverKeyId'],
      admission.keys.approver.keyId,
    );

    final realm = await tomSecretsWriteInvitedPrimary(
      admission,
      password: 'correct horse battery staple',
    );
    expect(realm.locator, 'tsm:https://tsm.example.org/acme/main/primary.kdbx');
    expect(realm.version, greaterThan(0));

    // The primary is there, the device listed, and only the master password
    // opens it, with the device's realm keys inside.
    final store = TomSecretsStoreClient(
      Uri.parse(address()),
      admission.server.identity,
      origin: Uri.parse('https://tsm.example.org'),
    );
    final session = await store.open(
      client: 'acme',
      realm: 'main',
      device: 'mbp',
      key: admission.keys.approver,
    );
    final blob = await relay.send(
      'GET',
      '/v1/store/blobs/acme/main/${realm.blob}',
      headers: {'authorization': 'Tsm ${session.token}'},
    );
    expect(blob.status, 200);
    final file = await KdbxFormat().read(
      Uint8List.fromList(blob.body),
      Credentials(ProtectedValue.fromString('correct horse battery staple')),
    );
    final kept = await tomSecretsRealmDeviceKeysOf(file);
    expect(kept!.approver.keyId, admission.keys.approver.keyId);
    final devices = await relay.send(
      'POST',
      '/v1/store/ops',
      body: utf8.encode(
        jsonEncode({'op': 'store.devices', 'client': 'acme', 'realm': 'main'}),
      ),
      headers: {'authorization': 'Tsm ${session.token}'},
    );
    final lists = (RelayHarness.json(devices.body)! as Map)['lists']! as List;
    expect(
      ((lists.single as Map)['devices'] as List).single,
      containsPair('approverKeyId', admission.keys.approver.keyId),
    );

    // Used: the owner sees by whom, and the link opens nothing any more.
    final info = await invitation(created['invitation']! as String);
    expect(info['state'], 'used');
    expect(info['note'], 'Alice');
    final redeemed = (info['redeemed']! as Map).cast<String, Object?>();
    expect(redeemed['device'], 'mbp');
    expect(redeemed['keyId'], admission.keys.approver.keyId);
    expect(redeemed['realm'], 'main');
    await expectLater(
      admit(created),
      throwsA(
        isA<TomSecretsInvitationException>().having(
          (e) => e.reason,
          'reason',
          'used',
        ),
      ),
    );
    final audit = await relay.app.state.store!.audit.query(
      target: TomSecretsAuditTargets.invitation,
    );
    expect(audit.map((r) => r['event']), contains('invitation_used'));
  });

  test('a wrong code fails without naming the part; the fifth burns the '
      'invitation', () async {
    final created = await invite('acme');
    final right = created['code']! as String;
    final wrong = right.endsWith('0')
        ? '${right.substring(0, right.length - 1)}1'
        : '${right.substring(0, right.length - 1)}0';
    for (var i = 1; i <= tomSecretsInvitationTries; i++) {
      try {
        await admit(created, code: wrong);
        fail('a wrong code was taken');
      } on TomSecretsInvitationException catch (e) {
        expect(e.failure, TomSecretsInvitationFailure.wrongCode);
        expect(e.left, tomSecretsInvitationTries - i);
        expect(e.message, contains('the link or the code'));
      }
    }
    final info = await invitation(created['invitation']! as String);
    expect(info['state'], 'burnt');
    expect(info['failures'], tomSecretsInvitationTries);
    await expectLater(
      admit(created),
      throwsA(
        isA<TomSecretsInvitationException>().having(
          (e) => e.reason,
          'reason',
          'burnt',
        ),
      ),
    );
    final acme =
        (await ownerRequest({'op': 'owner.clients'}))['clients']! as List;
    expect(
      acme.cast<Map>().firstWhere((c) => c['client'] == 'acme')['realms'],
      isEmpty,
    );
  });

  test('an expired or revoked invitation is refused', () async {
    final expiring = await invite('acme', extra: {'expiresDays': 1});
    now = now.add(const Duration(days: 2));
    await expectLater(
      admit(expiring),
      throwsA(
        isA<TomSecretsInvitationException>().having(
          (e) => e.reason,
          'reason',
          'expired',
        ),
      ),
    );
    final revoked = await invite('globex');
    expect(
      (await ownerRequest({
        'op': 'owner.invite.revoke',
        'invitation': revoked['invitation'],
      }))['op'],
      'ok',
    );
    await expectLater(
      admit(revoked),
      throwsA(
        isA<TomSecretsInvitationException>().having(
          (e) => e.reason,
          'reason',
          'revoked',
        ),
      ),
    );
  });

  test('a link whose fingerprint is not the server\'s is refused before '
      'the handshake', () async {
    final created = await invite('acme');
    final link = TomSecretsInvitationLink.parse(created['link']! as String);
    final other = TomSecretsInvitationLink(
      via: link.via,
      address: link.address,
      invitation: link.invitation,
      fingerprint: '0' * 64,
      secret: link.secret,
    );
    await expectLater(
      tomSecretsAdmitByInvitation(
        link: other,
        code: created['code']! as String,
        device: 'mbp',
        platform: 'macos',
        address: address(),
      ),
      throwsA(
        isA<TomSecretsInvitationException>().having(
          (e) => e.reason,
          'reason',
          'service_impostor',
        ),
      ),
    );
    final info = await invitation(created['invitation']! as String);
    expect(info['state'], 'open');
    expect(info['failures'], 0);
  });

  test('the server keeps neither the link secret nor the code', () async {
    final created = await invite('acme');
    final link = TomSecretsInvitationLink.parse(created['link']! as String);
    final code = created['code']! as String;
    final forms = [
      link.secret,
      base64.encode(link.secretBytes),
      code,
      code.replaceAll('-', ''),
      link.text,
    ];
    for (final f in Directory(
      p.join(relay.storage.path, 'store'),
    ).listSync(recursive: true).whereType<File>()) {
      final text = latin1.decode(f.readAsBytesSync());
      for (final form in forms) {
        expect(text, isNot(contains(form)), reason: '${f.path} holds $form');
      }
    }
    // w is sealed too.
    final normal = tomSecretsInvitationNormalCode(code)!;
    final w = tomSecretsInvitationW(link.secretBytes, normal).toRadixString(16);
    for (final f in Directory(
      p.join(relay.storage.path, 'store'),
    ).listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(encoding: latin1), isNot(contains(w)));
    }
  });

  test('one invitation for a client\'s first device; another only on '
      'purpose', () async {
    final first = await invite('acme');
    expect(first['op'], 'owner.invitation');
    final again = await invite('acme');
    expect(again['op'], 'error');
    expect((again['details']! as Map)['reason'], 'exists');
    final onPurpose = await invite('acme', extra: {'again': true});
    expect(onPurpose['op'], 'owner.invitation', reason: '$onPurpose');
  });

  test('a second client\'s invitation does not reach the first client\'s '
      'realms', () async {
    final acme = await admit(await invite('acme'));
    final globex = await admit(
      await invite('globex'),
      device: 'laptop',
      create: const TomSecretsInvitationCreate(realm: 'main'),
    );
    expect(globex.client, 'globex');
    expect(globex.realm, 'main');
    final store = TomSecretsStoreClient(
      Uri.parse(address()),
      acme.server.identity,
      origin: Uri.parse('https://tsm.example.org'),
    );
    await expectLater(
      store.open(
        client: 'acme',
        realm: 'main',
        device: 'laptop',
        key: globex.keys.approver,
      ),
      throwsA(isA<TomSecretsStoreClientException>()),
    );
    final clients =
        (await ownerRequest({'op': 'owner.clients'}))['clients']! as List;
    final acmeInfo = clients.cast<Map>().firstWhere(
      (c) => c['client'] == 'acme',
    );
    expect(acmeInfo['realms'], ['main']);
    expect(acme.enrolled['admins'], isNot(globex.enrolled['admins']));
  });

  test('the service\'s invitation mode (tsm invite) redeems with a wrong '
      'code first and records the realm', () async {
    final created = await invite('acme');
    final data = await Directory.systemTemp.createTemp('tsm_invite_data');
    final right = created['code']! as String;
    final wrong = right.endsWith('0')
        ? '${right.substring(0, right.length - 1)}1'
        : '${right.substring(0, right.length - 1)}0';
    final answers = <Map<String, Object?>>[];
    try {
      final code = await tomSecretsRunInvitationMode(
        TomSecretsInvitationHandover(
          dataDirectory: data.path,
          link: created['link']! as String,
          device: 'laptop',
          platform: 'linux',
          address: address(),
          create: const {'storage': 'local', 'realm': 'home'},
        ),
        lines: StreamIterator(
          Stream.fromIterable([
            jsonEncode({'code': wrong}),
            jsonEncode({'code': right}),
            jsonEncode({'password': 'demo realm password'}),
          ]),
        ),
        answer: answers.add,
      );
      expect(code, 0, reason: '$answers');
      expect(answers.map((a) => a['status']), [
        'server',
        'error',
        'enrolled',
        'created',
      ]);
      expect(answers[0]['fingerprint'], server);
      expect(answers[1]['code'], tomSecretsInvitationWrongCode);
      expect(answers[1]['left'], tomSecretsInvitationTries - 1);
      expect(answers[2]['realm'], 'home');
      expect(
        answers[3]['locator'],
        'tsm:https://tsm.example.org/acme/home/primary.kdbx',
      );
      final record =
          jsonDecode(
                File(
                  '${data.path}/$tomSecretsInvitedRealmsFile',
                ).readAsStringSync(),
              )
              as Map;
      final realm = (record['realms'] as List).single as Map;
      expect(realm['client'], 'acme');
      expect(realm['fingerprint'], server);
      expect(jsonEncode(record), isNot(contains('Seed')));
      expect(jsonEncode(record), isNot(contains(right)));
    } finally {
      await data.delete(recursive: true);
    }
  });

  test(
    'the owner\'s command line creates, lists and revokes invitations',
    () async {
      final configuration = TomSecretsRelayServerConfiguration(['port=0'])
        ..port = relay.port
        ..host = '127.0.0.1'
        ..relaySettings = _relay.withStorage(relay.storage.path);
      final out = StringBuffer();
      final err = StringBuffer();
      expect(
        await tomSecretsOwnerCommand(
          [
            'invitations',
            'create',
            '--client',
            'acme',
            '--expires',
            '3d',
            '--words',
            '--note',
            'first device',
          ],
          configuration,
          out: out,
          err: err,
        ),
        0,
        reason: '$err$out',
      );
      final text = '$out';
      expect(text, contains('tsm-invite:https://tsm.example.org/'));
      expect(text, contains('ANOTHER channel'));
      final id = RegExp(
        r'Invitation ([a-z2-7]{16})',
      ).firstMatch(text)!.group(1)!;
      final code = RegExp(
        r'^   ([a-z]+-[a-z]+-[a-z]+-[a-z]+)$',
        multiLine: true,
      ).firstMatch(text)!.group(1)!;
      expect(tomSecretsInvitationNormalCode(code), code);
      out.clear();
      expect(
        await tomSecretsOwnerCommand(
          ['invitations', 'list'],
          configuration,
          out: out,
          err: err,
        ),
        0,
      );
      expect('$out', contains('$id  acme  open until'));
      expect('$out', contains('"first device"'));
      out.clear();
      expect(
        await tomSecretsOwnerCommand(
          ['invitations', 'revoke', id],
          configuration,
          out: out,
          err: err,
        ),
        0,
      );
      expect((await invitation(id))['state'], 'revoked');
      // The audit trail tells it, through the owner's command line.
      out.clear();
      expect(
        await tomSecretsOwnerCommand(
          ['audit', 'list', '--target', 'invitation', '--client', 'acme'],
          configuration,
          out: out,
          err: err,
        ),
        0,
        reason: '$err',
      );
      expect('$out', contains('invitation $id  invitation_revoked'));
      expect('$out', contains('invitation $id  invitation_created'));
    },
  );
}
