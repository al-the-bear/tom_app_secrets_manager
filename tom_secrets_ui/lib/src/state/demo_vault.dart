// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The public demo vault (store publishing, D8): the public repository
/// `al-the-bear/tom_tsm_demo_vault`, whose vaults hold demo data only under
/// the public master password `tom-secrets-demo`. Its `primary.kdbx` carries
/// the GitHub token the repository is written with, inside the vault
/// (`.tom-secrets/demo`, entry `github-token`): "Try the demo vault" reads
/// it without a token, opens it with the public password in memory, takes
/// the token, writes a demo vault of the user's own (`demos/demo-<id>.kdbx`,
/// fresh demo entries) and sets the device up with that one as its primary.
/// "Reset the demo vault" puts the demo entries back in it. The token is
/// fine-grained, for that repository alone; anyone with the public password
/// can read it, so nothing but demo data may ever be stored there.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:tom_core_storage/github.dart' show TomGitHubStorage;
import 'package:tom_github_api/tom_github_api.dart' show GitHubApiClient;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import 'text_ref.dart';

/// The demo repository's owner.
const String tomSecretsDemoVaultOwner = 'al-the-bear';

/// The demo repository.
const String tomSecretsDemoVaultRepository = 'tom_tsm_demo_vault';

/// The file carrying the demo repository's token (and demo entries).
const String tomSecretsDemoVaultFile = 'primary.kdbx';

/// The folder of the users' own demo vaults.
const String tomSecretsDemoVaultFolder = 'demos';

/// The demo vault's branch.
const String tomSecretsDemoVaultBranch = 'main';

/// The locator of the file carrying the token.
const String tomSecretsDemoVaultLocator =
    'github:$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository/'
    '$tomSecretsDemoVaultFile';

/// The demo vault's master password: public, written in the repository's
/// README and the stores' review notes.
const String tomSecretsDemoVaultPassword = 'tom-secrets-demo';

/// The group under `.tom-secrets` holding the demo's own entries.
const String tomSecretsDemoVaultGroup = 'demo';

/// The entry of [tomSecretsDemoVaultGroup] whose password is the demo
/// repository's GitHub token.
const String tomSecretsDemoVaultTokenEntry = 'github-token';

/// Whether [locator] names a vault of the demo repository.
bool tomSecretsIsDemoVault(String? locator) =>
    locator?.trim().startsWith(
      'github:$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository/',
    ) ??
    false;

/// A new place for a user's own demo vault: `demos/demo-<8 hex digits>.kdbx`.
String tomSecretsNewDemoVaultLocator({Random? random}) {
  final rng = random ?? Random.secure();
  final id = List.generate(
    4,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return 'github:$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository/'
      '$tomSecretsDemoVaultFolder/demo-$id.kdbx';
}

/// Why the demo vault could not be opened, said to the user.
final class TomSecretsDemoVaultException implements Exception {
  /// The failure [message] (for logs); [text] says it to the user (default:
  /// [message] as it is).
  const TomSecretsDemoVaultException(this.message, [this._text]);

  /// What went wrong, the developer message.
  final String message;

  final TomSecretsTextRef? _text;

  /// What went wrong, for the user.
  TomSecretsTextRef get text => _text ?? tomSecretsLiteral(message);

  @override
  String toString() => message;
}

/// The demo vault's file as GitHub serves it publicly: read without a
/// token from [rawBaseUrl] through [client] (tests).
Future<Uint8List> tomSecretsFetchDemoVault({
  http.Client? client,
  String rawBaseUrl = 'https://raw.githubusercontent.com',
}) async {
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final response = await c.get(
      Uri.parse(
        '$rawBaseUrl/$tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository/'
        '$tomSecretsDemoVaultBranch/$tomSecretsDemoVaultFile',
      ),
    );
    if (response.statusCode != 200) {
      throw TomSecretsDemoVaultException(
        'The demo vault could not be fetched from GitHub '
        '(HTTP ${response.statusCode}). Try again later.',
        tomSecretsRef(
          'demoVault.fetchFailedMessage',
          params: {'status': response.statusCode},
        ),
      );
    }
    return response.bodyBytes;
  } on TomSecretsDemoVaultException {
    rethrow;
  } on Object catch (e) {
    throw TomSecretsDemoVaultException(
      'GitHub cannot be reached to fetch the demo vault: $e',
      tomSecretsRef('demoVault.unreachableMessage', params: {'error': '$e'}),
    );
  } finally {
    if (own) c.close();
  }
}

