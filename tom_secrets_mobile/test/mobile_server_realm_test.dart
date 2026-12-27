// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Add a realm › On *server*" on the phone (protocol.md 6.15, 6.18),
/// against the real tsm server (`tom_secrets_relay`, started from the
/// checkout `TSM_RELAY_DIR` names; without it the server tests are
/// skipped): the phone holds a client-admin key of its own for the client
/// (as a pairing into a server realm with "Also a client admin" keeps it),
/// reads the client's policy, makes a further realm there through its
/// engine (no approver key of its own), a second beyond the policy refused
/// naming it, the new realm kept across a restart. Demo data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show
        TomSecretsAdminException,
        TomSecretsPinKdf,
        TomSecretsTsmAccess,
        tomSecretsNewRealmKey;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsMemoryPreferences, TomSecretsPreferences;

import 'support/demo_vaults.dart';

final String? _relayDir = Platform.environment['TSM_RELAY_DIR'];

/// The tsm server started from its checkout on a loopback port, its client
/// `acme` created by the owner's command line with [admin] as its admin.
final class _Server {
  _Server(this.process, this.port, this.storage);
  final Process process;
  final int port;
  final Directory storage;
  String get address => 'http://127.0.0.1:$port';
  String get config => '${storage.path}/relay.yaml';

