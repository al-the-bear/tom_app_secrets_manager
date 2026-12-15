// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The package's texts file and its code agree (i18n.md § 7): every id the
/// code names is in `lib/resources/tom_secrets_mobile_en.json`, every entry
/// is used, the names and keys follow § 3, the parameters match, and no
/// user-visible literal is left in `lib/` but the ones § 9 keeps.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

import 'support/coverage.dart';

/// Calls whose string arguments are no user texts (§ 9).
const nonUserCalls = [
  // The phone engine's refusals (`TomSecretsAdminException`): the admin
  // protocol's developer message, as the desktop service's. The screens
  // word a refusal by its kind and reason; a refusal they show as it came
  // carries a text of this package, resolved by the engine (`engine.*`).
  r'^_refuse$',
  // A passkey refusal's developer message (what the native side gets); the
  // user reads its text reference, a `passkeys.refusals` element.
  r'^TomSecretsPasskeyRefusal$',
  // An argument error's developer message (`ArgumentError.value`).
  r'(Error|Exception)\.\w+$',
];

/// The literals that stay literals, by their § 9 reason.
const allowedLiterals = [
  // The product's name: the title the platform shows in its app switcher.
  AllowedLiteral(
    file: 'lib/src/mobile_app.dart',
    text: 'Tom Secrets',
    reason: "the product's name (the app title the platform shows)",
  ),

  // The developer message of a vault too heavy for the phone (its
  // `toString`); the user reads its text reference, `kdfGuard`.
  AllowedLiteral(
    file: 'lib/src/mobile_kdf_guard.dart',
    text: '{} needs {} MiB of memory to open (its Argon2 ',
    reason: "an exception's developer message",
  ),
  AllowedLiteral(
    file: 'lib/src/mobile_kdf_guard.dart',
    text: 'setting), more than this device can spare ({} MiB): ',
    reason: "an exception's developer message",
  ),
  AllowedLiteral(
    file: 'lib/src/mobile_kdf_guard.dart',
    text: 'open it in the desktop app and lower its key derivation memory',
    reason: "an exception's developer message",
  ),
];

void main() {
  test('texts and code agree', () {
    expectTextCoverage(
      'tom_secrets_mobile',
      carriers: carriers,
      nonUserCalls: nonUserCalls,
      allowedLiterals: allowedLiterals,
    );
  });
}
