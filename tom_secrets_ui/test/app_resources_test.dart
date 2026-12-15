// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The apps' start-up of texts and authorization (tsm_i18n2): the assembled
/// files installed as the provider and the catalogue adapter, everything
/// `full` under the all-full policy (declared or not), and the root that
/// builds the app again in its mount scope when the texts change.
library;

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';
import 'support/scope.dart';

/// An app's assembled files, as `buildkit :tom-resources` writes them.
final Map<String, String> _assets = {
  'assets/resources/demo_app_en.json': jsonEncode({
    'ui': {
      'common': {
        'okButton': {'label': 'OK'},
      },
    },
  }),
  'assets/resources/demo_app_auth.json': jsonEncode({
    'catalogue': {
      'ui': {
        'common': {
          'default': 'full',
          'okButton': {'default': 'full'},
          'deleteButton': {
            'default': 'full',
            'tags': ['destructive'],
          },
        },
      },
    },
    'policy': {
      'roles': {
        '*': {'fallback': 'default'},
      },
    },
  }),
};

Future<String> _read(String path) async => _assets[path]!;

void main() {
  late TomAuthorizationAdapter? before;
  setUp(() => before = TomAuthorization.adapter);
  tearDown(() => TomAuthorization.adapter = before);

  test('the texts and the authorization installed; everything full', () async {
    await tomSecretsInstallAppResources('demo_app', read: _read);
    expect(
      TomTextResourceProvider.getAppResources().getText(
        'ui.common.okButton.label',
      ),
      'OK',
    );
    expect(TomAuthorization.adapter, isA<TomCatalogueAuthorizationAdapter>());
    for (final path in [
      'ui.common.okButton',
      'ui.common.deleteButton',
      'ui.vaults.notDeclaredButton',
    ]) {
      expect(
        TomAuthorization.resolveAuth(path),
        TomAuthState.full,
        reason: path,
      );
    }
  });

  test('a missing file is an error at start, not a silent app', () async {
    await expectLater(
      tomSecretsInstallAppResources('other_app', read: _read),
      throwsA(anything),
    );
  });

  testWidgets('the root builds the app in its scope, again when the texts '
      'change', (tester) async {
    final paths = <String>[];
    await tester.pumpWidget(
      inPackage(
        () => TomSecretsAppResourcesRoot(
          scope: tomSecretsUiScope,
          app: () {
            paths.add(TomScope.buildScopePath(TomScope.current));
            return const SizedBox();
          },
        ),
      ),
    );
    expect(paths, ['ui']);
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(const {}),
    );
    await tester.pump();
    expect(paths, ['ui', 'ui']);
  });
}