  static Future<_Server> start() async {
    final storage = await Directory.systemTemp.createTemp('tsm_mobile_e2e');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    File('${storage.path}/relay.yaml').writeAsStringSync('''
port: $port
host: 127.0.0.1
logLevel: warn
store:
  enabled: true
relay:
  mode: open
  storage: ${storage.path}/data
  dos:
    perSecond: 1000
    perMinute: 100000
    perDay: 1000000
''');
    final process = await Process.start('dart', [
      'run',
      'bin/tom_secrets_relay.dart',
      'config=${storage.path}/relay.yaml',
    ], workingDirectory: _relayDir);
    unawaited(process.stdout.drain<void>());
    final errors = StringBuffer();
    process.stderr.transform(utf8.decoder).listen(errors.write);
    final client = HttpClient();
    try {
      for (var i = 0; i < 240; i++) {
        try {
          final r = await (await client.getUrl(
            Uri.parse('http://127.0.0.1:$port/health'),
          )).close();
          await r.drain<void>();
          if (r.statusCode == 200) return _Server(process, port, storage);
        } on SocketException {
          // Not listening yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } finally {
      client.close(force: true);
    }
    process.kill();
    throw StateError('the relay did not start: $errors');
  }

  Future<String> identity() async {
    final client = HttpClient();
    try {
      final r = await (await client.getUrl(Uri.parse('$address/v1/identity')))
          .close();
      return (jsonDecode(await utf8.decodeStream(r)) as Map)['identity']!
          as String;
    } finally {
      client.close(force: true);
    }
  }

  /// `clients create acme` with [maxRealms], [device] and its approver key
  /// [adminKey] (JSON) its admin.
  Future<void> createClient({
    required int maxRealms,
    required String device,
    required Object adminKey,
  }) async {
    final key = File('${storage.path}/admin-key.json')
      ..writeAsStringSync(jsonEncode(adminKey));
    final r = await Process.run('dart', [
      'run',
      'bin/tom_secrets_relay.dart',
      'clients',
      'create',
      'acme',
      'maxRealms=$maxRealms',
      'adminKey=${key.path}',
      'adminDevice=$device',
      'config=$config',
    ], workingDirectory: _relayDir);
    if (r.exitCode != 0) {
      throw StateError('clients create: ${r.stdout}${r.stderr}');
    }
  }

  Future<void> stop() async {
    process.kill();
    await process.exitCode;
    if (storage.existsSync()) await storage.delete(recursive: true);
  }
}

void main() {
  late FakeGitHubServer github;
  late TomInMemorySecretStore keychain;
  late TomSecretsMemoryPreferences preferences;

  TomSecretsMobileEngine engineOf({
    required String primaryLocator,
    required String device,
    required TomSecretsPreferences preferences,
    required TomSecretStore keychain,
  }) => TomSecretsMobileEngine(
    primaryLocator: primaryLocator,
    device: device,
    platform: 'ios',
    keychain: keychain,
    preferences: preferences,
    httpClient: github.client,
    githubBaseUrl: FakeGitHubServer.baseUrl,
    quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
  );

  Future<TomSecretsMobileReceived> noPairing({
    String? address,
    int? port,
    TomSecretsRelayId? relay,
    String? relayToken,
    required TomSecretsPairingCode code,
    required String device,
  }) => throw UnimplementedError();

  TomSecretsMobileRealms realmsOf() => TomSecretsMobileRealms(
    primary: engineOf(
      primaryLocator: demoPrimary,
      device: 'demo-phone',
      preferences: preferences,
      keychain: keychain,
    ),
    preferences: preferences,
    keychain: keychain,
    platform: 'ios',
    build: engineOf,
    receive: noPairing,
  );

  Matcher refused(String kind, [String? reason]) =>
      isA<TomSecretsAdminException>()
          .having((e) => e.kind, 'kind', kind)
          .having((e) => e.details['reason'], 'reason', reason ?? anything);

  setUp(() async {
    github = FakeGitHubServer();
    final demo = DemoVaults(github);
    await demo.seed();
    keychain = TomInMemorySecretStore();
    await demo.fillKeychain(keychain);
    preferences = TomSecretsMemoryPreferences();
  });

  test(
    'a pairing into a server realm keeps the phone\'s own record of it',
    () async {
      final setup = TomSecretsMobileSetup(
        preferences: preferences,
        keychain: keychain,
        platform: 'ios',
      );
      final key = tomSecretsNewRealmKey();
      final record = TomSecretsServerRealm(
        repository: 'acme/main',
        address: 'https://tsm.example.org',
        client: 'acme',
        realm: 'main',
        serverIdentity: base64.encode(List<int>.filled(64, 7)),
        realmDevice: key.device,
        realmKey: key.seeds,
      );
      final giver = TomSecretsTrust.create('mbp');
      await setup.applyPairing(
        TomSecretsPairingBundle(
          vaults: const [
            TomSecretsPairingVault(
              name: 'primary',
              locator: 'tsm:https://tsm.example.org/acme/main/primary.kdbx',
              primary: true,
            ),
          ],
          giverKeys: TomSecretsPairingPeerKeys(
            linkKey: (await giver.linkKey()).publicKey,
          ),
          tokens: const [],
        ),
        device: 'demo-phone',
        serverRealm: record,
      );
      final held = await tomSecretsMobileOwnServerRealms(keychain);
      expect(held.keys, ['acme/main']);
      expect(held['acme/main']!.realmDevice, key.device);
    },
  );

  test(
    'a further realm made on the server as the client\'s admin with the '
    'phone\'s own key: the policy read first, a second beyond it refused '
    'naming the policy, the new realm kept across a restart',
    skip: _relayDir == null ? 'TSM_RELAY_DIR names no relay checkout' : null,
    timeout: const Timeout(Duration(minutes: 4)),
    () async {
      // flutter_test answers every HttpClient request with 400; this test
      // talks to the server on loopback.
      HttpOverrides.global = null;
      final server = await _Server.start();
      addTearDown(server.stop);
      final identity = await server.identity();
      final admin = tomSecretsNewRealmKey();
      final approver = await TomSecretsTsmAccess(
        identity: base64.decode(identity),
        device: admin.device,
        seeds: base64.decode(admin.seeds),
      ).key();
      await server.createClient(
        maxRealms: 1,
        device: admin.device,
        adminKey: approver.publicKey.toJson(),
      );
      // The phone's own record of the client (a pairing with "Also a
      // client admin" keeps it so).
      await tomSecretsMobileKeepOwnServerRealm(
        keychain,
        TomSecretsServerRealm(
          repository: 'acme/main',
          address: server.address,
          client: 'acme',
          realm: 'main',
          serverIdentity: identity,
          realmDevice: admin.device,
          realmKey: admin.seeds,
        ),
      );
      final realms = realmsOf();
      await realms.request('unlock', {'password': demoPassword});

      final listed = await realms.request('serverRealm.list', {
        'server': server.address,
        'client': 'acme',
      });
      expect((listed['policy']! as Map)['maxRealms'], 1);
      expect(listed['realms'], isEmpty);

      final made = await realms.requestSealed(
        'realm.create',
        fields: {
          'name': 'team',
          'server': {'address': server.address, 'client': 'acme'},
          'realm': 'team',
          'storage': 'local',
        },
        sealed: {'password': utf8.encode('team-demo-pw')},
      );
      expect(made['realm'], 'team');
      expect(made['uid'], isA<String>());
      final team = ((await realms.request('realm.list'))['realms']! as List)
          .cast<Map>()
          .firstWhere((r) => r['name'] == 'team');
      expect(team['kind'], 'tsm');
      expect(team['locked'], isFalse);
      expect(team['locator'], 'tsm:${server.address}/acme/team/primary.kdbx');

      // Beyond the policy: refused naming it, nothing added here.
      await expectLater(
        realms.requestSealed(
          'realm.create',
          fields: {
            'name': 'more',
            'server': {'address': server.address, 'client': 'acme'},
            'realm': 'more',
          },
          sealed: {'password': utf8.encode('more-demo-pw')},
        ),
        throwsA(refused('denied', 'policy')),
      );
      expect(realms.realms.keys, ['team']);
      await realms.close();

      // After a restart the realm opens with its own record.
      final again = realmsOf();
      addTearDown(again.close);
      await again.request('unlock', {
        'realm': 'team',
        'password': 'team-demo-pw',
      });
      expect(again.realms['team']!.isLocked, isFalse);
    },
  );
}
