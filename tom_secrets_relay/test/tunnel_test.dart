// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** R3 and R5 end to end (protocol.md 6.22, 6.23): a tsm server
/// with no inbound path keeps a tunnel to a relay (a second relay in the
/// test); a device redeems an invitation and writes its realm through the
/// relay, end to end to the server link key; a relay that changes a byte
/// breaks the stream; the tunnel comes back after the relay restarts; a
/// server not connected is reported. Offline admission: the round trip,
/// a wrong code counted, a replayed or expired request refused.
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
    show TomSecretsInvitationHandover, tomSecretsRunInvitationMode;

import 'relay_harness.dart';

const _limits = (
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

void main() {
  late RelayHarness relay; // the relay carrying the tunnel
  late RelayHarness server; // the tsm server behind it
  late Directory relayStorage;
  late int relayPort;
  late String fingerprint;
  late TomSecretsCompositeKey owner;
  late DateTime now;

  Future<RelayHarness> startRelay() => RelayHarness.start(
    TomSecretsRelayConfig(
      mode: TomSecretsRelayMode.token,
      tokens: const {'office': 'demo-instance-token'},
      requestsPerSecond: _limits.requestsPerSecond,
      requestsPerMinute: _limits.requestsPerMinute,
      requestsPerDay: _limits.requestsPerDay,
    ),
    storage: relayStorage,
    port: relayPort,
    store: const TomSecretsStoreConfig(enabled: false),
  );

  Future<void> registered() async {
    for (var i = 0; i < 100; i++) {
      if (relay.app.state.tunnels.registered(fingerprint)) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('the server did not register its tunnel');
  }

  Future<Map<String, Object?>> ownerRequest(
    Map<String, Object?> request,
  ) async {
    final env = await TomSecretsStoreService.signOwnerRequest(
      owner,
      fingerprint,
      request,
      now: now,
    );
    final r = await server.send(
      'POST',
      '/v1/owner',
      body: utf8.encode(jsonEncode(env)),
    );
    return (RelayHarness.json(r.body)! as Map).cast<String, Object?>();
  }

  setUp(() async {
    now = DateTime.now().toUtc();
    relayStorage = await Directory.systemTemp.createTemp('tsm_tunnel_relay');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    relayPort = probe.port;
    await probe.close();
    relay = await startRelay();
    server = await RelayHarness.start(
      const TomSecretsRelayConfig(
        mode: TomSecretsRelayMode.open,
        requestsPerSecond: 1000,
        requestsPerMinute: 100000,
        requestsPerDay: 1000000,
      ),
      clock: () => now,
      store: TomSecretsStoreConfig(
        enabled: true,
        tunnelRelay: 'tsm:http://127.0.0.1:$relayPort',
        tunnelToken: 'demo-instance-token',
        tunnelMaxBackoff: const Duration(seconds: 1),
      ),
    );
    final identity =
        (RelayHarness.json((await server.send('GET', '/v1/identity')).body)!
                as Map)
            .cast<String, Object?>();
    fingerprint = identity['fingerprint']! as String;
    owner = (await TomSecretsServerKeys.loadOwner(
      p.join(server.storage.path, 'store', 'keys'),
    ))!;
    await ownerRequest({
      'op': 'owner.client.create',
      'client': 'acme',
      'name': 'Acme',
      'policy': {
        'maxRealms': 2,
        'storageKinds': ['local'],
      },
    });
    await registered();
  });

  tearDown(() async {
    owner.dispose();
    await server.stop();
    await relay.stop();
    if (relayStorage.existsSync()) await relayStorage.delete(recursive: true);
  });

  String relayAddress() => 'http://127.0.0.1:$relayPort';

  Future<Map<String, Object?>> inviteThroughTunnel() async {
    final created = await ownerRequest({
      'op': 'owner.invite.create',
      'client': 'acme',
      'via': 'tunnel',
      'relay': 'tsm:https://relay.example.org',
    });
    expect(created['op'], 'owner.invitation', reason: '$created');
    return created;
  }

  test('a device redeems and writes its realm through the relay, end to '
      'end to the server link key', () async {
    final created = await inviteThroughTunnel();
    final link = TomSecretsInvitationLink.parse(created['link']! as String);
    expect(link.via, TomSecretsInvitationVia.tunnel);
    expect(link.address, 'https://relay.example.org');
    final admission = await tomSecretsAdmitByInvitation(
      link: link,
      code: created['code']! as String,
      device: 'phone',
      platform: 'android',
      create: const TomSecretsInvitationCreate(),
      address: relayAddress(),
    );
    try {
      expect(admission.client, 'acme');
      expect(
        admission.server.publicAddress.toString(),
        'tunnel+${relayAddress()}/$fingerprint',
      );
      final realm = await tomSecretsWriteInvitedPrimary(
        admission,
        password: 'demo realm password',
      );
      expect(
        realm.locator,
        'tsm:tunnel+${relayAddress()}/$fingerprint/acme/main/primary.kdbx',
      );
      // The primary is on the server behind the tunnel.
      final realms = await ownerRequest({'op': 'owner.realms'});
      expect(((realms['realms']! as List).single as Map)['vaults'], 1);
    } finally {
      await admission.server.close();
    }
  });

  test('a relay that changes a byte breaks the stream', () async {
    // A relay in the middle flipping one bit of the device's first message.
    final middle = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    middle.listen((request) async {
      final device = await WebSocketTransformer.upgrade(request);
      final upstream = await WebSocket.connect(
        'ws://127.0.0.1:$relayPort${request.uri.path}',
      );
      var first = true;
      upstream.listen(device.add, onDone: () => device.close());
      device.listen((m) {
        if (m is List<int> && first) {
          first = false;
          final c = Uint8List.fromList(m);
          c[c.length - 1] ^= 1;
          upstream.add(c);
        } else {
          upstream.add(m);
        }
      }, onDone: () => upstream.close());
    });
    try {
      final proxy = await TomSecretsTunnelProxy.open(
        relay: 'http://127.0.0.1:${middle.port}',
        server: fingerprint,
        timeout: const Duration(seconds: 5),
      );
      await expectLater(
        TomSecretsStoreClient.getJson(
          proxy.address.replace(path: '/v1/identity'),
        ),
        throwsA(anything),
      );
      await proxy.close();
      // Without the change the same path answers.
      final direct = await TomSecretsTunnelProxy.open(
        relay: relayAddress(),
        server: fingerprint,
      );
      final json = await TomSecretsStoreClient.getJson(
        direct.address.replace(path: '/v1/identity'),
      );
      expect(json['fingerprint'], fingerprint);
      await direct.close();
    } finally {
      await middle.close(force: true);
    }
  });

  test('the tunnel comes back after the relay restarts; a server not '
      'connected is reported', () async {
    await relay.stop(keepStorage: true);
    relay = await startRelay();
    await registered();
    final proxy = await TomSecretsTunnelProxy.open(
      relay: relayAddress(),
      server: fingerprint,
    );
    final json = await TomSecretsStoreClient.getJson(
      proxy.address.replace(path: '/v1/identity'),
    );
    expect(json['fingerprint'], fingerprint);
    await proxy.close();
    await expectLater(
      TomSecretsTunnelProxy.open(relay: relayAddress(), server: 'a' * 64),
      throwsA(
        isA<TomSecretsTunnelUnavailable>().having(
          (e) => e.message,
          'message',
          contains('not connected'),
        ),
      ),
    );
  });

  test('a server registers only with an instance token', () async {
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:$relayPort/v1/tunnel/$fingerprint/serve',
    ).then<Object?>((s) => s, onError: (Object e) => e);
    expect(socket, isA<WebSocketException>());
  });

  group('offline admission', () {
    late Directory data;
    setUp(() async {
      data = await Directory.systemTemp.createTemp('tsm_offline_device');
    });
    tearDown(() => data.delete(recursive: true));

    Future<(Map<String, Object?>, TomSecretsInvitationFile)> invitation({
      int days = 7,
    }) async {
      final created = await ownerRequest({
        'op': 'owner.invite.create',
        'client': 'acme',
        'via': 'tunnel',
        'relay': 'tsm:https://relay.example.org',
        'expiresDays': days,
        'again': true,
      });
      final file = await TomSecretsInvitationFile.parse(
        jsonEncode({
          'format': 'tsm-invite',
          'version': 1,
          'link': created['link'],
          'serverKey': created['serverKey'],
          'identity': created['identity'],
        }),
      );
      return (created, file);
    }

    Future<Map<String, Object?>> import(String text) =>
        ownerRequest({'op': 'owner.admission.import', 'file': text});

    test('the round trip with the right code', () async {
      final (created, file) = await invitation();
      final request = await tomSecretsWriteAdmissionRequest(
        invitation: file,
        code: created['code']! as String,
        device: 'office-pc',
        platform: 'windows',
        create: const TomSecretsInvitationCreate(),
        dataDirectory: data.path,
      );
      final answer = await import(request.text);
      expect(answer['op'], 'owner.admission', reason: '$answer');
      expect(answer['device'], 'office-pc');
      final imported = await tomSecretsImportAdmissionAnswer(
        text: answer['file']! as String,
        invitation: file.link.invitation,
        code: created['code']! as String,
        dataDirectory: data.path,
        address: relayAddress(),
      );
      try {
        expect(imported.reach['via'], 'tunnel');
        expect(
          imported.locator,
          'tsm:tunnel+https://relay.example.org/$fingerprint/acme/main/'
          'primary.kdbx',
        );
        await tomSecretsWriteInvitedPrimary(
          imported.admission,
          password: 'demo realm password',
        );
      } finally {
        await imported.admission.server.close();
      }
      tomSecretsForgetPendingAdmission(data.path, file.link.invitation);
      // Used: the same request again is refused.
      final again = await import(request.text);
      expect((again['details']! as Map)['reason'], 'used');
    });

    test('the service\'s invitation mode (tsm invite --offline, then '
        '--import) through the tunnel', () async {
      final (created, file) = await invitation();
      final inviteFile =
          File(p.join(data.path, '${file.link.invitation}.tsm-invite'))
            ..writeAsStringSync(
              jsonEncode({
                'format': 'tsm-invite',
                'version': 1,
                'link': created['link'],
                'serverKey': created['serverKey'],
                'identity': created['identity'],
              }),
            );
      final code = created['code']! as String;
      Future<(int, List<Map<String, Object?>>)> run(
        TomSecretsInvitationHandover handover,
        List<Map<String, Object?>> input,
      ) async {
        final answers = <Map<String, Object?>>[];
        final exit = await tomSecretsRunInvitationMode(
          handover,
          lines: StreamIterator(Stream.fromIterable(input.map(jsonEncode))),
          answer: answers.add,
        );
        return (exit, answers);
      }

      final device = p.join(data.path, 'device');
      final (exit1, requested) = await run(
        TomSecretsInvitationHandover(
          dataDirectory: device,
          link: '',
          device: 'office-pc',
          platform: 'windows',
          offline: inviteFile.path,
          outDirectory: data.path,
          create: const {'storage': 'local'},
        ),
        [
          {'code': code},
        ],
      );
      expect(exit1, 0, reason: '$requested');
      final requestFile = File(requested.last['file']! as String);
      final answer = await import(requestFile.readAsStringSync());
      expect(answer['op'], 'owner.admission', reason: '$answer');
      final answerFile = File(
        p.join(data.path, '${file.link.invitation}.tsm-admitted'),
      )..writeAsStringSync(answer['file']! as String);
      final (exit2, imported) = await run(
        TomSecretsInvitationHandover(
          dataDirectory: device,
          link: '',
          device: 'office-pc',
          platform: 'windows',
          answer: answerFile.path,
          address: relayAddress(),
        ),
        [
          {'code': code},
          {'password': 'demo realm password'},
        ],
      );
      expect(exit2, 0, reason: '$imported');
      expect(imported.map((a) => a['status']), [
        'server',
        'enrolled',
        'created',
      ]);
      expect(
        imported.last['locator'],
        'tsm:tunnel+${relayAddress()}/$fingerprint/acme/main/primary.kdbx',
      );
    });

    test('a wrong code is refused and counted', () async {
      final (created, file) = await invitation();
      final right = created['code']! as String;
      final wrong = right.endsWith('0')
          ? '${right.substring(0, right.length - 1)}1'
          : '${right.substring(0, right.length - 1)}0';
      final request = await tomSecretsWriteAdmissionRequest(
        invitation: file,
        code: wrong,
        device: 'office-pc',
        platform: 'windows',
        dataDirectory: data.path,
      );
      final answer = await import(request.text);
      expect((answer['details']! as Map)['reason'], 'wrong_code');
      expect((answer['details']! as Map)['left'], 4);
      final list = await ownerRequest({'op': 'owner.invites'});
      final info = (list['invitations']! as List).cast<Map>().firstWhere(
        (i) => i['invitation'] == file.link.invitation,
      );
      expect(info['failures'], 1);
      expect(info['state'], 'open');
    });

    test('an expired request is refused', () async {
      final (created, file) = await invitation(days: 1);
      final request = await tomSecretsWriteAdmissionRequest(
        invitation: file,
        code: created['code']! as String,
        device: 'office-pc',
        platform: 'windows',
        dataDirectory: data.path,
      );
      now = now.add(const Duration(days: 2));
      final answer = await import(request.text);
      expect((answer['details']! as Map)['reason'], 'expired');
    });
  });
}
