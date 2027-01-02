// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The package's texts file and its code agree (i18n.md § 7): every id the
/// code names is in `lib/resources/tom_secrets_desktop_en.json`, every entry
/// is used, the names and keys follow § 3, the parameters match, and no
/// user-visible literal is left in `lib/` but the ones § 9 keeps.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

import 'support/coverage.dart';

/// Calls whose string arguments are no user texts (§ 9).
const nonUserCalls = [
  // Written into a file (the service's operational log, the autostart entry,
  // the service check's JSON): data, never shown as a text.
  r'\.writeAsStringSync$',
  // D-Bus protocol values: the portal's interface, member and signal names.
  r'^DBusSignalStream$',
  r'\.callMethod$',
];

/// The literals that stay literals, by their § 9 reason.
const allowedLiterals = [
  // Key names of a hotkey or auto-type sequence: protocol values mapped to
  // the platform's key codes, never shown.
  AllowedLiteral(
    file: 'lib/src/auto_type.dart',
    text: 'Space',
    reason: 'a key name of a key sequence, mapped to a key code',
  ),
  AllowedLiteral(
    file: 'lib/src/auto_type.dart',
    text: 'Enter',
    reason: 'a key name of a key sequence, mapped to a key code',
  ),
  AllowedLiteral(
    file: 'lib/src/auto_type.dart',
    text: 'Tab',
    reason: 'a key name of a key sequence, mapped to a key code',
  ),

  // Format markers of other programs' files and output.
  AllowedLiteral(
    file: 'lib/src/other_login_items.dart',
    text: 'Bundle Identifier: ',
    reason: "a field of sfltool's dump output, parsed",
  ),
  AllowedLiteral(
    file: 'lib/src/platform_channels.dart',
    text: '[Desktop Entry]\n',
    reason: 'the group header of an XDG autostart file',
  ),

  // The scheme tsm-invite: registered for a plain install (protocol.md
  // 6.19): an XDG handler entry and the registry's URL protocol class.
  AllowedLiteral(
    file: 'lib/src/invite_links.dart',
    text: '[Desktop Entry]\n',
    reason: 'the group header of an XDG handler entry',
  ),
  AllowedLiteral(
    file: 'lib/src/invite_links.dart',
    text: 'Name=Tom Secrets Manager\n',
    reason: "the product's name in a hidden XDG handler entry",
  ),
  AllowedLiteral(
    file: 'lib/src/invite_links.dart',
    text: 'Exec="{}" %u\n',
    reason: 'the command line of an XDG handler entry',
  ),
  AllowedLiteral(
    file: 'lib/src/invite_links.dart',
    text: 'URL Protocol',
    reason: "the registry value Windows reads a URL protocol's class by",
  ),
  AllowedLiteral(
    file: 'lib/src/invite_links.dart',
    text: 'URL:Tom Secrets Manager invitation',
    reason: "the URL protocol class's name, with the product's name",
  ),
  AllowedLiteral(
    file: 'lib/src/invite_links.dart',
    text: 'URL:Tom Secrets Manager entry',
    reason: "the URL protocol class's name, with the product's name",
  ),

  // Proper names: the platforms' unlock features and the product.
  AllowedLiteral(
    file: 'lib/src/platform_channels.dart',
    text: 'Touch ID',
    reason: "a platform feature's proper name",
  ),
  AllowedLiteral(
    file: 'lib/src/platform_channels.dart',
    text: 'Windows Hello',
    reason: "a platform feature's proper name",
  ),
  AllowedLiteral(
    file: 'lib/src/service_host.dart',
    text: 'Tom Secrets Manager',
    reason:
        "the product's name (the client name the service is told, the "
        'keychain item label)',
  ),
];

void main() {
  test('texts and code agree', () {
    expectTextCoverage(
      'tom_secrets_desktop',
      carriers: carriers,
      nonUserCalls: nonUserCalls,
      allowedLiterals: allowedLiterals,
    );
  });
}
