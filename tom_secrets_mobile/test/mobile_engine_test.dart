// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mobile engine against a fake GitHub (part-mobile): the vaults fetched
/// into memory at the unlock (the key file from the keychain), edited and
/// written to GitHub at once, a branch another device moved merged at the
/// refresh, a system vault refused, the OS unlock's composite key, the lock
/// dropping everything, no network refused with its reason, the refresh
/// interval's floor. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show
        TomSecretsAdminException,
        TomSecretsPinKdf,
        TomSecretsUnlockBundle,
        tomSecretsNewRealmKey;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        TomSecretsMemoryPreferences,
        TomSecretsPasskeyVaultNeeded,
        TomSecretsServiceConnection,
        TomSecretsSession;

import 'support/demo_vaults.dart';
import 'support/net_switch.dart';

final class _Offline extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future.error(http.ClientException('no network', request.url));
}

void main() {
  late FakeGitHubServer server;
  late TomInMemorySecretStore keychain;
  late TomSecretsMobileEngine engine;
  late List<Map<String, Object?>> events;
  late DemoVaults demo;
  Credentials primaryCredentials() => demo.primaryCredentials;
  Credentials teamCredentials() => demo.teamCredentials;

  TomSecretsMobileEngine newEngine({http.Client? client}) =>
      TomSecretsMobileEngine(
        primaryLocator: demoPrimary,
        device: 'demo-phone',
        platform: 'ios',
        keychain: keychain,
        preferences: TomSecretsMemoryPreferences(),
        httpClient: client ?? server.client,
        githubBaseUrl: FakeGitHubServer.baseUrl,
        quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
      );

  setUp(() async {
    server = FakeGitHubServer();
    demo = DemoVaults(server);
    await demo.seed();
    keychain = TomInMemorySecretStore();
    await demo.fillKeychain(keychain);
    engine = newEngine();
    events = [];
    engine.events.listen(events.add);
    addTearDown(engine.close);
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Matcher refused(String kind, [String? reason]) =>
      isA<TomSecretsAdminException>()
          .having((e) => e.kind, 'kind', kind)
          .having((e) => e.details['reason'], 'reason', reason ?? anything);

  test('locked: nothing is answered; a wrong password is refused; the '
      'password unlocks with the key file from the keychain and every vault '
      'is fetched', () async {
    await expectLater(engine.request('vaultKeys'), throwsA(refused('locked')));
    await expectLater(
      engine.request('unlock', {'password': 'wrong'}),
      throwsA(refused('denied', 'bad_password')),
    );
    expect(engine.isLocked, isTrue);
    await engine.request('unlock', {'password': demoPassword});
    await settle();
    expect(events.map((e) => e['op']), contains('unlocked'));
    final status = await engine.request('status');
    expect(status['locked'], isFalse);
    expect(
      {
        for (final s in (status['stores']! as List).cast<Map>())
          s['name']: s['state'],
      },
      {'primary': 'current', 'team': 'current', 'fleet': 'current'},
    );
  });

  test('the versions seen are kept in the preferences; a primary older than '
      'them is rolled_back at the unlock, and history.resolve takes it '
      '(protocol.md 6.8)', () async {
    final preferences = TomSecretsMemoryPreferences();
    TomSecretsMobileEngine engineWith() => TomSecretsMobileEngine(
      primaryLocator: demoPrimary,
      device: 'demo-phone',
      platform: 'ios',
      keychain: keychain,
      preferences: preferences,
      httpClient: server.client,
      githubBaseUrl: FakeGitHubServer.baseUrl,
      quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
    );
    final first = engineWith();
    addTearDown(first.close);
    await first.request('unlock', {'password': demoPassword});
    // A save raises the team vault's version; the phone keeps it.
    final file = await first.request('vaultFile', {'store': 'team'});
    final opened = await KdbxFormat().read(
      base64.decode(file['bytes']! as String),
      teamCredentials(),
    );
    await first.request('save', {
      'store': 'team',
      'bytes': base64.encode(await tomSecretsSaveVersioned(opened)),
      'baseRevision': file['revision'],
    });
    await settle();
    final kept = TomSecretsKnownVersions.parse(
      preferences.read(TomSecretsMobileKeys.vaultVersions),
    );
    expect(kept.of(demoTeam), greaterThan(0));
    first.lock();

    // Another device had seen a newer primary than the one on GitHub now.
    final higher = TomSecretsKnownVersions(kept.all)
      ..see(demoPrimary, kept.of(demoPrimary) + 5);
    await preferences.write(
      TomSecretsMobileKeys.vaultVersions,
      jsonEncode(higher.toJson()),
    );
    final second = engineWith();
    addTearDown(second.close);
    await second.request('unlock', {'password': demoPassword});
    final status = await second.request('status');
    final primary = (status['stores']! as List).cast<Map>().firstWhere(
      (s) => s['name'] == 'primary',
    );
    expect(primary['state'], 'rolled_back');
    expect(primary['rollback'], {
      'known': kept.of(demoPrimary) + 5,
      'found': kept.of(demoPrimary),
    });
    await second.request('history.resolve', {
      'store': 'primary',
      'take': 'remote',
    });
    final after = await second.request('status');
    expect(
      (after['stores']! as List).cast<Map>().firstWhere(
        (s) => s['name'] == 'primary',
      )['state'],
      'current',
    );
  });

  test('status names this phone\'s device key (its slot public key and its '
      'id) once its slot secret is in the keychain', () async {
    await engine.request('unlock', {'password': demoPassword});
    expect((await engine.request('status')).containsKey('slotKey'), isFalse);
    await engine.request('lock');
    final pair = await TomSecretsSlotKeyPair.generate();
    await keychain.write(
      tomSecretsSlotKeyHandle('demo-phone'),
      base64.encode(pair.secret),
    );
    await engine.request('unlock', {'password': demoPassword});
    final status = await engine.request('status');
    expect(status['slotKey'], pair.publicKey.toBase64());
    expect(status['slotKeyId'], pair.publicKey.keyIdHex);
  });

  test('a revocation counts as signed in the primary\'s realm: a device '
      'revoked by an approval signed in it loses its slot, one signed '
      'outside it keeps its slot (protocol.md 6.15)', () async {
    final primary = await demo.fetch(demoPrimary, primaryCredentials());
    final uid = tomSecretsGiveRealmUid(primary);
    final now = DateTime.utc(2026, 12, 26, 12);
    final mbp = TomSecretsTrust.create('mbp', now: now);
    final laptop = TomSecretsTrust.create('laptop', now: now);
    final tablet = TomSecretsTrust.create('tablet', now: now);
    final records = TomSecretsDeviceRecords(primary);
    for (final t in [mbp, laptop, tablet]) {
      records.put(
        TomSecretsDeviceRecord(
          device: t.device,
          paired: now,
          outerKey: (await t.slotKey()).publicKey.toBase64(),
          approverKey: (await t.approverKey()).publicKey.toJson(),
        ),
      );
    }
    Future<Map<String, Object?>> approval(String device, String? realm) async =>
        tomSecretsApproveDeviceChange(
          tomSecretsDeviceChange(
            action: TomSecretsDeviceChangeAction.revoke,
            device: device,
            preparedBy: device == 'laptop' ? 'tablet' : 'laptop',
            created: now,
          ),
          approver: 'mbp',
          key: await mbp.approverKey(),
          by: TomSecretsDeviceChangeBy.device,
          realm: realm,
        );
    records.revoke('laptop', now, approval: await approval('laptop', uid));
    records.revoke('tablet', now, approval: await approval('tablet', null));
    await demo.put(demoPrimary, primary);
    final phone = await TomSecretsSlotKeyPair.generate();
    await keychain.write(
      tomSecretsSlotKeyHandle('demo-phone'),
      base64.encode(phone.secret),
    );
    await engine.request('unlock', {'password': demoPassword});
    final keys = await engine.request('vaultKeys');
    final devices = ((keys['slots']! as Map)['devices']! as List)
        .cast<String>();
    expect(devices, contains((await mbp.slotKey()).publicKey.toBase64()));
    expect(
      devices,
      isNot(contains((await laptop.slotKey()).publicKey.toBase64())),
      reason: 'revoked in the realm',
    );
    expect(
      devices,
      contains((await tablet.slotKey()).publicKey.toBase64()),
      reason: 'a revocation signed outside the realm is not accepted',
    );
  });

  test('the quick-unlock PIN: set after the master password, it opens the '
      'next lock (the vaults fetched again); 5 wrong PINs wipe it; "Lock '
      'completely" ends it; only the switch is kept', () async {
    Future<void> pin(String p) =>
        engine.requestSealed('unlock', sealed: {'pin': utf8.encode(p)});
    await engine.request('unlock', {'password': demoPassword});
    await engine.requestSealed(
      'quickUnlock.set',
      sealed: {'pin': utf8.encode('tiger7')},
    );
    expect(engine.settings.quickUnlockPin, isTrue);
    engine.lock();
    expect((await engine.request('status'))['quickUnlock'], {
      'pin': false,
      'pinArmed': true,
      'token': false,
      'attemptsLeft': 5,
      'until': isA<String>(),
    });
    await pin('tiger7');
    expect(engine.isLocked, isFalse);
    engine.lock();
    for (var i = 0; i < 4; i++) {
      await expectLater(pin('wrong1'), throwsA(refused('denied', 'bad_pin')));
    }
    await expectLater(pin('wrong1'), throwsA(refused('denied', 'pin_wiped')));
    await expectLater(
      pin('tiger7'),
      throwsA(refused('denied', 'no_quick_unlock')),
    );
    await engine.request('unlock', {'password': demoPassword});
    await engine.requestSealed(
      'quickUnlock.set',
      sealed: {'pin': utf8.encode('tiger7')},
    );
    await engine.request('lock', {'completely': true});
    await expectLater(
      pin('tiger7'),
      throwsA(refused('denied', 'no_quick_unlock')),
    );
    expect(engine.settings.quickUnlockPin, isTrue, reason: 'the switch stays');
  });

  test('an edit is written to GitHub at once; another device\'s change is '
      'merged in at the refresh', () async {
    await engine.request('unlock', {'password': demoPassword});
    final keys = await engine.request('vaultKeys', {
      'stores': ['team'],
    });
    final held = (((keys['stores']! as List).single as Map)['keys']! as Map)
        .cast<String, Object?>();
    expect(held['password'], 'team-pw');
    final file = await engine.request('vaultFile', {'store': 'team'});
    final opened = await KdbxFormat().read(
      base64.decode(file['bytes']! as String),
      teamCredentials(),
    );
    opened.body.rootGroup.addEntry(
      KdbxEntry.create(opened, opened.body.rootGroup)
        ..setString(KdbxKeyCommon.TITLE, PlainValue('From the phone')),
    );
    await engine.request('save', {
      'store': 'team',
      'bytes': base64.encode(await opened.save()),
      'baseRevision': file['revision'],
    });
    await settle();
    expect(
      events.where((e) => e['op'] == 'store_changed').map((e) => e['store']),
      contains('team'),
    );
    final onGitHub = await demo.fetch(demoTeam, teamCredentials());
    expect(
      onGitHub.body.rootGroup.entries.map(
        (e) => e.getString(KdbxKeyCommon.TITLE)?.getText(),
      ),
      contains('From the phone'),
    );

    // mbp adds an entry; the refresh brings it in.
    onGitHub.body.rootGroup.addEntry(
      KdbxEntry.create(onGitHub, onGitHub.body.rootGroup)
        ..setString(KdbxKeyCommon.TITLE, PlainValue('From mbp')),
    );
    await demo.put(demoTeam, onGitHub);
    events.clear();
    await engine.request('reload');
    await settle();
    expect(
      events.where((e) => e['op'] == 'store_changed').map((e) => e['store']),
      ['team'],
    );
    final again = await engine.request('vaultFile', {'store': 'team'});
    final merged = await KdbxFormat().read(
      base64.decode(again['bytes']! as String),
      teamCredentials(),
    );
    expect(
      merged.body.rootGroup.entries.map(
        (e) => e.getString(KdbxKeyCommon.TITLE)?.getText(),
      ),
      containsAll(['From the phone', 'From mbp']),
    );
  });

  test('a new passkey of a site no vault holds: the user chooses its vault '
      'among the personal ones (never a system vault, never the first one '
      'silently), it lands there; no choice keeps it nowhere', () async {
    await engine.request('unlock', {'password': demoPassword});
    final made = await tomSecretsCreatePasskey(
      rpId: 'nowhere.example',
      userHandle: Uint8List.fromList([9, 9]),
      userName: 'new-user',
    );
    await expectLater(
      engine.keepPasskey(made.passkey),
      throwsA(isA<TomSecretsPasskeyVaultNeeded>()),
    );
    await expectLater(
      engine.keepPasskey(made.passkey, choose: (_) async => null),
      throwsA(refused('cancelled')),
    );
    List<String>? offered;
    final store = await engine.keepPasskey(
      made.passkey,
      choose: (vaults) async {
        offered = vaults;
        return 'team';
      },
    );
    expect(store, 'team');
    expect(offered, unorderedEquals(['primary', 'team']));
    Future<bool> keptIn(String location, Credentials credentials) async {
      final file = await demo.fetch(location, credentials);
      return file.body.rootGroup.getAllEntries().any(
        (e) =>
            TomSecretsPasskey.fromEntry(e)?.credentialId ==
            made.passkey.credentialId,
      );
    }

    expect(await keptIn(demoTeam, teamCredentials()), isTrue);
    expect(await keptIn(demoPrimary, primaryCredentials()), isFalse);

    // Its site is held now: the next passkey of it goes there unasked.
    final second = await tomSecretsCreatePasskey(
      rpId: 'nowhere.example',
      userHandle: Uint8List.fromList([9, 8]),
      userName: 'other-user',
    );
    expect(
      await engine.keepPasskey(
        second.passkey,
        choose: (_) async => fail('asked although a vault holds the site'),
      ),
      'team',
    );
  });

  test('a vault of 1,000 entries and 2 MB of attachments: saved through '
      'the session (no frames here: the engine is in the app\'s process), '
      'written to GitHub, and opened again by another engine, in a few '
      'seconds', () async {
    Future<TomSecretsSession> open(TomSecretsMobileEngine phone) async {
      final connection = TomSecretsServiceConnection(
        TomSecretsMobileServiceHost(phone),
      );
      addTearDown(connection.dispose);
      await connection.connect();
      await connection.unlock(demoPassword);
      final session = TomSecretsSession(
        connection,
        TomSecretsMemoryPreferences(),
        systemVaultsReadOnly: true,
      );
      addTearDown(session.dispose);
      await session.load();
      return session;
    }

    final session = await open(engine);
    final file = session.vault('primary')!.file;
    final group = file.body.rootGroup;
    final before = group.entries.length;
    final random = Random(1);
    for (var i = 0; i < 1000; i++) {
      final entry = KdbxEntry.create(file, group)..label = 'Demo $i';
      entry.setString(
        KdbxKeyCommon.PASSWORD,
        ProtectedValue.fromString('demo-password-$i'),
      );
      if (i % 200 == 0) {
        // Five demo images of 400 KB, as an export carries them.
        entry.createBinary(
          isProtected: false,
          name: 'image$i.png',
          bytes: Uint8List.fromList(
            List.generate(400 * 1000, (_) => random.nextInt(256)),
          ),
        );
      }
      group.addEntry(entry);
    }

    final watch = Stopwatch()..start();
    await session.save('primary');
    final saved = watch.elapsed;
    // The engine reports no progress: nothing is sent in parts.
    expect(session.saveProgress, isNull);
    final onGitHub = await demo.fetch(demoPrimary, primaryCredentials());
    expect(onGitHub.body.rootGroup.entries, hasLength(before + 1000));

    final other = newEngine();
    addTearDown(other.close);
    watch.reset();
    final again = await open(other);
    final opened = watch.elapsed;
    final entries = again.vault('primary')!.file.body.rootGroup.entries;
    expect(entries, hasLength(before + 1000));
    expect(entries.where((e) => e.binaryEntries.isNotEmpty).length, 5);
    // A few seconds each (the debug VM, Argon2 light here).
    expect(saved, lessThan(const Duration(seconds: 15)), reason: '$saved');
    expect(opened, lessThan(const Duration(seconds: 15)), reason: '$opened');
    printOnFailure('saved in $saved, opened in $opened');
  });

  test('the background refresh (DP-151): another device\'s change comes into '
      'the copy in memory; a save that waits is not written until the '
      'refresh in the foreground', () async {
    final net = NetSwitch(server.client);
    final phone = newEngine(client: net);
    addTearDown(phone.close);
    final changed = <String>[];
    phone.events.listen((e) {
      if (e['op'] == 'store_changed') changed.add(e['store']! as String);
    });
    await phone.request('unlock', {'password': demoPassword});

    Future<List<String?>> held() async {
      final file = await phone.request('vaultFile', {'store': 'team'});
      final opened = await KdbxFormat().read(
        base64.decode(file['bytes']! as String),
        teamCredentials(),
      );
      return [
        for (final e in opened.body.rootGroup.entries)
          e.getString(KdbxKeyCommon.TITLE)?.getText(),
      ];
    }

    Future<List<String?>> onGitHub() async => [
      for (final e in (await demo.fetch(
        demoTeam,
        teamCredentials(),
      )).body.rootGroup.entries)
        e.getString(KdbxKeyCommon.TITLE)?.getText(),
    ];

    Future<void> mbpAdds(String title) async {
      final mbp = await demo.fetch(demoTeam, teamCredentials());
      mbp.body.rootGroup.addEntry(
        KdbxEntry.create(mbp, mbp.body.rootGroup)
          ..setString(KdbxKeyCommon.TITLE, PlainValue(title)),
      );
      await demo.put(demoTeam, mbp);
    }

    // mbp writes while the app is in the background: the copy in memory
    // follows.
    await mbpAdds('From mbp');
    await phone.refresh(force: true, background: true);
    await settle();
    expect(changed, contains('team'));
    expect(await held(), contains('From mbp'));

    // A save made without a network waits; a background refresh brings in
    // mbp's next change but does not write the save.
    net.down = true;
    final file = await phone.request('vaultFile', {'store': 'team'});
    final opened = await KdbxFormat().read(
      base64.decode(file['bytes']! as String),
      teamCredentials(),
    );
    opened.body.rootGroup.addEntry(
      KdbxEntry.create(opened, opened.body.rootGroup)
        ..setString(KdbxKeyCommon.TITLE, PlainValue('Offline')),
    );
    await phone.request('save', {
      'store': 'team',
      'bytes': base64.encode(await opened.save()),
      'baseRevision': file['revision'],
    });
    net.down = false;
    await mbpAdds('Later from mbp');
    await phone.refresh(force: true, background: true);
    expect(await onGitHub(), isNot(contains('Offline')));
    final status = await phone.request('status');
    expect(
      {
        for (final s in (status['stores']! as List).cast<Map>())
          s['name']: s['notPushed'],
      }['team'],
      1,
    );

    // Back in the foreground: written, merged with mbp's changes.
    await phone.refresh();
    expect(
      await onGitHub(),
      containsAll(['Offline', 'From mbp', 'Later from mbp']),
    );
  });

  test(
    'a tsm: vault the primary lists is opened with its realm key like a '
    'github: one: the phone asks its server for the store challenge, the '
    'other vaults stay current, its backend is named (protocol.md 6.16)',
    () async {
      // flutter_test answers every HttpClient request with 400; this test
      // talks to a server of its own on loopback.
      HttpOverrides.global = null;
      final asked = <String>[];
      final tsm = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => tsm.close(force: true));
      tsm.listen((request) {
        asked.add('${request.method} ${request.uri.path}');
        request.response
          ..statusCode = 503
          ..close();
      });
      final primary = await demo.fetch(demoPrimary, primaryCredentials());
      final realm = tomSecretsNewRealmKey();
      TomSecretsPrimaryVaults(primary, primaryLocator: demoPrimary).put(
        TomSecretsVaultKeys(
          name: 'srv',
          locator: 'tsm:http://127.0.0.1:${tsm.port}/acme/main/srv.kdbx',
          password: 'srv-pw',
          serverIdentity: base64.encode(List<int>.filled(64, 7)),
          realmDevice: realm.device,
          realmKey: realm.seeds,
        ),
      );
      await demo.put(demoPrimary, primary);
      await engine.request('unlock', {'password': demoPassword});
      final status = await engine.request('status');
      final stores = {
        for (final s in (status['stores']! as List).cast<Map>()) s['name']: s,
      };
      expect(asked, contains('GET /v1/store/challenge'));
      expect(stores['primary']!['state'], 'current');
      expect(stores['team']!['state'], 'current');
      expect(stores['team']!['backend'], 'github');
      expect(stores['srv']!['backend'], 'tsm');
      expect(stores['srv']!['state'], isNot('current'));
    },
  );

  test('a split view this phone found is kept in its preferences, named in '
      'status, and resolved only for a store on a tsm server '
      '(protocol.md 6.21)', () async {
    final preferences = TomSecretsMemoryPreferences();
    final book = TomSecretsHeadBook()
      ..raise('${'9e' * 32}/acme/main', '*', 'inconsistent', const []);
    await preferences.write(
      TomSecretsMobileKeys.headBook,
      jsonEncode(book.toJson()),
    );
    final phone = TomSecretsMobileEngine(
      primaryLocator: demoPrimary,
      device: 'demo-phone',
      platform: 'ios',
      keychain: keychain,
      preferences: preferences,
      httpClient: server.client,
      githubBaseUrl: FakeGitHubServer.baseUrl,
      quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
    );
    addTearDown(phone.close);
    expect((await phone.request('status'))['splitViews'], isNull);
    await phone.request('unlock', {'password': demoPassword});
    final split =
        ((await phone.request('status'))['splitViews']! as List).single as Map;
    expect(split['vault'], '*');
    expect(split['serverRealm'], 'main');
    expect(split['reason'], 'inconsistent');
    expect(split['stores'], isEmpty);
    await expectLater(
      phone.request('splitView.resolve', {'store': 'team'}),
      throwsA(refused('not_found', 'store')),
    );
  });

  test('a server-only realm the primary records is reached through its '
      'server, the phone\'s own GitHub token unused; the record kept in the '
      'keychain for the next unlock (protocol.md 6.20)', () async {
    HttpOverrides.global = null;
    final asked = <String>[];
    final tsm = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => tsm.close(force: true));
    tsm.listen((request) {
      asked.add('${request.method} ${request.uri.path}');
      request.response
        ..statusCode = 503
        ..close();
    });
    final primary = await demo.fetch(demoPrimary, primaryCredentials());
    final realm = tomSecretsNewRealmKey();
    final repository =
        TomSecretsVaultLocator.parse(demoTeam) as TomSecretsGitHubLocator;
    TomSecretsServerRealms(primary).put(
      TomSecretsServerRealm(
        repository: repository.repositorySlug,
        address: 'http://127.0.0.1:${tsm.port}',
        client: 'acme',
        realm: 'home',
        serverIdentity: base64.encode(List<int>.filled(64, 7)),
        realmDevice: realm.device,
        realmKey: realm.seeds,
        serverOnly: true,
      ),
    );
    await demo.put(demoPrimary, primary);
    await engine.request('unlock', {'password': demoPassword});
    expect(asked, contains('GET /v1/store/challenge'));
    final status = await engine.request('status');
    final team = (status['stores']! as List).cast<Map>().firstWhere(
      (s) => s['name'] == 'team',
    );
    expect(team['state'], isNot('current'), reason: 'the server answers 503');
    expect(
      await keychain.read(
        tomSecretsServerRealmHandle(repository.repositorySlug),
      ),
      contains('"serverOnly":true'),
    );
  });

  test('a system vault is read-only on a phone', () async {
    await engine.request('unlock', {'password': demoPassword});
    final file = await engine.request('vaultFile', {'store': 'fleet'});
    await expectLater(
      engine.request('save', {
        'store': 'fleet',
        'bytes': file['bytes'],
        'baseRevision': file['revision'],
      }),
      throwsA(refused('denied', 'read_only')),
    );
  });

  test('the OS unlock: the composite key opens the vaults; the lock drops '
      'every one', () async {
    await engine.unlockWithBundle(
      'primary',
      TomSecretsUnlockBundle(compositeKey: primaryCredentials().getHash()),
    );
    expect(engine.isLocked, isFalse);
    final keys = await engine.request('vaultKeys', {
      'stores': ['primary'],
    });
    final held = ((keys['stores']! as List).single as Map)['keys']! as Map;
    expect(held['compositeKey'], base64.encode(primaryCredentials().getHash()));
    expect(held.containsKey('password'), isFalse);
    await engine.request('lock');
    expect(engine.isLocked, isTrue);
    await expectLater(
      engine.request('vaultFile', {'store': 'team'}),
      throwsA(refused('locked')),
    );
    await expectLater(
      engine.unlockWithBundle(
        'primary',
        TomSecretsUnlockBundle(compositeKey: List.filled(32, 1)),
      ),
      throwsA(refused('denied', 'bad_password')),
    );
  });

  test('no network: the unlock says the vaults are only on GitHub', () async {
    final offline = newEngine(client: _Offline());
    addTearDown(offline.close);
    await expectLater(
      offline.request('unlock', {'password': demoPassword}),
      throwsA(
        isA<TomSecretsAdminException>()
            .having((e) => e.kind, 'kind', 'offline')
            .having((e) => e.message, 'message', contains('only on GitHub')),
      ),
    );
    expect(offline.isLocked, isTrue);
  });

  test('the refresh interval: 15 minutes by default, never below 5; the '
      'requests a phone does not do are unsupported', () async {
    expect(engine.settings.refreshMinutes, 15);
    final answer = await engine.request('settings.set', {
      'device': {'refreshMinutes': 1},
    });
    // protocol.md 6.3: `ok {id, nextUnlock[]}`.
    expect(answer['op'], 'ok');
    expect(answer['nextUnlock'], isEmpty);
    expect(engine.settings.refreshMinutes, 5);
    await expectLater(
      engine.request('approvals.list'),
      throwsA(refused('unsupported')),
    );
  });

  test('a save without a network stays in memory, shown as not written; the '
      'next refresh with the network writes it; the lock drops it', () async {
    final net = NetSwitch(server.client);
    final phone = newEngine(client: net);
    addTearDown(phone.close);
    final states = <Map<String, Object?>>[];
    phone.events.listen((e) {
      if (e['op'] == 'store_state') states.add(e);
    });
    await phone.request('unlock', {'password': demoPassword});

    Future<void> edit(String title) async {
      final file = await phone.request('vaultFile', {'store': 'team'});
      final opened = await KdbxFormat().read(
        base64.decode(file['bytes']! as String),
        teamCredentials(),
      );
      opened.body.rootGroup.addEntry(
        KdbxEntry.create(opened, opened.body.rootGroup)
          ..setString(KdbxKeyCommon.TITLE, PlainValue(title)),
      );
      await phone.request('save', {
        'store': 'team',
        'bytes': base64.encode(await opened.save()),
        'baseRevision': file['revision'],
      });
    }

    List<String?> titles(KdbxFile f) => [
      for (final e in f.body.rootGroup.entries)
        e.getString(KdbxKeyCommon.TITLE)?.getText(),
    ];

    net.down = true;
    await edit('Offline one');
    await edit('Offline two');
    await settle();
    int notPushed(Map<String, Object?> status) =>
        {
              for (final s in (status['stores']! as List).cast<Map>())
                s['name']: s['notPushed'],
            }['team']!
            as int;
    expect(notPushed(await phone.request('status')), 1);
    expect(states.last['notPushed'], 1);
    final held = await phone.request('vaultFile', {'store': 'team'});
    expect(
      titles(
        await KdbxFormat().read(
          base64.decode(held['bytes']! as String),
          teamCredentials(),
        ),
      ),
      containsAll(['Offline one', 'Offline two']),
    );
    expect(
      titles(await demo.fetch(demoTeam, teamCredentials())),
      isNot(contains('Offline one')),
    );

    // Still down: the refresh keeps it.
    await expectLater(phone.request('reload'), throwsA(refused('offline')));
    expect(notPushed(await phone.request('status')), 1);

    // mbp writes meanwhile; the network returns: merged and written.
    final mbp = await demo.fetch(demoTeam, teamCredentials());
    mbp.body.rootGroup.addEntry(
      KdbxEntry.create(mbp, mbp.body.rootGroup)
        ..setString(KdbxKeyCommon.TITLE, PlainValue('From mbp')),
    );
    await demo.put(demoTeam, mbp);
    net.down = false;
    await phone.request('reload');
    expect(notPushed(await phone.request('status')), 0);
    expect(
      titles(await demo.fetch(demoTeam, teamCredentials())),
      containsAll(['Offline one', 'Offline two', 'From mbp']),
    );

    // A change not written is dropped by the lock.
    net.down = true;
    await edit('Dropped');
    phone.lock();
    net.down = false;
    await phone.request('unlock', {'password': demoPassword});
    expect(notPushed(await phone.request('status')), 0);
    expect(
      titles(await demo.fetch(demoTeam, teamCredentials())),
      isNot(contains('Dropped')),
    );
  });
}
