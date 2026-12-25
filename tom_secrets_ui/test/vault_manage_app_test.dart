// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Managing groups and vaults in the vault browser: a group deleted with
/// its entries (they go to the recycle bin), the recycle bin emptied, a
/// vault removed (its file deleted or kept, its keys kept or forgotten, the
/// history cut for a GitHub vault), and the New vault dialog's "Add an
/// existing vault" (a vault found, or a location typed in). Against the
/// fake service; demo data only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  late FakeService service;

  setUp(() async {
    service = FakeService(await demoStores());
  });

  Future<void> wait(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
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
  }

  Future<KdbxFile> stored(String store) {
    final s = service.stores.firstWhere((s) => s.name == store);
    return tomSecretsDecodeStored(
      s.location,
      s.stored,
      tomSecretsVaultCredentials(password: s.password),
    );
  }

  Future<void> menu(WidgetTester tester, Finder row, String item) async {
    await tester.tap(
      find.descendant(of: row, matching: find.byType(PopupMenuButton<String>)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('a group that is not empty says so; deleted, its entries go to '
      'the recycle bin; the recycle bin is emptied for good', (tester) async {
    await start(tester);
    final db = find.byKey(const Key('tsm-group-primary-Db'));
    expect(db, findsOneWidget);
    await menu(tester, db, 'Delete…');
    expect(find.textContaining('The group is not empty'), findsOneWidget);
    expect(find.textContaining('1 entry'), findsWidgets);
    await tester.tap(find.byKey(const Key('tsm-confirm')));
    await wait(tester, 6);
    expect(db, findsNothing);
    var primary = await tester.runAsync(() => stored('primary'));
    expect(
      primary!.body.rootGroup.groups.map((g) => g.name.get()),
      isNot(contains('Db')),
    );
    expect(
      primary.recycleBin!.entries.map((e) => e.label),
      contains('Main'),
      reason: 'restorable from the recycle bin',
    );

    final bin = find.byKey(
      Key('tsm-group-primary-${primary.recycleBin!.name.get()}'),
    );
    await menu(tester, bin, 'Empty the recycle bin…');
    expect(find.textContaining('cannot be restored'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-confirm')));
    await wait(tester, 6);
    primary = await tester.runAsync(() => stored('primary'));
    expect(primary!.recycleBin!.entries, isEmpty);
  });

  testWidgets('an empty group is deleted after one question', (tester) async {
    await start(tester);
    final session = tester
        .element(find.byType(TomSecretsMainShell))
        .read<TomSecretsSession>();
    await tester.runAsync(() => session.createGroup('team', null, 'Empty'));
    await wait(tester);
    final empty = find.byKey(const Key('tsm-group-team-Empty'));
    await menu(tester, empty, 'Delete…');
    expect(find.text('The group is empty.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-confirm')));
    await wait(tester, 6);
    expect(empty, findsNothing);
  });

  testWidgets('a vault is removed: its file deleted on request, its keys '
      'kept by default; the primary has no "Remove"', (tester) async {
    await start(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('tsm-vault-primary')),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Remove the vault…'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await menu(
      tester,
      find.byKey(const Key('tsm-vault-team')),
      'Remove the vault…',
    );
    expect(find.text('Remove the vault team?'), findsOneWidget);
    // A file: vault has no history to cut.
    await tester.tap(find.byKey(const Key('tsm-remove-file')));
    await tester.pump();
    expect(find.byKey(const Key('tsm-remove-history')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-remove-confirm')));
    await wait(tester, 6);
    expect(service.removals.single, {
      'store': 'team',
      'keepKeys': true,
      'deleteFile': true,
      'cutHistory': false,
    });
    expect(find.byKey(const Key('tsm-vault-team')), findsNothing);
    expect(service.keptVaults.keys, ['file:/demo/team.kdbx']);
  });

  testWidgets('a GitHub vault: removing its history is asked once its file '
      'is to be deleted, and says what it does to the repository', (
    tester,
  ) async {
    final team = service.stores.removeLast();
    service.stores.add(
      FakeStore(
        'team',
        team.password,
        team.stored,
        location: 'github:demo-org/vaults/team.kdbx',
      ),
    );
    await start(tester);
    await menu(
      tester,
      find.byKey(const Key('tsm-vault-team')),
      'Remove the vault…',
    );
    expect(find.byKey(const Key('tsm-remove-history')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-remove-file')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-remove-history-warning'))),
          )
          .data,
      contains('every vault in this repository keeps only its current state'),
    );
    await tester.tap(find.byKey(const Key('tsm-remove-history')));
    await tester.tap(find.byKey(const Key('tsm-remove-forget')));
    await tester.pump();
    expect(find.byKey(const Key('tsm-remove-nothing-left')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-remove-confirm')));
    await wait(tester, 6);
    expect(service.removals.single, {
      'store': 'team',
      'keepKeys': false,
      'deleteFile': true,
      'cutHistory': true,
    });
    expect(service.keptVaults, isEmpty);
  });

  testWidgets('"Add an existing vault": a vault removed with its keys comes '
      'back without them; a file found needs its keys, a wrong password is '
      'said', (tester) async {
    final team = service.stores.removeLast();
    service.keptVaults[team.location] = team;
    service.strayFiles.add(
      FakeStore(
        'archive',
        'archive-demo-pw',
        await demoVault('archive', 'archive-demo-pw', (_) {}),
        location: 'github:demo-org/vaults/archive.kdbx',
      ),
    );
    await start(tester);
    expect(find.byKey(const Key('tsm-vault-team')), findsNothing);

    Future<void> openDialog() async {
      await tester.tap(find.byKey(const Key('tsm-new-vault')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-newvault-mode-existing')));
      await wait(tester, 3);
    }

    await openDialog();
    await tester.tap(
      find.byKey(Key('tsm-newvault-candidate-${team.location}')),
    );
    await tester.pump();
    expect(find.byKey(const Key('tsm-newvault-keys-kept')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-newvault-name'))),
          )
          .controller!
          .text,
      'team',
    );
    await tester.tap(find.byKey(const Key('tsm-newvault-add')));
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-vault-team')), findsOneWidget);
    expect(service.keptVaults, isEmpty);

    await openDialog();
    await tester.tap(
      find.byKey(
        const Key('tsm-newvault-candidate-github:demo-org/vaults/archive.kdbx'),
      ),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('tsm-newvault-existing-password')),
      'not-it',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-newvault-add')));
    await wait(tester, 4);
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-newvault-error'))),
          )
          .data,
      contains('do not open'),
    );
    await tester.enterText(
      find.byKey(const Key('tsm-newvault-existing-password')),
      'archive-demo-pw',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-newvault-add')));
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-vault-archive')), findsOneWidget);
  });

  testWidgets('a location typed in: owner/repository/path is a GitHub vault, '
      'an absolute path a file', (tester) async {
    service.strayFiles.add(
      FakeStore(
        'typed',
        'typed-demo-pw',
        await demoVault('typed', 'typed-demo-pw', (_) {}),
        location: 'github:demo-org/other/typed.kdbx',
      ),
    );
    await start(tester);
    await tester.tap(find.byKey(const Key('tsm-new-vault')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-newvault-mode-existing')));
    await wait(tester, 3);
    await tester.enterText(
      find.byKey(const Key('tsm-newvault-existing-location')),
      'demo-org/other/typed.kdbx',
    );
    await tester.enterText(find.byKey(const Key('tsm-newvault-name')), 'typed');
    await tester.enterText(
      find.byKey(const Key('tsm-newvault-existing-password')),
      'typed-demo-pw',
    );
    await tester.pump();
    expect(
      find.byKey(const Key('tsm-newvault-existing-token')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-newvault-add')));
    await wait(tester, 6);
    expect(find.byKey(const Key('tsm-vault-typed')), findsOneWidget);
  });
}
