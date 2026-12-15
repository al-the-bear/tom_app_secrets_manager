import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomTextField;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/auth.dart';
import 'support/fake_service.dart';
import 'support/scope.dart';
import 'support/texts.dart';

/// The vault browser and the entry editor on Tom Core's texts and grades
/// (tsm_i18n5): mounted under another scope, and under a narrowing policy.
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

  Future<void> wait(WidgetTester tester, [int rounds = 5]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<TomSecretsSession> unlocked(
    WidgetTester tester, {
    String scopePath = 'tom_secrets_ui',
  }) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(scopePath, () => TomSecretsApp(host: host)),
    );
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    return tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
  }

  Future<void> markMain(WidgetTester tester, TomSecretsSession session) async {
    session.toggleMarked(
      session.index.firstWhere((v) => v.title == 'Main').ref,
    );
    await tester.pump();
  }

  Future<void> openMain(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('tsm-group-primary-Db')));
    await tester.pump();
    await tester.tap(find.text('Main'));
    await tester.pump();
  }

  group('the vault browser', () {
    testWidgets('mounted under another scope it reads its texts there', (
      tester,
    ) async {
      installTexts(at: ['a.b']);
      final session = await unlocked(tester, scopePath: 'a.b');
      await markMain(tester, session);
      expect(find.text('1 marked'), findsOneWidget);
      expect(find.byTooltip('Move to the recycle bin'), findsOneWidget);
      expect(find.byTooltip('Tag…'), findsOneWidget);
    });

    testWidgets('a policy hides "Move to the recycle bin", makes the tag '
        'field read-only and refuses the delete', (tester) async {
      await installPolicy({
        'tom_secrets_ui.vaults.marked.deleteIconButton': 'none',
        'tom_secrets_ui.vaults.marked.tagField': 'read',
      });
      final session = await unlocked(tester);
      await markMain(tester, session);
      expect(find.byKey(const Key('tsm-marked-actions')), findsOneWidget);
      expect(find.byTooltip('Move to the recycle bin'), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-tag-marked')));
      await tester.pumpAndSettle();
      expect(find.text('Add a tag'), findsOneWidget);
      expect(
        absorbedAt(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TomTextField),
          ),
        ),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('vaults.marked.deleteIconButton', () => ran = true)();
      expect(ran, isFalse);
      expect(service.saves, isEmpty);
    });
  });

  group('the entry editor', () {
    testWidgets('mounted under another scope it reads its texts there', (
      tester,
    ) async {
      installTexts(at: ['a.b']);
      await unlocked(tester, scopePath: 'a.b');
      await openMain(tester);
      expect(find.text('User name'), findsWidgets);
      expect(find.byTooltip('Reveal for 30 seconds'), findsWidgets);
      expect(find.byTooltip('Generate a password'), findsOneWidget);
      expect(find.text('Add a field'), findsOneWidget);
    });

    testWidgets('a policy hides a custom field\'s Remove, makes the user name '
        'read-only and refuses the removal', (tester) async {
      await installPolicy({
        'tom_secrets_ui.entryEditor.custom.removeIconButton': 'none',
        'tom_secrets_ui.entryEditor.fields.userNameField': 'read',
        'tom_secrets_ui.entryEditor.fields.notesField': 'read',
      });
      await unlocked(tester);
      await openMain(tester);
      await tester.tap(find.byKey(const Key('tsm-add-field')));
      await tester.pump();
      expect(find.byTooltip('Protect'), findsOneWidget, reason: 'a new row');
      expect(find.byTooltip('Remove'), findsNothing);
      expect(absorbedAt(find.byKey(const Key('tsm-field-user'))), findsWidgets);
      // A plain field graded by tomSecretsGraded.
      expect(
        find.ancestor(
          of: find.byKey(const Key('tsm-field-notes')),
          matching: find.byWidgetPredicate(
            (w) => w is AbsorbPointer && w.absorbing,
          ),
        ),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('entryEditor.custom.removeIconButton', () => ran = true)();
      expect(ran, isFalse);
    });
  });
}
