// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Import screen, the Keys screen with the DP-85 ages, the key
/// reminders (banner, snooze, the daily notification), a key's due date and
/// the stale offline copy, against the fake service. Demo data only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Files implements TomSecretsFiles {
  final Map<String, Uint8List> disk = {};
  final List<String> deleted = [];
  String? next;

  @override
  Future<({String name, Uint8List bytes})?> pick() async => null;

  @override
  Future<bool> save(String name, Uint8List bytes) async => false;

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async => next;

  @override
  Future<Uint8List> read(String path) async => Uint8List.fromList(disk[path]!);

  @override
  Future<bool> delete(String path) async {
    deleted.add(path);
    return disk.remove(path) != null;
  }
}

final class _Notifier implements TomSecretsNotifier {
  final List<(String, String)> shown = [];
  @override
  Future<void> notify({
    required String title,
    required String body,
    void Function()? onClick,
    List<TomSecretsNotificationAction> actions = const [],
  }) async => shown.add((title, body));
}

/// A 1Password CSV export with demo data: two logins and an archived one.
const _onePasswordCsv =
    '"Title","Url","Username","Password","OTPAuth","Favorite","Archived","Tags","Notes"\n'
    '"Demo Mail","https://mail.example.com","demo.user@example.com","demo-pw-1","","true","false","mail","Demo note"\n'
    '"Demo Shop","https://shop.example.com","shopper","demo-pw-2","","false","false","","" \n'
    '"Demo Old","https://old.example.com","old","demo-old-pw","","false","true","",""\n';

Map<String, Object?> _key(String kind, String key, int days, {String? vault}) {
  final at = DateTime.now().toUtc().add(Duration(days: days, hours: 2));
  return {
    'kind': kind,
    'key': key,
    'vault': ?vault,
    'expiresAt': at.toIso8601String(),
    'daysLeft': days,
    'reminding': days <= 30,
  };
}

