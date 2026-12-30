// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The setup assistant (tsm_next11b): the bundled catalogue loads and its
/// questions lead to every scenario; every template renders with the
/// samples into a valid file; the progress keeps no secret; the question
/// flow, a changed answer, the comparison, a step with its check, the
/// generated files and the phone's copying only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';
import 'package:yaml/yaml.dart';

import 'support/scope.dart';

final class _Files implements TomSecretsFiles {
  final saved = <String, String>{};

  @override
  Future<({String name, Uint8List bytes})?> pick() async => null;

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    saved[name] = utf8.decode(bytes);
    return true;
  }

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async => null;

  @override
  Future<Uint8List> read(String path) async => Uint8List(0);

  @override
  Future<bool> delete(String path) async => false;
}

void main() {
  final catalogue = TomSecretsScenarioCatalogue.bundled;

  group('the catalogue', () {
    test('loads, with questions, refinements and every scenario\'s steps '
        'and files', () {
      expect(catalogue.questions, isNotEmpty);
      expect(catalogue.refinements, isNotEmpty);
      expect(catalogue.scenarios.length, greaterThanOrEqualTo(17));
      for (final s in catalogue.scenarios) {
        expect(s.steps, isNotEmpty, reason: s.id);
        expect(s.templates, isNotEmpty, reason: s.id);
        expect(s.needs, isNotEmpty, reason: s.id);
        expect(s.why, isNotEmpty, reason: s.id);
        for (final step in s.steps) {
          expect(step.check, isNotEmpty, reason: '${s.id} ${step.title}');
          expect(step.onFailure, isNotEmpty, reason: '${s.id} ${step.title}');
        }
      }
    });

    test('every scenario is reached from the questions, and a refinement '
        'is asked only for its scenarios', () {
      final reached = <String>{};
      void walk(Map<String, String> answers) {
        final next = catalogue.next(answers);
        if (next == null) {
          final s = catalogue.recommended(answers);
          expect(s, isNotNull, reason: '$answers');
          reached.add(s!.id);
          return;
        }
        for (final a in next.answers) {
          walk({...answers, next.id: a.id});
        }
      }

      walk(const {});
      expect(reached, {for (final s in catalogue.scenarios) s.id});
      for (final r in catalogue.refinements) {
        for (final id in r.appliesTo) {
          expect(catalogue.scenario(id), isNotNull, reason: r.id);
        }
      }
    });

    test('an answer changed changes the path: the answers after it that are '
        'no longer asked are left out', () {
      const machines = {
        'purpose': 'machines',
        'workload': 'kubernetes',
        'kubernetes': 'socket',
      };
      expect(catalogue.recommended(machines)?.id, 'kubernetes-node-service');
      final people = catalogue.onPath({...machines, 'purpose': 'people'});
      expect(people, {'purpose': 'people'});
      expect(catalogue.next(people)?.id, 'server');
    });

    test('the alternatives are the other answers of the last question', () {
      final node = catalogue.scenario('kubernetes-node-service')!;
      expect(
        {for (final a in catalogue.alternatives(node)) a.id},
        {'kubernetes-csi', 'kubernetes-sidecar', 'kubernetes-secrets'},
      );
    });

    test('every template renders with the samples into a valid file, and no '
        'file holds what looks like a secret', () {
      for (final s in catalogue.scenarios) {
        final values = tomSecretsScenarioValues(catalogue, s);
        for (final t in s.templates) {
          final text = tomSecretsScenarioRender(t.text, values);
          final at = '${s.id} ${t.file}';
          expect(
            tomSecretsScenarioPlaceholder.hasMatch(text),
            isFalse,
            reason: at,
          );
          expect(tomSecretsLooksSecret(text), isFalse, reason: at);
          switch (t.format) {
            case 'yaml' || 'helm-values' || 'compose':
              expect(() => loadYaml(text), returnsNormally, reason: at);
            case 'json':
              expect(() => jsonDecode(text), returnsNormally, reason: at);
            case 'systemd':
              expect(text, contains('[Service]'), reason: at);
            case 'env':
              for (final line in const LineSplitter().convert(text)) {
                expect(
                  line,
                  matches(RegExp(r'^[A-Z_][A-Z0-9_]*=')),
                  reason: at,
                );
              }
          }
        }
      }
    });

    test('a template is chosen by its refinement answer', () {
      final cvm = catalogue.scenario('isolated-server-cvm')!;
      expect(
        [
          for (final t in tomSecretsScenarioTemplatesFor(cvm, {
            'cloud': 'azure',
          }))
            t.file,
        ],
        ['azure-cvm.sh'],
      );
      final values = tomSecretsScenarioValues(
        catalogue,
        catalogue.scenario('isolated-server')!,
        values: {'host': 'db7'},
        refinements: {'strictness': 'dev-server'},
      );
      expect(values['host'], 'db7');
      expect(values['securityProfile'], 'dev-server');
    });
  });

  group('the progress', () {
    test('keeps answers, values and steps done; refuses a value that looks '
        'like a secret; holds no secret', () async {
      final preferences = TomSecretsMemoryPreferences();
      final store = TomSecretsSetupStore(preferences);
      final setup = await store.create('Our cluster');
      await store.put(
        setup.copyWith(
          answers: {'purpose': 'machines'},
          values: {'cluster': 'prod-eu'},
          done: {0, 2},
        ),
      );
      await expectLater(
        store.put(setup.copyWith(values: {'token': 'ghp_${'a' * 36}'})),
        throwsA(isA<TomSecretsSetupSecretRefused>()),
      );
      final kept = preferences.read(tomSecretsSetupPreference)!;
      expect(tomSecretsLooksSecret(kept), isFalse);
      final again = TomSecretsSetupStore(preferences).setup(setup.id)!;
      expect(again.name, 'Our cluster');
      expect(again.answers, {'purpose': 'machines'});
      expect(again.values, {'cluster': 'prod-eu'});
      expect(again.done, {0, 2});
      await store.remove(setup.id);
      expect(preferences.read(tomSecretsSetupPreference), isNull);
    });
  });

  group('the assistant', () {
    late TomSecretsMemoryPreferences preferences;
    late _Files files;
    TomSecretsSetupHandoff? opened;

    Future<void> open(WidgetTester tester, {bool readOnly = false}) async {
      preferences = TomSecretsMemoryPreferences();
      files = _Files();
      opened = null;
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        inPackage(
          () => MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  key: const Key('open'),
                  onPressed: () async {
                    opened = await inPackage(
                      () => showTomSecretsSetupAssistant(
                        context,
                        readOnly: readOnly,
                        preferences: preferences,
                        files: files,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String key) async {
      final f = find.byKey(Key(key));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> start(WidgetTester tester, String name) async {
      await tester.enterText(
        inner<TextField>(find.byKey(const Key('tsm-setup-new-name'))),
        name,
      );
      await tap(tester, 'tsm-setup-new');
    }

    testWidgets('the questions one at a time with "Why do we ask?", a '
        'refinement, then the recommendation and its comparison', (
      tester,
    ) async {
      await open(tester);
      expect(find.byKey(const Key('tsm-setup-none')), findsOneWidget);
      await start(tester, 'Web servers');
      expect(find.text('Web servers'), findsOneWidget);
      expect(
        find.byKey(const Key('tsm-setup-question-purpose')),
        findsOneWidget,
      );
      await tap(tester, 'tsm-setup-why-purpose');
      expect(
        find.byKey(const Key('tsm-setup-why-text-purpose')),
        findsOneWidget,
      );
      await tap(tester, 'tsm-setup-answer-purpose-machines');
      expect(
        find.byKey(const Key('tsm-setup-answered-purpose')),
        findsOneWidget,
      );
      await tap(tester, 'tsm-setup-answer-workload-server');
      await tap(tester, 'tsm-setup-answer-cvm-none');
      // The refinement of the isolated server: how strict.
      expect(
        find.byKey(const Key('tsm-setup-question-strictness')),
        findsOneWidget,
      );
      await tap(tester, 'tsm-setup-answer-strictness-production');
      expect(
        tester.widget<Text>(find.byKey(const Key('tsm-setup-scenario'))).data,
        'An almost isolated server',
      );
      expect(find.byKey(const Key('tsm-setup-comparison')), findsOneWidget);
      expect(
        find.byKey(const Key('tsm-setup-compare-isolated-server-cvm')),
        findsOneWidget,
      );
      expect(find.text('Recommended'), findsOneWidget);
      // The alternative taken instead: its refinement asked again.
      await tap(tester, 'tsm-setup-choose-isolated-server-cvm');
      expect(find.byKey(const Key('tsm-setup-question-cloud')), findsOneWidget);
    });

    testWidgets('a changed answer changes the path', (tester) async {
      await open(tester);
      await start(tester, 'Cluster');
      await tap(tester, 'tsm-setup-answer-purpose-machines');
      await tap(tester, 'tsm-setup-answer-workload-kubernetes');
      await tap(tester, 'tsm-setup-answer-kubernetes-socket');
      expect(
        tester.widget<Text>(find.byKey(const Key('tsm-setup-scenario'))).data,
        'Kubernetes with a node service',
      );
      await tap(tester, 'tsm-setup-tab-questions');
      await tap(tester, 'tsm-setup-change-purpose');
      expect(
        find.byKey(const Key('tsm-setup-question-purpose')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('tsm-setup-answered-workload')),
        findsNothing,
      );
      await tap(tester, 'tsm-setup-answer-purpose-people');
      expect(
        find.byKey(const Key('tsm-setup-question-server')),
        findsOneWidget,
      );
    });

    testWidgets('a step with its device, commands, check and failure help; '
        'the values fill them; done kept; a file saved; a screen opened', (
      tester,
    ) async {
      await open(tester);
      await start(tester, 'Fleet');
      await tap(tester, 'tsm-setup-answer-purpose-people');
      await tap(tester, 'tsm-setup-answer-server-none');
      await tap(tester, 'tsm-setup-to-steps');
      expect(
        tester.widget<Text>(inner<Text>(find.byKey(const Key('tsm-setup-device-0')))).data,
        'On your desktop',
      );
      expect(find.byKey(const Key('tsm-setup-check-0')), findsOneWidget);
      expect(find.byKey(const Key('tsm-setup-code-check-0')), findsOneWidget);
      await tap(tester, 'tsm-setup-failure-0');
      expect(find.textContaining('your-github-user/tom_vault'), findsWidgets);
      await tester.enterText(
        find.byKey(const Key('tsm-setup-value-owner')),
        'demo-org',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const Key('tsm-setup-code-file-bootstrap.yaml')),
            )
            .data,
        'primary: github:demo-org/tom_vault/primary.kdbx\n',
      );
      await tap(tester, 'tsm-setup-done-0');
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-setup-progress'))),
            )
            .data,
        '1 of 3 steps done',
      );
      final kept = TomSecretsSetupStore(preferences).setups.single;
      expect(kept.values, {'owner': 'demo-org'});
      expect(kept.done, {0});
      await tap(tester, 'tsm-setup-save-bootstrap.yaml');
      expect(files.saved['bootstrap.yaml'], contains('demo-org'));
      await tap(tester, 'tsm-setup-copy-check-0');
      await tap(tester, 'tsm-setup-open-2');
      expect(opened?.screen, TomSecretsSetupScreen.pairing);
      expect(opened?.action, TomSecretsSetupHandoff.pair);
      expect(opened?.values['owner'], 'demo-org');
      expect(opened?.first(const ['device']), isNotNull);
    });

    testWidgets('a value that looks like a secret is refused and not kept', (
      tester,
    ) async {
      await open(tester);
      await start(tester, 'Fleet');
      await tap(tester, 'tsm-setup-answer-purpose-people');
      await tap(tester, 'tsm-setup-answer-server-none');
      await tap(tester, 'tsm-setup-to-steps');
      await tester.enterText(
        find.byKey(const Key('tsm-setup-value-owner')),
        'ghp_${'b' * 36}',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-setup-secret-refused')), findsOneWidget);
      expect(
        preferences.read(tomSecretsSetupPreference),
        isNot(contains('ghp_')),
      );
    });

    testWidgets('on the phone: the same steps, copying only', (tester) async {
      await open(tester, readOnly: true);
      await start(tester, 'Fleet');
      await tap(tester, 'tsm-setup-answer-purpose-people');
      await tap(tester, 'tsm-setup-answer-server-none');
      await tap(tester, 'tsm-setup-to-steps');
      expect(find.byKey(const Key('tsm-setup-copy-only')), findsOneWidget);
      expect(
        find.byKey(const Key('tsm-setup-save-bootstrap.yaml')),
        findsNothing,
      );
      expect(find.byKey(const Key('tsm-setup-open-2')), findsNothing);
      expect(
        find.byKey(const Key('tsm-setup-copy-file-bootstrap.yaml')),
        findsOneWidget,
      );
    });

    testWidgets('a kept setup is opened again where it was', (tester) async {
      await open(tester);
      await start(tester, 'Fleet');
      await tap(tester, 'tsm-setup-answer-purpose-people');
      await tap(tester, 'tsm-setup-answer-server-none');
      await tap(tester, 'tsm-setup-to-setups');
      expect(find.byKey(const Key('tsm-setup-Fleet')), findsOneWidget);
      await tap(tester, 'tsm-setup-Fleet');
      expect(
        tester.widget<Text>(find.byKey(const Key('tsm-setup-scenario'))).data,
        'Your own devices on GitHub',
      );
      await tap(tester, 'tsm-setup-to-setups');
      await tap(tester, 'tsm-setup-remove-Fleet');
      expect(find.byKey(const Key('tsm-setup-none')), findsOneWidget);
    });
  });
}
