// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The layout check (tsm_ux6): every screen of the desktop app, at 1280 x
/// 800 and 1920 x 1080 and in each language (English, German, French,
/// Spanish), scrolled through, has no controls closer than 8 px,
/// no text cut short and no overflow. Demo data only.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/layout_check.dart';
import 'package:tom_secrets_ui/src/screens/remove_vault_dialog.dart'
    show tomSecretsRemoveVaultDialog;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';
import 'support/texts.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Login implements TomSecretsLoginItem {
  @override
  Future<bool> isEnabled() async => true;

  @override
  Future<void> setEnabled(bool on) async {}
}

final class _Capture implements TomSecretsCaptureGuard {
  @override
  bool get supported => true;

  @override
  Future<bool> setExcluded(bool excluded) async => true;
}

/// The screens of the rail, by the element of their label.
const _screens = [
  'vaults',
  'environments',
  'conflicts',
  'clients',
  'proposals',
  'health',
  'keys',
  'pairing',
  'sharing',
  'import',
  'settings',
  'status',
];

/// The label of [path] (`a.b.element.key`) in [language]'s file.
String _label(String language, String path) {
  Object? node = packageTexts(language: language)[packageName];
  for (final part in path.split('.')) {
    node = (node! as Map<String, dynamic>)[part];
  }
  return node! as String;
}

/// The rail label of [screen] in [language].
String _rail(String language, String screen) =>
    _label(language, 'shell.rail.${screen}Text.label');

const _sizes = [Size(960, 600), Size(1280, 800), Size(1920, 1080)];

