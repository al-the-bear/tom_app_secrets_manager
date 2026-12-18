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
///
/// "Set this machine up again…" (tsm_ux16) moves any setup the same way,
/// to `<data directory>.aside-<date>`, with every keychain item of the
/// setup ([tomSecretsSetMachineAside]).
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_client/admin.dart'
    show
        tomSecretsDataDirectoryKeychainAccounts,
        tomSecretsKeychainFileFor,
        tomSecretsPrepareDataDirectory;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        TomSecretsGitHubLocator,
        TomSecretsVaultLocator,
        tomSecretsDefaultHost,
        tomSecretsDeleteDataDirectoryKeychainItems,
        tomSecretsGitHubTokenExpiryHandle,
        tomSecretsGitHubTokenHandle,
        tomSecretsSlotKeyHandle;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        tomSecretsRef,
        TomSecretsTextRef,
        tomSecretsText,
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
        tomSecretsIsDemoVault;

/// The app's own files in the data directory: they stay with the app, not
/// with the demo setup.
const List<String> tomSecretsAppOwnFiles = ['app-preferences.json', 'app.port'];

/// Why the demo setup could not be moved aside.
final class TomSecretsDemoAsideException implements Exception {
  /// The failure [text], with [message] its rendering under the scope of
  /// the code that threw it (what [toString] shows: the app's screens take
  /// it as text).
  const TomSecretsDemoAsideException(this.text, this.message);

  /// What went wrong, for the user: a `demoAside.*Message`.
  final TomSecretsTextRef text;

  /// [text] rendered when it was thrown.
  final String message;

  @override
  String toString() => message;
}

/// The exception of [ref], rendered by [texts].
TomSecretsDemoAsideException _failure(TomSecretsTextRef ref, TomTexts texts) =>
    TomSecretsDemoAsideException(ref, tomSecretsText(ref, texts));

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
String tomSecretsDemoAsideFolder(String dataDirectory, DateTime now) =>
    _asideFolder(dataDirectory, 'demo', now);

/// Where [dataDirectory]'s setup goes on [now] when the machine is set up
/// again: `<data directory>.aside-<yyyymmdd>`, with `-2`, `-3`… when that
/// is taken.
String tomSecretsMachineAsideFolder(String dataDirectory, DateTime now) =>
    _asideFolder(dataDirectory, 'aside', now);

