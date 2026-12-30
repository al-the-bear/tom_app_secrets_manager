// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The setup assistant's handoff to the screen a step opens
/// (tsm_next11b1): what a step's commands hand over, and in the shell each
/// screen's dialog opened with the setup's values (Keys, Pairing, its
/// server groups). Servers is tested in `owner_app_test.dart`. Demo data
/// only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

void main() {
  group('what a step hands over', () {
    final catalogue = TomSecretsScenarioCatalogue.bundled;
    TomSecretsScenarioStep step(String scenario, int index) =>
        catalogue.scenarios.firstWhere((s) => s.id == scenario).steps[index];
    Map<String, String> samples(String scenario) => {
      for (final p
          in catalogue.scenarios.firstWhere((s) => s.id == scenario).parameters)
        p.id: p.sample,
    };

    test('"Create the group": its name and vaults', () {
      final h = tomSecretsSetupHandoffOf(
        step('server-group', 0),
        samples('server-group'),
      );
      expect(h.screen, TomSecretsSetupScreen.serverGroups);
      expect(h.action, TomSecretsSetupHandoff.create);
      expect(h.values['group'], 'web');
      expect(h.values['vault'], 'web');
      expect(h.values[TomSecretsSetupHandoff.rule], isNull);
    });

    test('"Set the policy": the rule and the member limit', () {
      final h = tomSecretsSetupHandoffOf(step('server-group', 1), {
        ...samples('server-group'),
        'group': 'api',
      });
      expect(h.action, TomSecretsSetupHandoff.policy);
      expect(h.values['group'], 'api');
      expect(
        h.values[TomSecretsSetupHandoff.rule],
        'aws:account=123456789012,'
        'role=arn:aws:iam::123456789012:role/web-instance',
      );
      expect(h.values[TomSecretsSetupHandoff.max], '32');
    });

    test('"Create the group and its policy": created, then its rule', () {
      final h = tomSecretsSetupHandoffOf(
        step('kubernetes-node-service', 0),
        samples('kubernetes-node-service'),
      );
      expect(h.action, TomSecretsSetupHandoff.create);
      expect(h.values[TomSecretsSetupHandoff.rule], startsWith('kubernetes:'));
    });

    test('a security profile step and a pairing step on Pairing', () {
      final profile = tomSecretsSetupHandoffOf(step('isolated-server', 2), {
        ...samples('isolated-server'),
        'securityProfile': 'dev-server',
      });
      expect(profile.action, TomSecretsSetupHandoff.profile);
      expect(profile.first(const ['host']), 'web1');
      expect(profile.values['securityProfile'], 'dev-server');
      final pair = tomSecretsSetupHandoffOf(
        step('personal-fleet', 2),
        samples('personal-fleet'),
      );
      expect(pair.action, TomSecretsSetupHandoff.pair);
      expect(pair.values['device'], 'laptop');
    });

    test(
      'a step for one cloud only with that answer; done counts by index',
      () {
        final group = catalogue.scenarios.firstWhere(
          (s) => s.id == 'server-group',
        );
        final gcp = tomSecretsScenarioStepsFor(group, const {'cloud': 'gcp'});
        expect(
          [for (final (_, st) in gcp) st.title],
          [
            'Create the group',
            'Set the policy',
            "Choose the members' security profile",
            'Bake the image',
          ],
        );
        final (index, policy) = gcp[1];
        expect(index, 2);
        expect(policy.commands.single, contains('--rule gcp:project='));
        final h = tomSecretsSetupHandoffOf(policy, samples('server-group'));
        expect(
          h.values[TomSecretsSetupHandoff.rule],
          'gcp:project=123456789012,'
          'serviceAccount=web-instance@123456789012.iam.gserviceaccount.com',
        );
        expect(
          [
            for (final t in tomSecretsScenarioTemplatesFor(group, const {
              'cloud': 'azure',
            }))
              t.file,
          ],
          ['enrollment-policy.sh', 'tsm-start.service'],
        );
      },
    );

    test('"Choose the members\' security profile": the group\'s profile on '
        'its server groups', () {
      final group = catalogue.scenarios.firstWhere(
        (s) => s.id == 'server-group',
      );
      final step = group.steps.firstWhere(
        (s) => s.title == "Choose the members' security profile",
      );
      final h = tomSecretsSetupHandoffOf(step, {
        ...samples('server-group'),
        'securityProfile': 'dev-server',
      });
      expect(h.screen, TomSecretsSetupScreen.serverGroups);
      expect(h.action, TomSecretsSetupHandoff.profile);
      expect(h.values['group'], 'web');
      expect(h.values['securityProfile'], 'dev-server');
    });

    test('taken once, and only by its screen', () {
      final handoffs = TomSecretsSetupHandoffs()
        ..put(const TomSecretsSetupHandoff(TomSecretsSetupScreen.keys, {}));
      expect(handoffs.take(TomSecretsSetupScreen.pairing), isNull);
      expect(handoffs.waitsFor(TomSecretsSetupScreen.keys), isTrue);
      expect(handoffs.take(TomSecretsSetupScreen.keys), isNotNull);
      expect(handoffs.take(TomSecretsSetupScreen.keys), isNull);
    });
  });

  group('in the shell', () {
    late FakeService service;

    setUp(() async {
      service = FakeService(await demoStores());
    });

    Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

    Future<void> tap(WidgetTester tester, String key) async {
      final f = find.byKey(Key(key));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    /// The app unlocked, the assistant opened with a new setup and
    /// [answers] given in order.
    Future<void> assistant(WidgetTester tester, List<String> answers) async {
      tester.view.physicalSize = const Size(1700, 1400);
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
      await tap(tester, 'tsm-help');
      await tap(tester, 'tsm-help-setup');
      await tester.enterText(
        inner<TextField>(find.byKey(const Key('tsm-setup-new-name'))),
        'Setup',
      );
      await tap(tester, 'tsm-setup-new');
      for (final a in answers) {
        await tap(tester, 'tsm-setup-answer-$a');
      }
      await tap(tester, 'tsm-setup-to-steps');
    }

    String fieldText(WidgetTester tester, String key) => tester
        .widget<TextField>(inner<TextField>(find.byKey(Key(key))))
        .controller!
        .text;

    testWidgets('Keys: the emergency sheet offered at once', (tester) async {
      await assistant(tester, ['purpose-people', 'server-none']);
      await tap(tester, 'tsm-setup-open-1');
      await wait(tester);
      expect(find.byType(TomSecretsKeysView), findsOneWidget);
      expect(find.byKey(const Key('tsm-keys-setup-sheet')), findsOneWidget);
      expect(find.byType(TomSecretsEmergencySheetOffer), findsOneWidget);
      await tap(tester, 'tsm-keys-setup-sheet-close');
      expect(find.byKey(const Key('tsm-keys-setup-sheet')), findsNothing);
    });

    testWidgets('Pairing: the device to pair named beside Open', (
      tester,
    ) async {
      await assistant(tester, ['purpose-people', 'server-none']);
      await tester.enterText(
        find.byKey(const Key('tsm-setup-value-device')),
        'kitchen-ipad',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'tsm-setup-open-2');
      await wait(tester);
      expect(find.byType(TomSecretsPairingView), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-pair-setup-device'))),
            )
            .data,
        contains('kitchen-ipad'),
      );
    });

    testWidgets('Pairing: a paired server\'s security profile chosen', (
      tester,
    ) async {
      service.pairedDevices.add(
        TomSecretsDeviceRecord(device: 'web1', paired: DateTime.utc(2026, 12)),
      );
      await assistant(tester, [
        'purpose-machines',
        'workload-server',
        'cvm-none',
        'strictness-dev-server',
      ]);
      await tap(tester, 'tsm-setup-open-2');
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-security-profile')), findsOneWidget);
      // A development profile asks for the master password again.
      expect(
        find.byKey(const Key('tsm-security-profile-password')),
        findsOneWidget,
      );
    });

    testWidgets('Server groups: "New server group…" with its name and vault', (
      tester,
    ) async {
      // The primary lists the team vault, which a group may serve.
      await tester.runAsync(() async {
        final primary = await demoVault('primary', demoPassword, (f) {
          TomSecretsPrimaryVaults(f).put(
            TomSecretsVaultKeys(
              name: 'team',
              locator: 'github:al-the-bear/demo-vaults/team.kdbx',
              password: 'team-demo-pw',
            ),
          );
        });
        service.stores[0]
          ..stored = primary
          ..revision = tomSecretsBlobId(primary);
      });
      await assistant(tester, [
        'purpose-machines',
        'workload-group',
        'enclave-none',
        'cloud-aws',
        'strictness-production',
      ]);
      await tester.enterText(
        find.byKey(const Key('tsm-setup-value-vault')),
        'team',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'tsm-setup-open-0');
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-group-new-dialog')), findsOneWidget);
      expect(fieldText(tester, 'tsm-group-new-name'), 'web');
      final team = find.byKey(const Key('tsm-group-new-vault-team'));
      expect(team, findsOneWidget);
      expect(tester.widget<Checkbox>(inner<Checkbox>(team)).value, isTrue);
    });

    testWidgets('Server groups: the policy of a group there is, filled in', (
      tester,
    ) async {
      service.serverGroups['web'] = {
        'group': 'web',
        'control': 'github:demo/vaults',
        'vaults': ['web'],
        'members': <String, String>{},
      };
      await assistant(tester, [
        'purpose-machines',
        'workload-group',
        'enclave-none',
        'cloud-aws',
        'strictness-production',
      ]);
      await tap(tester, 'tsm-setup-open-1');
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-group-policy-dialog')), findsOneWidget);
      expect(
        fieldText(tester, 'tsm-group-policy-rules'),
        contains('aws:account=123456789012'),
      );
    });

    testWidgets('Server groups: "Security profile…" with the setup\'s '
        'profile chosen', (tester) async {
      service.serverGroups['web'] = {
        'group': 'web',
        'control': 'github:demo/vaults',
        'vaults': ['web'],
        'members': <String, String>{},
      };
      await assistant(tester, [
        'purpose-machines',
        'workload-group',
        'enclave-none',
        'cloud-aws',
        'strictness-dev-server',
      ]);
      // The step after the AWS policy (index 4 of all the steps).
      await tap(tester, 'tsm-setup-open-4');
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-security-profile')), findsOneWidget);
      expect(find.textContaining('Every member of web'), findsOneWidget);
      // A development profile chosen: the master password is asked.
      expect(
        find.byKey(const Key('tsm-security-profile-password')),
        findsOneWidget,
      );
    });
  });
}
