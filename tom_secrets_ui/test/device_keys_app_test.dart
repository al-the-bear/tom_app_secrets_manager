// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Keys screen's outer formats (tsm_d15): "Use per-device keys" writes
/// a `.tsmx` vault in format 2 (a slot per device and one for a new
/// recovery key, shown once on the emergency sheet), "Back to the shared
/// key" writes it under its repository key alone again and cuts the
/// history; the vault's content is kept both ways. Against the fake
/// service; demo data only.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final class _Files implements TomSecretsFiles {
  final Map<String, Uint8List> saved = {};

  @override
  Future<({String name, Uint8List bytes})?> pick() async => null;

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    saved[name] = bytes;
    return true;
  }

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async => null;

  @override
  Future<Uint8List> read(String path) async => throw StateError(path);

  @override
  Future<bool> delete(String path) async => false;
}

const _repo = 'al-the-bear/demo-vaults';
const _secrets = 'github:$_repo/secrets.kdbx.tsmx';

void main() {
  late FakeService service;
  late _Files files;
  late String repoKey;
  late TomSecretsSlotKeyPair self;
  late TomSecretsSlotKeyPair other;

  setUp(() async {
    repoKey = TomSecretsRepositoryKey.generate().toBase64();
    self = await TomSecretsSlotKeyPair.generate();
    other = await TomSecretsSlotKeyPair.generate();
    final primary = await demoVault('primary', demoPassword, (f) {
      addEntry(f, 'Db/Main', password: 'demo-db-pw');
      TomSecretsPrimaryVaults(f).put(
        TomSecretsVaultKeys(
          name: 'secrets',
          locator: _secrets,
          password: 'secrets-demo-pw',
          outerKey: repoKey,
        ),
      );
    });
    final secrets = tomSecretsNewVault(
      tomSecretsVaultCredentials(password: 'secrets-demo-pw'),
      'secrets',
      argon2: testArgon2,
    );
    addEntry(secrets, 'Api/Key', password: 'demo-secrets-key');
    service =
        FakeService([
            FakeStore('primary', demoPassword, primary),
            FakeStore(
              'secrets',
              'secrets-demo-pw',
              await tomSecretsEncodeStored(
                _secrets,
                secrets,
                outerKey: repoKey,
              ),
              location: _secrets,
              outerKey: repoKey,
            ),
          ])
          ..selfSlot = self
          ..slotDevices = [self.publicKey, other.publicKey];
    files = _Files();
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> keysScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            files: files,
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.text('Keys'));
    await wait(tester, 5);
  }

  FakeStore secrets() => service.stores.firstWhere((s) => s.name == 'secrets');

  /// The entry Api/Key of [stored], opened by [device]'s slot or [keys].
  Future<String?> apiKey(
    WidgetTester tester,
    Uint8List stored, {
    TomSecretsSlotKeyPair? device,
    String? keys,
  }) async {
    final file = (await tester.runAsync(
      () => tomSecretsDecodeStored(
        _secrets,
        stored,
        tomSecretsVaultCredentials(password: 'secrets-demo-pw'),
        outerKey: keys,
        slots: device == null
            ? null
            : (TomSecretsSlotDirectory()..selfSecret = device.secret),
      ),
    ))!;
    final entry = file.body.rootGroup
        .getAllEntries()
        .where((e) => e.label == 'Key')
        .single;
    return entry.getString(KdbxKeyCommon.PASSWORD)?.getText();
  }

  testWidgets('to per-device keys: a server in server mode gets a slot only '
      'when it serves the vault (vaultKeys\' scoped devices)', (tester) async {
    final server = (await tester.runAsync(TomSecretsSlotKeyPair.generate))!;
    final elsewhere = (await tester.runAsync(TomSecretsSlotKeyPair.generate))!;
    service.slotScoped = {
      _secrets: [server.publicKey],
      'github:$_repo/other.kdbx.tsmx': [elsewhere.publicKey],
    };
    await keysScreen(tester);
    await tester.tap(find.byKey(const Key('tsm-device-keys-secrets')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-device-keys-go')));
    await wait(tester, 15);
    final up = secrets().stored;
    expect(tomSecretsOuterFormatOf(up), 2);
    expect(tomSecretsOuterKeyIds(up), contains(server.keyIdHex));
    expect(tomSecretsOuterKeyIds(up), isNot(contains(elsewhere.keyIdHex)));
    expect(await apiKey(tester, up, device: server), 'demo-secrets-key');
  });

  testWidgets('to per-device keys and back: the slots, the recovery key '
      'on the sheet, the content kept, the history cut on the way back', (
    tester,
  ) async {
    await keysScreen(tester);
    expect(find.byKey(const Key('tsm-shared-key-secrets')), findsNothing);
    expect(
      find.byKey(const Key('tsm-device-keys-primary')),
      findsNothing,
      reason: 'the primary has no outer encryption here',
    );
    await tester.tap(find.byKey(const Key('tsm-device-keys-secrets')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-device-keys-text'))),
          )
          .data,
      contains('recovery key is shown once'),
    );
    await tester.tap(find.byKey(const Key('tsm-device-keys-go')));
    await wait(tester, 15);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-device-keys-done'))),
          )
          .data,
      contains('uses per-device keys'),
    );
    expect(find.byKey(const Key('tsm-sheet-save')), findsOneWidget);

    final up = secrets().stored;
    expect(tomSecretsOuterFormatOf(up), 2);
    final recovery = tomSecretsOuterRecoveryOf(up)!;
    expect(
      tomSecretsOuterKeyIds(up),
      unorderedEquals([recovery.keyIdHex, self.keyIdHex, other.keyIdHex]),
    );
    expect(await apiKey(tester, up, device: other), 'demo-secrets-key');
    final refused = await tester.runAsync(() async {
      try {
        await tomSecretsOuterDecrypt(
          up,
          path: 'secrets.kdbx.tsmx',
          keys: [TomSecretsRepositoryKey.fromBase64(repoKey)],
        );
        return false;
      } on Object {
        return true;
      }
    });
    expect(refused, isTrue, reason: 'no slot for the repository key');
    // The primary's entry names the recovery key beside the repository key.
    final primary = (await tester.runAsync(
      () => KdbxFormat().read(
        service.stores.first.stored,
        tomSecretsVaultCredentials(password: demoPassword),
      ),
    ))!;
    final listed = TomSecretsPrimaryVaults(primary).byName('secrets')!;
    final text = TomSecretsOuterKeyText.parse(listed.outerKey);
    expect(text.repositoryKeys, [repoKey]);
    expect(text.recovery, recovery.toBase64());
    expect(text.selfSecrets, isEmpty, reason: 'no device secret is synced');

    // The sheet holds the recovery key.
    await tester.tap(find.byKey(const Key('tsm-sheet-save')));
    await wait(tester, 10);
    expect(files.saved, hasLength(1));
    await tester.tap(find.byKey(const Key('tsm-device-keys-close')));
    await tester.pumpAndSettle();

    // Back to the shared key.
    await tester.tap(find.byKey(const Key('tsm-shared-key-secrets')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-device-keys-go')));
    await wait(tester, 15);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-device-keys-done'))),
          )
          .data,
      contains('The history of $_repo is cut'),
    );
    final down = secrets().stored;
    expect(tomSecretsOuterFormatOf(down), 1);
    expect(tomSecretsOuterKeyIds(down), [
      TomSecretsRepositoryKey.fromBase64(repoKey).keyIdHex,
    ]);
    expect(await apiKey(tester, down, keys: repoKey), 'demo-secrets-key');
    expect(service.compactions.last, {'repository': _repo, 'retentionDays': 0});
    await tester.tap(find.byKey(const Key('tsm-device-keys-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-device-keys-secrets')), findsOneWidget);
  });
}
