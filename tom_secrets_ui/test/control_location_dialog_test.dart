// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The control-location dialog (protocol.md 6.14): L1–L4 offered with their
/// trade-offs, the recommended one marked and preselected (L2 for several
/// instances of one application, else L1); a vault repository picked, or
/// another one typed, or created on GitHub with a pasted token (private,
/// Actions off), or through the GitHub App sign-in where the App may
/// create repositories on the owner (a hint where it may not); a folder in
/// it; a malformed repository or the place it has now refused. Demo data
/// only.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

/// The App sign-in as the service answers it: installed on `demo-owner`
/// with Administration: write, on `demo-narrow` without.
final class _FakeAppRepositories implements TomSecretsAppRepositories {
  _FakeAppRepositories({this.signedIn = true});

  @override
  final bool signedIn;

  final List<String> created = [];

  @override
  Future<List<TomSecretsAppTarget>> targets() async => const [
    TomSecretsAppTarget(
      owner: 'demo-owner',
      organization: false,
      canCreate: true,
    ),
    TomSecretsAppTarget(
      owner: 'demo-narrow',
      organization: true,
      canCreate: false,
      settingsUrl:
          'https://github.com/organizations/demo-narrow/settings/installations/33',
    ),
  ];

  @override
  Future<String> create({String? owner, required String name}) async {
    created.add('$owner/$name');
    return '$owner/$name';
  }
}