/// The GitHub token the demo vault [kdbx] carries, opened with the public
/// password. Throws [TomSecretsDemoVaultException] when it does not open
/// or holds no token.
Future<String> tomSecretsDemoVaultTokenOf(Uint8List kdbx) async {
  final KdbxFile file;
  try {
    file = await tomSecretsDecodeStored(
      tomSecretsDemoVaultLocator,
      kdbx,
      tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
    );
  } on Object {
    throw TomSecretsDemoVaultException(
      'The demo vault does not open with its published password: it is '
      'being reset. Try again later.',
      tomSecretsRef('demoVault.doesNotOpenMessage'),
    );
  }
  final product = file.body.rootGroup.groups
      .where((g) => g.name.get() == tomSecretsProductGroup)
      .firstOrNull;
  final demo = product?.groups
      .where((g) => g.name.get() == tomSecretsDemoVaultGroup)
      .firstOrNull;
  final entry = demo?.entries
      .where((e) => e.label == tomSecretsDemoVaultTokenEntry)
      .firstOrNull;
  final token = entry?.getString(KdbxKeyCommon.PASSWORD)?.getText()?.trim();
  if (token == null || token.isEmpty) {
    throw TomSecretsDemoVaultException(
      'The demo vault carries no GitHub token: it is being reset. Try again '
      'later.',
      tomSecretsRef('demoVault.noTokenMessage'),
    );
  }
  return token;
}

/// Adds the demo entry at [path] (groups by `/`) with [fields]: demo data
/// written into the vault.
KdbxEntry _addDemoEntry(
  KdbxFile file,
  String path,
  Map<String, String> fields,
) {
  final parts = path.split('/');
  var group = file.body.rootGroup;
  for (final name in parts.sublist(0, parts.length - 1)) {
    group =
        group.groups.where((g) => g.name.get() == name).firstOrNull ??
        file.createGroup(parent: group, name: name);
  }
  final entry = KdbxEntry.create(file, group)..label = parts.last;
  group.addEntry(entry);
  for (final MapEntry(:key, :value) in fields.entries) {
    entry.setString(
      KdbxKey(key),
      key == 'Password' ? ProtectedValue.fromString(value) : PlainValue(value),
    );
  }
  return entry;
}

/// Puts the demo entries into [file]: a note saying what the demo is,
/// logins on example sites (one with a one-time code), an API token, an
/// SSH key, a note with attachments ([logo], a picture, when given).
/// Demo data only: example addresses, generated passwords.
Future<void> tomSecretsFillDemoVault(
  KdbxFile file, {
  Uint8List? logo,
  Random? random,
}) async {
  final generator = TomSecretsPasswordGenerator(random: random);
  _addDemoEntry(file, 'Read me', {
    'tsm.type': 'note',
    'Notes':
        'This is a demo vault of Tom Secrets Manager in the public '
        'repository $tomSecretsDemoVaultOwner/$tomSecretsDemoVaultRepository. '
        'Its master password is public ($tomSecretsDemoVaultPassword), so '
        'anything stored here can be read by anyone: browse, edit and add '
        'entries, but never store a real secret. "Reset the demo vault" '
        'puts the demo entries back.',
  });
  _addDemoEntry(file, 'Mail', {
    'UserName': 'demo@example.com',
    'Password': generator.generate(),
    'URL': 'https://mail.example.com',
  });
  final code = _addDemoEntry(file, 'Code hosting', {
    'UserName': 'demo-user',
    'Password': generator.generate(),
    'URL': 'https://code.example.org/login',
    'Notes': 'Has a one-time code: the demo secret JBSWY3DPEHPK3PXP.',
  });
  TomSecretsTotp(
    tomSecretsBase32Decode('JBSWY3DPEHPK3PXP')!,
    issuer: 'Code hosting',
    account: 'demo-user',
  ).writeTo(code);
  _addDemoEntry(file, 'Shopping/Online shop', {
    'UserName': 'demo.shopper',
    'Password': generator.generate(),
    'URL': 'https://shop.example.net',
  });
  _addDemoEntry(file, 'Work/Intranet', {
    'UserName': 'demo',
    'Password': generator.generate(),
    'URL': 'https://intranet.example.com',
  });
  _addDemoEntry(file, 'Work/Weather API', {
    'tsm.type': 'api-token',
    'tsm.key': 'weather.api_token',
    'Password': 'demo-${generator.generate()}',
    'Notes': 'A program reads it as tsm get weather.api_token.',
  });
  final ssh = _addDemoEntry(file, 'Work/Deploy key', {
    'Notes': 'A demo SSH key: its public key is on no server.',
  });
  final key = await tomSecretsGenerateSshKey(
    comment: 'demo@tom-secrets',
    random: random,
  );
  tomSecretsWriteSshKey(
    ssh,
    attachmentName: 'id_ed25519',
    privateKey: key.privateKey,
  );
  final wifi = _addDemoEntry(file, 'Home/Wi-Fi', {
    'tsm.type': 'note',
    'Notes': 'Network: demo-home\nPassword: correct-horse-battery-staple',
  });
  wifi.createBinary(
    isProtected: false,
    name: 'router-settings.txt',
    bytes: Uint8List.fromList(
      'Router: demo model 1000\nAdmin page: http://192.0.2.1\n'.codeUnits,
    ),
  );
  if (logo != null) {
    wifi.createBinary(
      isProtected: false,
      name: 'tom-secrets-logo.png',
      bytes: logo,
    );
  }
}

