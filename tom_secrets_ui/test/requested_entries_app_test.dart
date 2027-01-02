// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Requested entries in the app (protocol.md 5.11) against the fake
/// service: an entry a program requested (written as the service writes
/// it) is listed on the Proposals screen with who asked, why and each
/// field, counted in the rail's badge; "Fill it" and its `tsm-entry:` link
/// open it in the entry editor, whose banner names the request; once every
/// field is filled it leaves the list. Demo data only.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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

final class _Window implements TomSecretsWindowHost {
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> quit() async {}
}

void main() {
  late FakeService service;
  late TomSecretsHost host;
  late TomSecretsEntryRequests requests;
  late String uuid;

  setUp(() async {
    final stores = await demoStores();
    final team = await demoVault('team', 'team-demo-pw', (f) {
      addEntry(f, 'Api/Token', password: 'demo-api-token');
      uuid = tomSecretsWriteRequest(
        f,
        TomSecretsGenerationTarget(store: 'team', path: ['Publish', 'Npm']),
        TomSecretsEntryRequest(
          program: '/usr/local/bin/deploykit',
          client: 'deploykit',
          purpose: 'demo: publish to npm',
          at: DateTime.utc(2027, 1, 2, 10),
          fields: const [
            TomSecretsRequestedField(
              name: 'Token',
              kind: TomSecretsRequestedFieldKind.secret,
              label: 'npm token',
              hint: 'npmjs.com > Access Tokens',
            ),
            TomSecretsRequestedField(
              name: 'service-account.json',
              kind: TomSecretsRequestedFieldKind.file,
            ),
          ],
        ),
      ).uuid;
    });
    service = FakeService([
      stores.first,
      FakeStore('team', 'team-demo-pw', team),
    ]);
    requests = TomSecretsEntryRequests();
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      window: _Window(),
      entryRequests: requests,
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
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
  }

  String titleShown(WidgetTester tester) => tester
      .widget<TextField>(
        find
            .descendant(
              of: find.byKey(const Key('tsm-field-title')),
              matching: find.byType(TextField),
            )
            .first,
      )
      .controller!
      .text;

  testWidgets('listed on Proposals with who asked, why and each field; the '
      'badge counts it; Fill it opens it with its banner', (tester) async {
    await unlocked(tester);
    final badge = tester.widget<Badge>(
      find.byKey(const Key('tsm-proposals-badge')),
    );
    expect(badge.isLabelVisible, isTrue);
    await tester.tap(find.text('Proposals'));
    await wait(tester);
    final card = find.byKey(Key('tsm-requested-team-$uuid'));
    expect(card, findsOneWidget);
    for (final text in [
      'team/Publish/Npm',
      'Requested by deploykit for demo: publish to npm',
      'npm token: to fill in',
      'service-account.json: to fill in',
    ]) {
      expect(
        find.descendant(of: card, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    await tester.tap(find.byKey(Key('tsm-requested-fill-team-$uuid')));
    await wait(tester, 5);
    expect(titleShown(tester), 'Npm');
    final banner = find.byKey(const Key('tsm-entry-requested'));
    expect(banner, findsOneWidget);
    expect(
      find.descendant(
        of: banner,
        matching: find.text(
          'deploykit asks you to fill this entry: demo: publish to npm',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: banner,
        matching: find.text('npmjs.com > Access Tokens'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tsm-entry-requested-attach-service-account.json')),
      findsOneWidget,
    );
  });

  testWidgets('the tsm-entry link opens the entry; filled, it leaves the '
      'list', (tester) async {
    await unlocked(tester);
    requests.request('tsm-entry:team/~$uuid');
    await wait(tester, 5);
    expect(titleShown(tester), 'Npm');

    final session = tester
        .element(find.byKey(const Key('tsm-entry-editor')))
        .read<TomSecretsSession>();
    final ref = tomSecretsEntryRefOf('team/~$uuid')!;
    await tester.runAsync(() async {
      await session.setField(ref, 'Token', 'demo-npm-token');
      await session.updateEntry(
        ref,
        (e) => e.createBinary(
          isProtected: true,
          name: 'service-account.json',
          bytes: Uint8List.fromList('{}'.codeUnits),
        ),
      );
    });
    await wait(tester);
    expect(session.requestedEntries, isEmpty);
    await tester.tap(find.text('Proposals'));
    await wait(tester);
    expect(find.byKey(Key('tsm-requested-team-$uuid')), findsNothing);
  });
}
