// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Auto-type and quick access in the app (part-app, part-password-manager,
/// DP-41): the typer types a sequence and stops when the window changes,
/// on secure input and when the system refuses keys; the hotkeys are
/// registered with their defaults; the quick-access popup copies the
/// password and the user name and types into the window it was opened for;
/// the global auto-type hotkey types for the entry associated with the
/// active window; the entry editor keeps the window associations; Settings
/// sets a hotkey. A fake keyboard and fake hotkeys; demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';
import 'support/texts.dart';
import 'support/auth.dart';

/// What [outcome] says, rendered in the package's scope.
String? said(TomSecretsAutoTypeOutcome outcome) => switch (outcome.message) {
  final m? => inPackage(() => tomSecretsText(m)),
  null => null,
};

final class _Clipboard implements TomClipboardPort {
  final List<String> placed = [];

  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async {
    placed.add(text);
    return TomClipboardReceipt(text);
  }

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

/// The window the tests type into, and others.
const _terminal = TomSecretsWindow(
  title: 'Demo Terminal',
  id: '101',
  pid: 4242,
  program: '/usr/bin/demo-terminal',
);

/// Records what is typed into [active], the active window.
final class _Keyboard implements TomSecretsKeyboard {
  TomSecretsWindow? active = _terminal;

  /// The window that becomes active once [changeTitleAfter] characters are
  /// typed.
  TomSecretsWindow next = const TomSecretsWindow(
    title: 'Another window',
    id: '202',
    pid: 4343,
  );
  bool trusted = true;
  bool secure = false;
  String? refusal;
  int? changeTitleAfter;
  final StringBuffer typed = StringBuffer();
  final List<TomSecretsAutoTypeKeyPress> keys = [];
  int permissionAsked = 0;

  @override
  TomSecretsAutoTypeSupport support() => trusted
      ? TomSecretsAutoTypeSupport.ok
      : TomSecretsAutoTypeSupport(
          available: false,
          permissionNeeded: true,
          reason: tomSecretsLiteral('The Accessibility permission is missing.'),
        );

  @override
  Future<bool> requestPermission() async {
    permissionAsked++;
    return trusted = true;
  }

  @override
  TomSecretsWindow? activeWindow() => active;

  @override
  bool secureInputActive() => secure;

  @override
  TomSecretsTextRef? takeRefusal() {
    final why = refusal;
    refusal = null;
    return why == null ? null : tomSecretsLiteral(why);
  }

  void _count() {
    final after = changeTitleAfter;
    if (after != null && typed.length >= after) active = next;
  }

  @override
  void typeCharacter(String character) {
    typed.write(character);
    _count();
  }

  @override
  void press(TomSecretsAutoTypeKeyPress press) {
    keys.add(press);
    typed.write(switch (press.key) {
      TomSecretsAutoTypeKey.tab => '<TAB>',
      TomSecretsAutoTypeKey.enter => '<ENTER>',
      _ => '<${press.key?.name ?? press.character}>',
    });
    _count();
  }
}

final class _Hotkeys implements TomSecretsHotkeys {
  final Map<String, (TomSecretsHotkey, void Function())> registered = {};
  final Set<TomSecretsHotkey> taken = {};

  @override
  Future<void> register(
    String id,
    TomSecretsHotkey hotkey,
    void Function() onPressed,
  ) async {
    if (taken.contains(hotkey)) {
      throw const TomSecretsPortRefused('held by another program');
    }
    registered[id] = (hotkey, onPressed);
  }

  @override
  Future<void> unregister(String id) async => registered.remove(id);
}

final class _Window implements TomSecretsWindowHost {
  bool visible = false;

  @override
  Future<void> show() async => visible = true;

  @override
  Future<void> hide() async => visible = false;

  @override
  Future<bool> isVisible() async => visible;

