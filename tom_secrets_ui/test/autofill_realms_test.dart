// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Fills across realms in the desktop app (protocol.md 6.15), against the
/// fake service holding a further realm: the macOS AutoFill snapshot holds
/// the personal and shared logins of every unlocked realm, each naming its
/// realm (a further realm's ids prefixed `<realm>:`), never a system
/// vault's; a realm locked on its own drops its logins, the lock of every
/// realm removes the snapshot; Windows' passkey list names each passkey's
/// realm once more than one realm is unlocked. Demo data only.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

const _workPassword = 'work-demo-pw';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _AutofillPort implements TomSecretsAutofillPort {
  final List<(Uint8List, String)> keys = [];
  final List<Uint8List> snapshots = [];
  int removed = 0;

  @override
  Future<TomSecretsAutofillState> state() async =>
      const TomSecretsAutofillState(available: true, providerEnabled: true);

  @override
  Future<void> storeKey(Uint8List key, String keyId) async =>
      keys.add((Uint8List.fromList(key), keyId));

  @override
  Future<void> writeSnapshot(Uint8List sealed) async =>
      snapshots.add(Uint8List.fromList(sealed));

  @override
  Future<void> remove() async => removed++;

  @override
  Future<void> setIdentities(List<TomSecretsAutofillIdentity> list) async {}

  @override
  Future<void> openSettings() async {}

  @override
  Future<List<({String id, TomSecretsPasskey passkey})>>
  pendingPasskeys() async => const [];

  @override
  Future<void> clearPendingPasskeys(List<String> ids) async {}
}

final class _WindowsPort implements TomSecretsWindowsPasskeysPort {
  final List<List<TomSecretsWindowsPasskeyName>> synced = [];

  @override
  Future<TomSecretsWindowsPasskeysStatus> status() async =>
      TomSecretsWindowsPasskeysStatus.enabled;

  @override
  Future<void> register() async {}

  @override
  Future<void> unregister() async {}

  @override
  Future<void> syncCredentials(
    List<TomSecretsWindowsPasskeyName> names,
  ) async => synced.add(names);
}

void main() {
  late FakeService service;
  late FakeService work;
  late _AutofillPort autofill;
  late _WindowsPort windows;

  setUp(() async {
    service = FakeService(await demoStores());
    final key = await tomSecretsCreatePasskey(
      rpId: 'mail.example.com',
      userHandle: Uint8List.fromList(const [7, 7, 7]),
      userName: 'work-user',
    );
    final primary = await demoVault('primary', _workPassword, (f) {
      addEntry(
        f,
        'Work mail',
        password: 'work-mail-pw',
        fields: {'UserName': 'work-user', 'URL': 'https://mail.example.com'},
      );
      tomSecretsKeepPasskey(f, key.passkey);
    });
    // A system vault of the realm: its login is never offered.
    final fleet = await demoVault('fleet', 'fleet-demo-pw', (f) {
      TomSecretsMetadata(kind: TomSecretsVaultKind.system).writeTo(f);
      addEntry(
        f,
        'Fleet mail',
        password: 'fleet-mail-pw',
        fields: {'UserName': 'fleet', 'URL': 'https://mail.example.com'},
      );
    });
    work = FakeService([
      FakeStore('primary', _workPassword, primary),
      FakeStore('fleet', 'fleet-demo-pw', fleet),
    ], masterPassword: _workPassword);
    service.addRealm('work', work);
    autofill = _AutofillPort();
    windows = _WindowsPort();
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlock(WidgetTester tester, String password) async {
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      password,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  Future<Map<String, Object?>> lastDocument(WidgetTester tester) async {
    final (key, _) = autofill.keys.last;
    final opened = await tester.runAsync(
      () => TomSecretsAutofillSnapshot.open(autofill.snapshots.last, key),
    );
    return opened!.document;
  }

  Future<Map<String, Object?>> documentUntil(
    WidgetTester tester,
    bool Function(Map<String, Object?> document) done,
  ) async {
    var document = await lastDocument(tester);
    for (var i = 0; i < 60 && !done(document); i++) {
      await wait(tester, 1);
      document = await lastDocument(tester);
    }
    return document;
  }

  Map<String, Object?> realmsOf(Map<String, Object?> document) => {
    for (final e in (document['entries']! as List).cast<Map>())
      e['title'] as String: e['realm'],
  };

  testWidgets('the snapshot holds every unlocked realm\'s logins with their '
      'realm, no system vault\'s; a realm locked alone drops its logins; '
      'Windows names each passkey\'s realm', (tester) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(
        'tom_secrets_ui',
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
            autofill: autofill,
            windowsPasskeys: windows,
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await unlock(tester, demoPassword);
    var document = await lastDocument(tester);
    expect(realmsOf(document), {'Main': 'default'});
    expect(
      (document['entries']! as List).cast<Map>().single['id'],
      startsWith('primary/~'),
    );

    // The work realm unlocked (and worked in): its logins join, labelled.
    await tester.tap(find.byKey(const Key('tsm-realm-work')));
    await wait(tester, 5);
    await unlock(tester, _workPassword);
    document = await documentUntil(tester, (d) => realmsOf(d).length == 2);
    expect(realmsOf(document), {'Main': 'default', 'Work mail': 'work'});
    final workMail = (document['entries']! as List).cast<Map>().singleWhere(
      (e) => e['realm'] == 'work',
    );
    expect(workMail['id'], startsWith('work:primary/~'));
    expect(workMail['password'], 'work-mail-pw');
    expect(document.toString(), isNot(contains('fleet-mail-pw')));
    final passkey = (document['passkeys']! as List).cast<Map>().single;
    expect(passkey['realm'], 'work');
    expect(passkey['id'], startsWith('work:primary/~'));
    // Windows' list: the passkey's title names its realm.
    for (var i = 0; i < 40 && windows.synced.isEmpty; i++) {
      await wait(tester, 1);
    }
    expect(windows.synced.last.single.rpName, endsWith(' · work'));
    expect(autofill.keys, hasLength(1), reason: 'one key while unlocked');

    // The work realm locked on its own: its logins go, the default realm's
    // stay, the snapshot is not removed.
    final removedBefore = autofill.removed;
    work.locked = true;
    work.emit({'op': 'locked'});
    document = await documentUntil(tester, (d) => realmsOf(d).length == 1);
    expect(realmsOf(document), {'Main': 'default'});
    expect(document['passkeys'], isEmpty);
    expect(autofill.removed, removedBefore);

    // The lock of every realm removes the snapshot.
    await tester.runAsync(() => service.request('lock'));
    await wait(tester, 6);
    expect(autofill.removed, removedBefore + 1);
  });
}
