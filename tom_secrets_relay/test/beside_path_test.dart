// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The files beside a vault (protocol.md 6.17): a path
/// `<vault>.beside/<name>` names the vault whose device list it is read and
/// written under; any other path names none. The server's rules over a
/// real store are tom_secrets_service's `tsm_store_test.dart`.
library;

import 'package:test/test.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

void main() {
  test('a path beside a vault names its vault', () {
    expect(
      tomSecretsBesideOwner('team.kdbx.beside/team.kdbx.keys.age'),
      'team.kdbx',
    );
    expect(
      tomSecretsBesideOwner('shared/team.kdbx.beside/inbox/m1/x.age'),
      'shared/team.kdbx',
    );
    expect(
      tomSecretsIsVaultPath('shared/team.kdbx.beside/inbox/m1/x.age'),
      isTrue,
    );
  });

  test('a vault, a bare .beside segment and a folder name none', () {
    expect(tomSecretsBesideOwner('team.kdbx'), isNull);
    expect(
      tomSecretsBesideOwner('team.kdbx.beside'),
      isNull,
      reason: 'the last segment is a file, not the folder',
    );
    expect(tomSecretsBesideOwner('.beside/x'), isNull);
    expect(tomSecretsBesideOwner('a/b/c.kdbx'), isNull);
  });
}
