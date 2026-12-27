// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Joining a tsm server by invitation on a phone, and invitation links the
/// OS opened (protocol.md 6.19), against the fake service:
///
/// - the phone's "Add a realm › I have an invitation": the link's QR code
///   scanned, the server's words compared before the code is asked (never
///   taken from the link), no invitation files; the
///   right code joins and offers the emergency sheet, a wrong code says the
///   tries left, an expired invitation says so;
/// - "Make a token on GitHub…" opens GitHub's new-token page for the first
///   realm's repository;
/// - a `tsm-invite:` link handed to the running app opens "Add a realm" at
///   the invitation with the link filled in, also one opened before the
///   unlock.
///
/// The phone's engine against a real server is the mobile app's
/// `mobile_invitation_test.dart`. Demo data only.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

const _link =
    'tsm-invite:https://tsm.example.org/inv1?k=abcdefghijklmnop#demo-secret';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

/// The camera, reading [text].
final class _Scanner implements TomSecretsCodeScanner {
  _Scanner(this.text);
  final String text;

  @override
  Future<String?> scan(BuildContext context, {required String title}) async =>
      text;
}

void main() {
  late FakeService service;
  late TomSecretsInviteLinks links;
  late List<Uri> opened;

  setUp(() async {
    service = FakeService(await demoStores())..inviteCode = '4815 1623';
    links = TomSecretsInviteLinks();
    opened = [];
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await wait(tester, 4);
  }

  Future<void> started(
    WidgetTester tester, {
    bool handheld = false,
    bool unlock = true,
  }) async {
    tester.view.physicalSize = handheld
        ? const Size(1000, 1800)
        : const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(
        'tom_secrets_ui',
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
            pairingAddresses: () async => [InternetAddress.loopbackIPv4],
            pairingAllowsLoopback: true,
            handheld: handheld,
            scanner: handheld ? _Scanner(_link) : null,
            inviteLinks: links,
            openUrl: (url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      ),
    );
    await wait(tester, 1);
    if (!unlock) return;
    await type(tester, 'tsm-unlock-passphrase', demoPassword);
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  /// On the phone: Add a realm › I have an invitation, the QR code scanned,
  /// the server's words taken as the same, the realm named.
  Future<void> phoneInvitation(WidgetTester tester) async {
    await started(tester, handheld: true);
    await tap(tester, 'tsm-realm-add');
    // A phone: pairing and the invitation, no new or existing primary.
    expect(find.byKey(const Key('tsm-realm-add-create')), findsNothing);
    expect(find.text('I have an invitation'), findsOneWidget);
    await tap(tester, 'tsm-realm-add-invitation');
    // Online only: no invitation files.
    expect(find.byKey(const Key('tsm-realm-add-offline')), findsNothing);
    expect(find.byKey(const Key('tsm-realm-add-reach')), findsOneWidget);
    await tap(tester, 'tsm-realm-add-scan-link');
    expect(find.text(_link), findsOneWidget);
    await type(tester, 'tsm-realm-add-name', 'acme');
    expect(find.byKey(const Key('tsm-realm-add-code')), findsNothing);
    await tap(tester, 'tsm-realm-add-check');
    expect(find.textContaining('demo words of the server'), findsOneWidget);
    await tap(tester, 'tsm-realm-add-words-same');
  }

  Future<void> codeAndGo(WidgetTester tester, String code) async {
    await type(tester, 'tsm-realm-add-code', code);
    await type(tester, 'tsm-realm-add-password', 'acme-demo-pw');
    await type(tester, 'tsm-realm-add-again', 'acme-demo-pw');
    await tap(tester, 'tsm-realm-add-go');
    await wait(tester, 4);
  }

  testWidgets('the phone: the QR code scanned, the words first, the right '
      'code joins, the emergency sheet offered', (tester) async {
    await phoneInvitation(tester);
    await codeAndGo(tester, '4815 1623');
    final redeem = service.requests.lastWhere(
      (r) => r['op'] == 'invite.redeem',
    );
    expect(redeem['link'], '(sealed)');
    expect(redeem['code'], '(sealed)');
    expect(redeem.containsKey('address'), isFalse);
    expect(find.byKey(const Key('tsm-realm-add-done')), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-add-sheet')), findsOneWidget);
    expect(service.realms.containsKey('acme'), isTrue);
  });

  testWidgets('the phone: a wrong code says the tries left; an expired '
      'invitation says so', (tester) async {
    await phoneInvitation(tester);
    await codeAndGo(tester, '1111 2222');
    expect(find.text('Wrong code. 4 tries left.'), findsOneWidget);
    expect(service.realms.containsKey('acme'), isFalse);
    service.inviteEnded = 'expired';
    await type(tester, 'tsm-realm-add-code', '4815 1623');
    await tap(tester, 'tsm-realm-add-go');
    expect(
      find.textContaining('This invitation can no longer be used: it expired'),
      findsOneWidget,
    );
    expect(service.realms.containsKey('acme'), isFalse);
  });

  testWidgets('"Make a token on GitHub…" opens the new-token page for the '
      'first realm\'s repository', (tester) async {
    await phoneInvitation(tester);
    await tap(tester, 'tsm-realm-add-storage-github');
    await type(tester, 'tsm-realm-add-repository', 'acme-demo/vaults');
    await tap(tester, 'tsm-realm-add-make-token');
    final url = opened.single;
    expect(url.path, '/settings/personal-access-tokens/new');
    expect(url.queryParameters['target_name'], 'acme-demo');
    expect(url.queryParameters['contents'], 'write');
    expect(url.queryParameters['name'], contains('tsm.example.org'));
  });

  testWidgets('a link handed to the running app opens Add a realm at the '
      'invitation, the link filled in', (tester) async {
    await started(tester);
    expect(links.request('https://example.org'), isFalse);
    expect(links.request(_link), isTrue);
    await wait(tester, 4);
    expect(find.byKey(const Key('tsm-realm-add')), findsWidgets);
    expect(find.byKey(const Key('tsm-realm-add-check')), findsOneWidget);
    expect(find.text(_link), findsOneWidget);
    expect(links.pending, isNull);
  });

  testWidgets('a link opened before the unlock waits for it', (tester) async {
    links.request(_link);
    await started(tester, unlock: false);
    expect(find.byKey(const Key('tsm-realm-add-check')), findsNothing);
    await type(tester, 'tsm-unlock-passphrase', demoPassword);
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    expect(find.byKey(const Key('tsm-realm-add-check')), findsOneWidget);
    expect(find.text(_link), findsOneWidget);
  });
}
