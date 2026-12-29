// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Shared vaults on a tsm server in the app against the fake
/// service (protocol.md 6.4, 6.17): "On a tsm server" in the new shared
/// vault dialog (the server's words compared) creates the vault with a key
/// of its own there, carried in its recipients file and listed in the
/// primary, never the realm key of the user's other vaults; another
/// person's shared vault joined by its `tsm:` location after its server's
/// words were compared, its own key listed from the recipients file; a
/// shared vault moved to a tsm server takes its recipients file along,
/// written with a new key of its own. The real server is
/// tom_secrets_service's `tsm_shared_vault_test.dart`. Demo keys only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomFilledButton;
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

/// A demo server identity key (base64), pasted as an operator gives it.
final String _serverKey = base64.encode(
  Uint8List.fromList(List.filled(1984, 9)),
);
const _server = 'https://tsm.example.org';

void main() {
  late FakeService service;
  late TomSecretsHost host;
  late TomSecretsMemberKey bob;

  setUpAll(() async => bob = await TomSecretsMemberKey.generate());
  tearDownAll(() => bob.dispose());

  setUp(() async {
    final primary = await demoVault('primary', demoPassword, (f) {
      addEntry(f, 'Servers/Box', password: 'demo-box-pw');
    });
    service = FakeService([FakeStore('primary', demoPassword, primary)]);
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 5]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
  }

  Future<void> type(WidgetTester tester, Key key, String text) async {
    final field = find.byKey(key);
    await tester.ensureVisible(field);
    await tester.enterText(
      find
              .descendant(of: field, matching: find.byType(TextField))
              .evaluate()
              .isEmpty
          ? field
          : find.descendant(of: field, matching: find.byType(TextField)),
      text,
    );
    await tester.pump();
  }

  Future<TomSecretsSession> sharing(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.text('Sharing'));
    await wait(tester, 15);
    final session = tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
    await tester.runAsync(() async {
      await session.setMemberName('Alice');
      await session.addMember('Bob', bob.recipient);
    });
    await wait(tester, 5);
    return session;
  }

  /// The server's fields of the dialog: its address, the key pasted, read,
  /// its words confirmed.
  Future<void> compareWords(WidgetTester tester) async {
    await type(tester, const Key('tsm-server-address'), _server);
    await type(tester, const Key('tsm-server-key'), _serverKey);
    await tap(tester, find.byKey(const Key('tsm-server-read')));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-server-words')), findsOneWidget);
    await tap(tester, find.byKey(const Key('tsm-server-words-same')));
    await tester.pump();
  }

  testWidgets('a new shared vault on a tsm server gets a key of its own '
      'there, in its recipients file and in the primary', (tester) async {
    final session = await sharing(tester);
    await tap(tester, find.byKey(const Key('tsm-shared-new')));
    await wait(tester, 2);
    await tester.enterText(
      find.byKey(const Key('tsm-shared-new-name')),
      'crew',
    );
    await tap(tester, find.byKey(const Key('tsm-shared-new-place')));
    await wait(tester, 2);
    await tap(tester, find.text('On a tsm server').last);
    await wait(tester, 2);
    expect(
      find.textContaining('every member is a device of that client'),
      findsOneWidget,
    );
    await compareWords(tester);
    await type(tester, const Key('tsm-server-client'), 'acme');
    await type(tester, const Key('tsm-server-realm'), 'main');
    await tap(
      tester,
      find.byKey(Key('tsm-shared-new-member-${bob.recipient.fingerprint}')),
    );
    await tester.pump();
    await tap(tester, find.byKey(const Key('tsm-shared-new-go')));
    await wait(tester, 15);

    final created = service.creations.single;
    const location = 'tsm:$_server/acme/main/crew.kdbx';
    expect(created['location'], location);
    expect(created['serverIdentity'], _serverKey);
    final shared = (created['sharedKey']! as Map).cast<String, Object?>();
    expect(shared['device'], startsWith(tomSecretsSharedRealmDevicePrefix));
    final read = await tester.runAsync(
      () =>
          tomSecretsReadRecipientsFile(service.recipientsFiles[location]!, bob),
    );
    expect(read!.server!.identity, _serverKey);
    expect(read.server!.device, shared['device']);
    expect(read.server!.seeds, shared['seeds']);
    final listed = TomSecretsPrimaryVaults(
      session.vaults.first.file,
    ).byName('crew')!;
    expect(listed.realmDevice, shared['device']);
    expect(listed.serverIdentity, _serverKey);

    // Bob removed: a new key of its own on the server in the primary and
    // the recipients file, which replaces the old one as the vault is saved.
    await tester.runAsync(
      () => session.removeSharedVaultMember('crew', bob.recipient),
    );
    await wait(tester, 5);
    final after = TomSecretsPrimaryVaults(
      session.vaults.first.file,
    ).byName('crew')!;
    expect(after.realmDevice, startsWith(tomSecretsSharedRealmDevicePrefix));
    expect(after.realmDevice, isNot(shared['device']));
    expect(after.realmKey, isNot(shared['seeds']));
    expect(after.serverIdentity, _serverKey);
  });

  testWidgets('another person\'s shared vault on a tsm server is joined '
      'once its server\'s words were compared', (tester) async {
    final session = await sharing(tester);
    const location = 'tsm:$_server/acme/main/team.kdbx';
    final server = tomSecretsNewSharedVaultServer(_serverKey);
    final keys = TomSecretsSharedVaultKeys.generate(
      'team',
      members: [
        (name: 'Bob', recipient: bob.recipient),
        (name: 'Alice', recipient: session.memberKeyRecipient!),
      ],
      server: server,
    );
    service.recipientsFiles[location] = (await tester.runAsync(
      () => tomSecretsWriteRecipientsFile(keys),
    ))!;
    await tap(tester, find.byKey(const Key('tsm-shared-join')));
    await wait(tester, 2);
    await type(tester, const Key('tsm-shared-join-location'), location);
    expect(find.byKey(const Key('tsm-shared-join-token')), findsNothing);
    final go = tester.widget<TomFilledButton>(
      find.byKey(const Key('tsm-shared-join-go')),
    );
    expect(go.onPressed, isNull, reason: 'the words are compared first');
    // The address comes from the location; the key is pasted.
    await type(tester, const Key('tsm-server-key'), _serverKey);
    await tap(tester, find.byKey(const Key('tsm-server-read')));
    await wait(tester, 3);
    await tap(tester, find.byKey(const Key('tsm-server-words-same')));
    await tester.pump();
    await tap(tester, find.byKey(const Key('tsm-shared-join-go')));
    await wait(tester, 15);
    expect(service.recipientReads.last['serverIdentity'], _serverKey);
    final listed = TomSecretsPrimaryVaults(
      session.vaults.first.file,
    ).byName('team');
    expect(listed!.locator, location);
    expect(listed.realmDevice, server.device);
    expect(listed.realmKey, server.seeds);
    expect(listed.serverIdentity, _serverKey);
  });

  testWidgets('a shared vault moves to a tsm server with its recipients '
      'file, written with a key of its own there', (tester) async {
    final session = await sharing(tester);
    await tester.runAsync(
      () => session.createSharedVault(
        const TomSecretsNewVaultSpec(
          name: 'crew',
          kind: TomSecretsVaultKind.shared,
          place: TomSecretsNewVaultPlace.besidePrimary,
        ),
        [session.members.single],
      ),
    );
    await wait(tester, 5);
    const to = 'tsm:$_server/acme/main/crew.kdbx';
    await tester.runAsync(
      () => session.relocateVault('crew', to, serverIdentity: _serverKey),
    );
    final moved = service.relocations.single;
    final shared = (moved['sharedKey']! as Map).cast<String, Object?>();
    expect(shared['device'], startsWith(tomSecretsSharedRealmDevicePrefix));
    final read = await tester.runAsync(
      () => tomSecretsReadRecipientsFile(service.recipientsFiles[to]!, bob),
    );
    expect(read!.server!.device, shared['device']);
    expect(read.server!.identity, _serverKey);
  });

  testWidgets('a shared vault\'s menu offers the move', (tester) async {
    final session = await sharing(tester);
    await tester.runAsync(
      () => session.createSharedVault(
        const TomSecretsNewVaultSpec(
          name: 'crew',
          kind: TomSecretsVaultKind.shared,
          place: TomSecretsNewVaultPlace.besidePrimary,
        ),
        [session.members.single],
      ),
    );
    await wait(tester, 5);
    await tester.tap(find.text('Vaults'));
    await wait(tester, 10);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-vault-crew')),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-vault-move-crew')), findsOneWidget);
  });
}
