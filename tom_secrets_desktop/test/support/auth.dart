import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Installs Tom Core's catalogue adapter over the package's own
/// authorization file, mounted under the package name, with a policy whose
/// role `*` (nobody signed in) gets [paths] (application paths, e.g.
/// `tom_secrets_desktop.files.useKeyFileButton`) and the package defaults
/// elsewhere, as an application would apply them (ui_authorization.md § 5).
/// The previous adapter is put back after the test.
Future<void> installPolicy(Map<String, String> paths) async {
  final before = TomAuthorization.adapter;
  addTearDown(() => TomAuthorization.adapter = before);
  final catalogue =
      jsonDecode(
            File(
              'lib/resources/tom_secrets_desktop_auth.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final file = jsonEncode({
    'catalogue': catalogue,
    'policy': {
      'roles': {
        '*': {'fallback': 'default', 'paths': paths},
      },
    },
  });
  final auth = await TomCatalogueAuthorization.load(
    'test_auth.json',
    (_) async => file,
  );
  TomAuthorization.adapter = TomCatalogueAuthorizationAdapter(
    auth,
    principal: () => null,
  );
}

/// What a `read` or `disabled` grade puts around an element: an
/// `AbsorbPointer` that absorbs, at or below the element [finder] finds.
Finder absorbedAt(Finder finder) => find.descendant(
  of: finder,
  matching: find.byWidgetPredicate((w) => w is AbsorbPointer && w.absorbing),
  matchRoot: true,
);
