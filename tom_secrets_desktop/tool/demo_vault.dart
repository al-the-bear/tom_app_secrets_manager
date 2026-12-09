// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Writes the public demo vault (store publishing, D8) into a clone of
/// `al-the-bear/tom_tsm_demo_vault`: `primary.kdbx`, the file the apps read
/// the repository's token from (each user's own demo vault is written into
/// `demos/` by "Try the demo vault"), of demo data only
/// (logins, a one-time code, an SSH key, a note, an API token, attachments)
/// under the public master password `tom-secrets-demo`, and the
/// repository's GitHub token in `.tom-secrets/demo/github-token`, read from
/// `TSM_DEMO_VAULT_TOKEN` (a fine-grained token for that repository alone,
/// contents read and write). Run by a person to create or reset the demo;
/// commit and push the file as an ordinary commit.
///
///   `TSM_DEMO_VAULT_TOKEN=… dart run tool/demo_vault.dart <clone>`
///
/// The vault's version is the current Unix time: above every version a
/// device has seen of the demo, so a reset is never taken for a rollback.
library;

import 'dart:io';

import 'package:tom_secrets_core/tom_secrets_core.dart';
// The demo's constants from their own file: the package's library imports
// Flutter, which `dart run` cannot load.
// ignore: implementation_imports
import 'package:tom_secrets_ui/src/state/demo_vault.dart'
    show
        tomSecretsDemoVaultPassword,
        tomSecretsFillDemoVault,
        tomSecretsWriteDemoVaultToken;

/// The demo vault with [token] as its repository's token.
Future<KdbxFile> demoVault(String token, {DateTime? now}) async {
  final file = tomSecretsNewVault(
    tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
    'primary',
  );
  final logo = File(
    '../tom_secrets_app/linux/packaging/icons/hicolor/128x128/apps/'
    'de.kyaw.tomSecretsApp.png',
  );
  await tomSecretsFillDemoVault(
    file,
    logo: logo.existsSync() ? logo.readAsBytesSync() : null,
  );
  tomSecretsWriteDemoVaultToken(file, token);
  tomSecretsSetVaultVersion(
    file,
    (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
  );
  return file;
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: demo_vault.dart <clone of tom_tsm_demo_vault>');
    exit(2);
  }
  final token = Platform.environment['TSM_DEMO_VAULT_TOKEN']?.trim() ?? '';
  if (token.isEmpty) {
    stderr.writeln(
      'TSM_DEMO_VAULT_TOKEN names no token: a fine-grained token for '
      'al-the-bear/tom_tsm_demo_vault alone (contents read and write).',
    );
    exit(2);
  }
  final dir = Directory(args.single);
  if (!dir.existsSync()) {
    stderr.writeln('no folder ${dir.path}');
    exit(2);
  }
  final file = await demoVault(token);
  File('${dir.path}/primary.kdbx').writeAsBytesSync(await file.save());
  stdout.writeln('demo vault written: ${dir.path}/primary.kdbx');
}
