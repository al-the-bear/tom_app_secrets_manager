// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The entry editor's save keeps what another part of the app changed in
/// the same entry while it was open (a session call, as the overlay editor,
/// a tag or a move action make them): a field the form leaves as it was
/// keeps that change; a field the form changed is the form's. Against the
/// fake service. Demo data only.
library;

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

  Future<FakeService> unlocked(WidgetTester tester) async {
    final service = FakeService(await demoStores());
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
    await tester.tap(find.byKey(const Key('tsm-group-primary-Db')));
    await tester.pump();
    await tester.tap(find.text('Main'));
    await tester.pump();
    return service;
  }

  TomSecretsSession sessionOf(WidgetTester tester) => tester
      .element(find.byKey(const Key('tsm-rail')))
      .read<TomSecretsSession>();

  TomSecretsEntryRef mainOf(WidgetTester tester) =>
      sessionOf(tester).index.firstWhere((e) => e.title == 'Main').ref;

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

  Future<void> type(WidgetTester tester, String key, String text) async {
    await scrollTo(tester, key);
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
  }

  Future<void> save(WidgetTester tester) async {
    await scrollTo(tester, 'tsm-save-entry');
    await tester.tap(find.byKey(const Key('tsm-save-entry')));
    await wait(tester);
  }

  Future<KdbxEntry> written(
    WidgetTester tester,
    FakeService service,
    TomSecretsEntryRef ref,
  ) async {
    final file = await tester.runAsync(
      () => KdbxFormat().read(
        service.store('primary').stored,
        tomSecretsVaultCredentials(password: demoPassword),
      ),
    );
    return file!.body.rootGroup.getAllEntries().firstWhere(
      (e) => e.uuid == ref.uuid,
    );
  }

  testWidgets('notes changed elsewhere in the app, the title in the editor: '
      'both stand after the editor\'s save', (tester) async {
    final service = await unlocked(tester);
    final main = mainOf(tester);
    await type(tester, 'tsm-field-title', 'Main renamed');
    // Another part of the app changes the same entry meanwhile.
    await tester.runAsync(
      () => sessionOf(tester).updateEntry(
        main,
        (e) => e.setString(KdbxKeyCommon.NOTES, PlainValue('from elsewhere')),
      ),
    );
    await wait(tester, 2);
    await save(tester);
    final entry = await written(tester, service, main);
    expect(entry.label, 'Main renamed');
    expect(entry.getString(KdbxKeyCommon.NOTES)?.getText(), 'from elsewhere');
    // The form shows what was saved.
    await scrollTo(tester, 'tsm-field-notes');
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-field-notes'))),
          )
          .controller!
          .text,
      'from elsewhere',
    );
  });

  testWidgets('a tag added elsewhere is kept; the user name typed in the '
      'editor is saved', (tester) async {
    final service = await unlocked(tester);
    final main = mainOf(tester);
    await type(tester, 'tsm-field-user', 'editor-user');
    await tester.runAsync(
      () => sessionOf(tester).updateEntry(main, (e) => e.tags.set('rotate')),
    );
    await wait(tester, 2);
    await save(tester);
    final entry = await written(tester, service, main);
    expect(entry.getString(KdbxKeyCommon.USER_NAME)?.getText(), 'editor-user');
    expect(entry.tags.get(), 'rotate');
  });

  testWidgets('the same field changed in both: the editor\'s value stands', (
    tester,
  ) async {
    final service = await unlocked(tester);
    final main = mainOf(tester);
    await type(tester, 'tsm-field-title', 'Mine');
    await tester.runAsync(
      () => sessionOf(tester).updateEntry(main, (e) => e.label = 'Theirs'),
    );
    await wait(tester, 2);
    await save(tester);
    expect((await written(tester, service, main)).label, 'Mine');
  });
}