String _asideFolder(String dataDirectory, String kind, DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final base =
      '$dataDirectory.$kind-${now.year}${two(now.month)}${two(now.day)}';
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
/// `TSM_KEYCHAIN` names, else the login keychain) for tests. Its failures
/// are read by [texts] (default: under the scope current at the call).
Future<String> tomSecretsSetDemoAside({
  required String dataDirectory,
  TomSecretStore? keychain,
  TomTexts? texts,
  DateTime Function() now = DateTime.now,
  bool? macOS,
  String? macKeychainPath,
}) async {
  final read = texts ?? TomTexts();
  final bootstrap = tomSecretsBootstrapOf(dataDirectory);
  if (!tomSecretsIsDemoVault(bootstrap.primary)) {
    throw _failure(tomSecretsRef('demoAside.notDemoMessage'), read);
  }
  return _setAside(
    dataDirectory: dataDirectory,
    folder: tomSecretsDemoAsideFolder(dataDirectory, now()),
    demo: true,
    texts: read,
    keychain: keychain,
    handles: {
      'tsm.device-settings.${bootstrap.host ?? tomSecretsDefaultHost()}',
      tomSecretsGitHubTokenHandle(
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
      ),
      tomSecretsGitHubTokenExpiryHandle(
        tomSecretsDemoVaultOwner,
        tomSecretsDemoVaultRepository,
      ),
    },
    macOS: macOS,
    macKeychainPath: macKeychainPath,
    via: 'demo_aside',
  );
}

/// The keychain handles this machine's setup in [dataDirectory] keeps off
/// macOS, as far as its `bootstrap.yaml` and [relays] name them: the
/// device settings container's key and the slot key of its host, the
/// primary's (or a server's key file's) key file and repository key with
/// their next keys of a rotation, the GitHub token of its repository with
/// its expiry, the GitHub App sign-in, and the instance tokens of the
/// relay servers [relays] (`tsm:<url>`). On macOS every one of them is in
/// the service's one item of the data directory.
Set<String> tomSecretsMachineKeychainHandles(
  String dataDirectory, {
  Iterable<String> relays = const [],
}) {
  final bootstrap = tomSecretsBootstrapOf(dataDirectory);
  final host = bootstrap.host ?? tomSecretsDefaultHost();
  final handles = <String>{
    'tsm.device-settings.$host',
    tomSecretsSlotKeyHandle(host),
    'tsm.github-app.session',
    for (final relay in relays)
      if (relay.startsWith('tsm:')) _relayTokenHandle(relay),
  };
  final hostKeys = _bootstrapValue(dataDirectory, 'host_keys');
  for (final text in [?bootstrap.primary, ?hostKeys]) {
    final TomSecretsVaultLocator locator;
    try {
      locator = TomSecretsVaultLocator.parse(text);
    } on FormatException {
      continue;
    }
    handles
      ..add(locator.keyFileHandle)
      ..add('${locator.keyFileHandle}.next')
      ..add(locator.repositoryKeyHandle)
      ..add('${locator.repositoryKeyHandle}.next');
    if (locator case TomSecretsGitHubLocator(:final owner, :final repository)) {
      handles
        ..add(tomSecretsGitHubTokenHandle(owner, repository))
        ..add(tomSecretsGitHubTokenExpiryHandle(owner, repository));
    }
  }
  return handles;
}

/// "Set this machine up again" (tsm_ux16): this machine's setup in
/// [dataDirectory] moves aside to `<data directory>.aside-<date>` (nothing
/// is deleted), a fresh data directory takes the app's own files back, and
/// the setup's keychain items go ([tomSecretsMachineKeychainHandles] off
/// macOS, with the relay servers [relays]; on macOS the service's items of
/// the data directory), so the next start of the service finds no
/// bootstrap and the app shows the First run. Answers where the setup
/// went. The service is stopped first, by the caller. Unlike
/// [tomSecretsSetDemoAside] it moves any setup, a real one too; a data
/// directory with no setup is refused (nothing to move). Throws
/// [TomSecretsDemoAsideException] when the folder cannot be moved, its
/// text read by [texts] (default: under the scope current at the call).
Future<String> tomSecretsSetMachineAside({
  required String dataDirectory,
  TomSecretStore? keychain,
  TomTexts? texts,
  Iterable<String> relays = const [],
  DateTime Function() now = DateTime.now,
  bool? macOS,
  String? macKeychainPath,
}) async {
  final bootstrap = File(
    '$dataDirectory${Platform.pathSeparator}bootstrap.yaml',
  );
  final read = texts ?? TomTexts();
  if (!bootstrap.existsSync()) {
    throw _failure(tomSecretsRef('demoAside.notSetUpMessage'), read);
  }
  return _setAside(
    dataDirectory: dataDirectory,
    folder: tomSecretsMachineAsideFolder(dataDirectory, now()),
    demo: false,
    texts: read,
    keychain: keychain,
    handles: tomSecretsMachineKeychainHandles(dataDirectory, relays: relays),
    macOS: macOS,
    macKeychainPath: macKeychainPath,
    via: 'machine_aside',
  );
}

/// The service's handle of a relay server's instance token
/// (`tomSecretsRelayTokenHandle` of `tom_secrets_service`, which this
/// package does not link; a test holds the two equal).
String _relayTokenHandle(String relay) =>
    'tsm.relay-token.${base64Url.encode(utf8.encode(relay)).replaceAll('=', '')}';

/// The value of [key] in [dataDirectory]'s `bootstrap.yaml`, or null.
String? _bootstrapValue(String dataDirectory, String key) {
  final file = File('$dataDirectory${Platform.pathSeparator}bootstrap.yaml');
  if (!file.existsSync()) return null;
  for (final line in file.readAsLinesSync()) {
    final t = line.trim();
    if (!t.startsWith('$key:')) continue;
    var v = t.substring(key.length + 1).trim();
    if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
      v = v.substring(1, v.length - 1);
    }
    return v.isEmpty ? null : v;
  }
  return null;
}

/// Moves the setup in [dataDirectory] to [folder] (see
/// [tomSecretsSetMachineAside]): the keychain items [handles] (off macOS,
/// with the data directory's own accounts) first, then the folder, then a
/// fresh data directory with the app's own files. [demo] says which setup
/// an error names (read by [texts]), [via] which in the log.
Future<String> _setAside({
  required String dataDirectory,
  required String folder,
  required bool demo,
  required TomTexts texts,
  required TomSecretStore? keychain,
  required Set<String> handles,
  required bool? macOS,
  required String? macKeychainPath,
  required String via,
}) async {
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
    for (final handle in {
      ...handles,
      ...tomSecretsDataDirectoryKeychainAccounts(dataDirectory),
    }) {
      try {
        await keychain.delete(handle);
        _logKeychainDelete(log, handle, via);
      } on Object {
        // Not there: nothing to remove.
      }
    }
  }
  try {
    await Directory(dataDirectory).rename(folder);
  } on FileSystemException catch (e) {
    throw _failure(
      demo
          ? tomSecretsRef(
              'demoAside.demoMoveFailedMessage',
              params: {'folder': folder, 'error': e.message},
            )
          : tomSecretsRef(
              'demoAside.setupMoveFailedMessage',
              params: {'folder': folder, 'error': e.message},
            ),
      texts,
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
    final file = File('$folder${Platform.pathSeparator}$name');
    if (file.existsSync()) {
      await file.rename('$dataDirectory${Platform.pathSeparator}$name');
    }
  }
  return folder;
}

/// Appends `keychain_delete kind=<kind>` for [handle] to [log], as the
/// service logs its own keychain changes: the kind only, never the handle
/// (it may name a repository).
void _logKeychainDelete(File log, String handle, String via) {
  final parts = handle.split('.');
  final kind = parts.length <= 2 ? parts.first : '${parts[0]}.${parts[1]}';
  log.writeAsStringSync(
    '${DateTime.now().toUtc().toIso8601String()} INFO keychain_delete '
    'kind=$kind via=$via\n',
    mode: FileMode.append,
  );
}
