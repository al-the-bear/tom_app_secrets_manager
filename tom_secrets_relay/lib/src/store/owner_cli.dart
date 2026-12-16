// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The owner's command line on the server's host (protocol.md
/// 6.18): `tom_secrets_relay owner show`, `clients create|list|policy|
/// suspend|remove`, `realms list|map-path`, `invitations`. Each request is
/// signed with the owner key kept in the store's directory and sent to the
/// running server; `owner show` and `health` read the directory itself.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../relay_app.dart';
import 'server_keys.dart';
import 'store_service.dart';
import 'tenancy.dart';

/// The commands the owner's command line knows.
const Set<String> tomSecretsOwnerCommands = {
  'owner',
  'clients',
  'realms',
  'invitations',
};

/// The arguments of [args] the server's configuration reads (`config=`,
/// `port=`, `host=`); the others are the command's.
List<String> tomSecretsConfigurationArgs(List<String> args) => [
  for (final a in args)
    if (a.startsWith('config=') ||
        a.startsWith('port=') ||
        a.startsWith('host='))
      a,
];

/// The store's directory under [configuration].
String tomSecretsStoreDirectoryOf(
  TomSecretsRelayServerConfiguration configuration,
) =>
    configuration.storeSettings.directory ??
    tomSecretsStoreDirectory(configuration.relaySettings);

/// The store line `health` prints: its clients and realms, or null without
/// a store.
String? tomSecretsStoreHealthLine(String directory) {
  final file = File(p.join(directory, 'tenancy.json'));
  if (!file.existsSync()) {
    return Directory(directory).existsSync()
        ? 'store: 0 clients, 0 realms'
        : null;
  }
  final tenancy = TomSecretsTenancy.load(file);
  return 'store: ${tenancy.clients.length} clients, '
      '${tenancy.realms.length} realms';
}

/// Runs the owner command [args] (the command first) with
/// [configuration]; answers the exit code.
Future<int> tomSecretsOwnerCommand(
  List<String> args,
  TomSecretsRelayServerConfiguration configuration, {
  StringSink? out,
  StringSink? err,
  HttpClient Function()? http,
}) async {
  out ??= stdout;
  err ??= stderr;
  final words = [
    for (final a in args)
      if (!a.contains('=')) a,
  ];
  final options = {
    for (final a in args)
      if (a.contains('=') && !tomSecretsConfigurationArgs([a]).contains(a))
        a.substring(0, a.indexOf('=')): a.substring(a.indexOf('=') + 1),
  };
  final directory = tomSecretsStoreDirectoryOf(configuration);
  final keysDir = p.join(directory, 'keys');
  if (words.isEmpty) {
    err.writeln(_usage);
    return 64;
  }
  if (words.first == 'invitations') {
    err.writeln(
      'invitations: not served yet by this version; owner requests for '
      'invitations (protocol.md 6.19) come with the invitation support.',
    );
    return 69;
  }
  if (words.first == 'owner') {
    if (words.length < 2 || words[1] != 'show') {
      err.writeln(_usage);
      return 64;
    }
    final keys = await TomSecretsServerKeys.load(
      keysDir,
      ownerPublicKey: configuration.storeSettings.ownerPublicKey,
    );
    out
      ..writeln(
        'identity  ${keys.identity.fingerprint}\n'
        '          ${keys.identity.words}',
      )
      ..writeln(
        'owner     ${keys.owner.fingerprint}\n'
        '          ${keys.owner.words}'
        '${keys.owner.canSign ? '' : '\n          (public key only: owner.publicKey)'}',
      )
      ..writeln('owner key ${base64.encode(keys.owner.publicKey)}');
    keys.dispose();
    return 0;
  }
  final Map<String, Object?> request;
  try {
    request = _request(words, options);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final owner = await TomSecretsServerKeys.loadOwner(keysDir);
  if (owner == null) {
    err.writeln(
      'no owner key in $keysDir: sign owner requests where the owner key is '
      'kept (owner.publicKey names a key held elsewhere)',
    );
    return 77;
  }
  final identity = await TomSecretsServerKeys.load(keysDir);
  final server = identity.identity.fingerprint;
  final envelope = await TomSecretsStoreService.signOwnerRequest(
    owner,
    server,
    request,
  );
  identity.dispose();
  owner.dispose();
  final url = tomSecretsRelayHealthUrl(
    configuration,
  ).replace(path: '/v1/owner');
  final client = (http ?? HttpClient.new)();
  try {
    final req = await client.postUrl(url);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(envelope));
    final res = await req.close();
    final body = await utf8.decodeStream(res);
    final json = jsonDecode(body);
    out.writeln(const JsonEncoder.withIndent('  ').convert(json));
    return res.statusCode == 200 ? 0 : 1;
  } on Object catch (e) {
    err.writeln('the server at $url: $e');
    return 1;
  } finally {
    client.close(force: true);
  }
}

