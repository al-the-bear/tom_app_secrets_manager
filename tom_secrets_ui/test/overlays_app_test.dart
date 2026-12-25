// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The screens of overlays and system secrets against the fake service: the
/// vault-aware and uniform switch, the Overlay editor (the matrix, a cell
/// creating its overlay, "which value does … get?"), the Environments table
/// with a file opened for editing only, and the Conflicts screen with the
/// merge view. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';
import 'support/texts.dart';
import 'support/auth.dart';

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

void main() {
  late FakeService service;
  late FakeStore staging;
  late TomSecretsHost host;

  setUp(() async {
    final demo = await systemStores();
    staging = demo.staging;
    service = FakeService(demo.stores, unserved: [staging]);
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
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

  Future<void> unlocked(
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
  }

  String details(WidgetTester tester, String title, String store) {
    final session = tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
    final ref = session.index
        .firstWhere((v) => v.title == title && v.ref.store == store)
        .ref;
    return tester
        .widget<Text>(inner<Text>(find.byKey(Key('tsm-entry-details-$ref'))))
        .data!;
  }

  testWidgets('the vault-aware and uniform switch changes the entry lines', (
    tester,
  ) async {
    await unlocked(tester);
    await tester.tap(find.byTooltip('List'));
    await tester.pump();
    expect(details(tester, 'Stripe', 'primary'), contains('stripe.key'));
    expect(details(tester, 'Stripe', 'primary'), contains('1 client'));
    expect(details(tester, 'Twin', 'primary'), contains('(no key)'));
    await tester.tap(find.text('Uniform'));
    await tester.pump();
    expect(details(tester, 'Twin', 'primary'), isNot(contains('(no key)')));
    expect(details(tester, 'Stripe', 'prod'), contains('bound env:prod'));
  });

  /// Opens the overlay editor of primary's Stripe entry.
  Future<void> openOverlays(WidgetTester tester) async {
    await tester.tap(find.byTooltip('List'));
    await tester.pump();
    final session = tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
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
  }

  testWidgets('the overlay editor\'s close button is in the dialog\'s top '
      'right corner, at the end of the title row, the field picker not '
      'beside it (tsm_ux7)', (tester) async {
    await unlocked(tester);
    await openOverlays(tester);
    final close = find.byKey(const Key('tsm-overlay-close'));
    expect(close, findsOneWidget);
    // The dialog's card: the editor fills it.
    final dialog = tester.getRect(find.byType(TomSecretsOverlayEditor));
    final button = tester.getRect(close);
    expect(dialog.right - button.right, lessThanOrEqualTo(16));
    expect(button.top - dialog.top, lessThanOrEqualTo(16));
    // The last thing of its row.
    final row = tester.widget<Row>(
      find.ancestor(of: close, matching: find.byType(Row)).first,
    );
    expect(row.children.last.key, const Key('tsm-overlay-close'));
    // The field picker is on a row below, not beside the button.
    final field = tester.getRect(find.byKey(const Key('tsm-overlay-field')));
    expect(field.top, greaterThanOrEqualTo(button.bottom));
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-overlay-matrix')), findsNothing);
  });

  testWidgets('the overlay editor: the matrix, a click creating an overlay, '
      'which value', (tester) async {
    await unlocked(tester);
    await tester.tap(find.byTooltip('List'));
    await tester.pump();
    final session = tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
    final stripe = session.index.firstWhere(
      (v) => v.title == 'Stripe' && v.ref.store == 'primary',
    );
    // The entry list builds lazily: scrolled to the entry.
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
    // The editor builds lazily too.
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
    expect(find.byKey(const Key('tsm-overlay-matrix')), findsOneWidget);
    expect(find.text('stripe.key'), findsWidgets);
    // Masked until revealed.
    expect(find.textContaining('demo-stripe-bomber'), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-matrix-reveal-host:bomber')));
    await tester.pump();
    expect(find.textContaining('demo-stripe-bomber'), findsOneWidget);
    expect(find.text('ambiguous: 2 rank equal'), findsNothing);

    // A click on a cell without an overlay creates one and edits it.
    await tester.tap(find.byKey(const Key('tsm-matrix-cell-host:ci')));
    await wait(tester);
    expect(service.saves, hasLength(1));
    await tester.enterText(
      find.byKey(const Key('tsm-matrix-edit-host:ci')),
      'demo-stripe-ci',
    );
    await tester.tap(find.byKey(const Key('tsm-matrix-save-host:ci')));
    await wait(tester);
    expect(service.saves, hasLength(2));
    expect(find.byKey(const Key('tsm-matrix-menu-host:ci')), findsOneWidget);

    final matrix = find
        .descendant(
          of: find.byKey(const Key('tsm-overlay-matrix')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-matrix-env:prod')),
      300,
      scrollable: matrix,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-matrix-env:prod')),
        matching: find.text('prod\'s file'),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('tsm-which-input')),
      300,
      scrollable: matrix,
    );
    await tester.enterText(
      find.byKey(const Key('tsm-which-input')),
      '[env:prod]',
    );
    await tester.tap(find.byKey(const Key('tsm-which-resolve')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(inner<Text>(find.byKey(const Key('tsm-which-answer'))))
          .data,
      'Password from prod\'s file (Stripe).',
    );
  });

  testWidgets('environments: the key across the files; a vault not served '
      'opened through the service, edited in place and saved there', (
    tester,
  ) async {
    await unlocked(tester);
    await tester.tap(find.text('Environments'));
    await tester.pump();
    expect(find.byKey(const Key('tsm-env-column-primary')), findsOneWidget);
    expect(find.byKey(const Key('tsm-env-column-prod')), findsOneWidget);
    expect(find.text('stripe.key'), findsOneWidget);
    expect(find.byKey(const Key('tsm-env-column-staging')), findsNothing);

    await tester.tap(find.byKey(const Key('tsm-env-open-staging')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-env-column-staging')), findsOneWidget);
    expect(find.byKey(const Key('tsm-env-open-staging')), findsNothing);
    expect(find.text('env:staging · not served: editing only'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-env-cell-staging|stripe.key')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('tsm-env-edit-staging|stripe.key')),
      'demo-stripe-staging-2',
    );
    await tester.tap(
      find.byKey(const Key('tsm-env-commit-staging|stripe.key')),
    );
    await wait(tester);
    // Written through the service, where the vault lives.
    expect(service.saves.single['store'], 'staging');
    final back = await tester.runAsync(
      () => KdbxFormat().read(
        staging.stored,
        tomSecretsVaultCredentials(password: 'staging-demo-pw'),
      ),
    );
    expect(
      back!.body.rootGroup
          .getAllEntries()
          .firstWhere((e) => e.label == 'Stripe')
          .getString(KdbxKeyCommon.PASSWORD)!
          .getText(),
      'demo-stripe-staging-2',
    );
    await tester.tap(find.byKey(const Key('tsm-env-close-staging')));
    await tester.pump();
    expect(find.byKey(const Key('tsm-env-column-staging')), findsNothing);
    expect(find.byKey(const Key('tsm-env-open-staging')), findsOneWidget);
  });

  testWidgets('conflicts: listed, resolved in the merge view, the record '
      'cleared', (tester) async {
    await unlocked(tester);
    await tester.tap(find.text('Conflicts'));
    await tester.pump();
    expect(find.byKey(const Key('tsm-conflict-list')), findsOneWidget);
    expect(find.text('Box'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-resolve-conflicts')));
    await tester.pumpAndSettle();
    expect(find.text('Resolve conflicts (2)'), findsOneWidget);
    // Confirm both rows as kept.
    await tester.tap(find.byKey(const Key('tom-merge-confirm')));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tom-merge-confirm')));
    await wait(tester);
    expect(find.byKey(const Key('tom-merge-empty')), findsOneWidget);
    expect(service.saves, hasLength(2));
    await tester.tap(find.byKey(const Key('tom-merge-close')));
    await tester.pumpAndSettle();
    expect(find.text('No conflicts.'), findsOneWidget);
  });

  group('texts and grades of Environments, overlays and Conflicts '
      '(tsm_i18n5)', () {
    testWidgets('mounted under another scope they read their texts there', (
      tester,
    ) async {
      installTexts(at: ['a.b']);
      await unlocked(tester, scopePath: 'a.b');
      await tester.tap(find.text('Environments'));
      await wait(tester);
      expect(find.text('New vault\u2026'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              inner<TextField>(find.byKey(const Key('tsm-env-filter'))),
            )
            .decoration
            ?.hintText,
        'Filter keys',
      );
      await tester.tap(find.text('Conflicts'));
      await tester.pump();
      expect(find.text('Resolve\u2026'), findsOneWidget);
    });

    testWidgets('a policy hides "New vault…" and "Resolve…", makes the '
        'filter read-only and refuses removing an overlay', (tester) async {
      await installPolicy({
        'tom_secrets_ui.environments.header.newVaultButton': 'none',
        'tom_secrets_ui.environments.header.filterSearchField': 'read',
        'tom_secrets_ui.conflicts.header.resolveButton': 'none',
        'tom_secrets_ui.overlays.matrix.removeMenuItem': 'none',
      });
      await unlocked(tester);
      await tester.tap(find.text('Environments'));
      await wait(tester);
      expect(find.byKey(const Key('tsm-env-column-primary')), findsOneWidget);
      expect(find.text('New vault\u2026'), findsNothing);
      expect(absorbedAt(find.byKey(const Key('tsm-env-filter'))), findsWidgets);
      await tester.tap(find.text('Conflicts'));
      await tester.pump();
      expect(find.byKey(const Key('tsm-conflict-list')), findsOneWidget);
      expect(find.text('Resolve\u2026'), findsNothing);
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('overlays.matrix.removeMenuItem', () => ran = true)();
      expect(ran, isFalse);
    });
  });
}
