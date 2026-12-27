// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Saves one after the other, and a save the service refuses, against the
/// fake service: two saves in a row from the entry editor and the overlay
/// editor both land (the second on the revision the first answered); a
/// save refused as `stale_base` even after the merge with the file as it is
/// now is said, the change stays in the editor and in the vault, and "Save
/// again" in the vault browser writes it. Demo data only.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  Future<void> wait(WidgetTester tester, [int rounds = 5]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlocked(WidgetTester tester, FakeService service) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(
        'tom_secrets_ui',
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
  }

  TomSecretsSession sessionOf(WidgetTester tester) => tester
      .element(find.byKey(const Key('tsm-rail')))
      .read<TomSecretsSession>();

  Future<KdbxFile> written(FakeService service, String store) =>
      KdbxFormat().read(
        service.store(store).stored,
        tomSecretsVaultCredentials(password: demoPassword),
      );

  Future<void> openMain(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('tsm-group-primary-Db')));
    await tester.pump();
    await tester.tap(find.text('Main'));
    await tester.pump();
  }

  /// Scrolls the entry editor until [key] is built and visible, down or up.
  Future<void> scrollTo(WidgetTester tester, String key) async {
    final scrollable = find
        .descendant(
          of: find.byKey(const Key('tsm-entry-editor')),
          matching: find.byType(Scrollable),
        )
        .first;
    for (final delta in [200.0, -200.0]) {
      if (find.byKey(Key(key)).evaluate().isNotEmpty) break;
      try {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          delta,
          scrollable: scrollable,
          maxScrolls: 30,
        );
      } on StateError {
        // Not that way: the other.
      }
    }
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pump();
  }

  Future<void> saveTitle(WidgetTester tester, String title) async {
    await scrollTo(tester, 'tsm-field-title');
    await tester.enterText(find.byKey(const Key('tsm-field-title')), title);
    await tester.pump();
    await scrollTo(tester, 'tsm-save-entry');
    await tester.tap(find.byKey(const Key('tsm-save-entry')));
    await tester.pump();
  }

  testWidgets('the entry editor: two saves in a row both land, also beside a '
      'save of another change still on its way', (tester) async {
    final service = FakeService(await demoStores());
    await unlocked(tester, service);
    await openMain(tester);
    final main = sessionOf(tester).index
        .firstWhere((e) => e.title == 'Main')
        .ref;
    await saveTitle(tester, 'Main one');
    await wait(tester);
    await saveTitle(tester, 'Main two');
    await wait(tester);
    // Held on its way: a change of another entry of the same vault, saved
    // from elsewhere in the app meanwhile.
    final second = sessionOf(tester).index
        .firstWhere((e) => e.ref.store == 'primary' && e.ref != main)
        .ref;
    final hold = service.holdSaves = Completer<void>();
    final other = sessionOf(tester).updateEntry(
      second,
      (e) => e.setString(KdbxKeyCommon.NOTES, PlainValue('noted')),
    );
    await wait(tester, 1);
    await saveTitle(tester, 'Main three');
    await wait(tester, 2);
    hold.complete();
    service.holdSaves = null;
    await tester.runAsync(() => other);
    await wait(tester);
    final saves = service.saves.where((s) => s['store'] == 'primary').toList();
    expect(saves, hasLength(4));
    final file = await tester.runAsync(() => written(service, 'primary'));
    final entry = file!.body.rootGroup.getAllEntries().firstWhere(
      (e) => e.uuid == main.uuid,
    );
    expect(entry.label, 'Main three');
    final noted = file.body.rootGroup.getAllEntries().firstWhere(
      (e) => e.uuid == second.uuid,
    );
    expect(noted.getString(KdbxKeyCommon.NOTES)?.getText(), 'noted');
    expect(sessionOf(tester).unsaved, isEmpty);
    expect(find.byKey(const Key('tsm-unsaved-primary')), findsNothing);
  });

  testWidgets('a save refused as stale even after the merge: said, the '
      'change kept in the editor and the vault, written by Save again', (
    tester,
  ) async {
    final service = FakeService(await demoStores());
    await unlocked(tester, service);
    await openMain(tester);
    final main = sessionOf(tester).index
        .firstWhere((e) => e.title == 'Main')
        .ref;
    service.staleSaves = 2;
    await saveTitle(tester, 'Main kept');
    await wait(tester);
    expect(
      find.textContaining('your change could not be merged into it'),
      findsOneWidget,
    );
    await scrollTo(tester, 'tsm-field-title');
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const Key('tsm-field-title')),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text,
      'Main kept',
    );
    expect(sessionOf(tester).view(main)!.title, 'Main kept');
    expect(find.byKey(const Key('tsm-unsaved-primary')), findsOneWidget);
    expect(
      (await tester.runAsync(() => written(service, 'primary')))!.body.rootGroup
          .getAllEntries()
          .map((e) => e.label),
      isNot(contains('Main kept')),
    );

    await tester.tap(find.byKey(const Key('tsm-save-again-primary')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-unsaved-primary')), findsNothing);
    expect(
      (await tester.runAsync(() => written(service, 'primary')))!.body.rootGroup
          .getAllEntries()
          .map((e) => e.label),
      contains('Main kept'),
    );
  });

  testWidgets('the overlay editor: an overlay made and then edited twice, '
      'each save landing on the one before', (tester) async {
    final demo = await systemStores();
    final service = FakeService(demo.stores, unserved: [demo.staging]);
    await unlocked(tester, service);
    await tester.tap(find.byTooltip('List'));
    await tester.pump();
    final session = sessionOf(tester);
    final stripe = session.index.firstWhere(
      (v) => v.title == 'Stripe' && v.ref.store == 'primary',
    );
    await tester.scrollUntilVisible(
      find.byKey(Key('tsm-entry-${stripe.ref}')),
      100,
      scrollable: find
          .ancestor(
            of: find.byKey(Key('tsm-entry-${session.index.first.ref}')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(Key('tsm-entry-${stripe.ref}')));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-open-overlays')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(TomSecretsEntryEditor),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-open-overlays')));
    await tester.pumpAndSettle();

    // The cell makes its overlay (a save), then two edits (two saves).
    await tester.tap(find.byKey(const Key('tsm-matrix-cell-host:ci')));
    await wait(tester);
    for (final value in ['demo-ci-one', 'demo-ci-two']) {
      if (find.byKey(const Key('tsm-matrix-edit-host:ci')).evaluate().isEmpty) {
        await tester.tap(find.byKey(const Key('tsm-matrix-cell-host:ci')));
        await wait(tester, 2);
      }
      await tester.enterText(
        find.byKey(const Key('tsm-matrix-edit-host:ci')),
        value,
      );
      await tester.tap(find.byKey(const Key('tsm-matrix-save-host:ci')));
      await wait(tester);
    }
    final saves = service.saves.where((s) => s['store'] == 'primary').toList();
    expect(saves, hasLength(3));
    for (var i = 1; i < saves.length; i++) {
      expect(
        saves[i]['baseRevision'],
        isNot(saves[i - 1]['baseRevision']),
        reason: 'each on the revision the one before answered',
      );
    }
    final file = await tester.runAsync(() => written(service, 'primary'));
    final overlay = file!.body.rootGroup.getAllEntries().where(
      (e) =>
          e.label == 'Stripe' &&
          e.parent?.name.get() != null &&
          e.getString(KdbxKeyCommon.PASSWORD)?.getText() == 'demo-ci-two',
    );
    expect(overlay, hasLength(1));
    expect(sessionOf(tester).unsaved, isEmpty);
  });
}
