/// The keychain check (macOS): after the suites, no keychain item of the
/// service (its identity key, its own item) of a data directory but the
/// user's own is left in the login keychain. `security dump-keychain` reads
/// attributes only.
///
/// Run by `:keychain`; `:test` leaves it out (tag `keychain`), because it
/// checks what the other suites left.
@Tags(['keychain'])
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  test('no service item of a scratch data directory in the login keychain', () {
    final dump = Process.runSync('/usr/bin/security', ['dump-keychain']);
    expect(dump.exitCode, 0, reason: '${dump.stderr}');
    final left = secretsKeychainLeftovers(
      '${dump.stdout}',
      home: Platform.environment['HOME']!,
    );
    expect(
      left,
      isEmpty,
      reason:
          'a test left these items (delete them with security '
          'delete-generic-password -s $secretsKeychainService -a <account>, '
          'and make the test remove what it made)',
    );
  });
}