void main() {
  late FakeService service;
  late _Files files;
  late _Notifier notifier;
  late TomSecretsMemoryPreferences preferences;
  late TomSecretsHost host;
  late List<Uri> opened;

  setUp(() async {
    opened = [];
    service = FakeService(await demoStores());
    files = _Files();
    notifier = _Notifier();
    preferences = TomSecretsMemoryPreferences();
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: preferences,
      clipboard: _Clipboard(),
      files: files,
      notifier: notifier,
      openUrl: (url) async {
        opened.add(url);
        return true;
      },
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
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
    tester.view.physicalSize = const Size(1700, 1200);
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

  group('the Import screen', () {
    testWidgets('a CSV: the format chosen, mapped, previewed, imported and '
        'saved; the export deleted; a second import skips what is there', (
      tester,
    ) async {
      files.disk['/demo/export.csv'] = Uint8List.fromList(
        utf8.encode(_onePasswordCsv),
      );
      files.next = '/demo/export.csv';
      await unlocked(tester);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-import-pick')));
      await wait(tester);
      expect(find.text('export.csv'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('tsm-import-format-onePasswordCsv')),
      );
      await wait(tester);
      expect(find.byKey(const Key('tsm-import-run')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              inner<FilledButton>(find.byKey(const Key('tsm-import-run'))),
            )
            .onPressed,
        isNull,
        reason: 'only after a preview',
      );
      await tester.tap(find.byKey(const Key('tsm-import-preview')));
      await wait(tester);
      expect(find.text('3. Preview (nothing written yet)'), findsOneWidget);
      expect(find.text('2 added'), findsOneWidget);
      expect(find.text('1 left out (archived)'), findsOneWidget);
      expect(service.saves, isEmpty);

      await tester.tap(find.byKey(const Key('tsm-import-run')));
      await wait(tester, 5);
      expect(service.saves.single['store'], 'primary');
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-import-summary'))),
            )
            .data,
        contains('2 added'),
      );
      final primary = await tester.runAsync(
        () => KdbxFormat().read(
          service.store('primary').stored,
          tomSecretsVaultCredentials(password: demoPassword),
        ),
      );
      expect(
        primary!.body.rootGroup.getAllEntries().map((e) => e.label),
        containsAll(['Demo Mail', 'Demo Shop']),
      );
      await tester.ensureVisible(find.byKey(const Key('tsm-import-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-import-delete')));
      await wait(tester);
      expect(files.deleted, ['/demo/export.csv']);
      expect(find.byKey(const Key('tsm-import-gone')), findsOneWidget);

      // Again: what was imported is skipped.
      files.disk['/demo/export.csv'] = Uint8List.fromList(
        utf8.encode(_onePasswordCsv),
      );
      await tester.ensureVisible(find.byKey(const Key('tsm-import-pick')));
      await tester.tap(find.byKey(const Key('tsm-import-pick')));
      await wait(tester);
      await tester.tap(
        find.byKey(const Key('tsm-import-format-onePasswordCsv')),
      );
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-import-preview')));
      await wait(tester);
      expect(find.text('2 unchanged, skipped'), findsOneWidget);
    });

    testWidgets('a file that is not the export says so', (tester) async {
      files.disk['/demo/export.json'] = Uint8List.fromList(
        utf8.encode('not json'),
      );
      files.next = '/demo/export.json';
      await unlocked(tester);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-import-pick')));
      await wait(tester);
      // A .json can be Enpass's or Bitwarden's, and this content tells
      // neither: the user picks.
      expect(find.byKey(const Key('tsm-import-error')), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-import-format-enpassJson')));
      await wait(tester);
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-import-error'))),
            )
            .data,
        startsWith('Not a Enpass (JSON) export'),
      );
    });
  });

  group('Sign in with GitHub on the Keys screen (DP-83)', () {
    Future<void> keysScreen(WidgetTester tester) async {
      await unlocked(tester);
      await tester.tap(find.text('Keys'));
      await tester.pumpAndSettle();
      await wait(tester);
    }

    String state(WidgetTester tester) => tester
        .widget<Text>(inner<Text>(find.byKey(const Key('tsm-github-state'))))
        .data!;

    testWidgets('the App named once; the code shown, signed in; using a '
        'pasted token instead signs out', (tester) async {
      await keysScreen(tester);
      expect(find.byKey(const Key('tsm-github-client-id')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('tsm-github-client-id')),
        'Iv23demo',
      );
      await tester.tap(find.byKey(const Key('tsm-github-configure')));
      await wait(tester);
      expect(service.githubApp['clientId'], 'Iv23demo');
      expect(state(tester), startsWith('Not signed in'));

      await tester.tap(find.byKey(const Key('tsm-github-sign-in-button')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-github-code')), findsOneWidget);
      expect(find.text('WDJB-MJHT'), findsOneWidget);
      expect(opened, [Uri.parse('https://github.com/login/device')]);

      service.signedIn('demo-user');
      await wait(tester);
      expect(find.byKey(const Key('tsm-github-code')), findsNothing);
      expect(find.text('Signed in as demo-user.'), findsOneWidget);
      expect(state(tester), contains('as demo-user'));
      expect(state(tester), contains('2027-05-15'));

      await tester.tap(find.byKey(const Key('tsm-github-sign-out')));
      await wait(tester);
      expect(service.requests.map((r) => r['op']), contains('github.signOut'));
      expect(state(tester), startsWith('Not signed in'));
    });
  });

  group('the Keys screen and the reminders', () {
    testWidgets('the keys soonest first, marked; the DP-85 ages saved', (
      tester,
    ) async {
      service.keys = [
        _key('approver_key', 'approver-key:demo-host', 400),
        _key('github_token', 'github-token:al-the-bear/demo-vault', 5),
        _key('vault_keys', 'vault-keys:team', 200, vault: 'team'),
      ];
      await unlocked(tester);
      await tester.tap(find.text('Keys'));
      await tester.pumpAndSettle();
      await wait(tester);
      final titles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((t) => t.title is Text ? (t.title! as Text).data : null)
          .where(
            (t) =>
                t != null &&
                (t.startsWith('GitHub') ||
                    t.startsWith('Key file') ||
                    t.startsWith('Approver')),
          )
          .toList();
      expect(titles, [
        'GitHub token for al-the-bear/demo-vault',
        'Key file and repository key of team',
        'Approver key pair of demo-host',
      ]);
      expect(find.textContaining('5 days left · reminding'), findsOneWidget);
      expect(
        find.byKey(const Key('tsm-key-due-vault-keys:team')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const Key('tsm-ages-keyPairAgeMonths-more')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-ages-keyPairAgeMonths-more')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('tsm-ages-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-ages-save')));
      await wait(tester);
      expect(service.device['keyPairAgeMonths'], 25);
      expect(service.device['otherKeyWarningDays'], 30);
    });

    testWidgets('a banner while a key is due; snoozed until its next step; '
        'Open Keys; one notification a day', (tester) async {
      service.keys = [
        _key('github_token', 'github-token:al-the-bear/demo-vault', 5),
      ];
      await unlocked(tester);
      expect(find.byKey(const Key('tsm-reminder-banner')), findsOneWidget);
      expect(
        find.textContaining('the GitHub token for al-the-bear/demo-vault'),
        findsOneWidget,
      );
      expect(notifier.shown.single.$1, 'A key is due');
      expect(notifier.shown.single.$2, contains('in 5 days'));

      await tester.tap(find.byKey(const Key('tsm-reminder-snooze')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-reminder-banner')), findsNothing);
      expect(jsonDecode(preferences.read(TomSecretsReminderKeys.snoozed)!), {
        'github-token:al-the-bear/demo-vault': '7',
      });

      // The key reaches its next step: the banner is back.
      service.keys = [
        _key('github_token', 'github-token:al-the-bear/demo-vault', 1),
      ];
      final c = tester
          .element(find.byKey(const Key('tsm-rail')))
          .read<TomSecretsServiceConnection>();
      await tester.runAsync(c.refreshStatus);
      await tester.pump();
      expect(find.byKey(const Key('tsm-reminder-banner')), findsOneWidget);
      expect(notifier.shown, hasLength(1), reason: 'once a day');
      await tester.tap(find.byKey(const Key('tsm-reminder-open')));
      await tester.pumpAndSettle();
      await wait(tester);
      expect(find.byKey(const Key('tsm-keys')), findsOneWidget);
    });
  });

  group('texts and grades (tsm_i18n7)', () {
    Finder absorbedAround(Finder finder) => find.ancestor(
      of: finder,
      matching: find.byWidgetPredicate(
        (w) => w is AbsorbPointer && w.absorbing,
      ),
    );

    Future<void> keysScreen(WidgetTester tester, {String? scopePath}) async {
      if (scopePath == null) {
        await unlocked(tester);
      } else {
        await unlocked(tester, scopePath: scopePath);
      }
      await tester.tap(find.text('Keys'));
      await tester.pumpAndSettle();
      await wait(tester);
    }

    testWidgets('the Keys screen mounted under another scope reads its '
        'texts there', (tester) async {
      installTexts(at: ['a.b']);
      service.keys = [_key('vault_keys', 'vault-keys:team', 5, vault: 'team')];
      await keysScreen(tester, scopePath: 'a.b');
      expect(find.byKey(const Key('tsm-keys')), findsOneWidget);
      expect(find.text('Keys and their dates'), findsOneWidget);
      expect(find.text("Rotate a vault's keys"), findsOneWidget);
      expect(find.textContaining('5 days left · reminding'), findsOneWidget);
      expect(
        absorbedAround(find.byKey(const Key('tsm-keys-secret-max-age'))),
        findsNothing,
      );
    });

    testWidgets("a policy hides a vault key's Rotate, makes the maximum age "
        'read-only and refuses finishing a rotation', (tester) async {
      await installPolicy({
        'tom_secrets_ui.keys.list.rotateVaultButton': 'none',
        'tom_secrets_ui.keys.ages.secretMaxAgeField': 'read',
        'tom_secrets_ui.keys.pending.finishButton': 'none',
      });
      service.keys = [_key('vault_keys', 'vault-keys:team', 5, vault: 'team')];
      await keysScreen(tester);
      expect(find.byKey(const Key('tsm-key-vault-keys:team')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-key-vault-keys:team')),
          matching: find.text('Due date…'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-key-vault-keys:team')),
          matching: find.text('Rotate…'),
        ),
        findsNothing,
      );
      expect(
        absorbedAround(find.byKey(const Key('tsm-keys-secret-max-age'))),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('keys.pending.finishButton', () => ran = true)();
      expect(ran, isFalse);
    });
  });

  group('state', () {
    test('the daily notification: once a day, again the next day', () async {
      final connection = TomSecretsServiceConnection(FakeHost(service));
      addTearDown(connection.dispose);
      service.keys = [_key('vault_keys', 'vault-keys:team', -2, vault: 'team')];
      await connection.connect();
      await connection.unlock(demoPassword);
      final reminders = TomSecretsReminders(connection, preferences);
      final texts = inPackage(TomTexts.new);
      final day = DateTime(2026, 11, 15, 9);
      expect(
        await reminders.notifyDaily(notifier, now: day, texts: texts),
        isTrue,
      );
      expect(notifier.shown.single.$2, contains('the keys of team (expired)'));
      expect(
        await reminders.notifyDaily(
          notifier,
          now: day.add(const Duration(hours: 5)),
          texts: texts,
        ),
        isFalse,
      );
      expect(
        await reminders.notifyDaily(
          notifier,
          now: day.add(const Duration(days: 1)),
          texts: texts,
        ),
        isTrue,
      );
    });

    test('a system secret near its maximum age: its own notification once '
        'a week, beside the daily one of the keys (tsm_vuln28)', () async {
      final connection = TomSecretsServiceConnection(FakeHost(service));
      addTearDown(connection.dispose);
      service.keys = [
        _key('secret_age', 'secret-age:team/Api/Token', 12, vault: 'team'),
      ];
      await connection.connect();
      await connection.unlock(demoPassword);
      final reminders = TomSecretsReminders(connection, preferences);
      final texts = inPackage(TomTexts.new);
      expect(reminders.due.single.isSecretAge, isTrue);
      expect(
        inPackage(() => tomSecretsText(reminders.due.single.label)),
        contains('the secret team/Api/Token'),
      );
      final day = DateTime(2026, 11, 15, 9);
      expect(
        await reminders.notifyDaily(notifier, now: day, texts: texts),
        isTrue,
      );
      expect(notifier.shown.single.$1, 'A secret is due for rotation');
      // Not the next days: once a week.
      for (final d in [1, 3, 6]) {
        expect(
          await reminders.notifyDaily(
            notifier,
            now: day.add(Duration(days: d)),
            texts: texts,
          ),
          isFalse,
          reason: 'day $d',
        );
      }
      expect(
        await reminders.notifyDaily(
          notifier,
          now: day.add(const Duration(days: 7)),
          texts: texts,
        ),
        isTrue,
      );
      expect(notifier.shown, hasLength(2));
      // A key due the same day is still told once a day, on its own.
      service.keys = [
        ...service.keys,
        _key('vault_keys', 'vault-keys:team', 3, vault: 'team'),
      ];
      await connection.refreshStatus();
      expect(
        await reminders.notifyDaily(
          notifier,
          now: day.add(const Duration(days: 8)),
          texts: texts,
        ),
        isTrue,
      );
      expect(notifier.shown.last.$1, 'A key is due');
      expect(notifier.shown, hasLength(3));
    });

    test('an offline copy older than 7 days is stale', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      TomSecretsStoreState at(String state, Duration age) =>
          TomSecretsStoreState(
            name: 'team',
            state: state,
            source: 'cache',
            fetchedAt: now.subtract(age),
          );
      expect(at('offline', const Duration(days: 8)).isStaleAt(now), isTrue);
      expect(at('offline', const Duration(days: 6)).isStaleAt(now), isFalse);
      expect(
        const TomSecretsStoreState(
          name: 'team',
          state: 'current',
          source: 'github',
        ).isStaleAt(now),
        isFalse,
      );
    });

    test('a vault\'s keys get a due date: the primary\'s tsm.keys-due, '
        'another vault\'s entry Expires', () async {
      // The primary lists team with its keys.
      final primary = await KdbxFormat().read(
        service.store('primary').stored,
        tomSecretsVaultCredentials(password: demoPassword),
      );
      TomSecretsPrimaryVaults(primary).put(
        TomSecretsVaultKeys(
          name: 'team',
          locator: 'file:/demo/team.kdbx',
          password: 'team-demo-pw',
        ),
      );
      service.store('primary')
        ..stored = await primary.save()
        ..revision = tomSecretsBlobId(service.store('primary').stored);
      final connection = TomSecretsServiceConnection(FakeHost(service));
      final session = TomSecretsSession(connection, preferences);
      addTearDown(() {
        session.dispose();
        connection.dispose();
      });
      await connection.connect();
      await connection.unlock(demoPassword);
      while (session.vaults.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await session.setVaultKeysDue('primary', DateTime.utc(2028, 1, 2));
      await session.setVaultKeysDue('team', DateTime.utc(2027, 3, 4));
      final back = await KdbxFormat().read(
        service.store('primary').stored,
        tomSecretsVaultCredentials(password: demoPassword),
      );
      expect(TomSecretsMetadata.read(back).keysDue, DateTime.utc(2028, 1, 2));
      final team = TomSecretsPrimaryVaults(back).byName('team')!;
      expect(team.expires, DateTime.utc(2027, 3, 4));
      expect(team.password, 'team-demo-pw', reason: 'the keys stay');
    });
  });
}
