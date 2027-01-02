// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The approval prompt, its notification, the Clients screen (approvals,
/// allow list, pre-approval, approval code, audit log) and the Settings
/// screen against the fake service. Demo data only.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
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
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

final class _Window implements TomSecretsWindowHost {
  bool visible = true;
  int shows = 0;
  @override
  Future<void> show() async {
    shows++;
    visible = true;
  }

  @override
  Future<void> hide() async => visible = false;
  @override
  Future<bool> isVisible() async => visible;
  @override
  Future<void> quit() async {}
}

final class _Notifier implements TomSecretsNotifier {
  final List<(String, String)> shown = [];
  void Function()? click;
  @override
  Future<void> notify({
    required String title,
    required String body,
    void Function()? onClick,
    List<TomSecretsNotificationAction> actions = const [],
  }) async {
    shown.add((title, body));
    click = onClick;
  }
}

final class _Files implements TomSecretsFiles {
  (String, Uint8List)? saved;

  @override
  Future<({String name, Uint8List bytes})?> pick() async => null;

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    saved = (name, bytes);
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

final class _Login implements TomSecretsLoginItem {
  bool enabled = true;
  @override
  Future<bool> isEnabled() async => enabled;
  @override
  Future<void> setEnabled(bool on) async => enabled = on;
}

final class _Capture implements TomSecretsCaptureGuard {
  final List<bool> calls = [];
  @override
  bool get supported => true;
  @override
  Future<bool> setExcluded(bool excluded) async {
    calls.add(excluded);
    return true;
  }
}

Map<String, Object?> _prompt(
  String id, {
  bool wantToken = false,
  List<String>? development,
  String? profile,
}) => {
  'approvalId': id,
  'host': 'demo-host',
  'identity': {
    'kind': 'exe',
    'exe': '/usr/local/bin/demo-tool',
    'args': ['--sync'],
    'cwd': '/home/demo/work',
    'parent': {'exe': '/bin/zsh'},
  },
  'refs': ['telegram.bot_token'],
  'resolved': [
    {'store': 'primary', 'path': 'Bot', 'kind': 'api-token'},
  ],
  if (wantToken) 'wantClientToken': true,
  'development': ?development,
  'profile': ?profile,
};

void main() {
  late FakeService service;
  late _Window window;
  late _Notifier notifier;
  late _Login login;
  late _Capture capture;
  late TomSecretsMemoryPreferences preferences;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    window = _Window();
    notifier = _Notifier();
    login = _Login();
    capture = _Capture();
    preferences = TomSecretsMemoryPreferences();
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: preferences,
      clipboard: _Clipboard(),
      window: window,
      notifier: notifier,
      loginItem: login,
      captureGuard: capture,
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

  group('the approval prompt', () {
    testWidgets('shown on top when it comes; always with a client token: '
        'the app makes the token and answers', (tester) async {
      await unlocked(tester);
      service.ask(_prompt('a-1', wantToken: true));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
      expect(find.text('/usr/local/bin/demo-tool'), findsOneWidget);
      final prompt = find.byKey(const Key('tsm-approval-prompt'));
      expect(
        find.descendant(of: prompt, matching: find.text('telegram.bot_token')),
        findsOneWidget,
      );
      expect(find.text('primary/Bot (api-token)'), findsOneWidget);
      expect(find.text('/bin/zsh'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
      await tester.pump();
      expect(find.textContaining('client token'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsNothing);
      final answer = service.approvals.single;
      expect(answer['approvalId'], 'a-1');
      expect(answer['decision'], 'always');
      expect(answer['secret'], 'ref');
      expect(answer['pin'], 'hash');
      expect(base64.decode(answer['clientToken']! as String), hasLength(32));
    });

    testWidgets('[D] the purpose the program names is shown with its '
        'request', (tester) async {
      await unlocked(tester);
      service.ask({
        ..._prompt('a-7'),
        'purpose': 'release shop 1.2.0 to production',
      });
      await wait(tester);
      final purpose = find.byKey(const Key('tsm-approval-purpose'));
      expect(
        find.descendant(
          of: purpose,
          matching: find.text('release shop 1.2.0 to production'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: purpose, matching: find.text('Purpose')),
        findsOneWidget,
      );
    });

    testWidgets('[D] a fingerprint request says the value stays here', (
      tester,
    ) async {
      await unlocked(tester);
      service.ask({
        ..._prompt('a-8'),
        'fingerprint': {'context': 'deploy:shop/prod', 'compare': true},
      });
      await wait(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-approval-fingerprint')),
          matching: find.text(
            'It asks whether a copy it holds is the value, in '
            'deploy:shop/prod: the value stays here.',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('once sends no pin or token; a folder decision names the '
        'folder; a prompt ended elsewhere closes its dialog', (tester) async {
      await unlocked(tester);
      service.ask(_prompt('a-1'));
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(service.approvals.single, {
        'approvalId': 'a-1',
        'decision': 'once',
        'secret': 'ref',
      });

      service.ask(_prompt('a-2'));
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-folder')));
      await tester.pump();
      expect(
        tester
            .widget<TextField>(
              inner<TextField>(find.byKey(const Key('tsm-approval-folder'))),
            )
            .controller!
            .text,
        '/usr/local/bin',
      );
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(service.approvals.last['folder'], '/usr/local/bin');
      expect(service.approvals.last['decision'], 'folder');

      service.ask(_prompt('a-3'));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
      service.endPrompt('a-3', 'approved');
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsNothing);
    });

    testWidgets('a prompt brings the window to the front; one whose answer '
        'ends it at once closes only its own dialog: the main window stays '
        '(tsm_bug1)', (tester) async {
      await unlocked(tester);
      service.closeOnApprove = true;
      final shown = window.shows;
      service.ask(_prompt('a-1'));
      await wait(tester);
      expect(
        window.shows,
        shown + 1,
        reason: 'a prompt brings the window to the front',
      );
      // Fully open, so closing it animates as on screen.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      // The service's approval_closed arrives while the dialog closes.
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 400));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsNothing);
      expect(service.approvals.single['decision'], 'always');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('tsm-rail')), findsOneWidget);
    });

    testWidgets('development secrets: the prompt names the relaxed checks, '
        'preselects the folder and no pin; a strict prompt neither', (
      tester,
    ) async {
      await unlocked(tester);
      service.ask(
        _prompt(
          'a-1',
          profile: 'dev-workstation',
          development: [
            'injection-variables',
            'pins',
            'folder-decision',
            'unknown-later',
          ],
        ),
      );
      await wait(tester);
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-approval-development'))),
            )
            .data,
        'Development secrets, checked less strictly: injection variables '
        'allowed, not pinned by default, the folder preselected.',
      );
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-approval-profile'))),
            )
            .data,
        contains('demo-host runs the dev-workstation profile'),
      );
      expect(
        tester
            .widget<ChoiceChip>(
              inner<ChoiceChip>(
                find.byKey(const Key('tsm-approval-decision-folder')),
              ),
            )
            .selected,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(service.approvals.single['decision'], 'folder');
      expect(service.approvals.single['folder'], '/usr/local/bin');
      expect(service.approvals.single['pin'], 'off');

      service.ask(_prompt('a-2'));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-development')), findsNothing);
      expect(find.byKey(const Key('tsm-approval-profile')), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(service.approvals.last['decision'], 'always');
      expect(service.approvals.last['pin'], 'hash');
    });

    testWidgets('Later keeps it under Clients, answered from there; with the '
        'window closed a notification opens it', (tester) async {
      await unlocked(tester);
      window.visible = false;
      service.ask(_prompt('a-1'));
      await wait(tester);
      expect(notifier.shown.single.$1, 'Approve a request');
      expect(notifier.shown.single.$2, contains('demo-tool on demo-host'));
      expect(notifier.shown.single.$2, isNot(contains('telegram')));
      notifier.click!();
      expect(window.shows, 1);
      await tester.tap(find.byKey(const Key('tsm-approval-later')));
      await wait(tester);
      expect(service.approvals, isEmpty);
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-approval-a-1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-approval-open-a-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-approval-decision-never')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(service.approvals.single['decision'], 'never');
      expect(find.byKey(const Key('tsm-approval-a-1')), findsNothing);
    });
  });

  group('the Clients screen', () {
    Future<void> openTab(WidgetTester tester, String tab) async {
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      await wait(tester);
    }

    testWidgets('the grants: grouped, filtered by device, one revoked after '
        'a confirmation naming it', (tester) async {
      await unlocked(tester);
      await openTab(tester, 'Grants');
      expect(find.text('Executable /usr/bin/demo-app'), findsOneWidget);
      expect(
        find.text('Script /usr/bin/python3 /srv/demo/job.py'),
        findsOneWidget,
      );
      expect(find.text('2 of 2 grants'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-grants-chip-host')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('bomber').last);
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 grants'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-grant-revoke-g-2')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tsm-grants-revoke-confirm')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-grants-revoke-confirm')),
          matching: find.text('script /usr/bin/python3 /srv/demo/job.py'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tsm-grants-revoke-go')));
      await wait(tester);
      expect(service.grants.map((g) => g['id']), ['g-1']);
      expect(find.text('No grant matches.'), findsOneWidget);
    });

    testWidgets('grant maintenance: the filters as chips and a search, '
        'grouped by device, several picked and revoked in one go, turned '
        'into confirm, renewed and shortened, exported as JSON', (
      tester,
    ) async {
      service.grants.addAll([
        {
          'id': 'g-3',
          'host': 'demo-host',
          'subject': 'tsm-get /bin/zsh => /home/demo/backup.sh => /opt/tsm',
          'secret': 'team/Api/Token',
          'decision': 'allow',
          'created': '2025-01-01T00:00:00Z',
          'accepted': true,
        },
        {
          'id': 'g-4',
          'host': 'demo-host',
          'subject': 'tsm-get /bin/zsh => /home/demo/sync.sh => /opt/tsm',
          'secret': 'team/Api/Token',
          'decision': 'allow',
          'created': '2025-01-01T00:00:00Z',
          'accepted': true,
        },
      ]);
      await unlocked(tester);
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      await wait(tester);
      // The reminder: two grants made more than six months ago and not
      // used since; Review opens Grants with that filter.
      expect(
        find.textContaining('2 grants unused for 6 months'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tsm-grants-stale-review')));
      await tester.pumpAndSettle();
      await wait(tester);
      expect(find.text('2 of 4 grants'), findsOneWidget);
      expect(
        tester
            .widget<FilterChip>(
              inner<FilterChip>(find.byKey(const Key('tsm-grants-chip-stale'))),
            )
            .selected,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('tsm-grants-clear')));
      await tester.pumpAndSettle();
      expect(find.text('4 of 4 grants'), findsOneWidget);

      // The kind chip: the tsm get grants.
      await tester.tap(find.byKey(const Key('tsm-grants-chip-kind')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('tsm get').last);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('2 of 4 grants'), findsOneWidget);
      // A search narrows further.
      await tester.enterText(
        find.byKey(const Key('tsm-grants-search')),
        'sync',
      );
      await tester.pump();
      expect(find.text('1 of 4 grants'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('tsm-grants-search')), '');
      await tester.pump();
      // Grouped by device.
      await tester.tap(find.byKey(const Key('tsm-grants-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Device').last);
      await tester.pumpAndSettle();
      expect(find.text('demo-host'), findsWidgets);

      // Both picked: turned into confirm, then the expiry moved.
      await tester.tap(find.byKey(const Key('tsm-grants-select-all')));
      await tester.pump();
      expect(find.text('Revoke 2 grants'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-grants-confirm')));
      await wait(tester);
      expect(
        service.grants
            .where((g) => g['id'] == 'g-3' || g['id'] == 'g-4')
            .map((g) => g['decision']),
        ['confirm', 'confirm'],
      );
      await tester.tap(find.byKey(const Key('tsm-grants-select-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-grants-shorten')));
      await wait(tester);
      final ends = DateTime.parse(
        service.grants.singleWhere((g) => g['id'] == 'g-3')['expires']!
            as String,
      );
      expect(
        ends.difference(DateTime.now().toUtc()).inDays,
        inInclusiveRange(29, 30),
      );
      await tester.tap(find.byKey(const Key('tsm-grants-select-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-grants-renew')));
      await wait(tester);
      expect(
        DateTime.parse(
          service.grants.singleWhere((g) => g['id'] == 'g-4')['expires']!
              as String,
        ).difference(DateTime.now().toUtc()).inDays,
        inInclusiveRange(364, 365),
      );

      // Exported as JSON (the clipboard here: no file port).
      final clip = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clip.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.byKey(const Key('tsm-grants-select-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-grants-export')));
      await wait(tester);
      final exported = jsonDecode(clip.single) as List;
      expect(exported.map((g) => (g as Map)['id']), ['g-3', 'g-4']);

      // Revoked in one go, after the confirmation names both.
      await tester.tap(find.byKey(const Key('tsm-grants-revoke')));
      await tester.pumpAndSettle();
      expect(find.text('Revoke 2 grants?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-grants-revoke-go')));
      await wait(tester);
      expect(service.grants.map((g) => g['id']), ['g-1', 'g-2']);
    });

    testWidgets('pre-approve: a grant for another host', (tester) async {
      await unlocked(tester);
      await openTab(tester, 'Pre-approve');
      await tester.enterText(find.byKey(const Key('tsm-grant-host')), 'bomber');
      await tester.enterText(
        find.byKey(const Key('tsm-grant-path')),
        '/usr/bin/demo-agent',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-grant-secret')),
        'store team',
      );
      await tester.tap(find.byKey(const Key('tsm-grant-add')));
      await wait(tester);
      final added = service.requests.lastWhere((r) => r['op'] == 'grants.add');
      expect(added['grant'], {
        'host': 'bomber',
        'subject': 'exe /usr/bin/demo-agent',
        'secret': 'store team',
        'decision': 'allow',
        'pin': 'hash',
      });
      expect(find.text('Added for bomber.'), findsOneWidget);
    });

    testWidgets('waiting on a server: off until switched on; the published '
        'requests listed by host and program, a badge and a notification '
        'for a new one; answered once and always (pinned, this secret); '
        'a host that is not paired is left out', (tester) async {
      Map<String, Object?> published(String id, String exe, String ref) => {
        'approvalId': id,
        'approvalCode': 'K7QX2MBR4D',
        'since': '2026-12-04T10:00:00Z',
        'expires': '2100-01-01T00:00:00Z',
        'identity': {
          'kind': 'exe',
          'exe': exe,
          'exeHash': '3f2a9c1be04d7a55e1c0',
          'parent': {'exe': '/usr/lib/systemd/systemd'},
        },
        'refs': [ref],
      };
      service.pairedDevices.addAll([
        TomSecretsDeviceRecord(device: 'bomber', paired: DateTime.utc(2026)),
        TomSecretsDeviceRecord(device: 'elsewhere', paired: DateTime.utc(2026)),
      ]);
      service.published['bomber'] = [
        published('a-1', '/opt/demo/bin/api', 'team/Api/Token'),
        published('a-2', '/opt/demo/bin/api', 'team/Db/Main'),
      ];
      await unlocked(tester);
      await openTab(tester, 'Waiting on a server');
      expect(find.byKey(const Key('tsm-watch-bomber-a-1')), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-watch-switch')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-watch-bomber-a-1')), findsOneWidget);
      expect(find.byKey(const Key('tsm-watch-bomber-a-2')), findsOneWidget);
      expect(find.text('/opt/demo/bin/api'), findsOneWidget);
      expect(find.text('Started by /usr/lib/systemd/systemd'), findsOneWidget);
      expect(find.text('SHA-256 3f2a9c1be04d…'), findsOneWidget);
      expect(find.byKey(const Key('tsm-watch-error-elsewhere')), findsNothing);

      // Once: no pin, this secret.
      await tester.tap(find.byKey(const Key('tsm-watch-answer-a-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-watch-send')));
      await wait(tester);
      expect(service.watchAnswers.single, {
        'host': 'bomber',
        'approvalId': 'a-1',
        'decision': 'once',
        'secret': 'ref',
      });
      expect(find.byKey(const Key('tsm-watch-bomber-a-1')), findsNothing);

      // Always: pinned and this secret unless chosen otherwise; a folder
      // decision needs its folder.
      await tester.tap(find.byKey(const Key('tsm-watch-answer-a-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-watch-decision-folder')));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              inner<FilledButton>(find.byKey(const Key('tsm-watch-send'))),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('tsm-watch-decision-always')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-watch-send')));
      await wait(tester);
      expect(service.watchAnswers.last, {
        'host': 'bomber',
        'approvalId': 'a-2',
        'decision': 'always',
        'secret': 'ref',
        'pin': 'hash',
      });

      // A new request with the window closed: the badge and a notification
      // that names the program and the host, never the secret.
      final watch = Provider.of<TomSecretsApprovalWatch?>(
        tester.element(find.byKey(const Key('tsm-clients-tabs'))),
        listen: false,
      )!;
      await tester.tap(find.text('Vaults'));
      await tester.pumpAndSettle();
      window.visible = false;
      service.published['bomber'] = [
        published('a-3', '/opt/demo/bin/cron', 'team/Mail/Smtp'),
      ];
      await tester.runAsync(watch.poll);
      await wait(tester);
      expect(watch.unseen, 1);
      final badge = tester.widget<Badge>(
        find.byKey(const Key('tsm-clients-badge')),
      );
      expect(badge.isLabelVisible, isTrue);
      expect(notifier.shown.last.$1, 'A server waits for an approval');
      expect(notifier.shown.last.$2, contains('/opt/demo/bin/cron on bomber'));
      expect(notifier.shown.last.$2, isNot(contains('Smtp')));
      await openTab(tester, 'Waiting on a server');
      expect(find.byKey(const Key('tsm-watch-bomber-a-3')), findsOneWidget);
      expect(watch.unseen, 0, reason: 'shown, so seen');

      // Switched off: nothing listed, the switch kept.
      await tester.tap(find.byKey(const Key('tsm-watch-switch')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-watch-bomber-a-3')), findsNothing);
      expect(preferences.read(TomSecretsApprovalWatchKeys.on), isNull);
    });

    testWidgets('the approval code: a token; a lasting answer also writes the '
        'grant; an unpaired host is said', (tester) async {
      await unlocked(tester);
      await openTab(tester, 'Approval code');
      await tester.enterText(find.byKey(const Key('tsm-code-host')), 'bomber');
      await tester.enterText(
        find.byKey(const Key('tsm-code-code')),
        'abcde fghij',
      );
      await tester.tap(find.byKey(const Key('tsm-code-issue')));
      await wait(tester);
      final issued = service.requests.lastWhere(
        (r) => r['op'] == 'approval.issue',
      );
      expect(issued['code'], 'ABCDEFGHIJ');
      expect(issued['decision'], 'once');
      expect(find.text('ABCDEFGHIJKLMNOPQRSTUVWXYZ'), findsOneWidget);
      expect(service.requests.where((r) => r['op'] == 'grants.add'), isEmpty);

      await tester.tap(find.byKey(const Key('tsm-code-decision-always')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-code-issue')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-code-message')), findsOneWidget);
      expect(service.requests.where((r) => r['op'] == 'grants.add'), isEmpty);
      await tester.enterText(
        find.byKey(const Key('tsm-grant-path')),
        '/usr/bin/demo-agent',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-grant-secret')),
        'telegram.bot_token',
      );
      await tester.tap(find.byKey(const Key('tsm-code-issue')));
      await wait(tester);
      final grant =
          service.requests.lastWhere((r) => r['op'] == 'grants.add')['grant']
              as Map;
      expect(grant['subject'], 'exe /usr/bin/demo-agent');
      expect(grant['decision'], 'allow');
      expect(grant['host'], 'bomber');

      await tester.enterText(find.byKey(const Key('tsm-code-host')), 'nowhere');
      await tester.tap(find.byKey(const Key('tsm-code-issue')));
      await wait(tester);
      expect(
        find.text('This device is not paired with nowhere.'),
        findsOneWidget,
      );
    });

    testWidgets('[D] a read\'s purpose is shown in its audit line', (
      tester,
    ) async {
      service.audit.add({
        'time': '2026-12-02T10:00:00Z',
        'host': 'demo-host',
        'identity': {'kind': 'exe', 'exe': '/usr/local/bin/deploykit'},
        'refs': ['team/Api/Token'],
        'outcome': 'allowed',
        'grantId': 'g-9',
        'purpose': 'deploy shop to integration (release 1.2.0)',
      });
      await unlocked(tester);
      await openTab(tester, 'Audit log');
      expect(
        find.text(
          'team/Api/Token · allowed · deploy shop to integration '
          '(release 1.2.0) · grant g-9',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the audit log, filtered by outcome', (tester) async {
      await unlocked(tester);
      await openTab(tester, 'Audit log');
      expect(find.text('/usr/bin/demo-app'), findsOneWidget);
      expect(find.text('/usr/bin/python3 /srv/demo/job.py'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-audit-outcome')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('denied').last);
      await tester.pumpAndSettle();
      expect(find.text('/usr/bin/demo-app'), findsNothing);
      expect(find.text('/usr/bin/python3 /srv/demo/job.py'), findsOneWidget);
    });
  });

  group('the audit of another device (protocol.md 7.7)', () {
    setUp(() {
      service.auditHosts['srv'] = {
        'host': 'srv',
        'since': '2026-12-01T00:00:00Z',
        'baseSeq': 0,
        'seq': 2,
        'hash': '0' * 64,
        'signedSeq': 2,
        'signedTime': DateTime.now().toUtc().toIso8601String(),
      };
      final now = DateTime.now().toUtc();
      service.hostAudit['srv'] = [
        {
          'seq': 1,
          'time': now.subtract(const Duration(minutes: 5)).toIso8601String(),
          'host': 'srv',
          'identity': {'kind': 'exe', 'exe': '/usr/bin/deploy'},
          'refs': ['fleet/Db/main'],
          'outcome': 'allowed',
        },
        {
          'seq': 2,
          'time': now.subtract(const Duration(minutes: 1)).toIso8601String(),
          'host': 'srv',
          'identity': {'kind': 'exe', 'exe': '/usr/bin/curl'},
          'refs': ['fleet/Api/token'],
          'outcome': 'denied:never',
        },
      ];
    });

    testWidgets('the shipped records of a host, filtered, verified and '
        'exported as JSON; an alert is a notification', (tester) async {
      final files = _Files();
      host = TomSecretsHost(
        service: FakeHost(service),
        preferences: preferences,
        clipboard: _Clipboard(),
        window: window,
        notifier: notifier,
        loginItem: login,
        captureGuard: capture,
        files: files,
      );
      await unlocked(tester);
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Audit log'));
      await tester.pumpAndSettle();
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-audit-device')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('srv').last);
      await tester.pumpAndSettle();
      await wait(tester);
      expect(find.text('/usr/bin/deploy'), findsOneWidget);
      expect(find.text('/usr/bin/curl'), findsOneWidget);
      expect(
        tester
            .widget<Text>(inner<Text>(find.byKey(const Key('tsm-audit-state'))))
            .data,
        startsWith('Shipped records 1 to 2, signed up to 2'),
      );
      // Filtered by program.
      await tester.enterText(find.byKey(const Key('tsm-audit-client')), 'curl');
      await tester.pump();
      expect(find.text('/usr/bin/deploy'), findsNothing);
      // Exported: what is shown, as JSON.
      await tester.tap(find.byKey(const Key('tsm-audit-export')));
      await wait(tester);
      expect(files.saved?.$1, startsWith('audit-srv-'));
      final exported = jsonDecode(utf8.decode(files.saved!.$2)) as List;
      expect(exported.single['refs'], ['fleet/Api/token']);
      // Verified.
      await tester.tap(find.byKey(const Key('tsm-audit-verify')));
      await wait(tester);
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-audit-verified'))),
            )
            .data,
        'The audit of srv is whole: records 1 to 2, signed up to 2.',
      );
      // An alert while the window is closed: a notification.
      window.visible = false;
      service.emit({
        'op': 'audit_alert',
        'host': 'srv',
        'kind': 'broken',
        'message': 'the audit of srv was changed or cut (gap at record 3)',
      });
      await wait(tester);
      expect(notifier.shown.last, (
        'An audit was changed or cut',
        'the audit of srv was changed or cut (gap at record 3)',
      ));
    });
  });

  group('[D] updates without a prompt (protocol.md 6.31, 7.3)', () {
    Future<void> openTab(WidgetTester tester, String tab) async {
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      await wait(tester);
    }

    testWidgets('a signed program\'s prompt offers "Any build signed by …", '
        'answered with pin signer', (tester) async {
      await unlocked(tester);
      service.ask({
        ..._prompt('a-9'),
        'signer': {
          'kind': 'macos-dr',
          'value':
              'anchor apple generic and certificate leaf[subject.OU] = '
              '"76GL2352WM"',
          'label': '76GL2352WM',
        },
      });
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
      await tester.pump();
      expect(find.text('Any build signed by 76GL2352WM'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-approval-signer')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-approval-answer')));
      await wait(tester);
      expect(service.approvals.single['pin'], 'signer');
      // An unsigned program offers no signer.
      service.ask(_prompt('a-10'));
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
      await tester.pump();
      expect(find.byKey(const Key('tsm-approval-signer')), findsNothing);
    });

    testWidgets('a pinned grant\'s next version approved ahead', (
      tester,
    ) async {
      service.grants.first['pin'] = 'hash';
      await unlocked(tester);
      await openTab(tester, 'Grants');
      expect(find.byKey(const Key('tsm-grants-next')), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-grant-pick-g-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-grants-next')));
      await tester.pumpAndSettle();
      final confirm = find.byKey(const Key('tsm-grants-next-confirm'));
      await tester.enterText(
        find.byKey(const Key('tsm-grants-next-hash')),
        'not-a-hash',
      );
      await tester.pump();
      expect(find.byKey(const Key('tsm-grants-next-invalid')), findsOneWidget);
      expect(
        tester.widget<FilledButton>(inner<FilledButton>(confirm)).onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const Key('tsm-grants-next-hash')),
        'ab' * 32,
      );
      await tester.pump();
      await tester.tap(confirm);
      await wait(tester);
      expect(service.prepared.single, {
        'host': 'demo-host',
        'grantId': 'g-1',
        'hash': 'ab' * 32,
      });
      expect(
        find.text('The next version is approved for 1 grant(s).'),
        findsOneWidget,
      );
    });

    testWidgets('Clients › Release keys: the keys, added from a pasted '
        'public half, removed; the statements published and taken', (
      tester,
    ) async {
      service.releaseKeys.add({
        'group': 'web-api',
        'keyId': 'a1' * 16,
        'programs': ['/opt/web-api/**'],
        'addedBy': 'mbp',
      });
      service.releasesPublished.add({
        'host': 'demo-host',
        'time': '2026-12-20T10:00:00Z',
        'release': '2.0.0',
        'version': '2.0.0',
        'group': 'web-api',
      });
      service.releasesTaken.add({
        'host': 'web-api-a',
        'time': '2026-12-20T10:05:00Z',
        'release': '2.0.0',
      });
      await unlocked(tester);
      await openTab(tester, 'Release keys');
      expect(find.text('${'a1' * 6} · group:web-api'), findsOneWidget);
      expect(
        find.byKey(const Key('tsm-release-published-2.0.0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('tsm-release-taken-web-api-a-2.0.0')),
        findsOneWidget,
      );
      // Added for a host from the pipeline's public half.
      await tester.tap(find.byKey(const Key('tsm-release-keys-add')));
      await tester.pumpAndSettle();
      final add = find.byKey(const Key('tsm-release-add-confirm'));
      await tester.enterText(
        find.byKey(const Key('tsm-release-add-target')),
        'bigbeast',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-release-add-public')),
        '{"keyId": "nope"}',
      );
      await tester.pump();
      expect(
        find.byKey(const Key('tsm-release-add-public-invalid')),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(inner<FilledButton>(add)).onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const Key('tsm-release-add-public')),
        jsonEncode({
          'keyId': 'b2' * 16,
          'key': {'ed25519': 'AAAA', 'mlDsa65': 'BBBB'},
        }),
      );
      await tester.enterText(
        find.byKey(const Key('tsm-release-add-programs')),
        '/opt/app/**, registry.example/app',
      );
      await tester.pump();
      await tester.tap(add);
      await wait(tester);
      final added = service.releaseKeys.last;
      expect(added['host'], 'bigbeast');
      expect(added['programs'], ['/opt/app/**', 'registry.example/app']);
      expect(added['expires'], isNotNull, reason: '365 days by default');
      expect(find.text('${'b2' * 6} · bigbeast'), findsOneWidget);
      // Removed.
      await tester.tap(
        find.byKey(Key('tsm-release-key-remove-${'a1' * 16}-group:web-api')),
      );
      await wait(tester);
      expect(service.releaseKeys.map((k) => k['keyId']), ['b2' * 16]);
      expect(find.byKey(const Key('tsm-release-keys-notice')), findsOneWidget);
    });
  });

  group('the Settings screen', () {
    /// A device change written: past the coalescing pause, then the write.
    Future<void> applied(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 1));
      await wait(tester);
    }

    String message(WidgetTester tester) => tester
        .widget<Text>(
          inner<Text>(find.byKey(const Key('tsm-settings-message'))),
        )
        .data!;

    testWidgets('the device settings apply as they change, with no Save: a '
        "stepper's clicks are one write, the message says what changed and "
        'what applies later; Undo writes the earlier settings back; a '
        'refused write puts the screen back to what is in effect '
        '(tsm_ux2); command-line approvals; capture and login', (tester) async {
      await unlocked(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await wait(tester);
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-settings-apply-note'))),
            )
            .data,
        inPackage(() => TomTexts().text('settings.applyNoteText.label')),
      );
      expect(find.byKey(const Key('tsm-settings-save')), findsNothing);
      expect(message(tester), 'What this section shows is in effect.');
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-settings-refresh'))),
            )
            .data,
        '5',
      );
      final writes = service.requests
          .where((r) => r['op'] == 'settings.set')
          .length;
      await tester.tap(find.byKey(const Key('tsm-settings-refresh-more')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-settings-refresh-more')));
      await tester.pump();
      expect(message(tester), 'Applying…');
      await applied(tester);
      expect(
        service.requests.where((r) => r['op'] == 'settings.set').length,
        writes + 1,
        reason: "the stepper's clicks coalesce into one write",
      );
      expect(service.device['refreshMinutes'], 7);
      expect(
        message(tester),
        'The pulls of the GitHub vaults changed; in effect now.',
      );
      expect(find.byKey(const Key('tsm-settings-undo')), findsOneWidget);

      await tester.tap(find.byKey(const Key('tsm-settings-serve-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-settings-serve-team')));
      await applied(tester);
      expect(service.device['servedStores'], isEmpty);
      expect(
        message(tester),
        'The files served changed. The files served applies at the next '
        'unlock.',
      );
      // Undo: the files served as before, written back.
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-settings-undo')));
      await wait(tester);
      expect(service.device.containsKey('servedStores'), isFalse);
      expect(
        tester
            .widget<SwitchListTile>(
              inner<SwitchListTile>(
                find.byKey(const Key('tsm-settings-serve-all')),
              ),
            )
            .value,
        isTrue,
      );
      expect(service.device['refreshMinutes'], 7, reason: 'only that change');

      // A refused write: the screen shows what is in effect again.
      service.refuseNextSettings = true;
      await tester.tap(find.byKey(const Key('tsm-settings-refresh-more')));
      await applied(tester);
      expect(service.device['refreshMinutes'], 7);
      expect(
        tester
            .widget<Text>(
              inner<Text>(find.byKey(const Key('tsm-settings-refresh'))),
            )
            .data,
        '7',
      );
      expect(message(tester), startsWith('Not changed: '));
      expect(message(tester), endsWith('The screen shows what is in effect.'));

      // A server: the primary's own entries not served (tsm_vuln10).
      expect(service.device.containsKey('servePrimary'), isFalse);
      await tester.ensureVisible(
        find.byKey(const Key('tsm-settings-serve-primary')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-settings-serve-primary')));
      await applied(tester);
      expect(service.device['servePrimary'], isFalse);
      expect(message(tester), startsWith('Serving the primary vault changed.'));

      await tester.ensureVisible(find.byKey(const Key('tsm-settings-cli')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-settings-cli')));
      await wait(tester);
      expect(service.cliApprovals, isTrue);

      await tester.ensureVisible(find.byKey(const Key('tsm-settings-capture')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-settings-capture')));
      await wait(tester);
      expect(
        preferences.read(TomSecretsHostPreferenceKeys.captureExcluded),
        'off',
      );
      expect(capture.calls.last, isFalse);
      await tester.ensureVisible(find.byKey(const Key('tsm-settings-login')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-settings-login')));
      await wait(tester);
      expect(login.enabled, isFalse);
    });

    testWidgets('the injection variables programs may be started with: a '
        'name that is none is refused before anything is sent; injection '
        'variables are saved (tsm_vuln8)', (tester) async {
      await unlocked(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await wait(tester);
      final field = find.byKey(const Key('tsm-settings-injection'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'PYTHONPATH, HOME');
      await tester.pump();
      expect(find.text('Only injection variables can be named.'), findsOne);
      // Enter applies the field: refused before anything is sent.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await wait(tester);
      expect(service.device.containsKey('allowedInjectionVariables'), isFalse);
      expect(message(tester), startsWith('Not changed: only injection'));
      await tester.enterText(field, 'PYTHONPATH, NODE_OPTIONS');
      await tester.pump();
      expect(
        service.device.containsKey('allowedInjectionVariables'),
        isFalse,
        reason: 'typing alone writes nothing',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await wait(tester);
      expect(service.device['allowedInjectionVariables'], [
        'PYTHONPATH',
        'NODE_OPTIONS',
      ]);
      expect(
        message(tester),
        'The injection variables allowed changed; in effect now.',
      );
    });

    testWidgets('run the service on its own: installed, a failed removal '
        'said, removed; on Windows without the install the service ends '
        'with the app', (tester) async {
      final installer = _Installer(endsWithApp: true);
      host = TomSecretsHost(
        service: FakeHost(service),
        preferences: preferences,
        clipboard: _Clipboard(),
        serviceInstaller: installer,
      );
      await unlocked(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await wait(tester);
      final install = find.byKey(const Key('tsm-settings-service-install'));
      await tester.ensureVisible(install);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tsm-settings-service-ends-with-app')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('tsm-settings-service-uninstall')),
        findsNothing,
      );
      await tester.tap(install);
      await wait(tester);
      expect(installer.calls, ['install']);
      expect(
        find.byKey(const Key('tsm-settings-service-ends-with-app')),
        findsNothing,
      );
      expect(
        tester
            .widget<Text>(
              inner<Text>(
                find.byKey(const Key('tsm-settings-service-install-state')),
              ),
            )
            .data,
        contains('/demo/install (0.2.18)'),
      );
      expect(find.text('Update from this app'), findsOneWidget);
      installer.refuse = 'the installed service runs: stop it first';
      await tester.ensureVisible(
        find.byKey(const Key('tsm-settings-service-uninstall')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-settings-service-uninstall')));
      await wait(tester);
      expect(
        tester
            .widget<Text>(
              inner<Text>(
                find.byKey(const Key('tsm-settings-service-install-message')),
              ),
            )
            .data,
        'the installed service runs: stop it first',
      );
      installer.refuse = null;
      await tester.tap(find.byKey(const Key('tsm-settings-service-uninstall')));
      await wait(tester);
      expect(installer.calls, ['install', 'uninstall', 'uninstall']);
      expect(find.text('Install'), findsOneWidget);
    });

    testWidgets('the shared configuration: refused when it does not read, '
        'else saved in the primary vault', (tester) async {
      await unlocked(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await wait(tester);
      await tester.ensureVisible(find.byKey(const Key('tsm-settings-config')));
      String state() => tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-settings-config-state'))),
          )
          .data!;
      expect(state(), 'Saved: this is what every device reads.');
      expect(
        tester
            .widget<FilledButton>(
              inner<FilledButton>(
                find.byKey(const Key('tsm-settings-config-save')),
              ),
            )
            .onPressed,
        isNull,
        reason: 'nothing to save',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-settings-config')),
        'dimensions: [ nope',
      );
      await tester.pump();
      expect(state(), 'Not saved: every device still reads the saved version.');
      await tester.tap(find.byKey(const Key('tsm-settings-config-save')));
      await wait(tester);
      expect(service.saves, isEmpty);
      await tester.enterText(
        find.byKey(const Key('tsm-settings-config')),
        'dimensions:\n  - name: host\n  - name: env\n    default: dev\n',
      );
      await tester.tap(find.byKey(const Key('tsm-settings-config-save')));
      await wait(tester);
      expect(service.saves.single['store'], 'primary');
      expect(state(), 'Saved: this is what every device reads.');
      final primary = await tester.runAsync(
        () => KdbxFormat().read(
          service.store('primary').stored,
          tomSecretsVaultCredentials(password: demoPassword),
        ),
      );
      final config = TomSecretsMetadata.read(primary!).config!;
      expect(config.dimension('env')!.defaultValue, 'dev');
    });
  });

  group('texts and grades (tsm_i18n6)', () {
    testWidgets('the approval prompt mounted under another scope reads its '
        'texts there', (tester) async {
      installTexts(at: ['a.b']);
      await unlocked(tester, scopePath: 'a.b');
      service.ask(_prompt('a-1'));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
      for (final text in ['Once', 'Always', 'Never', 'Allow', 'Later']) {
        expect(find.text(text), findsWidgets, reason: text);
      }
    });

    testWidgets('a policy hides Never and Refuse, makes the folder read-only '
        'and refuses the refusal', (tester) async {
      await installPolicy({
        'tom_secrets_ui.approval.decision.neverChip': 'none',
        'tom_secrets_ui.approval.decision.refuseButton': 'none',
        'tom_secrets_ui.approval.decision.folderField': 'read',
      });
      await unlocked(tester);
      service.ask(_prompt('a-1'));
      await wait(tester);
      expect(find.text('Once'), findsWidgets);
      expect(find.text('Never'), findsNothing);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-folder')));
      await tester.pump();
      expect(
        absorbedAt(find.byKey(const Key('tsm-approval-folder'))),
        findsWidgets,
      );
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('approval.decision.refuseButton', () => ran = true)();
      expect(ran, isFalse);
      expect(service.approvals, isEmpty);
    });

    testWidgets('the grants mounted under another scope read their texts '
        'there', (tester) async {
      installTexts(at: ['a.b']);
      await unlocked(tester, scopePath: 'a.b');
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grants'));
      await tester.pumpAndSettle();
      await wait(tester);
      expect(find.text('Executable /usr/bin/demo-app'), findsOneWidget);
      expect(find.text('2 of 2 grants'), findsOneWidget);
    });

    testWidgets('a policy hides a grant\'s Revoke, makes the search read-only '
        'and refuses revoking the selection', (tester) async {
      await installPolicy({
        'tom_secrets_ui.grants.list.revokeButton': 'none',
        'tom_secrets_ui.grants.toolbar.grantsSearchField': 'read',
      });
      await unlocked(tester);
      await tester.tap(find.text('Clients'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grants'));
      await tester.pumpAndSettle();
      await wait(tester);
      expect(find.text('2 of 2 grants'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('tsm-grant-revoke-g-2')),
          matching: find.text('Revoke'),
        ),
        findsNothing,
      );
      expect(
        absorbedAt(find.byKey(const Key('tsm-grants-search'))),
        findsWidgets,
      );
      await installPolicy({
        'tom_secrets_ui.grants.selection.revokeButton': 'none',
      });
      var ran = false;
      inPackage(
        TomSecretsActions.new,
      ).trigger('grants.selection.revokeButton', () => ran = true)();
      expect(ran, isFalse);
      expect(service.grants, hasLength(2));
    });
  });
}

final class _Installer implements TomSecretsServiceInstaller {
  _Installer({required this.endsWithApp});

  final bool endsWithApp;
  bool installed = false;
  String? refuse;
  final calls = <String>[];

  @override
  Future<TomSecretsServiceInstallState> state() async =>
      TomSecretsServiceInstallState(
        installed: installed,
        directory: installed ? '/demo/install' : null,
        version: installed ? '0.2.18' : null,
        endsWithApp: !installed && endsWithApp,
      );

  @override
  Future<TomSecretsServiceInstallState> install() async {
    calls.add('install');
    if (refuse != null) throw TomSecretsServiceInstallException(refuse!);
    installed = true;
    return state();
  }

  @override
  Future<TomSecretsServiceInstallState> uninstall() async {
    calls.add('uninstall');
    if (refuse != null) throw TomSecretsServiceInstallException(refuse!);
    installed = false;
    return state();
  }
}
