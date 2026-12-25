// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The layout of Settings › This machine › "The service locks" at the
/// desktop size of 1440×900: its three lock modes each on one line, inside
/// the button, with Touch ID and with Windows Hello as the OS unlock. Drawn
/// in the fonts the app uses (Roboto from the Flutter SDK), not the square
/// test font, whose widths say nothing about the real layout. Against the
/// fake service; demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_secrets_ui/screenshots.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  setUpAll(tomSecretsLoadScreenshotFonts);

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  for (final unlock in const ['Touch ID', 'Windows Hello']) {
    testWidgets('the three lock modes show on one line each at 1440×900 '
        'with $unlock', (tester) async {
      tester.view.physicalSize = TomSecretsScreenshotSizes.desktop;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final stores = await demoStores();
      await tester.pumpWidget(
        inPackage(
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: FakeHost(FakeService(stores)),
              preferences: TomSecretsMemoryPreferences(),
              osUnlock: TomSecretsOsUnlockHost(
                store: TomInMemoryGatedSecretStore(),
                label: unlock,
              ),
            ),
          ),
        ),
      );
      await wait(tester, 2);
      await tester.enterText(
        find.byKey(const Key('tsm-unlock-passphrase')),
        demoPassword,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock')));
      await wait(tester, 10);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await wait(tester, 4);

      final button = find.byKey(const Key('tsm-settings-lock'));
      expect(button, findsOneWidget);
      final frame = tester.getRect(button);
      final labels = find.descendant(of: button, matching: find.byType(Text));
      final texts = [for (final t in tester.widgetList<Text>(labels)) t.data];
      expect(texts, [
        '(b) when idle',
        '(a) never',
        '(c) idle or screen lock',
      ], reason: 'the OS unlock offers (c)');

      final rects = <Rect>[];
      for (final text in texts) {
        final label = find.descendant(of: button, matching: find.text(text!));
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: label, matching: find.byType(RichText)),
        );
        // The same text laid out without a width limit is one line.
        final oneLine = TextPainter(
          text: paragraph.text,
          textDirection: TextDirection.ltr,
          textScaler: paragraph.textScaler,
        )..layout();
        addTearDown(oneLine.dispose);
        expect(oneLine.computeLineMetrics(), hasLength(1));
        expect(
          paragraph.size.height,
          oneLine.height,
          reason: '"$text" is not wrapped',
        );
        expect(paragraph.size.width, greaterThanOrEqualTo(oneLine.width));
        expect(paragraph.didExceedMaxLines, isFalse);
        final rect = tester.getRect(label);
        rects.add(rect);
        expect(
          rect.left >= frame.left + 8 && rect.right <= frame.right - 8,
          isTrue,
          reason: '"$text" keeps clear of the button\'s edges: $rect in $frame',
        );
        expect(rect.top >= frame.top && rect.bottom <= frame.bottom, isTrue);
      }
      // One row: the same line for all three, left to right, not touching.
      expect(rects.map((r) => r.center.dy).toSet(), hasLength(1));
      expect(rects[0].right + 8 <= rects[1].left, isTrue);
      expect(rects[1].right + 8 <= rects[2].left, isTrue);
      // The note below names the OS unlock; the button does not.
      expect(find.textContaining(unlock), findsWidgets);
    });
  }
}
