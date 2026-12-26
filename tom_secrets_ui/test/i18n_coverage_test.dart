// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

import 'support/coverage_carriers.dart';

/// Calls whose literals are developer text (i18n.md § 9), besides the
/// defaults (logs, errors, exceptions, keys, `RegExp`, `Uri`).
const tomSecretsUiNonUserCalls = [
  // The developer message of a refusal; its text reference is what the
  // user reads (session_state.dart, new_vault.dart).
  r'^TomSecrets\w+Refused$',
  // The developer message of an argument error.
  r'^ArgumentError\.value$',
  // Demo data written into the demo vault (demo_vault.dart).
  r'^_addDemoEntry$',
  // A value written into a vault (KDBX).
  r'^PlainValue$',
];

/// Literals left as they are, each with its reason (i18n.md § 9).
const tomSecretsUiAllowedLiterals = [
  // GitHub's API (control_location.dart): HTTP header names, the new
  // control repository's description on GitHub, and the developer message
  // of a refusal GitHub gave without one.
  AllowedLiteral(
    file: 'lib/src/state/control_location.dart',
    text: 'Authorization',
    reason: 'an HTTP header name',
  ),
  AllowedLiteral(
    file: 'lib/src/state/control_location.dart',
    text: 'Accept',
    reason: 'an HTTP header name',
  ),
  AllowedLiteral(
    file: 'lib/src/state/control_location.dart',
    text: 'Tom Secrets Manager: control files of servers',
    reason: "a repository's description on GitHub, as GitHub shows it",
  ),
  AllowedLiteral(
    file: 'lib/src/state/control_location.dart',
    text: 'GitHub refused it',
    reason: "the developer message of a refusal GitHub gave without one",
  ),
  // Each language's name in itself (tsm_i18n12): the same in every
  // language, so a reader finds their own.
  AllowedLiteral(
    file: 'lib/src/language.dart',
    text: 'English',
    reason: "a language's name in that language",
  ),
  AllowedLiteral(
    file: 'lib/src/language.dart',
    text: 'Deutsch',
    reason: "a language's name in that language",
  ),
  AllowedLiteral(
    file: 'lib/src/language.dart',
    text: 'Français',
    reason: "a language's name in that language",
  ),
  AllowedLiteral(
    file: 'lib/src/language.dart',
    text: 'Español',
    reason: "a language's name in that language",
  ),
  // The product's name (a proper name).
  AllowedLiteral(
    file: 'lib/src/app.dart',
    text: 'Tom Secrets Manager',
    reason: "the application's title",
  ),
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'Tom Secrets Manager',
    reason: "the app window's title auto-type never types into",
  ),
  AllowedLiteral(
    file: 'lib/src/state/emergency_sheet.dart',
    text: 'Tom Secrets Manager',
    reason: "the PDF's author",
  ),
  AllowedLiteral(
    file: 'lib/src/state/os_unlock.dart',
    text: 'Tom Secrets Manager',
    reason: "the product named in the OS unlock prompt's reason",
  ),
  // Platform names as the platforms write them (proper names).
  AllowedLiteral(
    file: 'lib/src/screens/pairing_view.dart',
    text: 'Windows',
    reason: 'a platform name',
  ),
  AllowedLiteral(
    file: 'lib/src/screens/pairing_view.dart',
    text: 'Linux',
    reason: 'a platform name',
  ),
  AllowedLiteral(
    file: 'lib/src/screens/pairing_view.dart',
    text: 'Android',
    reason: 'a platform name',
  ),
  AllowedLiteral(
    file: 'lib/src/screens/pairing_view.dart',
    text: 'Fuchsia',
    reason: 'a platform name',
  ),
  // Key names in a shortcut as the platforms write them; the hotkey's settings value.
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'Ctrl',
    reason: 'a key name in a hotkey',
  ),
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'Alt',
    reason: 'a key name in a hotkey',
  ),
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'Shift',
    reason: 'a key name in a hotkey',
  ),
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'Cmd',
    reason: 'a key name in a hotkey',
  ),
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'Space',
    reason: 'a key name in a hotkey',
  ),
  // Font families and font files (names of data).
  AllowedLiteral(
    file: 'lib/src/screens/attachment_viewer.dart',
    text: 'Menlo',
    reason: 'a monospace font family',
  ),
  AllowedLiteral(
    file: 'lib/src/screens/attachment_viewer.dart',
    text: 'Consolas',
    reason: 'a monospace font family',
  ),
  AllowedLiteral(
    file: 'lib/src/screens/attachment_viewer.dart',
    text: 'DejaVu Sans Mono',
    reason: 'a monospace font family',
  ),
  AllowedLiteral(
    file: 'lib/screenshots.dart',
    text: '/System/Library/Fonts/Supplemental/Andale Mono.ttf',
    reason: 'a font file looked for',
  ),
  AllowedLiteral(
    file: 'lib/screenshots.dart',
    text: '/System/Library/Fonts/Supplemental/Courier New.ttf',
    reason: 'a font file looked for',
  ),
  AllowedLiteral(
    file: 'lib/screenshots.dart',
    text: 'Roboto',
    reason: 'the font family the screenshots load',
  ),
  // Format markers looked for in a file's text.
  AllowedLiteral(
    file: 'lib/src/screens/share_dialogs.dart',
    text: '-----BEGIN AGE ENCRYPTED FILE-----',
    reason: "an age file's armour line",
  ),
  AllowedLiteral(
    file: 'lib/src/screens/typed_keys_section.dart',
    text: 'ENCRYPTED PRIVATE KEY',
    reason: 'a PEM label',
  ),
  AllowedLiteral(
    file: 'lib/src/screens/typed_keys_section.dart',
    text: 'PRIVATE KEY BLOCK',
    reason: 'an OpenPGP armour label',
  ),
  AllowedLiteral(
    file: 'lib/src/state/session_state.dart',
    text: 'BEGIN PGP PRIVATE KEY BLOCK',
    reason: 'an OpenPGP armour line',
  ),
  AllowedLiteral(
    file: 'lib/src/state/session_state.dart',
    text: 'BEGIN PGP PUBLIC KEY BLOCK',
    reason: 'an OpenPGP armour line',
  ),
  // KDBX field names written into and read from a vault.
  AllowedLiteral(
    file: 'lib/src/screens/quick_access.dart',
    text: 'Password',
    reason: 'the KDBX field copied',
  ),
  AllowedLiteral(
    file: 'lib/src/state/demo_vault.dart',
    text: 'Password',
    reason: 'the KDBX field kept protected',
  ),
  // Data written into a vault, a share or a file.
  AllowedLiteral(
    file: 'lib/src/state/demo_vault.dart',
    text: 'Code hosting',
    reason: "the demo one-time code's issuer (demo data)",
  ),
  AllowedLiteral(
    file: 'lib/src/screens/import_view.dart',
    text: 'Vault',
    reason: 'the default name of an imported Enpass vault (data)',
  ),
  AllowedLiteral(
    file: 'lib/src/state/import_model.dart',
    text: 'Vault',
    reason: 'the default name of an imported Enpass vault (data)',
  ),
  AllowedLiteral(
    file: 'lib/src/state/session_state.dart',
    text: 'Me',
    reason: 'the member name written into a shared vault when none is set',
  ),
  AllowedLiteral(
    file: 'lib/src/state/session_state.dart',
    text: 'Unnamed',
    reason: 'the sender name written into a share when none is set',
  ),
  AllowedLiteral(
    file: 'lib/src/state/session_state.dart',
    text: 'this device',
    reason: 'who a guided rotation is started by, written into its record',
  ),
  // Developer text: an exception's message, a toString, test tooling's output.
  AllowedLiteral(
    file: 'lib/src/state/passkey_vault.dart',
    text: 'no vault holds a login of {}: choose one of ',
    reason: "an exception's toString",
  ),
  AllowedLiteral(
    file: 'lib/src/state/relay_settings.dart',
    text: '{} is listed already',
    reason: "a StateError's developer message",
  ),
  AllowedLiteral(
    file: 'lib/src/state/auto_type.dart',
    text: 'TomSecretsWindow({}, pid {}, {})',
    reason: 'a toString',
  ),
  AllowedLiteral(
    file: 'lib/layout_check.dart',
    text: '{} px at ',
    reason: "the layout check's report in a failing test",
  ),
  AllowedLiteral(
    file: 'lib/screenshots.dart',
    text: 'screenshots are made with --tags {} ',
    reason: "a test's skip reason",
  ),
];

void main() {
  test('texts and code agree', () {
    expectTextCoverage(
      'tom_secrets_ui',
      carriers: tomSecretsUiTextCarriers,
      nonUserCalls: tomSecretsUiNonUserCalls,
      allowedLiterals: tomSecretsUiAllowedLiterals,
    );
  });
}
