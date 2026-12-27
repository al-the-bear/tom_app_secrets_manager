// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Joining a tsm server by invitation in the desktop app (protocol.md
/// 6.19), against the fake service: "Add a realm › An invitation of a tsm
/// server" checks the server first and shows its words to compare; the
/// code is asked only once they are the same (never taken from the link);
/// the first realm's storage (in a GitHub repository, with its token) goes
/// with the redemption; the emergency sheet is offered afterwards; a wrong
/// code says the tries left, an expired or burnt invitation says so plainly.
/// The redemption against a real server on loopback is the service's
/// `realm_requests_test.dart`. Demo data only.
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

void main() {
  late FakeService service;

  setUp(() async {
    service = FakeService(await demoStores())..inviteCode = '4815 1623';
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

  /// The app unlocked, "Add a realm › An invitation" open, the link typed.
  Future<void> opened(WidgetTester tester) async {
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
            clipboard: _Clipboard(),
            pairingAddresses: () async => [InternetAddress.loopbackIPv4],
            pairingAllowsLoopback: true,
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await type(tester, 'tsm-unlock-passphrase', demoPassword);
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.byKey(const Key('tsm-realm-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-realm-add-invitation')));
    await tester.pumpAndSettle();
    await type(tester, 'tsm-realm-add-link', _link);
    await type(tester, 'tsm-realm-add-name', 'acme');
  }

  /// The server checked and its words taken as the same.
  Future<void> checked(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('tsm-realm-add-check')));
    await wait(tester, 3);
    await tester.tap(find.byKey(const Key('tsm-realm-add-words-same')));
    await tester.pumpAndSettle();
  }

  Future<void> passwordAndGo(WidgetTester tester) async {
    await type(tester, 'tsm-realm-add-password', 'acme-demo-pw');
    await type(tester, 'tsm-realm-add-again', 'acme-demo-pw');
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 8);
  }

  testWidgets('the server\'s words first, the code only once they are the '
      'same; the first realm in GitHub; joined, the emergency sheet offered', (
    tester,
  ) async {
    await opened(tester);
    // No code before the words were compared.
    expect(find.byKey(const Key('tsm-realm-add-code')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-realm-add-check')));
    await wait(tester, 3);
    final check = service.requests.lastWhere((r) => r['op'] == 'invite.server');
    expect(check['link'], '(sealed)');
    expect(find.textContaining('demo words of the server'), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-add-code')), findsNothing);
    // "Not the same": nothing goes on, the user is told to ask the owner.
    await tester.tap(find.byKey(const Key('tsm-realm-add-words-different')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-realm-add-code')), findsNothing);
    expect(find.byKey(const Key('tsm-realm-add-error')), findsOneWidget);
    await checked(tester);
    expect(find.byKey(const Key('tsm-realm-add-code')), findsOneWidget);
    // The code field starts empty: never taken from the link.
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const Key('tsm-realm-add-code')),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      isEmpty,
    );
    await type(tester, 'tsm-realm-add-code', '4815 1623');
    await tester.tap(find.byKey(const Key('tsm-realm-add-storage-github')));
    await tester.pumpAndSettle();
    await type(tester, 'tsm-realm-add-repository', 'acme-demo/vaults');
    await type(tester, 'tsm-realm-add-token', 'github_pat_demo');
    await passwordAndGo(tester);
    final redeem = service.requests.lastWhere(
      (r) => r['op'] == 'invite.redeem',
    );
    expect(redeem['create'], {
      'storage': 'github',
      'repository': 'acme-demo/vaults',
    });
    expect(redeem['token'], '(sealed)');
    expect(redeem['code'], '(sealed)');
    expect(find.byKey(const Key('tsm-realm-add-done')), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-add-sheet')), findsOneWidget);
    expect(service.realms.containsKey('acme'), isTrue);
  });

  testWidgets('a wrong code says the tries left; nothing is added', (
    tester,
  ) async {
    await opened(tester);
    await checked(tester);
    await type(tester, 'tsm-realm-add-code', '1111 2222');
    await passwordAndGo(tester);
    expect(find.text('Wrong code. 4 tries left.'), findsOneWidget);
    expect(service.realms.containsKey('acme'), isFalse);
    // The right one then joins.
    await type(tester, 'tsm-realm-add-code', '4815 1623');
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 8);
    expect(service.realms.containsKey('acme'), isTrue);
  });

  testWidgets('an expired invitation, and one burnt by wrong codes, say so', (
    tester,
  ) async {
    service.inviteEnded = 'expired';
    await opened(tester);
    await checked(tester);
    await type(tester, 'tsm-realm-add-code', '4815 1623');
    await passwordAndGo(tester);
    expect(
      find.textContaining('This invitation can no longer be used: it expired'),
      findsOneWidget,
    );
    service.inviteEnded = 'burnt';
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 8);
    expect(
      find.textContaining('too many wrong codes burnt it'),
      findsOneWidget,
    );
    expect(service.realms.containsKey('acme'), isFalse);
  });
}