/// Puts the demo entries back into [file]: every group and entry but the
/// product's own (`.tom-secrets`, `tsm.grants`, `tsm.sharing`) removed for
/// good, the recycle bin emptied, then [tomSecretsFillDemoVault]. The
/// removals are recorded as deletions, so a merge with another device's
/// copy takes them.
Future<void> tomSecretsResetDemoVault(KdbxFile file, {Random? random}) async {
  final root = file.body.rootGroup;
  bool product(KdbxGroup g) {
    final name = g.name.get();
    return name == tomSecretsProductGroup ||
        name == 'tsm.grants' ||
        name == 'tsm.sharing';
  }

  for (final g in root.groups.toList()) {
    if (!product(g)) file.deleteGroupPermanently(g);
  }
  for (final e in root.entries.toList()) {
    file.deletePermanently(e);
  }
  await tomSecretsFillDemoVault(file, random: random);
}

/// Writes a new demo vault of the user's own at [locator] (default
/// [tomSecretsNewDemoVaultLocator]) with [token]: fresh demo entries under
/// the public password, one commit by [device]; answers its locator. GitHub
/// at [baseUrl] through [httpClient] (tests). Throws
/// [TomSecretsDemoVaultException] when GitHub refuses or cannot be reached.
Future<String> tomSecretsCreateDemoVault({
  required String token,
  String? locator,
  String device = 'demo',
  http.Client? httpClient,
  String baseUrl = 'https://api.github.com',
}) async {
  final at = locator ?? tomSecretsNewDemoVaultLocator();
  final file = tomSecretsNewVault(
    tomSecretsVaultCredentials(password: tomSecretsDemoVaultPassword),
    'primary',
  );
  // The device's primary: a realm made now has a uid (protocol.md 6.15).
  tomSecretsGiveRealmUid(file);
  await tomSecretsFillDemoVault(file);
  final storage = TomGitHubStorage.withClient(
    GitHubApiClient(
      token: token,
      // The caller's client outlives this write.
      httpClient: httpClient == null ? null : _Unclosed(httpClient),
      baseUrl: baseUrl,
      minMutativeInterval: Duration.zero,
    ),
    committer: tomSecretsDeviceCommitter(device),
  );
  try {
    final unit = await TomSecretsVaultUnit.create(
      locator: at,
      storage: storage,
      file: file,
      device: device,
    );
    await unit.dispose();
  } on Object catch (e) {
    throw TomSecretsDemoVaultException(
      'Your demo vault could not be written to GitHub: $e',
      tomSecretsRef('demoVault.writeFailedMessage', params: {'error': '$e'}),
    );
  } finally {
    storage.close();
  }
  return at;
}

/// Writes [token] as [file]'s demo repository token (`.tom-secrets/demo`,
/// entry `github-token`), replacing one it has: what makes a vault the
/// demo vault's file (`tool/demo_vault.dart` of the desktop package).
void tomSecretsWriteDemoVaultToken(KdbxFile file, String token) {
  final root = file.body.rootGroup;
  final product =
      root.groups
          .where((g) => g.name.get() == tomSecretsProductGroup)
          .firstOrNull ??
      file.createGroup(parent: root, name: tomSecretsProductGroup);
  final demo =
      product.groups
          .where((g) => g.name.get() == tomSecretsDemoVaultGroup)
          .firstOrNull ??
      file.createGroup(parent: product, name: tomSecretsDemoVaultGroup);
  var entry = demo.entries
      .where((e) => e.label == tomSecretsDemoVaultTokenEntry)
      .firstOrNull;
  if (entry == null) {
    entry = KdbxEntry.create(file, demo)..label = tomSecretsDemoVaultTokenEntry;
    demo.addEntry(entry);
  }
  entry
    ..setString(KdbxKeyCommon.PASSWORD, ProtectedValue.fromString(token))
    ..setString(
      KdbxKeyCommon.NOTES,
      PlainValue(
        'The GitHub token of the demo repository (fine-grained, this '
        'repository only): the app reads it to save into the demo.',
      ),
    );
}

/// Fetches the demo vault and answers its GitHub token
/// ([tomSecretsFetchDemoVault], [tomSecretsDemoVaultTokenOf]).
Future<String> tomSecretsDemoVaultToken({
  http.Client? client,
  String rawBaseUrl = 'https://raw.githubusercontent.com',
}) async => tomSecretsDemoVaultTokenOf(
  await tomSecretsFetchDemoVault(client: client, rawBaseUrl: rawBaseUrl),
);

/// [inner] without its close.
final class _Unclosed extends http.BaseClient {
  _Unclosed(this.inner);

  final http.Client inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      inner.send(request);

  @override
  void close() {}
}