Map<String, Object?> _policy(Map<String, String> o) => {
  'maxRealms': int.tryParse(o['maxRealms'] ?? '1') ?? 1,
  'storageKinds': (o['storageKinds'] ?? 'local').split(','),
  if (o['quotaBytes'] != null) 'quotaBytes': int.parse(o['quotaBytes']!),
  if (o['keepVersions'] != null) 'keepVersions': int.parse(o['keepVersions']!),
  if (o['maxVaults'] != null) 'maxVaults': int.parse(o['maxVaults']!),
  if (o['maxBlobBytes'] != null) 'maxBlobBytes': int.parse(o['maxBlobBytes']!),
};

Map<String, Object?> _request(List<String> w, Map<String, String> o) {
  String at(int i, String what) =>
      w.length > i ? w[i] : throw FormatException('$what is missing');
  final command = '${w.first} ${w.length > 1 ? w[1] : ''}'.trim();
  switch (command) {
    case 'clients create':
      final admin = o['adminKey'];
      return {
        'op': 'owner.client.create',
        'client': at(2, 'the client id'),
        'name': o['name'] ?? at(2, 'the client id'),
        'policy': _policy(o),
        if (admin != null)
          'admin': {
            'device': o['adminDevice'] ?? 'admin',
            'approverKey': jsonDecode(File(admin).readAsStringSync()),
          },
      };
    case 'clients list':
      return {'op': 'owner.clients'};
    case 'clients policy':
      return {
        'op': 'owner.client.update',
        'client': at(2, 'the client id'),
        if (o['name'] != null) 'name': o['name'],
        'policy': _policy(o),
      };
    case 'clients suspend':
      return {
        'op': 'owner.client.suspend',
        'client': at(2, 'the client id'),
        'suspended': w.length < 4 || w[3] != 'off',
      };
    case 'clients remove':
      return {
        'op': 'owner.client.remove',
        'client': at(2, 'the client id'),
        'purge': w.length > 3 && w[3] == 'purge',
      };
    case 'realms list':
      return {'op': 'owner.realms', if (w.length > 2) 'client': w[2]};
    case 'realms map-path':
      return {
        'op': 'owner.realm.map',
        'client': at(2, 'the client id'),
        'realm': at(3, 'the realm id'),
        'path': p.absolute(at(4, 'the directory')),
      };
  }
  throw FormatException('no command "$command"');
}

const String _usage = '''
tom_secrets_relay owner show
tom_secrets_relay clients create <client> [name=<name>] [maxRealms=<n>]
    [storageKinds=local,github] [quotaBytes=<n>] [keepVersions=<n>]
    [adminDevice=<device> adminKey=<approver key JSON file>]
tom_secrets_relay clients list
tom_secrets_relay clients policy <client> [maxRealms=<n>] [storageKinds=...] ...
tom_secrets_relay clients suspend <client> [off]
tom_secrets_relay clients remove <client> [purge]
tom_secrets_relay realms list [<client>]
tom_secrets_relay realms map-path <client> <realm> <directory>
tom_secrets_relay invitations ...
(each with [config=<file>] as the server's; owner requests go to the
running server on its configured host and port)''';
