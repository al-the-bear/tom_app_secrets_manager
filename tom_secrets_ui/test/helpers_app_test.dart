// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The developer-tool helpers in the app (part-os-integration): the pick
/// prompt of git's credential helper and the browser extension's prompt
/// (protocol.md 5.5), and Settings ›
/// Integrations writing the ssh and git blocks into a demo home, with the
/// check at every start that repairs a block naming another agent. Demo
/// data and a temporary home only.
@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_client/admin.dart';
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
  late FakeService service;
  late Directory home;
  late String tsm;
  late String browserHost;

  setUp(() async {
    service = FakeService(await demoStores())
      ..agent = {'socket': '/run/demo/tsm/agent.sock'};
    home = Directory.systemTemp.createTempSync('tsm_app_home');
    addTearDown(() => home.deleteSync(recursive: true));
    Directory('${home.path}/bin').createSync();
    tsm = '${home.path}/bin/tsm';
    File(tsm).writeAsStringSync('demo');
    browserHost = '${home.path}/bin/tsm-browser-host';
    File(browserHost).writeAsStringSync('demo');
  });

  TomSecretsBrowserHosts browsers({String? hostExecutable}) =>
      TomSecretsBrowserHosts(
        home: home.path,
        hostExecutable: hostExecutable ?? browserHost,
      );

  TomSecretsHost host() => TomSecretsHost(
    service: FakeHost(service),
    preferences: TomSecretsMemoryPreferences(),
    clipboard: _Clipboard(),
    window: _Window(),
    integrationPaths: (
      home: home.path,
      tsmExecutable: tsm,
      browserHostExecutable: browserHost,
    ),
  );

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host())));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  testWidgets("git's pick prompt: the host's logins, one picked and "
      'remembered with "Always this login"', (tester) async {
    await unlocked(tester);
    service.ask({
      'approvalId': 'a-1',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm',
        'args': ['get'],
        'cwd': '/home/demo/work',
        'parent': {'exe': '/usr/bin/git'},
      },
      'refs': ['team/~01', 'team/~02'],
      'resolved': [
        {'store': 'team', 'path': 'Code/Git personal', 'kind': 'login'},
        {'store': 'team', 'path': 'Code/Git work', 'kind': 'login'},
      ],
      'pick': [
        {
          'entryId': 'team/~01',
          'title': 'Git personal',
          'userName': 'demo',
          'matchedUrl': 'https://git.example.com',
        },
        {
          'entryId': 'team/~02',
          'title': 'Git work',
          'userName': 'demo-work',
          'matchedUrl': 'https://git.example.com/work',
        },
      ],
      'url': 'https://git.example.com/',
    });
    await wait(tester);
    expect(find.text('A tool asks for a login'), findsOneWidget);
    expect(
      find.text('Which login for https://git.example.com/'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-approval-secret')), findsNothing);
    expect(find.byKey(const Key('tsm-approval-decision-folder')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-pick-team/~02')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(find.byKey(const Key('tsm-approval-pick-always')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, {
      'approvalId': 'a-1',
      'decision': 'always',
      'secret': 'ref',
      'pick': 'team/~02',
    });
  });

  testWidgets('the service\'s own tsm: the prompt names the program that '
      'receives the values and offers no folder; without it, this time only '
      '(tsm_vuln7)', (tester) async {
    await unlocked(tester);
    service.ask({
      'approvalId': 'r-1',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm',
        'args': ['run', '--map', 'T=team/Api/Token', '--', './deploy.sh'],
        'cwd': '/home/demo/work',
        'tsm': true,
        'command': '/home/demo/work/deploy.sh',
        'parent': {
          'exe': '/bin/zsh',
          'parent': {'exe': '/usr/bin/demo-terminal'},
        },
      },
      'refs': ['team/Api/Token'],
      'resolved': [
        {'store': 'team', 'path': 'Api/Token', 'kind': 'login'},
      ],
    });
    await wait(tester);
    expect(find.text('Starts'), findsOneWidget);
    expect(find.text('/home/demo/work/deploy.sh'), findsOneWidget);
    expect(find.byKey(const Key('tsm-approval-decision-folder')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(
      find.textContaining('starting /home/demo/work/deploy.sh'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['decision'], 'always');

    // tsm run that named no command: this time only.
    service.ask({
      'approvalId': 'r-2',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm',
        'args': ['run', '--map', 'T=team/Api/Token', '--', 'x'],
        'cwd': '/home/demo/work',
        'tsm': true,
        'parent': {'exe': '/bin/zsh'},
      },
      'refs': ['team/Api/Token'],
      'resolved': [
        {'store': 'team', 'path': 'Api/Token', 'kind': 'login'},
      ],
    });
    await wait(tester);
    expect(find.byKey(const Key('tsm-approval-decision-always')), findsNothing);
    expect(find.byKey(const Key('tsm-approval-decision-once')), findsOneWidget);
    expect(find.textContaining('Only Once or Never'), findsOneWidget);
    expect(find.textContaining('a command it finds'), findsOneWidget);
  });

  testWidgets('a request of another machine names it in the title; tsm get '
      'over SSH (no caller read) says why Always is missing and what allows '
      'it; tsm get from a script shows its chain (tsm_ux9)', (tester) async {
    await unlocked(tester);
    // ssh bigbeast tsm get …: tsm's caller (sshd-session) is not read.
    service.ask({
      'approvalId': 'bigbeast/a-1',
      'host': 'bigbeast',
      'identity': {
        'kind': 'exe',
        'exe': '/usr/local/bin/tsm',
        'args': ['get', 'telegram.bot_token'],
        'cwd': '/home/demo',
        'tsm': true,
      },
      'refs': ['telegram.bot_token'],
      'resolved': [
        {'store': 'primary', 'path': 'Bot', 'kind': 'api-token'},
      ],
    });
    await wait(tester);
    String title() => tester
        .widget<Text>(inner<Text>(find.byKey(const Key('tsm-approval-title'))))
        .data!;
    expect(title(), 'bigbeast asks for telegram.bot_token');
    expect(find.byKey(const Key('tsm-approval-remote-host')), findsOneWidget);
    expect(find.byKey(const Key('tsm-approval-decision-always')), findsNothing);
    final why = tester
        .widget<Text>(
          inner<Text>(find.byKey(const Key('tsm-approval-tsm-scope'))),
        )
        .data!;
    expect(why, contains('Only Once or Never'));
    expect(why, contains('over SSH'));
    expect(why, contains('call tsm get from a script'));
    expect(why, contains('tsm run'));
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['approvalId'], 'bigbeast/a-1');

    // The same request from a script inside bash -c: its chain is shown.
    service.ask({
      'approvalId': 'bigbeast/a-2',
      'host': 'bigbeast',
      'identity': {
        'kind': 'exe',
        'exe': '/usr/local/bin/tsm',
        'args': ['get', 'telegram.bot_token'],
        'cwd': '/home/demo',
        'tsm': true,
        'parent': {
          'exe': '/usr/bin/python3',
          'script': '/home/demo/bot.py',
          'parent': {'exe': '/usr/bin/bash'},
        },
      },
      'refs': ['telegram.bot_token'],
      'resolved': [
        {'store': 'primary', 'path': 'Bot', 'kind': 'api-token'},
      ],
    });
    await wait(tester);
    expect(
      find.text('/usr/bin/bash → /home/demo/bot.py → tsm get'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            inner<Text>(find.byKey(const Key('tsm-approval-tsm-scope'))),
          )
          .data!,
      contains('another chain'),
    );
    await tester.tap(find.byKey(const Key('tsm-approval-later')));
    await wait(tester);

    // A request of this machine keeps its plain title.
    service.ask({
      'approvalId': 'a-3',
      'host': 'demo-host',
      'identity': {'kind': 'exe', 'exe': '/usr/local/bin/demo-tool'},
      'refs': ['telegram.bot_token', 'team/Api/Token'],
      'resolved': const [],
    });
    await wait(tester);
    expect(title(), 'A program asks for telegram.bot_token and 1 more');
    expect(find.byKey(const Key('tsm-approval-remote-host')), findsNothing);
  });

  test('Clients › Grants groups a tsm get grant by its chain, readable, and a '
      'tsm run grant by its folder and command (tsm_ux9)', () {
    TomSecretsGrant grant(String subject) =>
        TomSecretsGrant.fromWire({'id': 'g-1', 'subject': subject});
    String group(String subject) =>
        inPackage(() => tomSecretsText(grant(subject).groupText));
    expect(
      group('tsm-get - => /home/demo/bot.py => /usr/local/bin/tsm'),
      'tsm get: (not readable) → /home/demo/bot.py → tsm get',
    );
    expect(
      group('tsm-get /usr/bin/bash => /home/demo/bot.py => /usr/local/bin/tsm'),
      'tsm get: /usr/bin/bash → /home/demo/bot.py → tsm get',
    );
    expect(
      group(
        'tsm-run /usr/local/bin/tsm => /home/demo/work => '
        '/home/demo/work/deploy.sh => --prod',
      ),
      'tsm run in /home/demo/work: /home/demo/work/deploy.sh --prod',
    );
  });

  testWidgets('a helper\'s prompt offers "Always, confirm each use" and says '
      'the grant holds only for the tool as its launcher started it; a '
      'confirmation of a use is answered once or refused (tsm_vuln6)', (
    tester,
  ) async {
    await unlocked(tester);
    service.ask({
      'approvalId': 'a-1',
      'host': 'demo-host',
      'helper': true,
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm',
        'args': ['get'],
        'cwd': '/home/demo/work',
        'parent': {
          'exe': '/usr/bin/git',
          'parent': {'exe': '/bin/zsh'},
        },
      },
      'refs': ['team/~01'],
      'resolved': [
        {'store': 'team', 'path': 'Code/Git personal', 'kind': 'login'},
      ],
      'pick': [
        {
          'entryId': 'team/~01',
          'title': 'Git personal',
          'userName': 'demo',
          'matchedUrl': 'https://git.example.com',
        },
      ],
      'url': 'https://git.example.com/',
    });
    await wait(tester);
    expect(find.text('/bin/zsh'), findsOneWidget, reason: 'the launcher');
    await tester.tap(find.byKey(const Key('tsm-approval-decision-confirm')));
    await tester.pump();
    expect(
      find.byKey(const Key('tsm-approval-confirm-each-use')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-approval-chain')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, {
      'approvalId': 'a-1',
      'decision': 'confirm',
      'secret': 'ref',
      'pick': 'team/~01',
    });

    // A later use the grant confirms: once or refused, nothing else.
    service.ask({
      'approvalId': 'a-2',
      'host': 'demo-host',
      'helper': true,
      'confirmOnly': true,
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm',
        'args': ['get'],
        'cwd': '/home/demo/work',
        'parent': {'exe': '/usr/bin/git'},
      },
      'refs': ['team/~01'],
      'resolved': [
        {'store': 'team', 'path': 'Code/Git personal', 'kind': 'login'},
      ],
    });
    await wait(tester);
    expect(find.byKey(const Key('tsm-approval-confirm-only')), findsOneWidget);
    expect(find.text('Allow this use'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-approval-decision-confirm')),
      findsNothing,
    );
    expect(find.byKey(const Key('tsm-approval-decision-always')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.last['decision'], 'once');
  });

  testWidgets('the browser prompt: the page\'s logins, "Always in this '
      'browser" for all logins, unpinned, named by the browser', (
    tester,
  ) async {
    await unlocked(tester);
    const chrome =
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
    service.ask({
      'approvalId': 'a-2',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm-browser-host',
        'args': ['chrome-extension://lcejninmlbnhfnpedlgjjfeelhbgmach/'],
        'cwd': '/',
        'parent': {'exe': chrome},
        'browserExtension': 'chromium:lcejninmlbnhfnpedlgjjfeelhbgmach',
      },
      'refs': ['team/~01'],
      'resolved': [
        {'store': 'team', 'path': 'Web/Mail', 'kind': 'login'},
      ],
      'url': 'https://mail.example.com/login',
      'browser': true,
    });
    await wait(tester);
    expect(find.text('The browser extension asks for logins'), findsOneWidget);
    expect(find.text('The logins of mail.example.com'), findsOneWidget);
    expect(find.text('team/Web/Mail'), findsOneWidget);
    // The extension that asks is named: the grant holds for it alone.
    expect(
      find.text('chromium:lcejninmlbnhfnpedlgjjfeelhbgmach'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-approval-decision-folder')), findsNothing);
    expect(find.byKey(const Key('tsm-approval-browser-once')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(find.text('All logins'), findsOneWidget);
    expect(find.byKey(const Key('tsm-approval-with-parent')), findsNothing);
    expect(
      find.byKey(const Key('tsm-approval-browser-lasting')),
      findsOneWidget,
    );
    expect(
      find.textContaining('This holds for $chrome and this extension only'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, {
      'approvalId': 'a-2',
      'decision': 'always',
      'secret': 'all',
      'pin': 'off',
    });
  });

  testWidgets('a browser prompt of passkeys names them so', (tester) async {
    await unlocked(tester);
    service.ask({
      'approvalId': 'a-3',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm-browser-host',
        'args': ['chrome-extension://lcejninmlbnhfnpedlgjjfeelhbgmach/'],
        'cwd': '/',
        'parent': {'exe': '/usr/bin/chromium'},
      },
      'refs': ['team/~01'],
      'resolved': [
        {'store': 'team', 'path': 'Web/Mail', 'kind': 'login'},
      ],
      'url': 'https://mail.example.com/login',
      'browser': true,
      'passkey': true,
    });
    await wait(tester);
    expect(
      find.text('The browser extension asks for passkeys'),
      findsOneWidget,
    );
    expect(find.text('The passkeys of mail.example.com'), findsOneWidget);
    expect(find.text('Passkey'), findsOneWidget);
    expect(find.textContaining('sign in with them'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['decision'], 'once');
  });

  testWidgets('the Windows passkey plugin asks as Windows: "Always" holds '
      'for its dialog in every browser and app', (tester) async {
    await unlocked(tester);
    service.ask({
      'approvalId': 'a-4',
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': r'C:\Program Files\WindowsApps\tsm\bin\tsm-passkey-plugin.exe',
        'args': ['-PluginActivated'],
        'cwd': r'C:\Windows\System32',
        'parent': {'exe': r'C:\Windows\System32\svchost.exe'},
      },
      'refs': ['team/~01'],
      'resolved': [
        {'store': 'team', 'path': 'Web/Mail', 'kind': 'login'},
      ],
      'url': 'https://mail.example.com/',
      'browser': true,
      'passkey': true,
    });
    await wait(tester);
    expect(find.text('Windows asks for passkeys'), findsOneWidget);
    expect(find.text('The passkeys of mail.example.com'), findsOneWidget);
    expect(find.text('Started by'), findsWidgets);
    expect(find.text('Browser'), findsNothing);
    expect(
      find.textContaining('Windows may list these passkeys'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(find.text('Always in this browser'), findsNothing);
    expect(
      find.textContaining("This holds for Windows' passkey dialog"),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['decision'], 'always');
  });

  testWidgets('a new passkey: the site, the user and the page; saved once or '
      'not now, never a lasting grant', (tester) async {
    await unlocked(tester);
    Map<String, Object?> event(String id) => {
      'approvalId': id,
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm-browser-host',
        'args': const <String>[],
        'cwd': '/',
        'parent': {'exe': '/usr/bin/firefox'},
      },
      'refs': const <String>[],
      'resolved': const <Object>[],
      'confirmOnly': true,
      'url': 'https://shop.example.org/signup',
      'passkeyCreate': {
        'rpId': 'shop.example.org',
        'userName': 'demo-shopper',
        'url': 'https://shop.example.org/signup',
      },
    };
    service.ask(event('a-4'));
    await wait(tester);
    expect(find.text('Save a passkey for shop.example.org?'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-approval-passkey-create')),
      findsOneWidget,
    );
    expect(find.text('demo-shopper'), findsOneWidget);
    expect(find.text('Save in Tom Secrets Manager'), findsOneWidget);
    expect(find.byKey(const Key('tsm-approval-decision-always')), findsNothing);
    expect(find.byKey(const Key('tsm-approval-confirm-only')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['decision'], 'once');

    service.ask(event('a-5'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-never')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.last['decision'], 'never');
  });

  testWidgets('a new passkey no vault holds the site of: the vaults to '
      'choose from, none preselected, Save waits for the choice, which goes '
      'with the answer; with a home the prompt names it', (tester) async {
    await unlocked(tester);
    Map<String, Object?> event(String id, {String? home}) => {
      'approvalId': id,
      'host': 'demo-host',
      'identity': {
        'kind': 'exe',
        'exe': '/opt/tsm/bin/tsm-browser-host',
        'args': const <String>[],
        'cwd': '/',
        'parent': {'exe': '/usr/bin/firefox'},
      },
      'refs': const <String>[],
      'resolved': const <Object>[],
      'confirmOnly': true,
      'url': 'https://new.example.net/signup',
      'passkeyCreate': {
        'rpId': 'new.example.net',
        'userName': 'newcomer',
        'url': 'https://new.example.net/signup',
        'vaults': const ['primary', 'team'],
        'home': ?home,
      },
    };
    service.ask(event('a-6'));
    await wait(tester);
    expect(
      find.byKey(const Key('tsm-approval-passkey-vaults')),
      findsOneWidget,
    );
    expect(find.textContaining('No vault holds a login of'), findsOneWidget);
    FilledButton save() => tester.widget<FilledButton>(
      inner<FilledButton>(find.byKey(const Key('tsm-approval-answer'))),
    );
    expect(save().onPressed, isNull, reason: 'no vault chosen yet');
    // Not now needs no vault.
    await tester.tap(find.byKey(const Key('tsm-approval-decision-never')));
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-once')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-passkey-vault-team')));
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single['decision'], 'once');
    expect(service.approvals.single['store'], 'team');

    service.ask(event('a-7', home: 'team'));
    await wait(tester);
    expect(find.byKey(const Key('tsm-approval-passkey-vaults')), findsNothing);
    expect(
      find.textContaining('It goes into team, which holds'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.last.containsKey('store'), isFalse);
  });

  testWidgets('Settings › Integrations: ssh and git switched on and off, the '
      'blocks written and removed', (tester) async {
    await unlocked(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await wait(tester);
    await tester.ensureVisible(find.byKey(const Key('tsm-integration-ssh')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-integration-ssh')));
    await wait(tester);
    final config = File('${home.path}/.ssh/config');
    expect(config.readAsStringSync(), contains('Host *'));
    expect(
      config.readAsStringSync(),
      contains('IdentityAgent /run/demo/tsm/agent.sock'),
    );
    await tester.enterText(
      find.byKey(const Key('tsm-integration-ssh-hosts')),
      '*.example.com',
    );
    expect(
      config.readAsStringSync(),
      isNot(contains('Host *.example.com')),
      reason: 'typing alone writes nothing',
    );
    // Enter applies the field (no Apply button, tsm_ux2).
    expect(find.byKey(const Key('tsm-integration-ssh-apply')), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await wait(tester);
    expect(config.readAsStringSync(), contains('Host *.example.com'));

    await tester.ensureVisible(find.byKey(const Key('tsm-integration-git')));
    await tester.tap(find.byKey(const Key('tsm-integration-git')));
    await wait(tester);
    expect(
      File('${home.path}/.gitconfig').readAsStringSync(),
      contains('helper = tsm'),
    );
    expect(Link('${home.path}/bin/git-credential-tsm').targetSync(), tsm);
    // The demo PATH does not hold the demo bin folder: said.
    expect(
      find.byKey(const Key('tsm-integration-git-problem')),
      findsOneWidget,
    );

    await tester.ensureVisible(find.byKey(const Key('tsm-integration-ssh')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-integration-ssh')));
    await wait(tester);
    expect(config.readAsStringSync(), isEmpty);
  });

  testWidgets('Settings › Integrations: an AWS profile and Docker registries '
      'added and removed, every registry switched, the files written', (
    tester,
  ) async {
    await unlocked(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await wait(tester);
    // On without a profile: said, nothing written.
    await tester.ensureVisible(find.byKey(const Key('tsm-integration-aws')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-integration-aws')));
    await wait(tester);
    expect(find.byKey(const Key('tsm-integration-error')), findsOneWidget);
    final aws = File('${home.path}/.aws/config');
    expect(aws.existsSync(), isFalse);
    await tester.enterText(
      find.byKey(const Key('tsm-integration-aws-name')),
      'ci',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-integration-aws-ref')),
      'team/Cloud/AWS ci',
    );
    await tester.tap(find.byKey(const Key('tsm-integration-aws-add')));
    await wait(tester);
    expect(
      aws.readAsStringSync(),
      contains("credential_process = $tsm aws-credentials 'team/Cloud/AWS ci'"),
    );
    expect(
      find.byKey(const Key('tsm-integration-aws-profile-ci')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-integration-aws-remove-ci')));
    await wait(tester);
    expect(aws.readAsStringSync(), isEmpty);

    await tester.ensureVisible(
      find.byKey(const Key('tsm-integration-docker-name')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tsm-integration-docker-name')),
      'ghcr.io',
    );
    await tester.tap(find.byKey(const Key('tsm-integration-docker-add')));
    await wait(tester);
    final docker = File('${home.path}/.docker/config.json');
    expect(jsonDecode(docker.readAsStringSync()), {
      'credHelpers': {'ghcr.io': 'tsm'},
    });
    expect(Link('${home.path}/bin/docker-credential-tsm').targetSync(), tsm);
    await tester.ensureVisible(
      find.byKey(const Key('tsm-integration-docker-every')),
    );
    await tester.tap(find.byKey(const Key('tsm-integration-docker-every')));
    await wait(tester);
    expect((jsonDecode(docker.readAsStringSync()) as Map)['credsStore'], 'tsm');
    await tester.tap(find.byKey(const Key('tsm-integration-docker-every')));
    await wait(tester);
    expect(jsonDecode(docker.readAsStringSync()), {
      'credHelpers': {'ghcr.io': 'tsm'},
    });
    await tester.ensureVisible(
      find.byKey(const Key('tsm-integration-docker-remove-ghcr.io')),
    );
    await tester.tap(
      find.byKey(const Key('tsm-integration-docker-remove-ghcr.io')),
    );
    await wait(tester);
    expect(jsonDecode(docker.readAsStringSync()), isEmpty);
    expect(
      FileSystemEntity.typeSync(
        '${home.path}/bin/docker-credential-tsm',
        followLinks: false,
      ),
      FileSystemEntityType.notFound,
    );
    expect(find.byKey(const Key('tsm-integration-kubectl')), findsOneWidget);
  });

  testWidgets('at every start an ssh block naming another agent is written '
      'again, and the user is told', (tester) async {
    Directory('${home.path}/.ssh').createSync();
    File('${home.path}/.ssh/config').writeAsStringSync(
      tomSecretsWithBlock('Host build\n  User demo\n', [
        'Host *',
        '  IdentityAgent /run/old/agent.sock',
      ], atTop: true),
    );
    await unlocked(tester);
    await wait(tester, 5);
    final text = File('${home.path}/.ssh/config').readAsStringSync();
    expect(text, contains('IdentityAgent /run/demo/tsm/agent.sock'));
    expect(text, contains('Host build\n  User demo'));
    expect(find.textContaining('Updated the ssh integration'), findsOneWidget);
  });

  testWidgets('Settings › Integrations: a browser found on this machine is '
      'switched on and off, its manifest naming the browser host', (
    tester,
  ) async {
    final hosts = browsers();
    Directory(
      hosts.profileFolder(TomSecretsBrowser.firefox),
    ).createSync(recursive: true);
    await unlocked(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await wait(tester);
    // Only the browser found is offered.
    expect(find.byKey(const Key('tsm-browser-chrome')), findsNothing);
    // A release build (this test is one) never offers to trust the
    // extension's development build, whose key is public.
    expect(
      find.byKey(const Key('tsm-browser-development-extension')),
      findsNothing,
    );
    final firefox = find.byKey(const Key('tsm-browser-firefox'));
    await tester.ensureVisible(firefox);
    await tester.pumpAndSettle();
    await tester.tap(firefox);
    await wait(tester);
    final manifest = File(hosts.manifestPath(TomSecretsBrowser.firefox));
    final written = jsonDecode(manifest.readAsStringSync()) as Map;
    expect(written['path'], browserHost);
    expect(written['allowed_extensions'], [tomSecretsFirefoxExtensionId]);
    await tester.tap(firefox);
    await wait(tester);
    expect(manifest.existsSync(), isFalse);
  });

  testWidgets('at every start a manifest naming another host is written '
      'again, and the user is told', (tester) async {
    final chrome = browsers().profileFolder(TomSecretsBrowser.chrome);
    Directory(chrome).createSync(recursive: true);
    await browsers(
      hostExecutable: '/old/app/tsm/bin/tsm-browser-host',
    ).install(TomSecretsBrowser.chrome);
    await unlocked(tester);
    await wait(tester, 5);
    expect((await browsers().state(TomSecretsBrowser.chrome)).current, isTrue);
    expect(
      find.textContaining('Updated the browser integration of Chrome'),
      findsOneWidget,
    );
  });
}
