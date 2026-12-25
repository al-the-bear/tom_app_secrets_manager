// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The protected field (tsm_ux3): a masked field takes a paste — the
/// shortcut on macOS, Windows and Linux, the context menu, the phone's
/// long-press menu — and stays masked; its value cannot be copied or cut out
/// of it (the menu offers Paste and Select all only); a revealed field
/// behaves as a normal text field. Demo values only.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/src/widgets/protected_field.dart';
import 'support/scope.dart';

final class _Port implements TomClipboardPort {
  final List<String> placed = [];

  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async {
    placed.add(text);
    return TomClipboardReceipt(text);
  }

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

void main() {
  // The system clipboard, as the text field reaches it.
  String? system;

  setUp(() {
    system = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.setData':
              system = (call.arguments as Map)['text'] as String?;
              return null;
            case 'Clipboard.getData':
              return system == null ? null : {'text': system};
            case 'Clipboard.hasStrings':
              return {'value': system != null};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  late TextEditingController controller;
  late TomSecretsRevealController reveal;
  late _Port port;

  Future<void> pump(WidgetTester tester, {String text = ''}) async {
    controller = TextEditingController(text: text);
    reveal = TomSecretsRevealController();
    port = _Port();
    addTearDown(controller.dispose);
    addTearDown(reveal.dispose);
    await tester.pumpWidget(
      inPackage(
        () => MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(40),
              child: TomSecretsProtectedField(
                name: 'Password',
                label: 'Password',
                controller: controller,
                reveal: reveal,
                clipboard: TomProtectedClipboard(port: port),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('tsm-field-Password')));
    await tester.pump();
  }

  bool obscured(WidgetTester tester) => tester
      .widget<TextField>(
        inner<TextField>(find.byKey(const Key('tsm-field-Password'))),
      )
      .obscureText;

  /// The platform's shortcut modifier: Command on macOS, else Control.
  LogicalKeyboardKey modifier() => defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.meta
      : LogicalKeyboardKey.control;

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(modifier());
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier());
    await tester.pump();
  }

  final desktops = TargetPlatformVariant(const {
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  });

  testWidgets(
    'the paste shortcut puts the clipboard into a masked field, which stays '
    'masked',
    (tester) async {
      await pump(tester);
      system = 'demo-pasted-pw';
      await chord(tester, LogicalKeyboardKey.keyV);
      expect(controller.text, 'demo-pasted-pw');
      expect(obscured(tester), isTrue);
      expect(reveal.revealed, isNull);
    },
    variant: desktops,
  );

  testWidgets(
    'copy and cut of a masked field put nothing on the clipboard and leave '
    'the value; a revealed field copies as a normal field',
    (tester) async {
      await pump(tester, text: 'demo-secret');
      system = 'before';
      await chord(tester, LogicalKeyboardKey.keyA);
      expect(controller.selection.textInside(controller.text), 'demo-secret');
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(system, 'before');
      await chord(tester, LogicalKeyboardKey.keyX);
      expect(system, 'before');
      expect(controller.text, 'demo-secret');

      await tester.tap(find.byKey(const Key('tsm-reveal-Password')));
      await tester.pump();
      expect(obscured(tester), isFalse);
      await tester.tap(find.byKey(const Key('tsm-field-Password')));
      await tester.pump();
      await chord(tester, LogicalKeyboardKey.keyA);
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(system, 'demo-secret');
      // The Copy button goes through the protected clipboard.
      await tester.tap(find.byKey(const Key('tsm-copy-Password')));
      await tester.pump();
      expect(port.placed, ['demo-secret']);
      // The reveal and the clipboard's clear run out.
      await tester.pump(const Duration(seconds: 31));
    },
    variant: desktops,
  );

  Future<void> openMenu(WidgetTester tester) async {
    tester.state<EditableTextState>(find.byType(EditableText)).showToolbar();
    await tester.pumpAndSettle();
  }

  testWidgets(
    "the masked field's context menu offers Paste and Select all only; Paste "
    'sets the value; revealed, the menu offers Copy again',
    (tester) async {
      await pump(tester, text: 'demo-old');
      system = 'demo-from-menu';
      await openMenu(tester);
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Cut'), findsNothing);
      expect(find.text('Paste'), findsOneWidget);
      // Select all, then Paste: the pasted value replaces the old one.
      // macOS's menu has no Select all (the platform's convention): Cmd+A.
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        expect(find.text('Select all'), findsNothing);
        await chord(tester, LogicalKeyboardKey.keyA);
      } else {
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
      }
      expect(controller.selection.textInside(controller.text), 'demo-old');
      await openMenu(tester);
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Cut'), findsNothing);
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(controller.text, 'demo-from-menu');
      expect(obscured(tester), isTrue);

      await tester.tap(find.byKey(const Key('tsm-reveal-Password')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-field-Password')));
      await tester.pump();
      await chord(tester, LogicalKeyboardKey.keyA);
      await openMenu(tester);
      expect(find.text('Copy'), findsOneWidget);
      await tester.pump(const Duration(seconds: 31));
    },
    variant: desktops,
  );

  testWidgets(
    "the phone's long-press menu on a masked field: Paste (and Select all), "
    'no Copy or Cut; Paste sets the value',
    (tester) async {
      await pump(tester, text: 'demo-old');
      system = 'demo-from-phone';
      await tester.longPress(find.byKey(const Key('tsm-field-Password')));
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Cut'), findsNothing);
      final paste = find.text('Paste');
      expect(paste, findsOneWidget);
      await tester.tap(paste);
      await tester.pumpAndSettle();
      expect(controller.text, contains('demo-from-phone'));
      expect(obscured(tester), isTrue);
    },
    variant: TargetPlatformVariant(const {
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test('the masked menu keeps Paste and Select all only', () {
    final items = [
      for (final type in ContextMenuButtonType.values)
        ContextMenuButtonItem(type: type, onPressed: () {}),
    ];
    expect(tomSecretsMaskedMenuItems(items).map((i) => i.type), [
      ContextMenuButtonType.paste,
      ContextMenuButtonType.selectAll,
    ]);
  });
}
