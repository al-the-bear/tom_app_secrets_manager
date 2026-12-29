// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Environment profiles in the app (protocol.md 5.9, 7.3) against
/// the fake service: a profile entry made from the New entry menu's type,
/// edited through its own fields and saved as the definition core reads,
/// a row's problem shown at its field and nothing saved; Check resolving
/// the saved profile under a dimension value (the overlay that won) and
/// naming what would fail; a `tsm-env` grant read as its profile; the
/// approval prompt naming the profile and its dimensions. Demo data only.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Window implements TomSecretsWindowHost {
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> quit() async {}
}

void main() {
  group('the draft and the grant line', () {
    test('a profile reads back from its definition, rows checked, written '
        'through core', () {
      final draft = TomSecretsEnvProfileDraft.fromText(
        jsonEncode({
          'description': 'the web shop',
          'dimensions': {
            'env': {
              'required': true,
              'values': ['dev', 'prod'],
              'default': 'dev',
            },
          },
          'includes': ['primary/Profiles/Base'],
          'variables': [
            {'name': 'DB', 'reference': 'primary/Db/Main', 'delivery': 'pipe'},
          ],
        }),
      );
      addTearDown(draft.dispose);
      expect(draft.description.text, 'the web shop');
      expect(draft.variables.single.delivery, TomSecretsProfileDelivery.pipe);
      expect(draft.dimensions.single.allowed, ['dev', 'prod']);
      expect(draft.includes.single.reference.text, 'primary/Profiles/Base');
      draft.edited = true;
      final text = draft.toText()!;
      final again = TomSecretsEnvProfile.parse(text);
      expect(again.variables.single.name, 'DB');
      expect(again.dimensions.single.defaultValue, 'dev');

      draft.variables.add(TomSecretsProfileVariableRow(name: 'DB'));
      draft.variables.add(
        TomSecretsProfileVariableRow(name: '1BAD', reference: 'x'),
      );
      draft.dimensions.single.defaultValue.text = 'qa';
      expect(draft.toText(), isNull);
      expect(
        draft.variables[1].problem,
        TomSecretsProfileProblem.variableTwice,
      );
      expect(draft.variables[2].problem, TomSecretsProfileProblem.variableName);
      expect(
        draft.dimensions.single.problem,
        TomSecretsProfileProblem.defaultNotAllowed,
      );
    });

    test('a definition that does not read is kept until the user edits', () {
      final draft = TomSecretsEnvProfileDraft.fromText('not json');
      addTearDown(draft.dispose);
      expect(draft.unreadable, isNotNull);
      expect(draft.toText(), 'not json');
    });

    test('the profile a tsm env command line names', () {
      final short = tomSecretsProfileOfArguments(
        'env fleet/Web@env=prod,region=eu -- x',
      )!;
      expect(short.profile, 'fleet/Web');
      expect(short.dimensions, {'env': 'prod', 'region': 'eu'});
      expect(
        tomSecretsProfileOfArguments(
          'env fleet/Web --dim env=prod -- ./server --port 1',
        )?.dimensions,
        {'env': 'prod'},
      );
      expect(
        tomSecretsProfileOfArguments('run --profile fleet/Web -- x')?.profile,
        'fleet/Web',
      );
      final url = tomSecretsProfileOfArguments(
        'run --env-file env://fleet/Web?env=prod -- x',
      )!;
      expect(url.profile, 'fleet/Web');
      expect(url.dimensions, {'env': 'prod'});
      expect(tomSecretsProfileOfArguments('run --map A=b -- x'), isNull);
    });

    test('Clients › Grants reads a tsm-env grant as its profile, its '
        'dimensions, folder and command, never its digest', () {
      final grant = TomSecretsGrant.fromWire({
        'id': 'g-1',
        'subject':
            'tsm-env ${'a' * 64} /usr/local/bin/tsm => /home/demo/shop => '
            '/home/demo/shop/server => env fleet/Web@env=prod -- ./server',
      });
      final text = inPackage(() => tomSecretsText(grant.groupText));
      expect(
        text,
        'tsm env fleet/Web (env=prod) in /home/demo/shop: '
        '/home/demo/shop/server',
      );
      expect(text, isNot(contains('a' * 64)));
    });
  });

  group('the editor, Check and the prompt', () {
    late FakeService service;
    late TomSecretsHost host;

    setUp(() async {
      service = FakeService(await demoStores());
      host = TomSecretsHost(
        service: FakeHost(service),
        preferences: TomSecretsMemoryPreferences(),
        clipboard: _Clipboard(),
        window: _Window(),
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

    Future<void> unlocked(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1700, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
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
            maxScrolls: 40,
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

    Future<void> tap(WidgetTester tester, String key) async {
      await scrollTo(tester, key);
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
    }

    /// Presses Check (its handler: typing above it may leave the button
    /// scrolled out of the test's view).
    Future<void> check(WidgetTester tester) async {
      await scrollTo(tester, 'tsm-profile-check');
      final button = tester.widget<OutlinedButton>(
        find.descendant(
          of: find.byKey(const Key('tsm-profile-check')),
          matching: find.byWidgetPredicate((w) => w is OutlinedButton),
        ),
      );
      button.onPressed!();
      await wait(tester, 2);
    }

    Future<KdbxEntry> written(WidgetTester tester, String title) async {
      final file = await tester.runAsync(
        () => KdbxFormat().read(
          service.store('primary').stored,
          tomSecretsVaultCredentials(password: demoPassword),
        ),
      );
      return file!.body.rootGroup.getAllEntries().firstWhere(
        (e) => e.label == title,
      );
    }

    /// A profile entry "Web" in the primary's group Db, opened.
    Future<void> profileEntry(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('tsm-group-primary-Db')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-new-entry')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New environment profile').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('tsm-ask')),
          matching: find.byType(TextField),
        ),
        'Web',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-ask-ok')));
      await wait(tester, 8);
      if (find.byKey(const Key('tsm-profile-section')).evaluate().isEmpty) {
        await tester.tap(find.text('Web').first);
        await wait(tester, 3);
      }
    }

    testWidgets('a profile made from the New entry menu, edited through its '
        'fields and saved as the definition core reads; a bad row is shown '
        'at its field and nothing saved', (tester) async {
      await unlocked(tester);
      await profileEntry(tester);
      expect(find.byKey(const Key('tsm-profile-section')), findsOneWidget);
      expect(find.byKey(const Key('tsm-profile-security')), findsOneWidget);
      await tap(tester, 'tsm-profile-add-var');
      await type(tester, 'tsm-profile-var-name-0', '1BAD');
      await type(tester, 'tsm-profile-var-ref-0', 'primary/Db/Main');
      await tap(tester, 'tsm-save-entry');
      await wait(tester, 3);
      expect(
        find.text('letters, digits and _, not starting with a digit'),
        findsOneWidget,
      );
      expect(
        (await written(tester, 'Web')).getString(tomSecretsProfileField),
        isNull,
      );

      await type(tester, 'tsm-profile-var-name-0', 'DB_PASSWORD');
      await tap(tester, 'tsm-profile-var-delivery-0');
      await tester.tap(find.text('Pipe (pipe)').last);
      await tester.pump();
      await tap(tester, 'tsm-profile-add-dim');
      await type(tester, 'tsm-profile-dim-name-0', 'host');
      await type(tester, 'tsm-profile-dim-values-0', 'mbp, bomber');
      await type(tester, 'tsm-profile-description', 'the demo database');
      await tap(tester, 'tsm-save-entry');
      await wait(tester, 5);
      final entry = await written(tester, 'Web');
      expect(
        entry.getString(TomSecretsEntryFields.type)?.getText(),
        'env-profile',
      );
      final profile = TomSecretsEnvProfile.ofEntry(entry)!;
      expect(profile.description, 'the demo database');
      expect(profile.variables.single.name, 'DB_PASSWORD');
      expect(profile.variables.single.reference, 'primary/Db/Main');
      expect(profile.variables.single.delivery, TomSecretsProfileDelivery.pipe);
      expect(profile.dimensions.single.values, ['mbp', 'bomber']);
    });

    testWidgets('Check resolves the saved profile under a dimension value: '
        'the overlay that won, never a value; a required dimension left out '
        'would fail', (tester) async {
      await unlocked(tester);
      await profileEntry(tester);
      await tap(tester, 'tsm-profile-add-var');
      await type(tester, 'tsm-profile-var-name-0', 'DB_PASSWORD');
      await type(tester, 'tsm-profile-var-ref-0', 'primary/Db/Main');
      await tap(tester, 'tsm-profile-add-dim');
      await type(tester, 'tsm-profile-dim-name-0', 'host');
      await tap(tester, 'tsm-profile-dim-required-0');
      // Unsaved: Check reads the saved profile, so it waits for the save.
      await scrollTo(tester, 'tsm-profile-check');
      expect(
        tester
            .widget<OutlinedButton>(
              find.descendant(
                of: find.byKey(const Key('tsm-profile-check')),
                matching: find.byWidgetPredicate((w) => w is OutlinedButton),
              ),
            )
            .onPressed,
        isNull,
      );
      await tap(tester, 'tsm-save-entry');
      await wait(tester, 5);

      await type(tester, 'tsm-profile-check-dim-host', 'bomber');
      await check(tester);
      final plan = find.byKey(const Key('tsm-profile-check-plan'));
      expect(plan, findsOneWidget);
      expect(
        find.descendant(
          of: plan,
          matching: find.textContaining(
            'DB_PASSWORD  env  primary/Db/Main  @host:bomber',
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('demo-bomber-pw'), findsNothing);

      await type(tester, 'tsm-profile-check-dim-host', '');
      await check(tester);
      expect(
        find.text('It would fail: the dimension host is required.'),
        findsOneWidget,
      );
    });

    testWidgets('the approval prompt of tsm env names the profile, its '
        'dimensions and its variables', (tester) async {
      await unlocked(tester);
      service.ask({
        'approvalId': 'e-1',
        'host': 'demo-host',
        'identity': {
          'kind': 'exe',
          'exe': '/usr/local/bin/tsm',
          'args': ['env', 'primary/Db/Web@env=prod', '--', './server'],
          'cwd': '/home/demo/shop',
          'tsm': true,
          'command': '/home/demo/shop/server',
          'profile': {
            'ref': 'primary/Db/Web',
            'dims': {'env': 'prod'},
            'digest': 'b' * 64,
          },
        },
        'refs': ['primary/Db/Main'],
      });
      await wait(tester);
      expect(find.text('primary/Db/Web'), findsOneWidget);
      expect(find.text('env=prod'), findsOneWidget);
      expect(
        find.byKey(const Key('tsm-approval-profile-variables')),
        findsOneWidget,
      );
      expect(
        find.text('The variables of the environment profile primary/Db/Web:'),
        findsOneWidget,
      );
      // The session is not touched by the prompt.
      expect(sessionOf(tester).index, isNotEmpty);
    });
  });
}
