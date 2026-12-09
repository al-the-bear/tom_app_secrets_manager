// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The public demo vault as tool/demo_vault.dart writes it: demo data of
// every kind the stores' reviewers try, the repository's token where the
// app reads it, a version above any a device has seen.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import '../tool/demo_vault.dart' as tool;

void main() {
  test(
    'logins, a one-time code, an SSH key, notes, an API token and '
    'attachments; the token the app reads; the version is the time',
    () async {
      final now = DateTime.utc(2026, 12, 9, 12);
      final file = await tool.demoVault('demo-vault-token', now: now);
      final bytes = await file.save();
      expect(await tomSecretsDemoVaultTokenOf(bytes), 'demo-vault-token');
      final opened = await tomSecretsDecodeStored(
        tomSecretsDemoVaultLocator,
        bytes,
        tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
      );
      expect(
        tomSecretsVaultVersionOf(opened),
        now.millisecondsSinceEpoch ~/ 1000,
      );
      final entries = [
        for (final e in opened.body.rootGroup.getAllEntries())
          if (!_inProductGroup(e)) e,
      ];
      String typeOf(KdbxEntry e) =>
          e.getString(TomSecretsEntryFields.type)?.getText() ?? 'login';
      final types = entries.map(typeOf).toSet();
      expect(types, containsAll(['login', 'note', 'api-token', 'ssh-key']));
      expect(
        entries.any((e) => TomSecretsTotp.fromEntry(e) != null),
        isTrue,
        reason: 'a one-time code',
      );
      final ssh = entries.singleWhere((e) => typeOf(e) == 'ssh-key');
      expect(ssh.getBinary(const KdbxKey('id_ed25519')), isNotNull);
      expect(
        entries.any(
          (e) => e.binaryEntries.any((b) => b.key.key.endsWith('.txt')),
        ),
        isTrue,
        reason: 'an attachment',
      );
      for (final e in entries) {
        final text = [
          for (final key in [KdbxKeyCommon.USER_NAME, KdbxKeyCommon.URL])
            e.getString(key)?.getText() ?? '',
        ].join(' ').trim();
        expect(
          text,
          anyOf(isEmpty, contains('example'), contains('demo')),
          reason: 'demo data only: ${e.label}',
        );
      }
    },
  );
}

bool _inProductGroup(KdbxEntry e) {
  for (KdbxGroup? g = e.parent; g != null; g = g.parent) {
    if (g.name.get() == tomSecretsProductGroup) return true;
  }
  return false;
}
