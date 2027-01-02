// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A generated entry's prompt (protocol.md 5.10) against the fake service:
/// what the program wants to create (the entry, its kind, dimensions and
/// purpose, that it receives no value), answered once (create or replace)
/// or never, with no lasting choice; a replacement says the old value stops
/// working. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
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

Map<String, Object?> _generatePrompt(
  String id, {
  bool replace = false,
  Map<String, String> dimensions = const {},
}) => {
  'approvalId': id,
  'host': 'demo-host',
  'identity': {
    'kind': 'exe',
    'exe': '/usr/local/bin/deploykit',
    'args': ['setup', 'shop'],
    'cwd': '/home/demo/shop',
  },
  'refs': ['team/Deploy/Jwt key'],
  'resolved': [
    {'store': 'team', 'path': 'Deploy/Jwt key', 'kind': 'login'},
  ],
  'confirmOnly': true,
  'generate': {
    'ref': 'team/Deploy/Jwt key',
    'store': 'team',
    'path': 'Deploy/Jwt key',
    'kind': 'ec',
    'purpose': 'demo: the shop\'s JWT signing key',
    'replace': replace,
    if (dimensions.isNotEmpty) 'dimensions': dimensions,
  },
};

void main() {
  late FakeService service;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      window: _Window(),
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

  testWidgets('a new secret: the entry, its kind, dimensions and purpose; '
      'created once, no lasting choice', (tester) async {
    await unlocked(tester);
    service.ask(_generatePrompt('a-1', dimensions: {'env': 'prod'}));
    await wait(tester);
    expect(
      find.text('A program asks to create the secret team/Deploy/Jwt key'),
      findsOneWidget,
    );
    final section = find.byKey(const Key('tsm-approval-generate'));
    for (final text in [
      'A new secret',
      'team/Deploy/Jwt key',
      'ec',
      'env:prod',
      'demo: the shop\'s JWT signing key',
    ]) {
      expect(
        find.descendant(of: section, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    expect(find.byKey(const Key('tsm-approval-generate-note')), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-approval-generate-replace')),
      findsNothing,
    );
    expect(find.byKey(const Key('tsm-approval-confirm-only')), findsNothing);
    expect(find.byKey(const Key('tsm-approval-decision-always')), findsNothing);
    expect(find.byKey(const Key('tsm-approval-decision-folder')), findsNothing);
    expect(find.text('Create it'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, {
      'approvalId': 'a-1',
      'decision': 'once',
      'secret': 'ref',
    });
  });

  testWidgets('a replacement says the value in use stops working; refused', (
    tester,
  ) async {
    await unlocked(tester);
    service.ask(_generatePrompt('a-2', replace: true));
    await wait(tester);
    expect(
      find.text('A program asks to replace the value of team/Deploy/Jwt key'),
      findsOneWidget,
    );
    expect(find.text('A new value for this secret'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-approval-generate-replace')),
      findsOneWidget,
    );
    expect(find.text('Replace it'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-never')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['decision'], 'never');
  });
}
