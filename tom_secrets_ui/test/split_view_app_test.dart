// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A split view in the app (protocol.md 6.21): a tsm server showed
/// devices different versions of a vault, so the vault and Status say
/// nothing is written, the app needs attention, and the question lists what
/// each device was shown and keeps one head or this device's copy. A
/// `split_view` event raises it while the app runs. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final _ours = 'a1' * 32;
final _theirs = 'b2' * 32;

Map<String, Object?> _split() => {
  'realm': 'default',
  'server': '9e' * 32,
  'client': 'demo-family',
  'serverRealm': 'main',
  'vault': 'team.kdbx',
  'store': 'team',
  'held': _ours,
  'reason': 'fork',
  'heads': [
    {
      'server': '9e' * 32,
      'client': 'demo-family',
      'realm': 'main',
      'vault': 'team.kdbx',
      'version': '7',
      'blob': _ours,
      'device': 'mbp',
      'time': '2026-12-16T09:00:00Z',
    },
    {
      'server': '9e' * 32,
      'client': 'demo-family',
      'realm': 'main',
      'vault': 'team.kdbx',
      'version': '7',
      'blob': _theirs,
      'device': 'phone',
      'time': '2026-12-16T09:01:00Z',
    },
  ],
  'raised': '2026-12-16T09:02:00Z',
  'resolved': false,
};

void main() {
  late FakeService service;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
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

  TomSecretsServiceConnection connection(WidgetTester tester) => tester
      .element(find.byKey(const Key('tsm-rail')))
      .read<TomSecretsServiceConnection>();

  testWidgets('the vault and Status say the server showed different '
      'versions; keeping the other head answers splitView.resolve with its '
      'blob', (tester) async {
    service.splitViews.add(_split());
    await unlocked(tester);
    expect(find.byKey(const Key('tsm-split-view-team')), findsOneWidget);
    expect(connection(tester).needsAttention, isTrue);
    expect(connection(tester).splitViewOf('team')?['reason'], 'fork');

    await tester.tap(find.text('Status'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-status-split-view-team')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-split-view-question')), findsOneWidget);
    expect(find.textContaining('mbp: version 7, a1a1a1'), findsOneWidget);
    expect(find.textContaining("(this device's copy)"), findsOneWidget);
    expect(find.textContaining('phone: version 7, b2b2b2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-split-view-keep-1')));
    await wait(tester);
    expect(service.splitResolutions.single, {'store': 'team', 'keep': _theirs});
    expect(find.byKey(const Key('tsm-split-view-question')), findsNothing);
    expect(connection(tester).splitViews, isEmpty);
  });

  testWidgets('a split_view event raises it while the app runs; keeping '
      'this device\'s copy sends no blob', (tester) async {
    await unlocked(tester);
    expect(connection(tester).splitViews, isEmpty);
    final split = _split();
    service.splitViews.add(split);
    service.emit({'op': 'split_view', ...split});
    await wait(tester);
    expect(find.byKey(const Key('tsm-split-view-team')), findsOneWidget);
    await tester.tap(find.text('Status'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-status-split-view-team')));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-split-view-keep-own')));
    await wait(tester);
    expect(service.splitResolutions.single, {'store': 'team'});
    expect(connection(tester).splitViews, isEmpty);
  });
}
