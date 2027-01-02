// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Configuration entries in the app (protocol.md 5.13) against the
/// fake service: a `config` entry opens as configuration (its note, no
/// password, one-time code or protect buttons, its plain fields); an entry
/// holding a secret is not saved as a configuration entry. Demo data only.
library;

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
  late TomSecretsHost host;
  late TomSecretsEntryRequests requests;
  late String uuid;
  late String token;

  setUp(() async {
    final stores = await demoStores();
    final team = await demoVault('team', 'team-demo-pw', (f) {
      token = tomSecretsUuidHex(
        addEntry(f, 'Api/Token', password: 'demo-api-token').uuid,
      );
      final e = KdbxEntry.create(f, f.body.rootGroup)
        ..setString(KdbxKeyCommon.TITLE, PlainValue('Publisher'))
        ..setString(TomSecretsEntryFields.type, PlainValue('config'))
        ..setString(const KdbxKey('reverseDns'), PlainValue('org.example'));
      f.body.rootGroup.addEntry(e);
      uuid = tomSecretsUuidHex(e.uuid);
    });
    final service = FakeService([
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

  testWidgets('a config entry opens as configuration: its note and plain '
      'fields, no password, one-time code or protect button', (tester) async {
    await unlocked(tester);
    requests.request('team/~$uuid');
    await wait(tester, 5);
    expect(find.byKey(const Key('tsm-entry-config-note')), findsOneWidget);
    expect(find.byKey(const Key('tsm-generate')), findsNothing);
    expect(find.byIcon(Icons.lock_open), findsNothing);
    expect(find.byKey(const Key('tsm-attachment-add')), findsNothing);
    expect(find.byKey(const Key('tsm-otp-scan')), findsNothing);
    expect(
      find.widgetWithText(TextField, 'org.example'),
      findsWidgets,
      reason: 'the plain field is shown',
    );
  });

  testWidgets('a login with a password is not saved as a configuration '
      'entry', (tester) async {
    await unlocked(tester);
    requests.request('team/~$token');
    await wait(tester, 5);
    final session = tester
        .element(find.byKey(const Key('tsm-entry-editor')))
        .read<TomSecretsSession>();
    await tester.tap(find.byKey(const Key('tsm-entry-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configuration').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-save-entry')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('tsm-entry-editor')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('tsm-save-entry')));
    await wait(tester);
    expect(
      find.textContaining('A configuration entry holds no secret'),
      findsOneWidget,
    );
    final ref = tomSecretsEntryRefOf('team/~$token')!;
    expect(
      session.entryOf(ref)!.getString(TomSecretsEntryFields.type),
      isNull,
      reason: 'not saved',
    );
  });
}
