// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The input for a secret the user types (tsm_ux14): masked, a reveal
/// button ("Show" / "Hide") that shows the text until pressed again; masked
/// again when the window loses focus and when its dialog is opened anew; a
/// paste works and copy and cut are refused while masked; autocorrect and
/// suggestions off. And over the sources: no obscured field anywhere in the
/// apps outside the input, the protected entry field and the value cells
/// that guard theirs. Demo values only.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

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

  Future<void> pump(WidgetTester tester, {String text = ''}) async {
    controller = TextEditingController(text: text);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      inPackage(
        () => MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(40),
              child: TomSecretsPasswordInput(
                fieldKey: const Key('tsm-demo-password'),
                controller: controller,
                decoration: const InputDecoration(labelText: 'Master password'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('tsm-demo-password')));
    await tester.pump();
  }

  TextField field(WidgetTester tester) => tester.widget<TextField>(
    inner<TextField>(find.byKey(const Key('tsm-demo-password'))),
  );

  final reveal = find.byKey(const Key('tsm-demo-password-reveal'));

  LogicalKeyboardKey modifier() => defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.meta
      : LogicalKeyboardKey.control;

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(modifier());
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier());
    await tester.pump();
  }

  testWidgets('masked with "Show"; Show reveals the text until Hide; no '
      'autocorrect or suggestions', (tester) async {
    await pump(tester, text: 'demo-master-pw');
    expect(field(tester).obscureText, isTrue);
    expect(field(tester).autocorrect, isFalse);
    expect(field(tester).enableSuggestions, isFalse);
    expect(find.byTooltip('Show'), findsOneWidget);
    await tester.tap(reveal);
    await tester.pump();
    expect(field(tester).obscureText, isFalse);
    expect(find.byTooltip('Hide'), findsOneWidget);
    // Still shown later: until pressed again.
    await tester.pump(const Duration(minutes: 5));
    expect(field(tester).obscureText, isFalse);
    await tester.tap(reveal);
    await tester.pump();
    expect(field(tester).obscureText, isTrue);
  });

  testWidgets('the window losing focus masks it again', (tester) async {
    await pump(tester, text: 'demo-master-pw');
    await tester.tap(reveal);
    await tester.pump();
    expect(field(tester).obscureText, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(field(tester).obscureText, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(field(tester).obscureText, isTrue, reason: 'stays masked');
  });

  testWidgets('a dialog closed and opened again shows it masked', (
    tester,
  ) async {
    controller = TextEditingController(text: 'demo-master-pw');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      inPackage(
        () => MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  content: TomSecretsPasswordInput(
                    fieldKey: const Key('tsm-demo-password'),
                    controller: controller,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(reveal);
    await tester.pump();
    expect(field(tester).obscureText, isFalse);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(field(tester).obscureText, isTrue);
  });

  testWidgets(
    'masked, a paste goes in; copy and cut put nothing on the clipboard; '
    'shown, it copies as a normal field',
    (tester) async {
      await pump(tester);
      system = 'demo-pasted-pw';
      await chord(tester, LogicalKeyboardKey.keyV);
      expect(controller.text, 'demo-pasted-pw');
      expect(field(tester).obscureText, isTrue);

      system = 'before';
      await chord(tester, LogicalKeyboardKey.keyA);
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(system, 'before');
      await chord(tester, LogicalKeyboardKey.keyX);
      expect(system, 'before');
      expect(controller.text, 'demo-pasted-pw');

      // Its context menu: Paste and Select all only.
      tester.state<EditableTextState>(find.byType(EditableText)).showToolbar();
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Cut'), findsNothing);
      expect(find.text('Paste'), findsOneWidget);
      tester.state<EditableTextState>(find.byType(EditableText)).hideToolbar();

      await tester.tap(reveal);
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-demo-password')));
      await tester.pump();
      await chord(tester, LogicalKeyboardKey.keyA);
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(system, 'demo-pasted-pw');
    },
    variant: TargetPlatformVariant(const {
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  test('no obscured field in the apps outside the input, the protected '
      'entry field and the value cells, which guard theirs', () {
    // The input and the entry editor's field; the value cells with a reveal
    // of their own (Environments, the overlay editor, a conflict's result).
    const own = {
      'lib/src/widgets/password_input.dart',
      'lib/src/widgets/protected_field.dart',
    };
    const cells = {
      'lib/src/screens/environments_view.dart',
      'lib/src/screens/overlay_editor.dart',
      'lib/src/screens/conflicts_view.dart',
    };
    final found = <String>[];
    for (final root in const [
      '.',
      '../tom_secrets_mobile',
      '../tom_secrets_desktop',
      '../tom_secrets_app',
    ]) {
      final lib = Directory('$root/lib');
      if (!lib.existsSync()) continue;
      for (final f in lib.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final text = f.readAsStringSync();
        final n = 'obscureText:'.allMatches(text).length;
        if (n == 0) continue;
        final rel = f.path.replaceAll(r'\', '/').replaceFirst('$root/', '');
        if (root == '.' && own.contains(rel)) continue;
        if (root == '.' && cells.contains(rel)) {
          // Each obscured cell is inside the mask guard, with its menu.
          if ('TomSecretsMaskGuard('.allMatches(text).length != n ||
              'tomSecretsMaskedContextMenu('.allMatches(text).length != n) {
            found.add('$root/$rel: an obscured cell without its guard');
          }
          continue;
        }
        found.add('$root/$rel: $n obscured field(s)');
      }
    }
    expect(
      found,
      isEmpty,
      reason: 'use TomSecretsPasswordInput: ${found.join('; ')}',
    );
  });
}
