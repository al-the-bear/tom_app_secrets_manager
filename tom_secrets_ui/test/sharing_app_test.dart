// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Sharing screen against the fake service (part-sharing, phase C): the
/// member key made the first time the screen opens and kept in the primary
/// vault, its signing key recorded, shown as text, QR code and fingerprint,
/// copied and saved as a key file naming the signing key; members added
/// from a pasted key file with a signing key and from a file without one
/// (marked), a classical key marked for exports only, the refusals, a
/// member held without a signing key taking one, the fingerprint compared,
/// a member removed. Demo keys only.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Files implements TomSecretsFiles {
  ({String name, Uint8List bytes})? next;
  final List<({String name, Uint8List bytes})> saved = [];

  @override
  Future<({String name, Uint8List bytes})?> pick() async => next;

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    saved.add((name: name, bytes: bytes));
    return true;
  }

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async => null;

  @override
  Future<Uint8List> read(String path) async => Uint8List(0);

  @override
  Future<bool> delete(String path) async => false;
}

/// A classical age recipient filippo.io/age v1.3.2 made (demo).
const _classical =
    'age1vg68yht8qxg2p0tedkg4pp9f6tqu4zpm55n52zca7mzy0rw7lvwq73k9ju';

void main() {
  late FakeService service;
  late _Files files;
  late TomSecretsHost host;
  late TomSecretsMemberKey bob;
  late String bobSigning;
  final clipboard = <String>[];

  setUpAll(() async {
    bob = await TomSecretsMemberKey.generate();
    bobSigning = tomSecretsSigningKeyId(
      (await tomSecretsMemberSigningKey(bob)).publicKey,
    );
  });
  tearDownAll(() => bob.dispose());

  setUp(() async {
    final primary = await demoVault('primary', demoPassword, (f) {
      addEntry(f, 'Servers/Box', password: 'demo-box-pw');
    });
    service = FakeService([FakeStore('primary', demoPassword, primary)]);
    files = _Files();
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      files: files,
    );
    clipboard.clear();
  });

  Future<void> wait(WidgetTester tester, [int rounds = 5]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<TomSecretsSession> sharing(
    WidgetTester tester, {
    String scopePath = 'tom_secrets_ui',
  }) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await tester.pumpWidget(
      inScopePath(scopePath, () => TomSecretsApp(host: host)),
    );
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
    return tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
  }

  /// The primary vault as the service holds it now.
  Future<KdbxFile> stored() async => KdbxFormat().read(
    service.stores.single.stored,
    tomSecretsVaultCredentials(password: demoPassword),
  );

  testWidgets('the first visit makes the member key into the primary; it is '
      'shown, copied and saved as an age key file, and made only once', (
    tester,
  ) async {
    final session = await sharing(tester);
    final key = session.memberKeyRecipient!;
    expect(key.isHybrid, isTrue);
    expect(key.encoded, startsWith('age1pq1'));
    expect(service.saves, hasLength(1));

    final file = await stored();
    final entries = tomSecretsMemberKeyEntries(file);
    expect(entries, hasLength(1));
    final back = await tomSecretsMemberKeyOf(entries.single);
    expect(back.recipient, key);
    final signing = tomSecretsSigningKeyId(
      (await tomSecretsMemberSigningKey(back)).publicKey,
    );
    back.dispose();
    // The signing key's id is recorded with the key.
    expect(tomSecretsOwnSigningKeyOf(entries.single), signing);
    expect(session.memberSigningKeyId, signing);

    expect(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(
              find.byKey(const Key('tsm-member-key-fingerprint')),
            ),
          )
          .data,
      tomSecretsShortFingerprint(tomSecretsMemberCardFingerprint(key, signing)),
    );
    expect(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(find.byKey(const Key('tsm-member-key-text'))),
          )
          .data,
      session.memberCard,
    );
    expect(session.memberCard, contains('# signing-key: $signing'));
    expect(find.byKey(const Key('tsm-member-key-qr')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('tsm-member-key-copy')));
    await wait(tester, 2);
    expect(clipboard, [session.memberCard]);

    await tester.enterText(find.byKey(const Key('tsm-member-name')), 'Alice');
    await tester.tap(find.byKey(const Key('tsm-member-name-save')));
    await wait(tester, 5);
    expect(session.memberName, 'Alice');
    await tester.tap(find.byKey(const Key('tsm-member-key-save')));
    await wait(tester, 2);
    expect(files.saved.single.name, 'alice.age-recipient.txt');
    final published = tomSecretsReadMemberCards(
      utf8.decode(files.saved.single.bytes),
    );
    expect(published.single.recipient, key);
    expect(published.single.name, 'Alice');
    expect(published.single.signingKey, signing);

    // Leaving and opening Sharing again keeps the key.
    await tester.tap(find.text('Vaults'));
    await wait(tester, 2);
    await tester.tap(find.text('Sharing'));
    await wait(tester, 5);
    expect(tomSecretsMemberKeyEntries(await stored()), hasLength(1));
    expect(session.memberKeyRecipient, key);
  });

  testWidgets('members: a pasted key and a key file, a classical key for '
      'exports only, the refusals, the fingerprint compared, removed', (
    tester,
  ) async {
    final session = await sharing(tester);

    // Bob's key file, pasted, its fingerprint (with the signing key)
    // compared at once.
    await tester.tap(find.byKey(const Key('tsm-member-add')));
    await wait(tester, 2);
    await tester.enterText(
      find.byKey(const Key('tsm-add-member-key')),
      tomSecretsMemberCard(
        bob.recipient,
        name: 'Bob',
        signingKeyId: bobSigning,
      ),
    );
    await tester.pump();
    expect(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(
              find.byKey(const Key('tsm-add-member-fingerprint')),
            ),
          )
          .data,
      tomSecretsShortFingerprint(
        tomSecretsMemberCardFingerprint(bob.recipient, bobSigning),
      ),
    );
    expect(find.byKey(const Key('tsm-add-member-unsigned')), findsNothing);
    final go = find.byKey(const Key('tsm-add-member-go'));
    await tester.tap(find.byKey(const Key('tsm-add-member-checked')));
    await tester.pump();
    await tester.tap(go);
    await wait(tester, 5);
    expect(session.members.single.name, 'Bob');
    expect(session.members.single.checked, isNotNull);
    expect(session.members.single.signingKey, bobSigning);

    // Carol's classical key from a file: named by the file, exports only.
    files.next = (
      name: 'carol.age-recipient.txt',
      bytes: Uint8List.fromList(utf8.encode('# name: Carol\n$_classical\n')),
    );
    await tester.tap(find.byKey(const Key('tsm-member-add')));
    await wait(tester, 2);
    await tester.tap(find.byKey(const Key('tsm-add-member-open')));
    await wait(tester, 2);
    expect(find.byKey(const Key('tsm-add-member-classical')), findsOneWidget);
    expect(find.byKey(const Key('tsm-add-member-unsigned')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-add-member-go')));
    await wait(tester, 5);
    final carol = session.members.firstWhere((m) => m.name == 'Carol');
    expect(carol.canJoinSharedVaults, isFalse);
    expect(carol.checked, isNull);
    expect(find.textContaining('A classical key: for exports'), findsOneWidget);
    expect(
      find.byKey(Key('tsm-member-unsigned-${carol.recipient.fingerprint}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('tsm-member-unsigned-${bob.recipient.fingerprint}')),
      findsNothing,
    );

    // Refused: Bob again, the user's own key, a broken key.
    Future<String> refusal(String text) async {
      await tester.tap(find.byKey(const Key('tsm-member-add')));
      await wait(tester, 2);
      await tester.enterText(find.byKey(const Key('tsm-add-member-key')), text);
      await tester.enterText(
        find.byKey(const Key('tsm-add-member-name')),
        'Again',
      );
      await tester.pump();
      if (tester.widget<FilledButton>(inner<FilledButton>(go)).onPressed !=
          null) {
        await tester.tap(go);
        await wait(tester, 5);
      }
      final problem = tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-add-member-problem'))),
          )
          .data!;
      await tester.tap(find.text('Cancel'));
      await wait(tester, 2);
      return problem;
    }

    expect(await refusal(bob.recipient.encoded), contains('as Bob'));
    expect(
      await refusal(session.memberKeyRecipient!.encoded),
      'this is your own member key',
    );
    expect(await refusal('age1pq1broken'), contains('Bech32'));
    expect(session.members, hasLength(2));

    // Carol's fingerprint compared, then Carol removed.
    final fp = carol.recipient.fingerprint;
    await tester.tap(find.byKey(Key('tsm-member-check-$fp')));
    await wait(tester, 2);
    expect(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(
              find.byKey(const Key('tsm-check-fingerprint')),
            ),
          )
          .data,
      carol.recipient.shortFingerprint,
    );
    await tester.tap(find.byKey(const Key('tsm-check-same')));
    await wait(tester, 5);
    expect(
      session.members.firstWhere((m) => m.name == 'Carol').checked,
      isNotNull,
    );
    expect(find.byKey(Key('tsm-member-check-$fp')), findsNothing);

    await tester.tap(find.byKey(Key('tsm-member-remove-$fp')));
    await wait(tester, 2);
    await tester.tap(find.byKey(const Key('tsm-remove-member-go')));
    await wait(tester, 5);
    expect(session.members.map((m) => m.name), ['Bob']);
    expect(tomSecretsMembers(await stored()).map((m) => m.name), ['Bob']);
  });

  testWidgets('a member held without a signing key takes it from their key '
      'file, and is no longer marked', (tester) async {
    final session = await sharing(tester);
    Future<void> add(String text) async {
      await tester.tap(find.byKey(const Key('tsm-member-add')));
      await wait(tester, 2);
      await tester.enterText(find.byKey(const Key('tsm-add-member-key')), text);
      await tester.enterText(
        find.byKey(const Key('tsm-add-member-name')),
        'Bob',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-add-member-go')));
      await wait(tester, 5);
    }

    await add(bob.recipient.encoded);
    expect(session.members.single.signingKey, isNull);
    final marker = find.byKey(
      Key('tsm-member-unsigned-${bob.recipient.fingerprint}'),
    );
    expect(marker, findsOneWidget);

    await add(
      tomSecretsMemberCard(
        bob.recipient,
        name: 'Bob',
        signingKeyId: bobSigning,
      ),
    );
    expect(session.members, hasLength(1));
    expect(session.members.single.signingKey, bobSigning);
    expect(tomSecretsMembers(await stored()).single.signingKey, bobSigning);
    expect(marker, findsNothing);
  });

  group('texts and grades (tsm_i18n7)', () {
    Future<void> addBob(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('tsm-member-add')));
      await wait(tester, 2);
      await tester.enterText(
        find.byKey(const Key('tsm-add-member-key')),
        tomSecretsMemberCard(
          bob.recipient,
          name: 'Bob',
          signingKeyId: bobSigning,
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-add-member-go')));
      await wait(tester, 5);
    }

    testWidgets('the Sharing screen mounted under another scope reads its '
        'texts there', (tester) async {
      installTexts(at: ['a.b']);
      final session = await sharing(tester, scopePath: 'a.b');
      expect(find.text('Your member key'), findsOneWidget);
      expect(find.text('Members'), findsOneWidget);
      expect(find.textContaining('No members yet.'), findsOneWidget);
      await addBob(tester);
      expect(session.members.single.name, 'Bob');
      expect(
        find.text(
          '${session.members.single.shortFingerprint} · fingerprint not '
          'checked yet',
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    });

    testWidgets("a policy hides a member's remove button, makes the name "
        'read-only and refuses finishing a rotation', (tester) async {
      await installPolicy({
        'tom_secrets_ui.sharing.members.removeIconButton': 'none',
        'tom_secrets_ui.sharing.memberKey.nameField': 'read',
        'tom_secrets_ui.sharing.rotation.finishButton': 'none',
      });
      final session = await sharing(tester);
      await addBob(tester);
      final fp = session.members.single.recipient.fingerprint;
      expect(find.byKey(Key('tsm-member-$fp')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(Key('tsm-member-$fp')),
          matching: find.byIcon(Icons.delete_outline_rounded),
        ),
        findsNothing,
      );
      expect(
        absorbedAt(find.byKey(const Key('tsm-member-name'))),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('sharing.rotation.finishButton', () => ran = true)();
      expect(ran, isFalse);
    });
  });
}
