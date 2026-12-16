// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A further vault created beside the primary (part-app, the New vault
/// action of the vault browser, the Environments screen and the Import
/// screen; protocol.md 6.4 `vault.create`): what the user chooses, where the
/// vault goes, and what the creation answers.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_secrets_client/admin.dart'
    show tomSecretsIdentityFingerprint, tomSecretsIdentityWords;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import 'text_ref.dart';

/// Where a new vault lives.
enum TomSecretsNewVaultPlace {
  /// Beside the primary: in its GitHub repository, or its folder on the disk
  /// (the default).
  besidePrimary,

  /// In another `github:` repository.
  github,

  /// A file on this machine's disk.
  file,

  /// **[D]** A realm of a tsm server (protocol.md 6.16).
  tsmServer,
}

/// The key file of a new vault.
enum TomSecretsNewKeyFile {
  /// No key file: the master password alone.
  none,

  /// The primary's key file.
  primary,

  /// A new key file.
  generate,
}

/// What the user chooses for a new vault.
final class TomSecretsNewVaultSpec {
  /// A new vault [name] of [kind]; a system vault serves in [environment]
  /// (its file binding `env=<environment>`). It goes [place]: in
  /// [repository] (`owner/name`, or `owner/name@branch`) for
  /// [TomSecretsNewVaultPlace.github], under [folder] (the folder in the
  /// repository, or the absolute folder on the disk). With [outer] it is a
  /// `.kdbx.tsmx` file under [repositoryKey] (a key the repository already
  /// uses, base64; null: a new one) with [cipher]. Its master password is
  /// [password] (null: one generated and kept in the primary only), its key
  /// file [keyFile]. [githubToken] is the token of another repository the
  /// device keychain does not hold. On a tsm server
  /// ([TomSecretsNewVaultPlace.tsmServer]) it goes into [realm] of [client]
  /// at [serverAddress], whose identity key [serverIdentity] the user
  /// compared by its words.
  const TomSecretsNewVaultSpec({
    required this.name,
    this.kind = TomSecretsVaultKind.personal,
    this.environment,
    this.purpose,
    this.place = TomSecretsNewVaultPlace.besidePrimary,
    this.repository,
    this.folder,
    this.outer = false,
    this.repositoryKey,
    this.cipher = TomSecretsOuterCipher.xchacha20Poly1305,
    this.password,
    this.keyFile = TomSecretsNewKeyFile.none,
    this.githubToken,
    this.development,
    this.serverAddress,
    this.client,
    this.realm,
    this.serverIdentity,
  });

  /// The store name.
  final String name;

  /// What the vault is for.
  final TomSecretsVaultKind kind;

  /// The environment a system vault serves in, or null.
  final String? environment;

  /// Free text shown in the app, or null.
  final String? purpose;

  /// Where it lives.
  final TomSecretsNewVaultPlace place;

  /// The `github:` repository of [TomSecretsNewVaultPlace.github].
  final String? repository;

  /// The folder it goes into, or null (the repository's root; for a file,
  /// required).
  final String? folder;

  /// Whether it is outer encrypted (`.kdbx.tsmx`).
  final bool outer;

  /// A repository key the repository already uses (base64), or null.
  final String? repositoryKey;

  /// The outer cipher.
  final TomSecretsOuterCipher cipher;

  /// The master password, or null (generated).
  final String? password;

  /// The key file.
  final TomSecretsNewKeyFile keyFile;

  /// The token of another repository, or null.
  final String? githubToken;

  /// The checks a development vault relaxes, or null (the defaults).
  final Set<TomSecretsDevelopmentRelaxation>? development;

  /// **[D]** The tsm server's address (`https://<host>[:<port>]`, or
  /// `tunnel+https://<relay>/<server>`).
  final String? serverAddress;

  /// **[D]** The client on the tsm server.
  final String? client;

  /// **[D]** The realm of [client].
  final String? realm;

  /// **[D]** The tsm server's identity key (base64), its words compared.
  final String? serverIdentity;

  /// The file binding the vault's metadata carries.
  Map<String, String> get binding =>
      kind == TomSecretsVaultKind.system &&
          (environment?.trim().isNotEmpty ?? false)
      ? {'env': environment!.trim()}
      : const {};
}

/// A store name (protocol.md 3).
final RegExp tomSecretsStoreNamePattern = RegExp(r'^[a-z0-9][a-z0-9_-]*$');

