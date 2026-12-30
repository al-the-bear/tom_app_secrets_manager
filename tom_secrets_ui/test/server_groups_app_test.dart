// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Server groups and enrollment in the app (protocol.md 6.27,
/// 6.28) against the fake service: the Pairing screen's Server groups
/// section (a group created with its control location, a token and the
/// bundle shown once, a waiting request approved, a request file admitted,
/// a member removed), a server paired into a group (E1: the group's key
/// file, its vaults, no key file of its own), and the approval watch's
/// "For every member of `<group>`". Demo data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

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
  late TomSecretsHost host;
  late _Clipboard clipboard;
  late TomSecretsPairingPeerKeys giverKeys;
  late TomSecretsPairingPeerKeys receiverKeys;

  setUpAll(() async {
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      approverKey: (await giver.approverKey()).publicKey,
      linkAddress: '10.8.0.7:47731',
    );
    final receiver = TomSecretsTrust.create('web-api-1');
    receiverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await receiver.linkKey()).publicKey,
      approverKey: (await receiver.approverKey()).publicKey,
    );
  });

  setUp(() async {
    final stores = await demoStores();
    stores[1].location = 'github:al-the-bear/demo-vaults/team.kdbx';
    service = FakeService(stores)
      ..pairIdentity = {'device': 'mbp', ...giverKeys.toJson()};
    clipboard = _Clipboard();
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: clipboard,
      pairingAddresses: () async => [InternetAddress.loopbackIPv4],
      pairingAllowsLoopback: true,
      pairingDiscovery: FakePairingDiscovery(),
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

  Future<void> until(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await wait(tester, 1);
    }
    expect(finder, findsWidgets);
  }

  Future<void> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1600);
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

  Future<void> pairingScreen(WidgetTester tester) async {
    await unlocked(tester);
    await tester.tap(find.text('Pairing'));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-pairing')), findsOneWidget);
  }

  Future<void> tapVisible(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    await wait(tester);
  }

  testWidgets('a group created with its control location; a token and the '
      'bundle shown once and copied concealed; a waiting request approved '
      'with its words shown; a request file admitted; a member removed', (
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
    await pairingScreen(tester);
    expect(find.byKey(const Key('tsm-server-groups')), findsOneWidget);
    expect(find.text('No server groups yet.'), findsOneWidget);

    // New server group…: its name, a vault, then its control location.
    await tapVisible(tester, const Key('tsm-group-new'));
    expect(
      tester
          .widget<FilledButton>(
            inner<FilledButton>(find.byKey(const Key('tsm-group-new-go'))),
          )
          .onPressed,
      isNull,
      reason: 'no name yet',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-group-new-name'))),
      'web-api',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-new-vault-team')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-new-go')));
    await until(tester, find.byKey(const Key('tsm-control-location')));
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await until(tester, find.byKey(const Key('tsm-group-web-api')));
    final created = service.requests.lastWhere(
      (r) => r['op'] == 'group.create',
    );
    expect(created['group'], 'web-api');
    expect(created['vaults'], ['team']);
    expect(created['readOnly'], isTrue);
    expect(created['control'], isA<String>());
    expect(find.textContaining('0 member(s) · team'), findsOneWidget);

    // An enrollment token: its life chosen, shown once, copied concealed.
    await tapVisible(tester, const Key('tsm-group-token-web-api'));
    await tester.tap(find.byKey(const Key('tsm-group-token-ttl-1440')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-token-make')));
    await until(tester, find.byKey(const Key('tsm-group-token-text')));
    expect(
      service.requests.lastWhere(
        (r) => r['op'] == 'group.token.create',
      )['ttlMinutes'],
      1440,
    );
    expect(find.textContaining('tsmenroll1.web-api.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-group-secret-copy')));
    await tester.pump();
    expect(clipboard.placed.single, service.enrollTokens.single);
    await tester.tap(find.byKey(const Key('tsm-group-secret-close')));
    await tester.pumpAndSettle();

    // The bundle names the group key file.
    await tapVisible(tester, const Key('tsm-group-bundle-web-api'));
    await until(tester, find.byKey(const Key('tsm-group-bundle-text')));
    expect(find.textContaining('hosts/groups/web-api.tsmx'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-group-secret-close')));
    await tester.pumpAndSettle();

    // A machine asks to join (E3): its words shown, approved.
    service.enrollments.add({
      'id': '6b0f3e1a9c2d4e5f60718293a4b5c6d7',
      'group': 'web-api',
      'device': 'web-api-7f3k',
      'proof': 'token',
      'covered': false,
      'platform': 'linux',
      'received': '2026-12-16T11:00:04Z',
      'via': 'mailbox',
      'words': 'amber basin cedar delta ember fjord grove harbor',
    });
    await tapVisible(tester, const Key('tsm-groups-refresh'));
    expect(find.text('web-api-7f3k asks to join web-api'), findsOneWidget);
    expect(
      find.textContaining('amber basin cedar delta ember fjord grove harbor'),
      findsOneWidget,
    );
    await tapVisible(
      tester,
      const Key('tsm-group-approve-6b0f3e1a9c2d4e5f60718293a4b5c6d7'),
    );
    expect(
      service.requests.lastWhere((r) => r['op'] == 'group.enroll.answer'),
      containsPair('decision', 'approve'),
    );
    expect(find.textContaining('web-api-7f3k is a member'), findsOneWidget);
    expect(find.textContaining('1 member(s)'), findsOneWidget);

    // A request file (E2): pasted and admitted into the group it names.
    await tapVisible(tester, const Key('tsm-group-admit'));
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-group-admit-text'))),
      jsonEncode({
        'format': 'tsm-enrollment-request',
        'version': 1,
        'group': 'web-api',
        'device': 'web-api-9q2m',
      }),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-admit-go')));
    await tester.pumpAndSettle();
    await wait(tester);
    expect(find.textContaining('admitted into web-api'), findsOneWidget);
    expect(find.textContaining('2 member(s)'), findsOneWidget);

    // Text that is no request is refused here, nothing sent.
    final sent = service.requests.length;
    await tapVisible(tester, const Key('tsm-group-admit'));
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-group-admit-text'))),
      'not a request',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-admit-go')));
    await tester.pumpAndSettle();
    expect(find.textContaining('no enrollment request'), findsOneWidget);
    expect(service.requests.length, sent);

    // A member removed: the others stay.
    await tapVisible(tester, const Key('tsm-group-members-web-api'));
    expect(find.byKey(const Key('tsm-group-member-web-api-7f3k')), findsOne);
    await tester.tap(find.byKey(const Key('tsm-group-remove-web-api-7f3k')));
    await tester.pumpAndSettle();
    await wait(tester);
    expect(
      service.requests.lastWhere((r) => r['op'] == 'group.member.remove'),
      containsPair('device', 'web-api-7f3k'),
    );
    expect(find.textContaining('web-api-7f3k is removed'), findsOneWidget);
    expect(find.textContaining('1 member(s)'), findsOneWidget);
  });

  testWidgets('a group whose machines post to a tsm server: its words '
      'compared before Create, sent as store, named on the group\'s line and '
      'in the bundle; each request names the way it came', (tester) async {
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
    await pairingScreen(tester);
    await tapVisible(tester, const Key('tsm-group-new'));
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-group-new-name'))),
      'web-api',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-new-vault-team')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-group-new-store')));
    await tester.pump();
    FilledButton create() => tester.widget<FilledButton>(
      inner<FilledButton>(find.byKey(const Key('tsm-group-new-go'))),
    );
    expect(create().onPressed, isNull, reason: 'no server yet');
    final key = base64.encode(List<int>.generate(64, (i) => i + 7));
    Future<void> type(Key k, String text) async {
      await tester.enterText(inner<TextField>(find.byKey(k)), text);
      await tester.pump();
    }

    await type(const Key('tsm-server-address'), 'tsm.example.org');
    await type(const Key('tsm-server-client'), 'acme');
    await type(const Key('tsm-server-realm'), 'servers');
    await type(const Key('tsm-server-key'), key);
    await tester.ensureVisible(find.byKey(const Key('tsm-server-read')));
    await tester.tap(find.byKey(const Key('tsm-server-read')));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-server-words')), findsOneWidget);
    expect(create().onPressed, isNull, reason: 'the words not compared yet');
    await tester.ensureVisible(find.byKey(const Key('tsm-server-words-same')));
    await tester.tap(find.byKey(const Key('tsm-server-words-same')));
    await tester.pump();
    expect(create().onPressed, isNotNull);
    await tester.ensureVisible(find.byKey(const Key('tsm-group-new-go')));
    await tester.tap(find.byKey(const Key('tsm-group-new-go')));
    await until(tester, find.byKey(const Key('tsm-control-location')));
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await until(tester, find.byKey(const Key('tsm-group-web-api')));
    final created = service.requests.lastWhere(
      (r) => r['op'] == 'group.create',
    );
    expect(created['store'], {
      'server': 'https://tsm.example.org',
      'client': 'acme',
      'realm': 'servers',
      'serverIdentity': key,
    });
    expect(
      find.textContaining('tsm server https://tsm.example.org (acme/servers)'),
      findsOneWidget,
    );

    // The bundle carries it.
    await tapVisible(tester, const Key('tsm-group-bundle-web-api'));
    await until(tester, find.byKey(const Key('tsm-group-bundle-text')));
    expect(
      find.textContaining('"server": "https://tsm.example.org"'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-group-secret-close')));
    await tester.pumpAndSettle();

    // Requests by each way.
    for (final (id, via) in [
      ('a${'0' * 31}', 'store'),
      ('b${'0' * 31}', 'mailbox'),
      ('c${'0' * 31}', 'control'),
      ('d${'0' * 31}', 'file'),
    ]) {
      service.enrollments.add({
        'id': id,
        'group': 'web-api',
        'device': 'web-api-$via',
        'proof': via == 'file' ? 'none' : 'token',
        'covered': false,
        'received': '2026-12-16T11:00:04Z',
        'via': via,
        'words': 'amber basin cedar delta ember fjord grove harbor',
      });
    }
    await tapVisible(tester, const Key('tsm-groups-refresh'));
    for (final (via, text) in [
      ('store', 'through the tsm server'),
      ('mailbox', 'through a relay mailbox'),
      ('control', 'through the control location'),
      ('file', 'without a token · as a request file'),
    ]) {
      expect(
        find.descendant(
          of: find.byKey(
            Key(
              'tsm-group-request-${switch (via) {
                'store' => 'a',
                'mailbox' => 'b',
                'control' => 'c',
                _ => 'd',
              }}${'0' * 31}',
            ),
          ),
          matching: find.textContaining(text),
        ),
        findsOneWidget,
        reason: via,
      );
    }
  });

  testWidgets('Members…: a member\'s own token through the guide, checked '
      'and kept, shown with its reach, and taken out again; Control '
      'location…: the group\'s key file moved, refused while a member\'s '
      'token does not reach the new place', (tester) async {
    service.serverGroups['web-api'] = {
      'group': 'web-api',
      'control': 'github:demo/vaults',
      'vaults': ['team'],
      'members': <String, String>{'web-api-7f3k': 'active'},
    };
    await pairingScreen(tester);
    await until(tester, find.byKey(const Key('tsm-group-web-api')));

    // Its own token: the guide names tsm-<member>; a token that does not
    // reach the group's repository is refused, then one that does is kept.
    await tapVisible(tester, const Key('tsm-group-members-web-api'));
    await tester.tap(
      find.byKey(const Key('tsm-group-member-token-web-api-7f3k')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-server-token')), findsOneWidget);
    expect(find.textContaining('tsm-web-api-7f3k'), findsWidgets);
    expect(find.textContaining('demo/vaults'), findsWidgets);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-server-token-field'))),
      'github_pat_demo_elsewhere',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-token-check')));
    await wait(tester, 3);
    expect(find.byKey(const Key('tsm-server-token-error')), findsOneWidget);
    expect(service.memberTokens, isEmpty);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-server-token-field'))),
      'github_pat_demo_member',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-token-check')));
    await wait(tester, 3);
    await tester.tap(find.byKey(const Key('tsm-server-token-done')));
    await wait(tester, 3);
    expect(service.memberTokens, {'web-api-7f3k': 'github_pat_demo_member'});
    expect(
      service.requests.lastWhere((r) => r['op'] == 'group.member.token.set'),
      allOf(
        containsPair('device', 'web-api-7f3k'),
        containsPair('token', '(sealed)'),
      ),
    );
    expect(find.textContaining('reads with its own token now'), findsOneWidget);
    await tapVisible(tester, const Key('tsm-group-members-web-api'));
    expect(
      find.textContaining('own token reaching demo/vaults until 2027-12-16'),
      findsOneWidget,
    );

    // The key file moves: refused while the member's token does not reach
    // the new repository; the members named.
    await tester.tap(find.byKey(const Key('tsm-group-members-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-group-members-dialog')), findsNothing);
    await tapVisible(tester, const Key('tsm-group-control-web-api'));
    expect(find.byKey(const Key('tsm-control-location')), findsOneWidget);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/web-api-control',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-token'))),
      'github_pat_demo_control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await wait(tester, 3);
    expect(service.groupMoves, isEmpty);
    expect(
      find.textContaining(
        'The own tokens of web-api-7f3k do not reach '
        'demo-owner/web-api-control',
      ),
      findsOneWidget,
    );

    // Its token taken out: the move goes through; the members follow.
    await tapVisible(tester, const Key('tsm-group-members-web-api'));
    await tester.tap(
      find.byKey(const Key('tsm-group-member-clear-token-web-api-7f3k')),
    );
    await tester.pumpAndSettle();
    await wait(tester);
    expect(service.memberTokens, isEmpty);
    expect(find.textContaining("the vaults' tokens again"), findsOneWidget);
    await tapVisible(tester, const Key('tsm-group-control-web-api'));
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/web-api-control',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-token'))),
      'github_pat_demo_control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await wait(tester, 3);
    expect(service.groupMoves.single, containsPair('group', 'web-api'));
    expect(
      service.groupMoves.single['control'],
      'github:demo-owner/web-api-control',
    );
    expect(service.tokenRequests.last, {
      'repository': 'demo-owner/web-api-control',
      'token': 'github_pat_demo_control',
      'control': true,
    });
    expect(find.textContaining('the old one points there'), findsOneWidget);
    expect(find.textContaining('moving: 0 member(s) followed'), findsOneWidget);
  });

  testWidgets('Enrollment policy…: rules typed and checked, the confirm '
      'default by platform, signed and saved, named on the line, removed; a '
      'covered request shows its policy and what its proof showed', (
    tester,
  ) async {
    service.serverGroups['web-api'] = {
      'group': 'web-api',
      'control': 'github:demo/vaults',
      'vaults': ['team'],
      'members': <String, String>{},
    };
    await pairingScreen(tester);
    await until(tester, find.byKey(const Key('tsm-group-web-api')));
    await tapVisible(tester, const Key('tsm-group-policy-web-api'));
    expect(find.byKey(const Key('tsm-group-policy-dialog')), findsOneWidget);
    FilledButton save() => tester.widget<FilledButton>(
      inner<FilledButton>(find.byKey(const Key('tsm-group-policy-save'))),
    );
    expect(save().onPressed, isNull, reason: 'no rule yet');
    Future<void> rules(String text) async {
      await tester.enterText(
        inner<TextField>(find.byKey(const Key('tsm-group-policy-rules'))),
        text,
      );
      await tester.pump();
    }

    await rules('kubernetes:issuer=https://oidc.example');
    expect(find.byKey(const Key('tsm-group-policy-error')), findsOneWidget);
    expect(
      find.textContaining('Line 1: a kubernetes rule must name its namespace'),
      findsOneWidget,
    );
    expect(save().onPressed, isNull);
    await rules(
      'kubernetes:issuer=https://oidc.example,namespace=web,'
      'serviceAccount=web-api',
    );
    expect(find.byKey(const Key('tsm-group-policy-error')), findsNothing);
    SwitchListTile confirm() => tester.widget<SwitchListTile>(
      inner<SwitchListTile>(find.byKey(const Key('tsm-group-policy-confirm'))),
    );
    expect(confirm().value, isFalse, reason: 'Kubernetes: no person');
    await rules('aws:account=123456789012,proof=aws-sts');
    expect(confirm().value, isTrue, reason: 'AWS: a person by default');
    await tester.tap(find.byKey(const Key('tsm-group-policy-autoscaling')));
    await tester.pump();
    expect(confirm().value, isFalse, reason: 'an autoscaling group');
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-group-policy-max'))),
      '20',
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tsm-group-policy-save')));
    await tester.tap(find.byKey(const Key('tsm-group-policy-save')));
    await tester.pumpAndSettle();
    await wait(tester);
    final sent = service.policySets.single!;
    expect(sent['rules'], [
      {
        'platform': 'aws',
        'match': {'account': '123456789012'},
        'proofs': ['aws-sts'],
      },
    ]);
    expect(sent['maxMembers'], 20);
    expect(sent['confirm'], isFalse);
    expect(sent['autoscaling'], isTrue);
    expect(sent['staleAfter'], 24 * 3600);
    expect(
      find.textContaining(
        'joins machines under the policy pol-web-api-0a1b2c3d',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('enrollment policy pol-web-api-0a1b2c3d'),
      findsOneWidget,
    );

    // A covered request: its policy and what its proof showed.
    service.enrollments.add({
      'id': 'e${'0' * 31}',
      'group': 'web-api',
      'device': 'web-api-i-1',
      'proof': 'aws-sts',
      'covered': true,
      'policy': 'pol-web-api-0a1b2c3d',
      'identity': {
        'account': '123456789012',
        'role': 'arn:aws:iam::123456789012:role/web-api',
      },
      'received': '2026-12-16T11:00:04Z',
      'via': 'mailbox',
      'words': 'amber basin cedar delta ember fjord grove harbor',
    });
    await tapVisible(tester, const Key('tsm-groups-refresh'));
    expect(
      find.descendant(
        of: find.byKey(Key('tsm-group-request-e${'0' * 31}')),
        matching: find.textContaining(
          'covered by the policy pol-web-api-0a1b2c3d · it shows '
          'account=123456789012, role=arn:aws:iam::123456789012:role/web-api',
        ),
      ),
      findsOneWidget,
    );

    // Removed.
    await tapVisible(tester, const Key('tsm-group-policy-web-api'));
    await tester.tap(find.byKey(const Key('tsm-group-policy-remove')));
    await tester.pumpAndSettle();
    await wait(tester);
    expect(service.policySets.last, isNull);
    expect(
      find.textContaining('has no enrollment policy any more'),
      findsOneWidget,
    );
  });

  testWidgets('a server paired into a group (E1): the group chosen, its key '
      'file the group\'s, its vaults the group\'s, its read token pasted; '
      'recorded with the group, no key file of its own written', (
    tester,
  ) async {
    service.serverGroups['web-api'] = {
      'group': 'web-api',
      'control': 'github:al-the-bear/tsm-web-api',
      'vaults': ['team'],
      'members': <String, String>{},
    };
    await pairingScreen(tester);
    await tester.tap(find.byKey(const Key('tsm-pair-open')));
    await wait(tester, 5);
    final code = TomSecretsPairingCode.parse(
      tester
          .widget<SelectableText>(
            inner<SelectableText>(find.byKey(const Key('tsm-pair-code'))),
          )
          .data!,
    );
    final addresses = tester
        .widget<Text>(inner<Text>(find.byKey(const Key('tsm-pair-addresses'))))
        .data!;
    final port = int.parse(
      RegExp(r'127\.0\.0\.1:(\d+)').firstMatch(addresses)!.group(1)!,
    );
    late Future<TomSecretsPairingReceived> received;
    await tester.runAsync(() async {
      received = tomSecretsReceivePairingAt(
        '127.0.0.1',
        port,
        code: code,
        device: 'web-api-1',
        server: true,
        keysFor: (_, _) async => receiverKeys,
      );
      unawaited(received.then((_) {}, onError: (_) {}));
    });
    await until(tester, find.byKey(const Key('tsm-pair-group-web-api')));
    await tester.tap(find.byKey(const Key('tsm-pair-group-web-api')));
    await wait(tester);
    // No control location of its own, no vault ticked here.
    expect(find.byKey(const Key('tsm-pair-control')), findsNothing);
    expect(
      tester
          .widget<CheckboxListTile>(
            inner<CheckboxListTile>(
              find.byKey(const Key('tsm-pair-vault-team')),
            ),
          )
          .onChanged,
      isNull,
    );
    expect(
      find.textContaining('tsm-web-api/hosts/groups/web-api.tsmx'),
      findsOneWidget,
    );
    await tester.enterText(
      inner<TextField>(
        find.byKey(const Key('tsm-pair-token-al-the-bear/tsm-web-api')),
      ),
      'github_pat_demo_group_read',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-pair-confirm')));
    // The admin-breach warning (protocol.md 6.11), acknowledged.
    await until(tester, find.byKey(const Key('tsm-admin-risk')));
    await tester.tap(find.byKey(const Key('tsm-admin-risk-accept')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-admin-risk-continue')));
    await until(
      tester,
      find.textContaining('web-api-1 is paired as a member of the server'),
    );
    late TomSecretsPairingReceived got;
    await tester.runAsync(() async => got = await received);
    expect(got.bundle.forServer, isTrue);
    expect(
      got.bundle.hostKeys,
      'github:al-the-bear/tsm-web-api/hosts/groups/web-api.tsmx',
    );
    expect(got.bundle.tokens.single.token, 'github_pat_demo_group_read');
    final record = service.pairRecords.single['record']! as Map;
    expect(record['group'], 'web-api');
    expect(record['serverMode'], isTrue);
    expect(record.containsKey('control'), isFalse);
    expect(service.requests.where((r) => r['op'] == 'host.keys.set'), isEmpty);
  });

  testWidgets('waiting on a server of a group: "For every member of '
      'web-api" sends forGroup with a lasting, pinned answer', (tester) async {
    service.pairedDevices.add(
      TomSecretsDeviceRecord(
        device: 'bomber',
        paired: DateTime.utc(2026),
        serverMode: true,
        group: 'web-api',
      ),
    );
    service.published['bomber'] = [
      {
        'approvalId': 'a-1',
        'approvalCode': 'K7QX2MBR4D',
        'since': '2026-12-04T10:00:00Z',
        'expires': '2100-01-01T00:00:00Z',
        'identity': {
          'kind': 'exe',
          'exe': '/opt/demo/bin/api',
          'exeHash': '3f2a9c1be04d7a55e1c0',
        },
        'refs': ['team/Api/Token'],
      },
    ];
    await unlocked(tester);
    await tester.tap(find.text('Clients'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Waiting on a server'));
    await tester.pumpAndSettle();
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-watch-switch')));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-watch-answer-a-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-watch-group')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-watch-decision-always')));
    await tester.pump();
    expect(find.text('For every member of web-api'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-watch-group')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-watch-send')));
    await wait(tester);
    expect(service.watchAnswers.single, containsPair('forGroup', true));
    expect(service.watchAnswers.single, containsPair('pin', 'hash'));
    expect(service.watchAnswers.single['decision'], 'always');
  });

  testWidgets('"Security profile…" of a group: a development profile with '
      'the master password, the vaults it may not serve named; the group\'s '
      'line names it', (tester) async {
    service.serverGroups['web-api'] = {
      'group': 'web-api',
      'control': 'github:demo/vaults',
      'vaults': ['team'],
      'members': <String, String>{'web-api-7f3k': 'active'},
    };
    await pairingScreen(tester);
    await until(tester, find.byKey(const Key('tsm-group-web-api')));
    await tapVisible(tester, const Key('tsm-group-profile-web-api'));
    expect(find.byKey(const Key('tsm-security-profile')), findsOneWidget);
    expect(find.textContaining('Every member of web-api'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-security-profile-dev-server')));
    await tester.pumpAndSettle();
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-security-profile-password'))),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-security-profile-go')));
    await wait(tester);
    expect(
      find.textContaining('The members of web-api take the profile dev-server'),
      findsOneWidget,
    );
    expect(find.textContaining('may not serve them: team'), findsOneWidget);
    expect(service.serverGroups['web-api']!['profile'], 'dev-server');
    expect(find.textContaining('profile dev-server'), findsWidgets);
  });
}
