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
import 'object_storage.dart';
import 'secret_store.dart';
import 'server_keys.dart';
import 'store_service.dart';
import 'tenancy.dart';

/// The commands the owner's command line knows.
const Set<String> tomSecretsOwnerCommands = {
  'owner',
  'clients',
  'realms',
  'invitations',
  'storage',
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
  if (words.first == 'storage') {
    return _objectKeys(words, directory, keysDir, configuration, out, err);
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
    if (res.statusCode == 200 && json is Map) {
      final answer = json.cast<String, Object?>();
      final written = _writeFiles(answer, words);
      final shown = _showInvitations(answer, written);
      if (shown != null) {
        out.write(shown);
        return 0;
      }
    }
    out.writeln(const JsonEncoder.withIndent('  ').convert(json));
    return res.statusCode == 200 ? 0 : 1;
  } on Object catch (e) {
    err.writeln('the server at $url: $e');
    return 1;
  } finally {
    client.close(force: true);
  }
}

/// `storage object-keys [--access-key-id-env VAR] [--secret-env VAR]`:
/// the object storage's access keys, read from the environment (never an
/// argument), sealed into the store's secret store on the server's host.
/// The server reads them at its next start.
Future<int> _objectKeys(
  List<String> words,
  String directory,
  String keysDir,
  TomSecretsRelayServerConfiguration configuration,
  StringSink out,
  StringSink err,
) async {
  if (words.length < 2 || words[1] != 'object-keys') {
    err.writeln(_usage);
    return 64;
  }
  final Map<String, String> f;
  try {
    f = _flags(words, 2);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final idVar = f['access-key-id-env'] ?? 'TSM_OBJECT_ACCESS_KEY_ID';
  final secretVar = f['secret-env'] ?? 'TSM_OBJECT_SECRET_ACCESS_KEY';
  final id = Platform.environment[idVar]?.trim() ?? '';
  final secret = Platform.environment[secretVar]?.trim() ?? '';
  if (id.isEmpty || secret.isEmpty) {
    err.writeln(
      'the environment variables $idVar and $secretVar hold the access key '
      'id and the secret access key',
    );
    return 64;
  }
  final keys = await TomSecretsServerKeys.load(
    keysDir,
    ownerPublicKey: configuration.storeSettings.ownerPublicKey,
  );
  try {
    final secrets = TomSecretsServerSecretStore.of(
      keys,
      File(p.join(directory, 'secrets.json')),
    );
    await secrets.write(tomSecretsObjectAccessKeyHandle, id);
    await secrets.write(tomSecretsObjectSecretKeyHandle, secret);
  } finally {
    keys.dispose();
  }
  out.writeln(
    'object storage: the access keys ($id) are kept in the store\'s secret '
    'store; the server reads them at its next start',
  );
  return 0;
}

Map<String, Object?> _policy(Map<String, String> o) => {
  'maxRealms': int.tryParse(o['maxRealms'] ?? '1') ?? 1,
  'storageKinds': (o['storageKinds'] ?? 'local').split(','),
  if (o['quotaBytes'] != null) 'quotaBytes': int.parse(o['quotaBytes']!),
  if (o['keepVersions'] != null) 'keepVersions': int.parse(o['keepVersions']!),
  if (o['maxVaults'] != null) 'maxVaults': int.parse(o['maxVaults']!),
  if (o['maxBlobBytes'] != null) 'maxBlobBytes': int.parse(o['maxBlobBytes']!),
};

/// The `--name value` and `--flag` options of [words] from [from] on.
Map<String, String> _flags(List<String> words, int from) {
  final flags = <String, String>{};
  for (var i = from; i < words.length; i++) {
    final w = words[i];
    if (!w.startsWith('--')) throw FormatException('unexpected "$w"');
    final name = w.substring(2);
    if (const {'words', 'again', 'file'}.contains(name)) {
      flags[name] = 'true';
    } else if (i + 1 < words.length && !words[i + 1].startsWith('--')) {
      flags[name] = words[++i];
    } else {
      throw FormatException('--$name needs a value');
    }
  }
  return flags;
}

/// `7d`, `7` (days) or `2w` as days.
int _days(String text) {
  final m = RegExp(r'^(\d+)([dw]?)$').firstMatch(text.trim());
  if (m == null) throw FormatException('--expires: <n>d or <n>w, not $text');
  final n = int.parse(m.group(1)!);
  return m.group(2) == 'w' ? n * 7 : n;
}

Map<String, Object?> _request(List<String> w, Map<String, String> o) {
  String at(int i, String what) =>
      w.length > i ? w[i] : throw FormatException('$what is missing');
  final command = '${w.first} ${w.length > 1 ? w[1] : ''}'.trim();
  switch (command) {
    case 'invitations create':
      final f = _flags(w, 2);
      final client =
          f['client'] ?? (throw const FormatException('--client is missing'));
      return {
        'op': 'owner.invite.create',
        'client': client,
        if (f['expires'] != null) 'expiresDays': _days(f['expires']!),
        'code': f['words'] == 'true' ? 'words' : 'digits',
        if (f['first-realm'] != null) 'firstRealm': f['first-realm'],
        if (f['note'] != null) 'note': f['note'],
        if (f['again'] == 'true') 'again': true,
        if (f['via'] != null) 'via': f['via'],
        if (f['relay'] != null) 'relay': f['relay'],
      };
    case 'invitations import':
      final path = at(
        2,
        'the admission request file (<invitation>.tsm-admission)',
      );
      _flags(w, 3);
      return {
        'op': 'owner.admission.import',
        'file': File(path).readAsStringSync(),
      };
    case 'invitations list':
      final f = _flags(w, 2);
      return {
        'op': 'owner.invites',
        if (f['client'] != null) 'client': f['client'],
      };
    case 'invitations revoke':
      return {
        'op': 'owner.invite.revoke',
        'invitation': at(2, 'the invitation id'),
      };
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

/// The answer of an invitation request as the owner reads it, or null for
/// another answer (printed as JSON).
/// The `--out <folder>` of [words] (default the working directory).
String _outFolder(List<String> words) {
  final at = words.indexOf('--out');
  return at >= 0 && at + 1 < words.length ? words[at + 1] : '.';
}

/// Writes the files an answer carries (protocol.md 6.23): the invitation
/// file `<invitation>.tsm-invite` of `invitations create --file`, the
/// admission answer `<invitation>.tsm-admitted` of `invitations import`.
/// Answers the path written, or null.
String? _writeFiles(Map<String, Object?> answer, List<String> words) {
  final folder = _outFolder(words);
  switch (answer['op']) {
    case 'owner.invitation' when words.contains('--file'):
      final file = File(p.join(folder, '${answer['invitation']}.tsm-invite'))
        ..writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert({'format': 'tsm-invite', 'version': 1, 'link': answer['link'], 'serverKey': answer['serverKey'], 'identity': answer['identity']})}\n',
        );
      return file.path;
    case 'owner.admission':
      final file = File(p.join(folder, '${answer['invitation']}.tsm-admitted'))
        ..writeAsStringSync('${answer['file']}');
      return file.path;
  }
  return null;
}

String? _showInvitations(Map<String, Object?> answer, String? written) {
  final out = StringBuffer();
  switch (answer['op']) {
    case 'owner.admission':
      out
        ..writeln(
          'Admitted ${answer['device']} to ${answer['client']} by invitation '
          '${answer['invitation']} (the invitation is used now).',
        )
        ..writeln('The answer file, for the device (tsm invite --import):')
        ..writeln('   $written');
      return out.toString();
    case 'owner.invitation':
      out
        ..writeln(
          'Invitation ${answer['invitation']} (valid until '
          '${answer['expires']})',
        )
        ..writeln()
        ..writeln('1. The link (send it to the client\'s first user):')
        ..writeln('   ${answer['link']}')
        ..writeln()
        ..writeln(
          '2. The verification code, shown only now. Send it by '
          'ANOTHER channel than',
        )
        ..writeln('   the link (a call, a text message, in person):')
        ..writeln('   ${answer['code']}')
        ..writeln()
        ..writeln(
          '3. This server\'s words, which the device shows and the '
          'user compares:',
        )
        ..writeln('   ${answer['words']}')
        ..writeln()
        ..writeln(
          'Redeemed on the device with: tsm invite <link> (the code '
          'is asked for).',
        )
        ..writeln('Five wrong codes burn the invitation.');
      if (written != null) {
        out
          ..writeln()
          ..writeln(
            'The invitation file, for a device that cannot reach this server '
            '(tsm invite --offline):',
          )
          ..writeln('   $written');
      }
      return out.toString();
    case 'owner.invitationList':
      final list = (answer['invitations'] as List? ?? const []).cast<Map>();
      if (list.isEmpty) return 'no invitations\n';
      for (final i in list) {
        final redeemed = i['redeemed'];
        final state = switch (i['state']) {
          'used' when redeemed is Map =>
            'used ${redeemed['at']} by ${redeemed['device']} '
                '(${redeemed['platform']}, key ${redeemed['keyId']}, from '
                '${redeemed['address']}) into realm ${redeemed['realm']}',
          'burnt' => 'burnt ${i['ended']} (${i['endReason']})',
          'expired' => 'expired ${i['ended'] ?? i['expires']}',
          'revoked' => 'revoked ${i['ended']}',
          _ => 'open until ${i['expires']}',
        };
        out.writeln(
          '${i['invitation']}  ${i['client']}  $state'
          '${(i['failures'] as num? ?? 0) > 0 ? '  ${i['failures']} wrong codes' : ''}'
          '${i['note'] == null ? '' : '  "${i['note']}"'}',
        );
      }
      return out.toString();
  }
  return null;
}

const String _usage = '''
tom_secrets_relay owner show
tom_secrets_relay clients create <client> [name=<name>] [maxRealms=<n>]
    [storageKinds=local,github,object] [quotaBytes=<n>] [keepVersions=<n>]
    [adminDevice=<device> adminKey=<approver key JSON file>]
tom_secrets_relay clients list
tom_secrets_relay clients policy <client> [maxRealms=<n>] [storageKinds=...] ...
tom_secrets_relay clients suspend <client> [off]
tom_secrets_relay clients remove <client> [purge]
tom_secrets_relay realms list [<client>]
tom_secrets_relay realms map-path <client> <realm> <directory>
tom_secrets_relay invitations create --client <client> [--expires 7d]
    [--first-realm local|github|object] [--note <text>] [--words] [--again]
    [--via tunnel [--relay tsm:https://<relay>]] [--file [--out <folder>]]
tom_secrets_relay invitations import <invitation>.tsm-admission [--out <folder>]
tom_secrets_relay invitations list [--client <client>]
tom_secrets_relay invitations revoke <invitation>
tom_secrets_relay storage object-keys [--access-key-id-env <VAR>]
    [--secret-env <VAR>]   (default TSM_OBJECT_ACCESS_KEY_ID,
    TSM_OBJECT_SECRET_ACCESS_KEY; read at the server's next start)
(each with [config=<file>] as the server's; owner requests go to the
running server on its configured host and port)''';