void main() {
  TomSecretsControlChoice? chosen;
  var closed = false;

  Future<void> open(
    WidgetTester tester, {
    List<String> repositories = const ['demo-owner/web-vaults'],
    String? current,
    TomSecretsRepositoryCreator? creator,
    TomSecretsAppRepositories? appRepositories,
  }) async {
    chosen = null;
    closed = false;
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
                  // As a screen's action does: in the package's scope.
                  chosen = await inPackage(
                    () => showTomSecretsControlLocationDialog(
                      context,
                      device: 'web1',
                      repositories: repositories,
                      current: current,
                      creator: creator,
                      appRepositories: appRepositories,
                    ),
                  );
                  closed = true;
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

  String text(WidgetTester tester, Finder finder) =>
      tester.widget<Text>(inner<Text>(finder)).data!;

  testWidgets('L1 recommended and preselected for one server; L2 for several '
      'instances; the vault repository chosen', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('tsm-control-location')), findsOneWidget);
    for (final l in TomSecretsServerLayout.offered) {
      expect(
        find.byKey(Key('tsm-control-layout-${l.wireName}')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const Key('tsm-control-layout-beside_primary')),
      findsNothing,
    );
    expect(
      find.textContaining('L1: one repository per server (recommended)'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-control-several')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('L2: one repository per server type (recommended)'),
      findsOneWidget,
    );
    expect(
      find.textContaining('L1: one repository per server (recommended)'),
      findsNothing,
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-folder'))),
      '/web/',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(chosen!.layout, TomSecretsServerLayout.perType);
    expect(chosen!.control, 'github:demo-owner/web-vaults/web');
    expect(chosen!.token, isNull, reason: 'a vault repository has its token');
  });

  testWidgets('another repository typed, a layout picked; a malformed one and '
      'the place it has now are refused', (tester) async {
    await open(tester, current: 'github:demo-owner/web1-control');
    expect(
      text(tester, find.byKey(const Key('tsm-control-current'))),
      'Now: github:demo-owner/web1-control',
    );
    await tester.tap(
      find.byKey(const Key('tsm-control-layout-separate_control')),
    );
    await tester.tap(find.byKey(const Key('tsm-control-repository')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('tsm-control-repository-another')).last,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'not a repository',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    expect(
      text(tester, find.byKey(const Key('tsm-control-problem'))),
      'Name the repository as owner/name.',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/web1-control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    expect(
      text(tester, find.byKey(const Key('tsm-control-problem'))),
      'That is where its control files are now.',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/servers-control',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-token'))),
      'demo-token',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(chosen!.layout, TomSecretsServerLayout.separateControl);
    expect(chosen!.control, 'github:demo-owner/servers-control');
    expect(chosen!.token, 'demo-token');
    expect(chosen!.repository, 'demo-owner/servers-control');
  });

  testWidgets('a repository created on GitHub: private, a first commit, '
      'Actions off', (tester) async {
    final requests = <String>[];
    final creator = TomSecretsRepositoryCreator(
      client: MockClient((r) async {
        requests.add('${r.method} ${r.url.path} ${r.body}');
        expect(r.headers['Authorization'], 'Bearer demo-admin-token');
        return switch ('${r.method} ${r.url.path}') {
          'GET /user' => http.Response(
            jsonEncode({'login': 'demo-owner'}),
            200,
          ),
          'POST /user/repos' => http.Response(
            jsonEncode({'full_name': 'demo-owner/web1-control'}),
            201,
          ),
          'PUT /repos/demo-owner/web1-control/actions/permissions' =>
            http.Response('', 204),
          _ => http.Response('{"message":"Not Found"}', 404),
        };
      }),
    );
    await open(tester, repositories: const [], creator: creator);
    expect(
      find.byKey(const Key('tsm-control-repository-field')),
      findsOneWidget,
      reason: 'no vault repository: another one is typed',
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/web1-control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-create')));
    await tester.pumpAndSettle();
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-token'))),
      'demo-admin-token',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(requests, hasLength(3));
    final created = jsonDecode(requests[1].split(' ').skip(2).join(' ')) as Map;
    expect(created['private'], isTrue);
    expect(created['auto_init'], isTrue);
    expect(requests[2], contains('{"enabled":false}'));
    expect(chosen!.control, 'github:demo-owner/web1-control');
    expect(chosen!.token, 'demo-admin-token');
  });

  testWidgets('signed in with the App: created through the sign-in where the '
      'App may create repositories, no token asked or kept; elsewhere the '
      'hint says how to give it the permission, and the token is used', (
    tester,
  ) async {
    final app = _FakeAppRepositories();
    await open(tester, repositories: const [], appRepositories: app);
    final field = inner<TextField>(
      find.byKey(const Key('tsm-control-repository-field')),
    );
    await tester.enterText(field, 'demo-narrow/web1-control');
    await tester.tap(find.byKey(const Key('tsm-control-create')));
    await tester.pumpAndSettle();
    // Installed without Administration: write: the hint and the token.
    expect(
      text(tester, find.byKey(const Key('tsm-control-sign-in-hint'))),
      allOf(
        contains('without the permission to create repositories'),
        contains('Administration: Read and write'),
        contains('demo-narrow/settings/installations/33'),
      ),
    );
    expect(find.byKey(const Key('tsm-control-token')), findsOneWidget);

    // Not installed on the owner.
    await tester.enterText(field, 'demo-elsewhere/web1-control');
    await tester.pumpAndSettle();
    expect(
      text(tester, find.byKey(const Key('tsm-control-sign-in-hint'))),
      contains('not installed on demo-elsewhere'),
    );

    // Where it may: created through the sign-in, no token field.
    await tester.enterText(field, 'demo-owner/web1-control');
    await tester.pumpAndSettle();
    expect(
      text(tester, find.byKey(const Key('tsm-control-sign-in-hint'))),
      contains('no token is needed or kept'),
    );
    expect(find.byKey(const Key('tsm-control-token')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(app.created, ['demo-owner/web1-control']);
    expect(chosen!.control, 'github:demo-owner/web1-control');
    expect(chosen!.token, isNull, reason: 'the approvers reach it by the App');
  });

  testWidgets('the sign-in option unticked: the pasted token creates it; not '
      'signed in: no sign-in option', (tester) async {
    final app = _FakeAppRepositories();
    final requests = <String>[];
    final creator = TomSecretsRepositoryCreator(
      client: MockClient((r) async {
        requests.add('${r.method} ${r.url.path}');
        return switch ('${r.method} ${r.url.path}') {
          'GET /user' => http.Response(
            jsonEncode({'login': 'demo-owner'}),
            200,
          ),
          'POST /user/repos' => http.Response(
            jsonEncode({'full_name': 'demo-owner/web1-control'}),
            201,
          ),
          _ => http.Response('', 204),
        };
      }),
    );
    await open(
      tester,
      repositories: const [],
      creator: creator,
      appRepositories: app,
    );
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/web1-control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-control-sign-in')));
    await tester.pumpAndSettle();
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-token'))),
      'demo-admin-token',
    );
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(app.created, isEmpty);
    expect(requests, contains('POST /user/repos'));
    expect(chosen!.token, 'demo-admin-token');

    await open(
      tester,
      repositories: const [],
      appRepositories: _FakeAppRepositories(signedIn: false),
    );
    await tester.tap(find.byKey(const Key('tsm-control-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-control-sign-in')), findsNothing);
    expect(find.byKey(const Key('tsm-control-token')), findsOneWidget);
  });

  testWidgets('GitHub refusing the creation is said, nothing chosen', (
    tester,
  ) async {
    final creator = TomSecretsRepositoryCreator(
      client: MockClient(
        (r) async => r.url.path == '/user'
            ? http.Response(jsonEncode({'login': 'demo-owner'}), 200)
            : http.Response('{"message":"Resource not accessible"}', 403),
      ),
    );
    await open(tester, repositories: const [], creator: creator);
    await tester.enterText(
      inner<TextField>(find.byKey(const Key('tsm-control-repository-field'))),
      'demo-owner/web1-control',
    );
    await tester.tap(find.byKey(const Key('tsm-control-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-control-choose')));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    expect(
      text(tester, find.byKey(const Key('tsm-control-problem'))),
      'GitHub did not create it: 403 Resource not accessible',
    );
  });

  test('the layout recommended and the locators', () {
    expect(
      tomSecretsRecommendedLayout(severalInstances: false),
      TomSecretsServerLayout.perServer,
    );
    expect(
      tomSecretsRecommendedLayout(severalInstances: true),
      TomSecretsServerLayout.perType,
    );
    expect(
      tomSecretsVaultRepositories([
        'github:b/two/x.kdbx',
        'file:/srv/x.kdbx',
        'github:a/one/y.kdbx',
        'github:b/two/z.kdbx',
      ]),
      ['a/one', 'b/two'],
    );
    expect(
      () => tomSecretsControlLocationIn('a/b/c'),
      throwsA(isA<TomSecretsLocatorException>()),
    );
  });
}