void main() {
  late FakeService service;
  late Directory home;

  setUp(() async {
    service = FakeService(await demoStores())
      ..agent = {'socket': '/run/demo/tsm/agent.sock'};
    home = Directory.systemTemp.createTempSync('tsm_layout_home');
    addTearDown(() => home.deleteSync(recursive: true));
    Directory('${home.path}/bin').createSync();
    File('${home.path}/bin/tsm').writeAsStringSync('demo');
    File('${home.path}/bin/tsm-browser-host').writeAsStringSync('demo');
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlocked(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
            loginItem: _Login(),
            captureGuard: _Capture(),
            integrationPaths: (
              home: home.path,
              tsmExecutable: '${home.path}/bin/tsm',
              browserHostExecutable: '${home.path}/bin/tsm-browser-host',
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

  /// What the check finds on the screen as it is now (under [scope], else
  /// the whole screen), each line with [where].
  List<String> check(WidgetTester tester, String where, {Finder? scope}) {
    final view = tester.view;
    final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
    final root = scope == null
        ? tester.binding.rootElement!
        : tester.element(scope);
    return [
      for (final c in tomSecretsCrowdedControls(root, screen))
        '$where: crowded: $c',
      for (final t in tomSecretsCutTexts(root, screen)) '$where: cut: $t',
    ];
  }

  /// The check over [where], scrolled through its largest scrollable (in
  /// [scope], else anywhere).
  Future<List<String>> checkScrolled(
    WidgetTester tester,
    String where, {
    Finder? scope,
  }) async {
    final found = <String>{...check(tester, where, scope: scope)};
    final scrollables =
        (scope == null
                ? find.byType(Scrollable)
                : find.descendant(of: scope, matching: find.byType(Scrollable)))
            .evaluate()
            .toList()
          ..sort((a, b) {
            final sa = (a.renderObject! as RenderBox).size;
            final sb = (b.renderObject! as RenderBox).size;
            return (sb.width * sb.height).compareTo(sa.width * sa.height);
          });
    final main = scrollables.firstOrNull;
    if (main != null) {
      final state = (main as StatefulElement).state as ScrollableState;
      final position = state.position;
      for (
        var i = 0;
        i < 30 && position.pixels < position.maxScrollExtent;
        i++
      ) {
        position.jumpTo(
          (position.pixels + position.viewportDimension * 0.7).clamp(
            0,
            position.maxScrollExtent,
          ),
        );
        await tester.pumpAndSettle();
        found.addAll(check(tester, where, scope: scope));
      }
    }
    final error = tester.takeException();
    if (error != null) found.add('$where: overflow or error: $error');
    return found.toList();
  }

  // In every language the app is written in (tsm_i18n12): its texts, and
  // Material's in the same locale.
  for (final language in tomSecretsLanguages) {
    group(language, () {
      setUp(() async {
        installTexts(language: language);
        final preferences = TomSecretsMemoryPreferences();
        await preferences.write('app.language', language);
        await TomSecretsLanguage(
          app: 'layout_review',
          preferences: preferences,
          preferenceKey: TomSecretsLanguage.desktopPreferenceKey,
          install: (_, _) async {},
        ).start();
        addTearDown(() => TomSecretsLanguage.current?.uninstall());
      });

      for (final size in _sizes) {
        final name = '$language ${size.width.toInt()} x ${size.height.toInt()}';

        testWidgets(
          'every dialog at $name: no crowded controls, no cut text, no '
          'overflow',
          (tester) async {
            await unlocked(tester, size);
            final context = tester.element(find.byType(TomSecretsMainShell));
            final session = context.read<TomSecretsSession>();
            final main = session.index.firstWhere((e) => e.title == 'Main').ref;
            final dialogs = <String, void Function()>{
              'New vault': () =>
                  unawaited(tomSecretsShowNewVaultDialog(context)),
              'Export': () => unawaited(
                tomSecretsShowExportDialog(context, store: 'primary'),
              ),
              'Rotate': () =>
                  unawaited(tomSecretsShowRotateDialog(context, 'primary')),
              'Share': () =>
                  unawaited(tomSecretsShowShareDialog(context, [main])),
              'Import a share': () =>
                  unawaited(tomSecretsShowImportShareDialog(context)),
              'Renew token': () => unawaited(
                tomSecretsShowRenewTokenDialog(
                  context,
                  'demo-owner/demo-vault',
                ),
              ),
              'Set a PIN': () => unawaited(tomSecretsSetPinDialog(context)),
              'Remove vault': () => unawaited(
                tomSecretsRemoveVaultDialog(context, session.vaults.last),
              ),
              'Open a vault': () =>
                  unawaited(tomSecretsUnlockStoreDialog(context, 'team')),
            };
            final found = <String>[];
            for (final MapEntry(key: label, value: open) in dialogs.entries) {
              open();
              await tester.pumpAndSettle();
              await wait(tester, 2);
              final dialog = find.byType(Dialog);
              if (dialog.evaluate().isEmpty) {
                found.add('$name $label: no dialog');
                continue;
              }
              found.addAll(
                await checkScrolled(
                  tester,
                  '$name $label',
                  scope: dialog.first,
                ),
              );
              Navigator.of(tester.element(dialog.first)).pop();
              await tester.pumpAndSettle();
            }
            // ignore: avoid_print
            print(found.join('\n'));
            expect(found, isEmpty, reason: found.join('\n'));
          },
        );

        testWidgets('the gate screens at $name: unlock, take over, the service '
            'not running', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final found = <String>[];
          Future<void> gate(String label, FakeHost host) async {
            await tester.pumpWidget(inPackage(() => const SizedBox()));
            await tester.pumpWidget(
              inPackage(
                () => TomSecretsApp(
                  host: TomSecretsHost(
                    service: host,
                    preferences: TomSecretsMemoryPreferences(),
                    clipboard: _Clipboard(),
                  ),
                ),
              ),
            );
            await wait(tester, 2);
            found.addAll(await checkScrolled(tester, '$name $label'));
          }

          await gate('Unlock', FakeHost(service));
          await gate('Take over', FakeHost(service)..claimNeeded = true);
          await gate('Not running', FakeHost(service, running: false));
          // ignore: avoid_print
          print(found.join('\n'));
          expect(found, isEmpty, reason: found.join('\n'));
        });

        testWidgets('every screen at $name: no crowded controls, no cut text, '
            'no overflow', (tester) async {
          await unlocked(tester, size);
          final found = <String>[];
          for (final screen in _screens) {
            final destination = find.descendant(
              of: find.byType(NavigationRail),
              matching: find.text(_rail(language, screen)),
            );
            if (destination.evaluate().isEmpty) {
              found.add('$name: no rail destination "$screen"');
              continue;
            }
            await tester.ensureVisible(destination);
            await tester.pumpAndSettle();
            await tester.tap(destination);
            await tester.pumpAndSettle();
            await wait(tester, 2);
            found.addAll(await checkScrolled(tester, '$name $screen'));
          }
          // The entry editor: a login opened (the rail scrolled back to Vaults
          // on a short window).
          final vaults = find.descendant(
            of: find.byType(NavigationRail),
            matching: find.text(_rail(language, 'vaults')),
          );
          await tester.ensureVisible(vaults);
          await tester.pumpAndSettle();
          await tester.tap(vaults);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byTooltip(_label(language, 'shell.top.listOption.label')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Main').first);
          await tester.pumpAndSettle();
          await wait(tester, 2);
          found.addAll(await checkScrolled(tester, '$name entry editor'));
          // ignore: avoid_print
          print(found.join('\n'));
          expect(found, isEmpty, reason: found.join('\n'));
        });
      }
    });
  }
}
