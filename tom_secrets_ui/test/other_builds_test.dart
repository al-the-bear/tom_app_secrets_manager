// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Other builds of the app (part-app, "Tray and menu bar"): the screen of a
/// launch that found another build running (named, quit and start, or kept
/// running), and the banner of the other builds' login items (removed, kept
/// and not offered again, the rest for System Settings). Demo paths only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

const _old = TomSecretsStaleLoginItem(
  path: '/Users/demo/old-checkout/build/tom_secrets_app.app',
  version: '0.1.0',
  removable: false,
);
const _newer = TomSecretsStaleLoginItem(
  path: '/Users/demo/Builds/Tom Secrets Manager.app',
  version: '0.1.37',
);

final class _LoginItems implements TomSecretsStaleLoginItems {
  _LoginItems(this.items, {this.asksForPassword = false});

  List<TomSecretsStaleLoginItem> items;
  int finds = 0;

  @override
  final bool asksForPassword;
  final List<TomSecretsStaleLoginItem> removed = [];
  int opened = 0;

  @override
  Future<List<TomSecretsStaleLoginItem>> find() async {
    finds++;
    return [...items];
  }

  @override
  Future<bool> remove(TomSecretsStaleLoginItem item) async {
    removed.add(item);
    items.remove(item);
    return true;
  }

  @override
  Future<bool> openSettings() async {
    opened++;
    return true;
  }
}

