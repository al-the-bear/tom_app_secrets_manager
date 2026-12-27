// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The phone's realms (protocol.md 6.15) against a fake GitHub: a further
/// realm added by pairing (the giver's name for it taken, its keys and
/// preferences under its own names), each realm unlocked on its own,
/// requests naming a realm answered by its engine, a lock locking every
/// realm, the realms listed with their lock state, a realm removed and left
/// (its keychain items gone), the realms kept across a restart. Demo data
/// only.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show TomSecretsAdminException, TomSecretsPinKdf;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsMemoryPreferences, TomSecretsPreferences;

import 'support/demo_vaults.dart';

const _workRepo = 'al-the-bear/work-vaults';
const _workPrimary = 'github:$_workRepo/primary.kdbx';
const _workPassword = 'work-demo-pw';

void main() {
  late FakeGitHubServer server;
  late DemoVaults demo;
  late TomInMemorySecretStore keychain;
  late TomSecretsMemoryPreferences preferences;
  late List<Map<String, Object?>> events;
  late List<({String? address, int? port})> received;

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
    httpClient: server.client,
    githubBaseUrl: FakeGitHubServer.baseUrl,
    quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
  );

  Future<TomSecretsMobileReceived> receive({
    String? address,
    int? port,
    TomSecretsRelayId? relay,
    String? relayToken,
    required TomSecretsPairingCode code,
    required String device,
  }) async {
    received.add((address: address, port: port));
    final giver = TomSecretsTrust.create('mbp');
    return (
      giver: 'mbp',
      bundle: TomSecretsPairingBundle(
        vaults: const [
          TomSecretsPairingVault(
            name: 'primary',
            locator: _workPrimary,
            primary: true,
          ),
        ],
        giverKeys: TomSecretsPairingPeerKeys(
          linkKey: (await giver.linkKey()).publicKey,
          realmName: 'work',
        ),
        tokens: const [
          TomSecretsPairingToken(repository: _workRepo, token: 'work-token'),
        ],
      ),
      ownTokens: const <String, String>{},
      slotSecret: null,
      serverRealm: null,
    );
  }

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
    receive: receive,
  );

  setUp(() async {
    server = FakeGitHubServer();
    demo = DemoVaults(server);
    await demo.seed();
    server.repo(_workRepo);
    await demo.put(
      _workPrimary,
      DemoVaults.vault(
        'primary',
        Credentials(ProtectedValue.fromString(_workPassword)),
        {'Deploy': 'demo-deploy'},
      ),
    );
    keychain = TomInMemorySecretStore();
    await demo.fillKeychain(keychain);
    preferences = TomSecretsMemoryPreferences();
    events = [];
    received = [];
  });

  Matcher refused(String kind, [String? reason]) =>
      isA<TomSecretsAdminException>()
          .having((e) => e.kind, 'kind', kind)
          .having((e) => e.details['reason'], 'reason', reason ?? anything);

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('a realm paired in, unlocked on its own, its requests routed to it, '
      'a lock locking every realm; listed with lock states; kept across a '
      'restart', () async {
    final realms = realmsOf();
    addTearDown(realms.close);
    realms.events.listen(events.add);
    await realms.request('unlock', {'password': demoPassword});
    expect((await realms.request('realm.list'))['realms'], hasLength(1));

    final paired = await realms.request('realm.pair', {
      'address': '10.8.0.7',
      'port': 47900,
      'code': TomSecretsPairingCode.generate().text,
      'password': _workPassword,
    });
    expect(paired['realm'], 'work', reason: 'the giver\'s name');
    expect(paired['giver'], 'mbp');
    expect(received.single.address, '10.8.0.7');
    final work = realms.realms['work']!;
    expect(work.isLocked, isFalse);
    // Its keys and preferences under its own names.
    expect(
      await keychain.read(
        'tsm.realm.work.${tomSecretsGitHubTokenHandle('al-the-bear', 'work-vaults')}',
      ),
      'work-token',
    );
    expect(preferences.read('mobile.realm.work.mobile.primary'), _workPrimary);
    await settle();
    expect(events.map((e) => e['op']), contains('realms_changed'));

    // Requests naming the realm go to its engine.
    final keys = await realms.request('vaultKeys', {'realm': 'work'});
    expect(
      (keys['stores']! as List).cast<Map>().map((s) => s['location']),
      [_workPrimary],
    );
    final mine = await realms.request('vaultKeys');
    expect(
      (mine['stores']! as List).cast<Map>().map((s) => s['location']),
      contains(demoPrimary),
    );
    final status = await realms.request('status');
    expect(status['realm'], 'default');
    expect((status['realms']! as List).map((r) => (r as Map)['name']), [
      'default',
      'work',
    ]);
    await expectLater(
      realms.request('status', {'realm': 'home'}),
      throwsA(refused('not_found', 'realm')),
    );

    // A lock locks every realm; each is unlocked on its own.
    events.clear();
    await realms.request('lock');
    expect(realms.primary.isLocked, isTrue);
    expect(work.isLocked, isTrue);
    await settle();
    expect(
      events.where((e) => e['op'] == 'locked').map((e) => e['realm']),
      containsAll(<Object?>[null, 'work']),
    );
    await expectLater(
      realms.request('unlock', {'realm': 'work', 'password': 'wrong'}),
      throwsA(refused('denied', 'bad_password')),
    );
    await realms.request('unlock', {'realm': 'work', 'password': _workPassword});
    expect(work.isLocked, isFalse);
    expect(realms.primary.isLocked, isTrue);
    await settle();
    expect(
      events.where((e) => e['op'] == 'unlocked').map((e) => e['realm']),
      ['work'],
    );

    // Kept across a restart, locked.
    await realms.close();
    final again = realmsOf();
    addTearDown(again.close);
    expect(again.realms.keys, ['work']);
    expect(again.realms['work']!.isLocked, isTrue);
  });

  test('a taken or bad name is refused before anything is received; remove '
      'and leave need the realm\'s master password and forget its keys; the '
      'phone refuses the desktop\'s other realm requests', () async {
    final realms = realmsOf();
    addTearDown(realms.close);
    await expectLater(
      realms.request('realm.pair', {
        'name': 'Not A Name',
        'code': TomSecretsPairingCode.generate().text,
        'password': _workPassword,
      }),
      throwsA(refused('malformed', 'name')),
    );
    await expectLater(
      realms.request('realm.pair', {
        'name': 'default',
        'code': TomSecretsPairingCode.generate().text,
        'password': _workPassword,
      }),
      throwsA(refused('denied', 'exists')),
    );
    expect(received, isEmpty);
    await realms.request('realm.pair', {
      'name': 'job',
      'address': '10.8.0.7',
      'port': 47900,
      'code': TomSecretsPairingCode.generate().text,
      'password': _workPassword,
    });
    expect(realms.realms.keys, ['job']);
    await expectLater(
      realms.request('realm.rename', {'realm': 'job', 'to': 'x'}),
      throwsA(refused('unsupported', 'phone')),
    );
    await expectLater(
      realms.request('realm.remove', {'realm': 'job', 'password': 'wrong'}),
      throwsA(refused('denied', 'bad_password')),
    );
    expect(realms.realms.keys, ['job']);
    final left = await realms.request('realm.leave', {
      'realm': 'job',
      'password': _workPassword,
    });
    expect(left['approverRevokes'], isTrue);
    expect(realms.realms, isEmpty);
    expect(
      await keychain.read(
        'tsm.realm.job.${tomSecretsGitHubTokenHandle('al-the-bear', 'work-vaults')}',
      ),
      isNull,
    );
    expect(preferences.read('mobile.realm.job.mobile.primary'), isNull);
    expect(preferences.read('mobile.realms'), isNull);
    // The phone's own keys stay.
    expect(
      await keychain.read(
        tomSecretsGitHubTokenHandle('al-the-bear', 'demo-vaults'),
      ),
      demoToken,
    );
  });
}
