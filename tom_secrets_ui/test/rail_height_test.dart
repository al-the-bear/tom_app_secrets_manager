// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The navigation rail at short windows (tsm_ux11): down to the desktop
/// window's minimum size (960 x 600, `tom_secrets_desktop`'s shell) the
/// rail does not overflow, scrolls, and every destination is reachable and
/// opens its screen. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

/// The rail's destinations, in order.
const _destinations = [
  'Vaults',
  'Environments',
  'Conflicts',
  'Clients',
  'Proposals',
  'Health',
  'Keys',
  'Pairing',
  'Servers',
  'Sharing',
  'Import',
  'Settings',
  'Status',
];

void main() {
  late FakeService service;

  setUp(() async {
    service = FakeService(await demoStores());
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  // The window's minimum (tom_secrets_desktop) and the height the overflow
  // was seen at.
  for (final size in const [Size(960, 600), Size(1280, 718)]) {
    testWidgets('at ${size.width.toInt()} x ${size.height.toInt()} the rail '
        'does not overflow, scrolls, and every destination opens its screen', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inPackage(
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: FakeHost(service),
              preferences: TomSecretsMemoryPreferences(),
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
      expect(tester.takeException(), isNull, reason: 'no overflow');

      final rail = find.byKey(const Key('tsm-rail'));
      final railBox = tester.getRect(rail);
      expect(
        railBox.height,
        greaterThan(size.height),
        reason: 'more destinations than fit: the rail is taller and scrolls',
      );
      final scrollable = find.ancestor(
        of: rail,
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsOneWidget);

      for (final (i, label) in _destinations.indexed) {
        final destination = find.descendant(
          of: rail,
          matching: find.text(label),
        );
        await tester.scrollUntilVisible(
          destination,
          60,
          scrollable: scrollable.first,
        );
        await tester.pumpAndSettle();
        final at = tester.getRect(destination);
        expect(
          at.bottom,
          lessThanOrEqualTo(size.height),
          reason: '$label is on the screen',
        );
        await tester.tap(destination);
        await tester.pumpAndSettle();
        await wait(tester, 1);
        expect(
          tester.widget<NavigationRail>(rail).selectedIndex,
          i,
          reason: '$label opened',
        );
        expect(tester.takeException(), isNull, reason: 'no overflow at $label');
      }
    });
  }
}