/// A new vault's name or place the user gave that cannot be taken: [text]
/// says why to the user, the message (English) to a developer's log.
final class TomSecretsNewVaultRefused extends ArgumentError {
  /// The refusal [text]; [value], [name] and [message] as
  /// [ArgumentError.value] takes them.
  TomSecretsNewVaultRefused(
    this.text,
    Object? value,
    String name,
    String message,
  ) : super.value(value, name, message);

  /// What the user reads.
  final TomSecretsTextRef text;
}

/// What the user reads about the [ArgumentError] [e] creating a vault
/// raised: the refusal's text ([TomSecretsNewVaultRefused]), else its
/// message (a literal runtime text, e.g. the locator's own refusal).
TomSecretsTextRef tomSecretsNewVaultRefusal(ArgumentError e) =>
    e is TomSecretsNewVaultRefused ? e.text : tomSecretsLiteral('${e.message}');

/// The locator a new vault of [spec] gets, the primary being at
/// [primaryLocation]. Throws [ArgumentError] for a place that cannot be
/// named (no repository, no folder, a primary that is neither a file nor on
/// GitHub, a name that is no store name).
String tomSecretsNewVaultLocation(
  TomSecretsNewVaultSpec spec,
  String primaryLocation,
) {
  if (!tomSecretsStoreNamePattern.hasMatch(spec.name) ||
      spec.name.length > 64) {
    throw TomSecretsNewVaultRefused(
      tomSecretsRef('newVault.create.storeNameMessage'),
      spec.name,
      'name',
      'a store name is lower-case letters, digits, - and _',
    );
  }
  final fileName =
      '${spec.name}.kdbx${spec.outer ? tomSecretsOuterSuffix : ''}';
  String inFolder(String prefix, String? folder) {
    final f = (folder ?? '').trim();
    if (f.isEmpty) return '$prefix$fileName';
    final separator = f.contains(r'\') && !f.contains('/') ? r'\' : '/';
    return f.endsWith(separator)
        ? '$prefix$f$fileName'
        : '$prefix$f$separator$fileName';
  }

  final String location;
  switch (spec.place) {
    case TomSecretsNewVaultPlace.besidePrimary:
      final at = primaryLocation.lastIndexOf(RegExp(r'[/\\]'));
      if (at < 0) {
        throw ArgumentError.value(primaryLocation, 'primaryLocation');
      }
      location = '${primaryLocation.substring(0, at + 1)}$fileName';
    case TomSecretsNewVaultPlace.github:
      final repository = (spec.repository ?? '').trim();
      if (!RegExp(
        r'^[A-Za-z0-9-]+/[A-Za-z0-9._-]+(@[^/\s]+)?$',
      ).hasMatch(repository)) {
        throw TomSecretsNewVaultRefused(
          tomSecretsRef('newVault.create.repositoryNameMessage'),
          repository,
          'repository',
          'a GitHub repository is owner/name',
        );
      }
      final folder = (spec.folder ?? '').trim().replaceAll(
        RegExp(r'^/+|/+$'),
        '',
      );
      location = inFolder('github:$repository/', folder);
    case TomSecretsNewVaultPlace.file:
      final folder = (spec.folder ?? '').trim();
      if (folder.isEmpty) {
        throw TomSecretsNewVaultRefused(
          tomSecretsRef('newVault.create.folderMissingMessage'),
          folder,
          'folder',
          'name the folder',
        );
      }
      location = inFolder('file:', folder);
    case TomSecretsNewVaultPlace.tsmServer:
      final address = tomSecretsServerAddress(spec.serverAddress ?? '');
      final client = (spec.client ?? '').trim();
      final realm = (spec.realm ?? '').trim();
      if (address == null) {
        throw TomSecretsNewVaultRefused(
          tomSecretsRef('newVault.create.serverAddressMessage'),
          spec.serverAddress,
          'serverAddress',
          'a tsm server is https://<host>[:<port>]',
        );
      }
      final id = RegExp(r'^[a-z0-9][a-z0-9-]{2,31}$');
      if (!id.hasMatch(client) || !id.hasMatch(realm)) {
        throw TomSecretsNewVaultRefused(
          tomSecretsRef('newVault.create.realmNameMessage'),
          '$client/$realm',
          'realm',
          'a client and a realm are 3 to 32 of a-z, 0-9 and -',
        );
      }
      final folder = (spec.folder ?? '').trim().replaceAll(
        RegExp(r'^/+|/+$'),
        '',
      );
      location = inFolder('tsm:$address/$client/$realm/', folder);
  }
  // Read back as the service reads it: a location it would refuse is
  // refused here first.
  try {
    TomSecretsVaultLocator.parse(location);
  } on TomSecretsLocatorException catch (e) {
    throw ArgumentError.value(location, 'location', e.message);
  }
  return location;
}

/// What creating a vault did (`vault.create`).
final class TomSecretsVaultCreated {
  /// The result.
  const TomSecretsVaultCreated({
    required this.store,
    required this.location,
    this.keyFile,
    this.repositoryKey,
    this.passwordGenerated = false,
  });

  /// The new vault.
  final String store;

  /// Where it lives.
  final String location;

  /// A new key file made for it (its bytes), for the user's copy; null when
  /// it has none or takes the primary's.
  final Uint8List? keyFile;

  /// A new repository key made for it (base64), for the user's copy; null
  /// when it has no outer encryption or takes a key the repository uses.
  final String? repositoryKey;

  /// Whether its master password was generated (kept in the primary only).
  final bool passwordGenerated;
}

/// **[D]** The backend a vault [locator] names: `file`, `github`, `tsm`,
/// or `git`; null for a text that is no locator.
String? tomSecretsBackendOfLocation(String locator) {
  try {
    return switch (TomSecretsVaultLocator.parse(locator)) {
      TomSecretsFileLocator() => 'file',
      TomSecretsGitHubLocator() => 'github',
      TomSecretsTsmLocator() => 'tsm',
      _ => 'git',
    };
  } on TomSecretsLocatorException {
    return null;
  }
}

/// **[D]** A tsm server's address as the user typed it, normalised
/// (`https://<host>[:<port>]`, `http://` on loopback only, or
/// `tunnel+https://<relay>/<64 hex server>`); null when it names none.
String? tomSecretsServerAddress(String typed) {
  var t = typed.trim();
  while (t.endsWith('/')) {
    t = t.substring(0, t.length - 1);
  }
  if (t.isEmpty) return null;
  if (!t.contains('://')) t = 'https://$t';
  try {
    final probe = TomSecretsTsmLocator.parse('tsm:$t/probe/probe/probe.kdbx');
    return probe.serverAddress;
  } on TomSecretsLocatorException {
    return null;
  }
}

/// **[D]** A tsm server's identity key and the words people compare.
typedef TomSecretsServerIdentity = ({String identity, String words});

/// **[D]** The identity of the tsm server at [address]: [given] (base64,
/// pasted; needed through a tunnel, where it must be the server the address
/// names), else read from the server (`GET /v1/identity`); its words are
/// computed here, never taken from the server. Throws [ArgumentError] (a
/// [TomSecretsNewVaultRefused]) when it cannot be had.
Future<TomSecretsServerIdentity> tomSecretsServerIdentityAt(
  String address, {
  String? given,
  HttpClient Function()? http,
}) async {
  final normal = tomSecretsServerAddress(address);
  if (normal == null) {
    throw TomSecretsNewVaultRefused(
      tomSecretsRef('newVault.create.serverAddressMessage'),
      address,
      'serverAddress',
      'a tsm server is https://<host>[:<port>]',
    );
  }
  final tunnel = normal.startsWith('tunnel+');
  List<int> key;
  final pasted = given?.trim() ?? '';
  if (pasted.isNotEmpty) {
    try {
      key = base64.decode(pasted);
    } on FormatException {
      throw TomSecretsNewVaultRefused(
        tomSecretsRef('newVault.create.serverKeyMessage'),
        pasted,
        'serverIdentity',
        'the server key is base64',
      );
    }
    if (tunnel &&
        tomSecretsIdentityFingerprint(key) != normal.split('/').last) {
      throw TomSecretsNewVaultRefused(
        tomSecretsRef('newVault.create.serverKeyMessage'),
        pasted,
        'serverIdentity',
        'not the server the address names',
      );
    }
  } else if (tunnel) {
    throw TomSecretsNewVaultRefused(
      tomSecretsRef('newVault.create.tunnelKeyMessage'),
      address,
      'serverIdentity',
      'a server through a tunnel needs its key pasted',
    );
  } else {
    final client = (http ?? HttpClient.new)()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse('$normal/v1/identity'));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await utf8.decodeStream(response);
      final json = response.statusCode == 200 ? jsonDecode(text) : null;
      final identity = json is Map ? json['identity'] : null;
      if (identity is! String) throw const FormatException('no identity');
      key = base64.decode(identity);
    } on Object catch (e) {
      throw TomSecretsNewVaultRefused(
        tomSecretsRef(
          'newVault.create.serverUnreachableMessage',
          params: {'address': normal},
        ),
        address,
        'serverAddress',
        'no server identity at $normal: $e',
      );
    } finally {
      client.close(force: true);
    }
  }
  return (identity: base64.encode(key), words: tomSecretsIdentityWords(key));
}
