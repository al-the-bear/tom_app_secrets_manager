// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The guide to a server's own GitHub token (protocol.md 6.14): what to
/// create (its name, exactly its repositories, Contents read-only for a
/// read-only server), the pasted token checked, the problems worded, a
/// token that writes taken only on "Use it anyway", and what the check
/// found. Demo tokens only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

void main() {
  final calls = <(String, bool)>[];
  TomSecretsServerTokenChosen? chosen;

  Future<void> open(
    WidgetTester tester,
    Future<TomSecretsServerTokenKept> Function(String, bool) keep, {
    bool readOnly = true,
  }) async {
    calls.clear();
    chosen = null;
    tester.view.physicalSize = const Size(1400, 1600);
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
                  chosen = await inPackage(
                    () => showTomSecretsServerTokenDialog(
                      context,
                      host: 'web1',
                      repositories: const [
                        'demo/web-vaults',
                        'demo/web-control',
                      ],
                      readOnly: readOnly,
                      keep: (token, allowWrite) {
                        calls.add((token, allowWrite));
                        return keep(token, allowWrite);
                      },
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

  String text(WidgetTester tester, Key key) =>
      tester.widget<Text>(inner<Text>(find.byKey(key))).data!;

  Future<void> paste(WidgetTester tester, String token) async {
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-server-token-field'))),
      token,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-server-token-check')));
    await tester.pumpAndSettle();
  }

  testWidgets('what to create: its repositories and read-only permissions; '
      'a missing repository named; a read-only token kept', (tester) async {
    var round = 0;
    await open(tester, (token, allowWrite) async {
      if (round++ == 0) {
        throw TomSecretsAdminException(
          'malformed',
          'missing',
          details: {
            'reason': 'token',
            'problem': 'token_missing_repository',
            'repositories': ['demo/web-control'],
          },
        );
      }
      return TomSecretsServerTokenKept(
        repositories: const ['demo/web-vaults', 'demo/web-control'],
        readOnly: true,
        expires: DateTime.utc(2027, 12, 16),
        version: 7,
      );
    });
    expect(find.byKey(const Key('tsm-server-token')), findsOneWidget);
    expect(
      text(tester, const Key('tsm-server-token-repositories')),
      contains('demo/web-vaults, demo/web-control'),
    );
    expect(
      text(tester, const Key('tsm-server-token-permissions')),
      contains('Contents Read-only'),
    );
    expect(find.textContaining('tsm-web1'), findsWidgets);
    await paste(tester, 'github_pat_demo_short');
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('tsm-server-token-error')),
              matching: find.byType(Text),
            ),
          )
          .data,
      contains('does not reach demo/web-control'),
    );
    await paste(tester, 'github_pat_demo_read');
    expect(
      text(tester, const Key('tsm-server-token-reach')),
      allOf(contains('read-only'), contains("server's key file")),
    );
    await tester.tap(find.byKey(const Key('tsm-server-token-done')));
    await tester.pumpAndSettle();
    expect(chosen!.token, 'github_pat_demo_read');
    expect(chosen!.allowWrite, isFalse);
  });

  testWidgets('a token that writes: refused, then taken on "Use it anyway" '
      'with the warning; the repositories beyond named', (tester) async {
    await open(tester, (token, allowWrite) async {
      if (!allowWrite) {
        throw TomSecretsAdminException(
          'malformed',
          'writes',
          details: {'reason': 'token', 'problem': 'token_writes'},
        );
      }
      return const TomSecretsServerTokenKept(
        repositories: ['demo/web-vaults', 'demo/web-control'],
        readOnly: false,
        beyond: ['demo/other'],
      );
    });
    await paste(tester, 'github_pat_demo_write');
    expect(find.byKey(const Key('tsm-server-token-ask-write')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-server-token-anyway')));
    await tester.pumpAndSettle();
    expect(calls.last, ('github_pat_demo_write', true));
    expect(find.byKey(const Key('tsm-server-token-writes')), findsOneWidget);
    expect(
      text(tester, const Key('tsm-server-token-beyond')),
      contains('demo/other'),
    );
    expect(
      text(tester, const Key('tsm-server-token-reach')),
      contains('sent with the pairing'),
    );
  });

  test('the repositories a server token must reach', () {
    expect(
      tomSecretsServerTokenRepositories([
        'github:demo/web-vaults/a.kdbx',
        'file:/srv/x.kdbx',
        'github:demo/web-vaults/b.kdbx',
      ], control: 'github:demo/web-control/servers'),
      ['demo/web-control', 'demo/web-vaults'],
    );
  });
}
