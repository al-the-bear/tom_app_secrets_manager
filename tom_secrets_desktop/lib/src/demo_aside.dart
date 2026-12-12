// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Leaving the demo vault on a desktop ("Leave the demo vault", store
/// publishing): a machine "Try the demo vault" set up has the user's own
/// demo vault as its primary. Leaving it moves the setup aside, so the next
/// start of the service finds no bootstrap and the app shows the First
/// run: the data directory becomes `<data directory>.demo-<date>` (nothing
/// is deleted), a fresh one takes the app's own files back (its
/// preferences and the one-instance port), and the service's keychain
/// items of that setup go: on macOS its items of the data directory
/// (`tomSecretsDeleteDataDirectoryKeychainItems`), elsewhere the device
/// settings container's key, the demo repository's token and the service
/// identity's item in the OS store. The service is stopped first, by the
/// caller.
library;

import 'dart:io';

import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_client/admin.dart'
    show
        tomSecretsDataDirectoryKeychainAccounts,
        tomSecretsDeleteDataDirectoryKeychainItems,
        tomSecretsKeychainFileFor,
        tomSecretsPrepareDataDirectory;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        tomSecretsDefaultHost,
        tomSecretsGitHubTokenExpiryHandle,
        tomSecretsGitHubTokenHandle;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
        tomSecretsIsDemoVault;

/// The app's own files in the data directory: they stay with the app, not
/// with the demo setup.
const List<String> tomSecretsAppOwnFiles = ['app-preferences.json', 'app.port'];

/// Why the demo setup could not be moved aside.
final class TomSecretsDemoAsideException implements Exception {
  /// The failure [message].
  const TomSecretsDemoAsideException(this.message);

  /// What went wrong, for the user.
  final String message;

  @override
  String toString() => message;
}

/// The primary `bootstrap.yaml` in [dataDirectory] names, and its host, or
/// nulls.
({String? primary, String? host}) tomSecretsBootstrapOf(String dataDirectory) {
  final file = File('$dataDirectory${Platform.pathSeparator}bootstrap.yaml');
  if (!file.existsSync()) return (primary: null, host: null);
  String? value(String key) {
    for (final line in file.readAsLinesSync()) {
      final t = line.trim();
      if (!t.startsWith('$key:')) continue;
      var v = t.substring(key.length + 1).trim();
      if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
        v = v.substring(1, v.length - 1);
      }
      return v;
    }
    return null;
  }

  return (primary: value('primary'), host: value('host'));
}

/// Where [dataDirectory]'s demo setup goes on [now]:
/// `<data directory>.demo-<yyyymmdd>`, with `-2`, `-3`… when that is taken.
String tomSecretsDemoAsideFolder(String dataDirectory, DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final base =
      '$dataDirectory.demo-${now.year}${two(now.month)}${two(now.day)}';
  var candidate = base;
  for (
    var i = 2;
    FileSystemEntity.typeSync(candidate) != FileSystemEntityType.notFound;
    i++
  ) {
    candidate = '$base-$i';
  }
  return candidate;
}

/// Moves this machine's demo setup in [dataDirectory] aside (see the
/// library comment) and answers where it went. [keychain] is the OS store
/// the service keeps its items in off macOS (null: none to clean). Throws
/// [TomSecretsDemoAsideException] when the primary is not a demo vault (a
/// real setup is never moved) or the folder cannot be moved. [now],
/// [macOS] and [macKeychainPath] (a keychain file instead of the one
/// `TSM_KEYCHAIN` names, else the login keychain) for tests.
Future<String> tomSecretsSetDemoAside({
  required String dataDirectory,
  TomSecretStore? keychain,
  DateTime Function() now = DateTime.now,
  bool? macOS,
  String? macKeychainPath,
}) async {
  final bootstrap = tomSecretsBootstrapOf(dataDirectory);
  if (!tomSecretsIsDemoVault(bootstrap.primary)) {
    throw const TomSecretsDemoAsideException(
      'This machine\'s primary vault is not a demo vault: nothing was moved.',
    );
  }
  // The keychain items first: the macOS accounts name the folder's path.
  if (macOS ?? Platform.isMacOS) {
    tomSecretsDeleteDataDirectoryKeychainItems(
      dataDirectory,
      keychainPath: macKeychainPath ?? tomSecretsKeychainFileFor(dataDirectory),
    );
  } else if (keychain != null) {
    // Every item removed is named by kind in the set-aside folder's
    // `app.log`, so a keychain item that disappears can be traced here
    // (tsm_do16b).
    final log = File('$dataDirectory${Platform.pathSeparator}app.log');
    final host = bootstrap.host ?? tomSecretsDefaultHost();
    for (final handle in {
      'tsm.device-settings.$host',
      tomSecretsGitHubTokenHandle(
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
      ),
      tomSecretsGitHubTokenExpiryHandle(
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
      ),
      ...tomSecretsDataDirectoryKeychainAccounts(dataDirectory),
    }) {
      try {
        await keychain.delete(handle);
        _logKeychainDelete(log, handle);
      } on Object {
        // Not there: nothing to remove.
      }
    }
  }
  final aside = tomSecretsDemoAsideFolder(dataDirectory, now());
  try {
    await Directory(dataDirectory).rename(aside);
  } on FileSystemException catch (e) {
    throw TomSecretsDemoAsideException(
      'The demo setup could not be moved to $aside: ${e.message}.',
    );
  }
  // A fresh data directory, the user's alone, with the app's own files.
  await Directory(dataDirectory).create(recursive: true);
  try {
    await tomSecretsPrepareDataDirectory(dataDirectory);
  } on Object {
    // The First run prepares it again and says what is wrong.
  }
  for (final name in tomSecretsAppOwnFiles) {
    final file = File('$aside${Platform.pathSeparator}$name');
    if (file.existsSync()) {
      await file.rename('$dataDirectory${Platform.pathSeparator}$name');
    }
  }
  return aside;
}

/// Appends `keychain_delete kind=<kind>` for [handle] to [log], as the
/// service logs its own keychain changes: the kind only, never the handle
/// (it may name a repository).
void _logKeychainDelete(File log, String handle) {
  final parts = handle.split('.');
  final kind = parts.length <= 2 ? parts.first : '${parts[0]}.${parts[1]}';
  log.writeAsStringSync(
    '${DateTime.now().toUtc().toIso8601String()} INFO keychain_delete '
    'kind=$kind via=demo_aside\n',
    mode: FileMode.append,
  );
}