  @override
  Future<void> quit() async {}
}

Future<void> _noPause(Duration _) async {}

void main() {
  group('the typer', () {
    late _Keyboard keyboard;
    late KdbxEntry entry;

    setUp(() {
      keyboard = _Keyboard();
      final file = tomSecretsNewVault(
        tomSecretsVaultCredentials(password: 'x'),
        'demo',
        argon2: testArgon2,
      );
      entry = KdbxEntry.create(file, file.body.rootGroup)..label = 'Db';
      file.body.rootGroup.addEntry(entry);
      entry
        ..setString(KdbxKeyCommon.USER_NAME, PlainValue('demo-user'))
        ..setString(KdbxKeyCommon.PASSWORD, ProtectedValue.fromString('pw+1'));
    });

    test('the default sequence: characters as Unicode, Tab and Enter as '
        'keys', () async {
      final outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(outcome.result, TomSecretsAutoTypeResult.typed);
      expect(keyboard.typed.toString(), 'demo-user<TAB>pw+1<ENTER>');
    });

    test('stops when the window changes, on secure input and when the '
        'system refuses the keys', () async {
      keyboard.changeTitleAfter = 3;
      var outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(outcome.result, TomSecretsAutoTypeResult.stopped);
      expect(said(outcome), contains('window changed'));
      expect(keyboard.typed.toString(), 'dem');

      keyboard
        ..active = _terminal
        ..changeTitleAfter = null
        ..secure = true;
      outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(outcome.result, TomSecretsAutoTypeResult.stopped);
      expect(said(outcome), contains('secure input'));

      keyboard
        ..secure = false
        ..refusal = 'Windows refused the keys.';
      outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(said(outcome), 'Windows refused the keys.');
    });

    test('bound to the window\'s identity, not its title: a window of the '
        'same title (another window, or the same window id in another '
        'process) stops it; the same window whose title changes does not; a '
        'window that cannot be identified gets nothing', () async {
      final typer = TomSecretsAutoTyper(keyboard, pause: _noPause);
      // A page that takes the title of the site, in another window.
      keyboard
        ..next = const TomSecretsWindow(
          title: 'Demo Terminal',
          id: '303',
          pid: 4242,
        )
        ..changeTitleAfter = 2;
      var outcome = await typer.typeEntry(entry, window: _terminal);
      expect(outcome.result, TomSecretsAutoTypeResult.stopped);
      expect(keyboard.typed.toString(), 'de');
      // The same window id, owned by another process.
      keyboard
        ..typed.clear()
        ..active = _terminal
        ..next = const TomSecretsWindow(
          title: 'Demo Terminal',
          id: '101',
          pid: 5555,
        )
        ..changeTitleAfter = 2;
      outcome = await typer.typeEntry(entry, window: _terminal);
      expect(outcome.result, TomSecretsAutoTypeResult.stopped);
      expect(keyboard.typed.toString(), 'de');
      // The window matched is no longer the active one before the first key.
      keyboard
        ..typed.clear()
        ..active = keyboard.next
        ..changeTitleAfter = null;
      outcome = await typer.typeEntry(entry, window: _terminal);
      expect(outcome.result, TomSecretsAutoTypeResult.stopped);
      expect(keyboard.typed.toString(), isEmpty);
      // The same window, its title changing (a page that loads): typed.
      keyboard
        ..active = _terminal
        ..next = const TomSecretsWindow(
          title: 'Demo Terminal - loaded',
          id: '101',
          pid: 4242,
        )
        ..changeTitleAfter = 2;
      outcome = await typer.typeEntry(entry, window: _terminal);
      expect(outcome.result, TomSecretsAutoTypeResult.typed);
      expect(keyboard.typed.toString(), 'demo-user<TAB>pw+1<ENTER>');
      // No identity to bind to: nothing typed.
      keyboard
        ..typed.clear()
        ..active = null
        ..changeTitleAfter = null;
      outcome = await typer.typeEntry(entry);
      expect(outcome.result, TomSecretsAutoTypeResult.refused);
      expect(said(outcome), contains('cannot be identified'));
      expect(keyboard.typed.toString(), isEmpty);
    });

    test('refused: no permission, auto-type off, a bad sequence', () async {
      keyboard.trusted = false;
      var outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(outcome.result, TomSecretsAutoTypeResult.refused);
      keyboard.trusted = true;
      entry.autoType = const KdbxAutoTypeSettings(enabled: false);
      outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(said(outcome), 'Auto-type is off for this entry.');
      entry.autoType = const KdbxAutoTypeSettings(defaultSequence: '{NOPE}');
      outcome = await TomSecretsAutoTyper(
        keyboard,
        pause: _noPause,
      ).typeEntry(entry);
      expect(said(outcome), contains('unknown placeholder {NOPE}'));
      expect(keyboard.typed.toString(), isEmpty);
    });

    test('hotkeys are written and read back', () {
      final h = TomSecretsHotkey.parse('ctrl + shift + space')!;
      expect(h.toString(), 'Ctrl+Shift+Space');
      expect(TomSecretsHotkey.parse('Cmd+Alt+a').toString(), 'Alt+Cmd+A');
      expect(TomSecretsHotkey.parse('Space'), isNull);
      expect(TomSecretsHotkey.parse('Ctrl+Hyper+X'), isNull);
      expect(TomSecretsHotkey.parse('Ctrl+F13'), isNull);
    });
  });

  group('the app', () {
    late FakeService service;
    late _Keyboard keyboard;
    late _Hotkeys hotkeys;
    late _Window window;
    late _Clipboard clipboard;

    setUp(() async {
      service = FakeService(await demoStores());
      keyboard = _Keyboard();
      hotkeys = _Hotkeys();
      window = _Window();
      clipboard = _Clipboard();
    });

    Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        // Typing pauses between keys on the test's clock.
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> unlocked(
      WidgetTester tester, {
      String scopePath = 'tom_secrets_ui',
    }) async {
      tester.view.physicalSize = const Size(1700, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inScopePath(
          scopePath,
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: FakeHost(service),
              preferences: TomSecretsMemoryPreferences(),
              clipboard: clipboard,
              keyboard: keyboard,
              hotkeys: hotkeys,
              window: window,
              breachCheck: TomSecretsBreachCheck(
                endpoint: Uri.parse('http://127.0.0.1:9/'),
              ),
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
    }

    Future<void> pressHotkey(WidgetTester tester, String id) async {
      hotkeys.registered[id]!.$2();
      await wait(tester, 4);
    }

    testWidgets('quick access mounted under another scope reads its texts '
        'there (tsm_i18n5)', (tester) async {
      installTexts(at: ['a.b']);
      await unlocked(tester, scopePath: 'a.b');
      await pressHotkey(tester, 'quick-access');
      expect(find.byKey(const Key('tsm-quick-access')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('tsm-quick-access-search')),
        'main',
      );
      await tester.pump();
      expect(find.byTooltip('Copy the password (Enter)'), findsOneWidget);
      expect(find.text('Main'), findsWidgets);
    });

    testWidgets('a policy hides "Copy the password", makes the search '
        'read-only and refuses Enter (tsm_i18n5)', (tester) async {
      await installPolicy({
        'tom_secrets_ui.quickAccess.results.copyPasswordIconButton': 'none',
        'tom_secrets_ui.quickAccess.search.loginsSearchField': 'read',
        'tom_secrets_ui.quickAccess.keys.copyPasswordAction': 'none',
      });
      await unlocked(tester);
      await pressHotkey(tester, 'quick-access');
      expect(find.byKey(const Key('tsm-quick-access')), findsOneWidget);
      expect(find.byTooltip('Copy the password (Enter)'), findsNothing);
      expect(
        absorbedAt(find.byKey(const Key('tsm-quick-access-search'))),
        findsWidgets,
      );
      // A login is listed and selected: Enter would copy its password.
      expect(find.text('Main'), findsWidgets);
      final placed = clipboard.placed.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester);
      expect(clipboard.placed.length, placed, reason: 'Enter was refused');
    });

    testWidgets('the default hotkeys are registered; quick access: Enter '
        'copies the password, Shift+Enter the user name, the window hides '
        'again', (tester) async {
      await unlocked(tester);
      expect(
        hotkeys.registered['quick-access']!.$1.toString(),
        'Ctrl+Shift+Space',
      );
      expect(hotkeys.registered['auto-type']!.$1.toString(), 'Ctrl+Alt+A');

      await pressHotkey(tester, 'quick-access');
      expect(find.byKey(const Key('tsm-quick-access')), findsOneWidget);
      expect(window.visible, isTrue);
      await tester.enterText(
        find.byKey(const Key('tsm-quick-access-search')),
        'main',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester);
      expect(clipboard.placed.last, 'demo-db-pw');
      expect(find.byKey(const Key('tsm-quick-access')), findsNothing);
      expect(window.visible, isFalse);

      await pressHotkey(tester, 'quick-access');
      await tester.enterText(
        find.byKey(const Key('tsm-quick-access-search')),
        'main',
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await wait(tester);
      expect(clipboard.placed.last, 'demo-user');
      // The protected clipboard's clearing runs out.
      await tester.pump(const Duration(minutes: 2));
    });

    testWidgets('quick access types into the window it was opened for '
        '(Alt+Enter); the global auto-type hotkey types for the entry '
        'associated with the active window', (tester) async {
      await unlocked(tester);
      await pressHotkey(tester, 'quick-access');
      await tester.enterText(
        find.byKey(const Key('tsm-quick-access-search')),
        'main',
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await wait(tester, 6);
      expect(keyboard.typed.toString(), 'demo-user<TAB>demo-db-pw<ENTER>');
      expect(window.visible, isFalse);

      // No entry fits "Demo Terminal": the popup says so.
      keyboard.typed.clear();
      await pressHotkey(tester, 'auto-type');
      expect(
        find.text('No entry is associated with "Demo Terminal".'),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await wait(tester);

      // An association makes Main the one for it: typed at once.
      final session = tester
          .element(find.byKey(const Key('tsm-rail')))
          .read<TomSecretsSession>();
      final main = session.index.firstWhere((v) => v.title == 'Main').ref;
      await tester.runAsync(
        () => session.updateEntry(
          main,
          (e) => e.autoType = const KdbxAutoTypeSettings(
            associations: [
              KdbxAutoTypeAssociation('Demo Term*', '{PASSWORD}{ENTER}'),
            ],
          ),
        ),
      );
      await wait(tester, 4);
      await pressHotkey(tester, 'auto-type');
      expect(keyboard.typed.toString(), 'demo-db-pw<ENTER>');
      expect(find.byKey(const Key('tsm-quick-access')), findsNothing);
    });

    testWidgets('the entry editor keeps auto-type\'s sequence and window '
        'associations', (tester) async {
      await unlocked(tester);
      await tester.tap(find.byKey(const Key('tsm-group-primary-Db')));
      await tester.pump();
      await tester.tap(find.text('Main'));
      await wait(tester);
      await tester.scrollUntilVisible(
        find.byKey(const Key('tsm-auto-type-sequence')),
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('tsm-entry-editor')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-auto-type-sequence')),
        '{USERNAME}{ENTER}',
      );
      await tester.tap(find.byKey(const Key('tsm-auto-type-window-add')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('tsm-auto-type-window-0')),
        'psql*',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-auto-type-window-sequence-0')),
        '{PASSWORD}{ENTER}',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await wait(tester, 5);
      final stored = (await tester.runAsync(
        () => KdbxFormat().read(
          service.store('primary').stored,
          tomSecretsVaultCredentials(password: demoPassword),
        ),
      ))!;
      final entry = stored.body.rootGroup.getAllEntries().firstWhere(
        (e) => e.label == 'Main',
      );
      expect(
        entry.autoType,
        const KdbxAutoTypeSettings(
          defaultSequence: '{USERNAME}{ENTER}',
          associations: [KdbxAutoTypeAssociation('psql*', '{PASSWORD}{ENTER}')],
        ),
      );
    });

    testWidgets('Settings: auto-type\'s state with Grant…, a hotkey changed '
        'by Enter (no Set button) with Undo, a wrong one and a taken one '
        'said so', (tester) async {
      keyboard.trusted = false;
      await unlocked(tester);
      await tester.tap(find.text('Settings'));
      await wait(tester);
      final section = find.byKey(const Key('tsm-settings-auto-type'));
      await tester.ensureVisible(section);
      await tester.pumpAndSettle();
      expect(
        find.text('The Accessibility permission is missing.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tsm-settings-auto-type-grant')));
      await wait(tester);
      expect(keyboard.permissionAsked, 1);
      expect(find.text('Auto-type works on this machine.'), findsOneWidget);

      const field = Key('tsm-settings-hotkey-quickAccess.hotkey');
      expect(
        find.byKey(const Key('tsm-settings-hotkey-quickAccess.hotkey-set')),
        findsNothing,
      );
      final before = hotkeys.registered['quick-access']?.$1.toString();
      await tester.enterText(find.byKey(field), 'Ctrl+Alt+K');
      await tester.pump();
      expect(
        hotkeys.registered['quick-access']?.$1.toString(),
        before,
        reason: 'typing alone changes nothing',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await wait(tester);
      expect(hotkeys.registered['quick-access']!.$1.toString(), 'Ctrl+Alt+K');
      expect(find.text('Ctrl+Alt+K is the hotkey; in effect now.'), findsOne);
      // Undo: the hotkey before it again.
      await tester.tap(find.byKey(const Key('tsm-settings-hotkey-undo')));
      await wait(tester);
      expect(hotkeys.registered['quick-access']?.$1.toString(), before);
      await tester.enterText(find.byKey(field), 'Ctrl+Alt+K');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await wait(tester);
      await tester.enterText(find.byKey(field), 'K');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await wait(tester);
      expect(
        hotkeys.registered['quick-access']!.$1.toString(),
        'Ctrl+Alt+K',
        reason: 'a wrong hotkey changes nothing',
      );
      expect(
        find.byKey(const Key('tsm-settings-hotkey-error')),
        findsOneWidget,
      );
      hotkeys.taken.add(TomSecretsHotkey.parse('Ctrl+Alt+J')!);
      await tester.enterText(find.byKey(field), 'Ctrl+Alt+J');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await wait(tester);
      expect(find.textContaining('cannot be used'), findsOneWidget);
      // The port's words as they are, no "Bad state: " in front (tsm_i18n14).
      expect(
        find.text(
          'The hotkey Ctrl+Alt+J cannot be used: held by another program',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Bad state'), findsNothing);
    });
  });
}