void main() {
  group('the model', () {
    test('found, kept and not offered again; removed, the older build left '
        'for the settings', () async {
      final prefs = TomSecretsMemoryPreferences();
      final port = _LoginItems([_old, _newer]);
      final model = TomSecretsStaleLoginItemsModel(
        port: port,
        preferences: prefs,
      );
      await model.start();
      expect(model.items, [_old, _newer]);
      await model.removeAll();
      expect(port.removed, [
        _newer,
      ], reason: 'the older build is not removable');
      expect(model.items, isEmpty);
      expect(model.forSettings, [_old]);
      expect(await model.openSettings(), isTrue);
      model.settingsDone();
      expect(model.forSettings, isEmpty);

      await model.start();
      expect(model.items, [_old]);
      await model.keep();
      expect(model.items, isEmpty);
      final again = TomSecretsStaleLoginItemsModel(
        port: port,
        preferences: prefs,
      );
      await again.start();
      expect(again.items, isEmpty, reason: 'kept: not offered again');
    });
  });

  group('the screens', () {
    late FakeService service;

    setUp(() async => service = FakeService(await demoStores()));

    Future<void> pumpApp(WidgetTester tester, _LoginItems items) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inPackage(
          () => TomSecretsApp(
            host: TomSecretsHost(
              service: FakeHost(service),
              preferences: TomSecretsMemoryPreferences(),
              staleLoginItems: items,
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('tsm-unlock-passphrase')),
        demoPassword,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock')));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

    testWidgets('the banner names the other builds; Remove them removes '
        'what it can and opens Login Items for the rest', (tester) async {
      final items = _LoginItems([_old, _newer]);
      await pumpApp(tester, items);
      final banner = find.byKey(const Key('tsm-stale-login-items'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(of: banner, matching: find.textContaining(_old.path)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.textContaining('0.1.37')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tsm-stale-login-items-remove')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(items.removed, [_newer]);
      expect(banner, findsNothing);
      final settings = find.byKey(const Key('tsm-stale-login-items-settings'));
      expect(settings, findsOneWidget);
      expect(
        find.descendant(of: settings, matching: find.textContaining(_old.path)),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tsm-stale-login-items-open')));
      await tester.pump();
      expect(items.opened, 1);
      await tester.tap(find.byKey(const Key('tsm-stale-login-items-done')));
      await tester.pump();
      expect(settings, findsNothing);
    });

    testWidgets('where the OS asks for a password to read the login items '
        '(macOS), nothing is read at the start; Settings \u203a This app looks '
        'on request and says when there is none', (tester) async {
      final items = _LoginItems([_old], asksForPassword: true);
      await pumpApp(tester, items);
      expect(items.finds, 0);
      expect(find.byKey(const Key('tsm-stale-login-items')), findsNothing);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final look = find.byKey(const Key('tsm-settings-other-builds'));
      await tester.scrollUntilVisible(
        look,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(look);
      await tester.pumpAndSettle();
      await tester.tap(look);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(items.finds, 1);
      expect(find.byKey(const Key('tsm-stale-login-items')), findsOneWidget);
      items.items = [];
      await tester.tap(find.byKey(const Key('tsm-stale-login-items-keep')));
      await tester.pump();
      await tester.tap(look);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('tsm-settings-other-builds-none')),
        findsOneWidget,
      );
    });

    testWidgets('no other builds: no banner', (tester) async {
      await pumpApp(tester, _LoginItems([]));
      expect(find.byKey(const Key('tsm-stale-login-items')), findsNothing);
    });
  });

  group('another build running', () {
    Future<void> pump(WidgetTester tester, Widget screen) async {
      await tester.pumpWidget(inPackage(() => MaterialApp(home: screen)));
      await tester.pump();
    }

    testWidgets('named with its path and version; Quit it and start this '
        'one quits it, then starts; a failed quit says so', (tester) async {
      var quits = 0;
      var started = 0;
      var ends = true;
      await pump(
        tester,
        inPackage(
          () => TomSecretsOtherInstanceScreen(
            path: '/Users/demo/old-checkout/build/tom_secrets_app.app',
            version: '0.1.0',
            onQuit: () async {
              quits++;
              return ends;
            },
            onStart: () => started++,
            onCancel: () => fail('not cancelled'),
          ),
        ),
      );
      expect(
        tester
            .widget<SelectableText>(
              inner<SelectableText>(
                find.byKey(const Key('tsm-other-instance')),
              ),
            )
            .data,
        'Another copy of Tom Secrets Manager is running: '
        '/Users/demo/old-checkout/build/tom_secrets_app.app, 0.1.0. '
        'Quit it?',
      );
      ends = false;
      await tester.tap(find.byKey(const Key('tsm-other-instance-quit')));
      await tester.pump();
      expect(quits, 1);
      expect(started, 0);
      expect(
        find.byKey(const Key('tsm-other-instance-problem')),
        findsOneWidget,
      );
      ends = true;
      await tester.tap(find.byKey(const Key('tsm-other-instance-quit')));
      await tester.pump();
      expect(quits, 2);
      expect(started, 1);
    });

    testWidgets('a build that does not say which it is; Keep it running ends '
        'this launch', (tester) async {
      var cancelled = 0;
      await pump(
        tester,
        inPackage(
          () => TomSecretsOtherInstanceScreen(
            path: null,
            version: null,
            onQuit: () async => fail('not quit'),
            onStart: () => fail('not started'),
            onCancel: () => cancelled++,
          ),
        ),
      );
      expect(find.textContaining('an older build'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-other-instance-cancel')));
      await tester.pump();
      expect(cancelled, 1);
    });
  });

  group('texts and grades (tsm_i18n4)', () {
    Widget screen(void Function() onQuit) => TomSecretsOtherInstanceScreen(
      path: '/Users/demo/old-checkout/build/tom_secrets_app.app',
      version: '0.1.0',
      onQuit: () async {
        onQuit();
        return true;
      },
      onStart: () {},
      onCancel: () {},
    );

    testWidgets('the screen mounted under another scope reads its texts '
        'there', (tester) async {
      installTexts(at: ['a.b']);
      await tester.pumpWidget(
        inScopePath('a.b', () => MaterialApp(home: screen(() {}))),
      );
      expect(find.text('Another copy is running'), findsOneWidget);
      expect(find.text('Quit it and start this one'), findsOneWidget);
    });

    testWidgets('a policy hides "Quit it", and its action is refused', (
      tester,
    ) async {
      await installPolicy({
        'tom_secrets_ui.otherBuilds.otherInstance.quitButton': 'none',
      });
      var quits = 0;
      await tester.pumpWidget(
        inPackage(() => MaterialApp(home: screen(() => quits++))),
      );
      expect(find.text('Another copy is running'), findsOneWidget);
      expect(find.text('Quit it and start this one'), findsNothing);
      inPackage(
        TomSecretsActions.new,
      ).trigger('otherBuilds.otherInstance.quitButton', () => quits++)();
      expect(quits, 0);
    });
  });
}
