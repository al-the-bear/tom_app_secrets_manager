// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A narrowing policy over the app's assembled authorization catalogue
/// (`assets/resources/tom_secrets_mobile_auth.json`: tom_secrets_ui under
/// `ui`, this package under `mobile`), as the app applies one
/// (ui_authorization.md § 5).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Installs the catalogue adapter with a policy whose role `*` (nobody
/// signed in) gets [paths] (application paths, e.g.
/// `mobile.settings.biometricSwitch`, `ui.gate.unlock.unlockButton`), the
/// catalogue's defaults elsewhere. The previous adapter is put back after
/// the test.
Future<void> installPolicy(Map<String, String> paths) async {
  final before = TomAuthorization.adapter;
  addTearDown(() => TomAuthorization.adapter = before);
  final assembled =
      jsonDecode(
            File(
              'assets/resources/tom_secrets_mobile_auth.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final file = jsonEncode({
    'catalogue': assembled['catalogue'],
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
