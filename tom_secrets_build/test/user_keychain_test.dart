// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The keychain check on Windows and Linux (tsm_do16b): the user's own items
/// read by name and date, compared before and after the suites, and the
/// scratch items of tests told apart from them.
library;

import 'package:test/test.dart';
import 'package:tom_secrets_build/src/user_keychain.dart';

void main() {
  group('secretsUserItemsOfTargets', () {
    test('keeps the user\'s own items only, by handle', () {
      expect(
        secretsUserItemsOfTargets({
          'tom-secrets-manager/tsm.repository-key': '1',
          'tom-secrets-manager/tsm.slot-key.legiondary01': '2',
          'tom-secrets-manager.0123456789abcdef/tsm.slot-key.demo-host': '3',
          'tom-secrets-manager-test/tom.availability-probe': '4',
          'git:https://github.com': '5',
        }),
        {'tsm.repository-key': '1', 'tsm.slot-key.legiondary01': '2'},
      );
    });
  });

  group('secretsScratchTargets', () {
    test('names a test\'s or scratch installation\'s items only', () {
      expect(
        secretsScratchTargets([
          'tom-secrets-manager/tsm.repository-key',
          'tom-secrets-manager.0123456789abcdef/tsm.slot-key.demo-host',
          'tom-secrets-manager.0123/too-short',
          'tom-secrets-manager-test/tom.availability-probe',
        ]),
        ['tom-secrets-manager.0123456789abcdef/tsm.slot-key.demo-host'],
      );
    });
  });

  group('secretsParseSecretToolSearch', () {
    test('reads handles and dates, never keeps a secret', () {
      const output = '''
[/org/freedesktop/secrets/collection/login/12]
label = tom-secrets-manager tsm.repository-key
secret = c2VjcmV0
created = 2026-12-10 09:00:00
modified = 2026-12-10 09:00:01
schema = org.freedesktop.Secret.Generic
attribute.handle = tsm.repository-key
attribute.service = tom-secrets-manager
[/org/freedesktop/secrets/collection/login/13]
label = tom-secrets-manager tsm.key-file
secret = b3RoZXI=
created = 2026-12-11 10:00:00
modified = 2026-12-11 10:00:00
attribute.service = tom-secrets-manager
attribute.handle = tsm.key-file
''';
      final items = secretsParseSecretToolSearch(output);
      expect(items, {
        'tsm.repository-key': '2026-12-10 09:00:01',
        'tsm.key-file': '2026-12-11 10:00:00',
      });
      expect(items.toString(), isNot(contains('c2VjcmV0')));
    });

    test('nothing found is no item', () {
      expect(secretsParseSecretToolSearch(''), isEmpty);
    });
  });

  group('secretsKeychainChanges', () {
    test('names removed, rewritten and added items', () {
      expect(
        secretsKeychainChanges(
          {'a': '1', 'b': '1', 'c': '1'},
          {'a': '1', 'b': '2', 'd': '1'},
        ),
        ['rewritten: b', 'removed: c', 'added: d'],
      );
    });

    test('nothing changed is empty', () {
      expect(secretsKeychainChanges({'a': '1'}, {'a': '1'}), isEmpty);
    });
  });
}
