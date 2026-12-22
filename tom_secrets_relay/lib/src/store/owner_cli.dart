// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The owner's command line on the server's host (protocol.md
/// 6.18, 6.26): `tom_secrets_relay owner show|keygen|keys set|proposals|
/// sign|propose`, `clients create|list|policy|suspend|remove`, `realms
/// list|map-path`, `invitations`, `keys wrap`. Each request is signed with
/// the owner key kept in the store's directory or a signer's own
/// (`key=<file>`) and sent to the running server (or `server=<url>`); with
/// several owner keys a change waits as a proposal for the others'
/// signatures (`owner sign`). `owner show` and `health` read the directory
/// itself.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart'
    show TomAddressBlocks, TomDataSourceInfo, TomSqlAddressBlockStore;
import 'package:tom_github_api/tom_github_api.dart' show GitHubApiClient;
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import '../relay_app.dart';
import '../config.dart' show TomSecretsRelayConfigException;
import 'github_realms.dart';
import 'key_wrap.dart';
import 'object_storage.dart';
import 'secret_store.dart';
import 'store_database.dart';
import 'server_keys.dart';
import 'backup_targets.dart';
import 'store_backup.dart';
import 'store_service.dart';

/// The commands the owner's command line knows.
const Set<String> tomSecretsOwnerCommands = {
  'owner',
  'clients',
  'realms',
  'invitations',
  'storage',
  'keys',
  'audit',
  'blocks',
  'backup',
  'backups',
  'restore',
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
Future<String?> tomSecretsStoreHealthLine(
  String directory, {
  Map<String, dynamic> database = const {},
  String? backupDirectory,
}) async {
  if (!Directory(directory).existsSync()) return null;
  final counts = await TomSecretsStoreDatabase.counts(database, directory);
  final last = tomSecretsLastBackup(
    backupDirectory ?? p.join(p.dirname(directory), 'backups'),
  );
  return 'store: ${counts?.clients ?? 0} clients, '
      '${counts?.realms ?? 0} realms, last backup '
      '${last == null ? 'none' : '${tomSecretsBackupTime(last.created)} ${last.file}'}';
}

/// **[D]** The backup folder of the store under [configuration]
/// (`store.backupDirectory`, else `backups` beside the store's folder).
String tomSecretsStoreBackupDirectoryOf(
  TomSecretsRelayServerConfiguration configuration,
) =>
    configuration.storeSettings.backupDirectory ??
    p.join(p.dirname(tomSecretsStoreDirectoryOf(configuration)), 'backups');

/// The options of every owner command that are not the request's:
/// `key=` (the owner key file to sign with), `server=` (another server's
/// address).
const Set<String> tomSecretsOwnerGlobalOptions = {'key', 'server'};

/// Runs the owner command [args] (the command first) with
/// [configuration]; answers the exit code.
///
/// Requests are signed with the owner key kept in the store's directory,
/// or the owner key file `key=<file>` names (a signer's own key, K3); they
/// go to the running server on its configured host and port, or to
/// `server=<url>`. The server's environment ([environment], default the
/// process's) gives the cloud identity a wrapped key needs (K4).
Future<int> tomSecretsOwnerCommand(
  List<String> args,
  TomSecretsRelayServerConfiguration configuration, {
  StringSink? out,
  StringSink? err,
  HttpClient Function()? http,
  Map<String, String>? environment,
}) async {
  out ??= stdout;
  err ??= stderr;
  final env = environment ?? Platform.environment;
  final words = [
    for (final a in args)
      if (!a.contains('=') || a.startsWith('--')) a,
  ];
  final options = {
    for (final a in args)
      if (a.contains('=') &&
          !a.startsWith('--') &&
          !tomSecretsConfigurationArgs([a]).contains(a))
        a.substring(0, a.indexOf('=')): a.substring(a.indexOf('=') + 1),
  };
  final directory = tomSecretsStoreDirectoryOf(configuration);
  final keysDir = configuration.storeSettings.keysDirectoryOf(directory);
  if (words.isEmpty) {
    err.writeln(_usage);
    return 64;
  }
  final kms = configuration.storeSettings.kms;
  TomSecretsKeyWrapper? wrapper() =>
      kms == null ? null : TomSecretsKeyWrapper.of(kms, env);
  final cli = _OwnerCli(
    configuration: configuration,
    keysDir: keysDir,
    options: options,
    words: words,
    out: out,
    err: err,
    http: http ?? HttpClient.new,
    wrapper: wrapper,
  );
  try {
    switch (words) {
      case ['owner', 'show']:
        return await cli.show();
      case ['owner', 'keygen', final file]:
        return await cli.keygen(file);
      case ['owner', 'export', final file]:
        return await cli.export(file);
      case ['owner', 'proposals']:
        return await cli.send({'op': 'owner.proposals'});
      case ['owner', 'sign', final id, ...]:
        return await cli.sign(id);
      case ['owner', 'keys', 'set', ...]:
        return await cli.send(_keysSet(options));
      case ['owner', 'propose', ...final rest] when rest.isNotEmpty:
        return await cli.send(_request(rest, options));
      case ['owner', ...]:
        err.writeln(_usage);
        return 64;
      case ['blocks', 'list']:
        return await _blocks(configuration, out, err, null);
      case ['blocks', 'lift', final address]:
        return await _blocks(configuration, out, err, address);
      case ['storage', ...]:
        return await _objectKeys(
          words,
          directory,
          keysDir,
          configuration,
          out,
          err,
        );
      case ['keys', 'wrap', ...]:
        return await cli.wrap(env);
      case ['backup', 'keygen', final file]:
        return await _backupKeygen(file, out, err);
      case ['backup', ...]:
        return await cli.send(_backupRequest(_commandArgs(args, 'backup')));
      case ['backups']:
        return await cli.send({'op': 'owner.backups'});
      case ['restore', final from, ...]:
        return await _restore(
          from,
          _commandArgs(args, 'restore'),
          configuration,
          out,
          err,
          env,
          http ?? HttpClient.new,
        );
    }
    return await cli.send(_request(words, options));
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  } on TomSecretsKeyWrapException catch (e) {
    err.writeln('$e');
    return 78;
  } on TomSecretsServerKeyException catch (e) {
    err.writeln('$e');
    return 78;
  } on TomSecretsRelayConfigException catch (e) {
    err.writeln('${e.key}: ${e.message}');
    return 78;
  }
}

/// One run of the owner command line.
final class _OwnerCli {
  _OwnerCli({
    required this.configuration,
    required this.keysDir,
    required this.options,
    required this.words,
    required this.out,
    required this.err,
    required this.http,
    required this.wrapper,
  });

  final TomSecretsRelayServerConfiguration configuration;
  final String keysDir;
  final Map<String, String> options;
  final List<String> words;
  final StringSink out;
  final StringSink err;
  final HttpClient Function() http;
  final TomSecretsKeyWrapper? Function() wrapper;

  Uri get _base => options['server'] != null
      ? Uri.parse(options['server']!)
      : tomSecretsRelayHealthUrl(configuration).replace(path: '/');

  /// `owner show`: the identity key, the owner key held here, the owner
  /// set.
  Future<int> show() async {
    final keys = await TomSecretsServerKeys.load(
      keysDir,
      ownerPublicKey: configuration.storeSettings.ownerPublicKey,
      ownerKeys: configuration.storeSettings.ownerKeys,
      wrapper: wrapper(),
    );
    out
      ..writeln(
        'identity  ${keys.identity.fingerprint}\n'
        '          ${keys.identity.words}',
      )
      ..writeln(
        'owner     ${keys.owner.fingerprint}\n'
        '          ${keys.owner.words}'
        '${keys.owner.canSign ? '' : '\n          (public key only: the owner key is held elsewhere)'}',
      )
      ..writeln('owner key ${base64.encode(keys.owner.publicKey)}')
      ..writeln(
        'owners    ${keys.ownerSet.threshold} of '
        '${keys.ownerSet.keys.length}:',
      );
    for (final k in keys.ownerSet.keys) {
      out.writeln('          ${k.label}  ${k.fingerprint}');
    }
    // The link key too (made at its first use otherwise): a key set
    // prepared here serves several instances from a read-only folder.
    final link = await keys.linkKey(keysDir);
    out.writeln(
      'link key  ${base64.encode(link.key.publicKey).substring(0, 24)}…',
    );
    if (keys.wrapper case final w?) {
      out.writeln('keys      wrapped by ${w.config.name}');
    }
    keys.dispose();
    return 0;
  }

  /// `owner keygen <file>`: a new owner key on this machine, its public
  /// key printed for the server's owner set.
  Future<int> keygen(String file) async {
    final key = await TomSecretsServerKeys.makeKeyFile(file);
    out
      ..writeln('owner key written to $file (readable by you only)')
      ..writeln('fingerprint ${key.fingerprint}')
      ..writeln('words       ${key.words}')
      ..writeln('public key  ${base64.encode(key.publicKey)}');
    key.dispose();
    return 0;
  }

  /// **[D]** `owner export <file>`: the owner key this server holds,
  /// written to [file] in the clear for the owner's own key store.
  Future<int> export(String file) async {
    final key = await TomSecretsServerKeys.exportOwner(
      keysDir,
      file,
      wrapper: wrapper(),
    );
    out
      ..writeln('owner key written to $file (readable by you only)')
      ..writeln('fingerprint ${key.fingerprint}')
      ..writeln('words       ${key.words}')
      ..writeln(
        'Keep it in your own vault, then delete this file: the server keeps '
        'its copy in its keys folder.',
      );
    key.dispose();
    return 0;
  }

  /// The key requests are signed with: `key=<file>`, else the owner key
  /// kept in the store's directory.
  Future<TomSecretsCompositeKey?> _signer() async {
    final file = options['key'];
    if (file != null) return TomSecretsServerKeys.readKeyFile(file);
    return TomSecretsServerKeys.loadOwner(keysDir, wrapper: wrapper());
  }

  /// The server's identity fingerprint: from its keys here, or from
  /// `GET /v1/identity` of `server=` (its words printed to compare).
  Future<String> _server() async {
    if (options['server'] == null) {
      final keys = await TomSecretsServerKeys.load(
        keysDir,
        ownerPublicKey: configuration.storeSettings.ownerPublicKey,
        ownerKeys: configuration.storeSettings.ownerKeys,
        wrapper: wrapper(),
      );
      final fp = keys.identity.fingerprint;
      keys.dispose();
      return fp;
    }
    final json = await _get('/v1/identity');
    err.writeln('server ${json['fingerprint']}\n       ${json['words']}');
    return json['fingerprint']! as String;
  }

  Future<Map<String, Object?>> _get(String path) async {
    final client = http();
    try {
      final req = await client.getUrl(_base.replace(path: path));
      final res = await req.close();
      return (jsonDecode(await utf8.decodeStream(res)) as Map)
          .cast<String, Object?>();
    } finally {
      client.close(force: true);
    }
  }

  Future<({int status, Object? json})> _post(Object envelope) async {
    final client = http();
    try {
      final req = await client.postUrl(_base.replace(path: '/v1/owner'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(envelope));
      final res = await req.close();
      return (
        status: res.statusCode,
        json: jsonDecode(await utf8.decodeStream(res)),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Signs [request] and sends it; prints the answer.
  Future<int> send(Map<String, Object?> request) async {
    final owner = await _signer();
    if (owner == null) {
      err.writeln(
        'no owner key in $keysDir: sign with your own owner key file '
        '(key=<file>), or where the owner key is kept',
      );
      return 77;
    }
    try {
      final envelope = await TomSecretsStoreService.signOwnerRequest(
        owner,
        await _server(),
        request,
      );
      return _answer(await _post(envelope));
    } on SocketException catch (e) {
      err.writeln('the server at $_base: $e');
      return 1;
    } finally {
      owner.dispose();
    }
  }

  /// `owner sign <id> [--yes]`: shows what proposal [id] does; with
  /// `--yes` adds this owner key's signature.
  Future<int> sign(String id) async {
    final owner = await _signer();
    if (owner == null) {
      err.writeln('no owner key to sign with: key=<file>');
      return 77;
    }
    try {
      final server = await _server();
      final list = await _post(
        await TomSecretsStoreService.signOwnerRequest(owner, server, {
          'op': 'owner.proposals',
        }),
      );
      final proposals = list.json is Map
          ? ((list.json! as Map)['proposals'] as List? ?? const [])
          : const [];
      final proposal = proposals
          .whereType<Map>()
          .where((e) => e['id'] == id)
          .firstOrNull
          ?.cast<String, Object?>();
      if (proposal == null) {
        err.writeln('no proposal $id (it was applied, dropped or expired)');
        return 1;
      }
      out.write(_describeProposal(proposal));
      if (!words.contains('--yes')) {
        out.writeln('not signed: run again with --yes to sign it');
        return 2;
      }
      return _answer(
        await _post(
          await TomSecretsStoreService.cosignOwnerProposal(
            owner,
            server,
            proposal,
          ),
        ),
      );
    } on SocketException catch (e) {
      err.writeln('the server at $_base: $e');
      return 1;
    } finally {
      owner.dispose();
    }
  }

  int _answer(({int status, Object? json}) r) {
    final json = r.json;
    if (r.status == 200 && json is Map) {
      final answer = json.cast<String, Object?>();
      if (answer['op'] == 'owner.proposal') {
        out
          ..write(_describeProposal(answer))
          ..writeln(
            'It waits for ${answer['needed']} more signature(s) until '
            '${answer['expires']}: each other owner runs',
          )
          ..writeln('   tom_secrets_relay owner sign ${answer['id']} --yes');
        return 0;
      }
      if (answer['op'] == 'owner.proposalList') {
        final list = (answer['proposals'] as List? ?? const []).cast<Map>();
        if (list.isEmpty) out.writeln('no proposals waiting');
        for (final e in list) {
          out
            ..write(_describeProposal(e.cast<String, Object?>()))
            ..writeln();
        }
        return 0;
      }
      final written = _writeFiles(answer, words);
      final shown = _showInvitations(answer, written);
      if (shown != null) {
        out.write(shown);
        return 0;
      }
    }
    out.writeln(const JsonEncoder.withIndent('  ').convert(json));
    return r.status == 200 ? 0 : 1;
  }

  /// `keys wrap --kms <provider>:<key id>` (K4): the key files of this
  /// server wrapped by the KMS, with the cloud identity [env] describes.
  Future<int> wrap(Map<String, String> env) async {
    final at = words.indexOf('--kms');
    if (at < 0 || at + 1 >= words.length) {
      throw const FormatException('--kms <provider>:<key id> is missing');
    }
    final parsed = TomSecretsKmsConfig.parse(words[at + 1], path: '--kms');
    final configured = configuration.storeSettings.kms;
    final config = TomSecretsKmsConfig(
      provider: parsed.provider,
      keyId: parsed.keyId,
      region: configured?.name == parsed.name ? configured!.region : null,
      endpoint: configured?.name == parsed.name ? configured!.endpoint : null,
      algorithm: configured?.name == parsed.name ? configured!.algorithm : null,
    );
    final written = await TomSecretsServerKeys.wrapKeyFiles(
      keysDir,
      TomSecretsKeyWrapper.of(config, env),
    );
    if (written.isEmpty) {
      out.writeln('nothing to wrap: the key files are wrapped already');
    } else {
      for (final f in written) {
        out.writeln('wrapped by ${config.name}: $f');
      }
    }
    out
      ..writeln()
      ..writeln('Set in the server\'s configuration, then restart it:')
      ..writeln('keys:')
      ..writeln('  kms: ${config.name}');
    return 0;
  }
}

/// What a proposal does, for the signers.
String _describeProposal(Map<String, Object?> p) {
  final request = p['request'];
  final keys = (p['signers'] as List? ?? const []).cast<Object?>();
  final labels = (p['signerLabels'] as List? ?? const []).cast<Object?>();
  final signers = [
    for (var i = 0; i < keys.length; i++)
      i < labels.length && labels[i] != null
          ? '${labels[i]} (${'${keys[i]}'.substring(0, 16)})'
          : '${keys[i]}',
  ].join(', ');
  return 'proposal ${p['id']} (proposed ${p['created']}, expires '
      '${p['expires']})\n'
      '  ${p['threshold'] == null ? '' : '${p['needed']} of ${p['threshold']} signatures still needed, '}'
      'signed by: $signers\n'
      '  request:\n'
      '${const JsonEncoder.withIndent('  ').convert(request).split('\n').map((l) => '    $l').join('\n')}\n';
}

/// `owner keys set threshold=<n> <label>=<public key> ...`: each public key
/// as base64, or a file holding it (an owner key file or a `.pub`).
Map<String, Object?> _keysSet(Map<String, String> options) {
  final threshold = int.tryParse(options['threshold'] ?? '');
  if (threshold == null) {
    throw const FormatException('threshold=<n> is missing');
  }
  final keys = <Map<String, Object?>>[];
  for (final e in options.entries) {
    if (e.key == 'threshold' || tomSecretsOwnerGlobalOptions.contains(e.key)) {
      continue;
    }
    var value = e.value;
    final file = File(value);
    if (file.existsSync()) {
      final text = file.readAsStringSync().trim();
      try {
        final json = jsonDecode(text);
        value = json is Map ? '${json['publicKey']}' : text;
      } on FormatException {
        value = text;
      }
    }
    keys.add({'label': e.key, 'publicKey': value});
  }
  if (keys.isEmpty) {
    throw const FormatException('<label>=<public key> owner keys are missing');
  }
  return {'op': 'owner.keys.set', 'keys': keys, 'threshold': threshold};
}

/// `blocks list` / `blocks lift <address>`: the addresses the
/// denial-of-service protection blocked, read from the relay's datasource
/// (the store's database, else `relay.sqlite` in the storage directory) on
/// this host; a lifted block ends on the running relay within seconds.
Future<int> _blocks(
  TomSecretsRelayServerConfiguration configuration,
  StringSink out,
  StringSink err,
  String? lift,
) async {
  const name = 'tsm_blocks_cli';
  final store = configuration.storeSettings;
  final settings = store.enabled
      ? TomSecretsStoreDatabase.settingsOf(
          store.database,
          tomSecretsStoreDirectoryOf(configuration),
        )
      : <String, dynamic>{
          'type': 'sqlite',
          'databaseName': p.join(
            configuration.relaySettings.storageDirectory,
            'relay.sqlite',
          ),
        };
  if (settings['type'] == 'sqlite' &&
      !File('${settings['databaseName']}').existsSync()) {
    out.writeln('no blocks');
    return 0;
  }
  final info = TomDataSourceInfo(name, settings);
  await info.initialize();
  try {
    final blocks = TomAddressBlocks(
      store: TomSqlAddressBlockStore(info.datasource),
    );
    if (lift != null) {
      final lifted = await blocks.lift(lift);
      out.writeln(
        lifted ? 'lifted the block of $lift' : '$lift is not blocked',
      );
      return lifted ? 0 : 1;
    }
    final list = await blocks.list(activeOnly: true);
    if (list.isEmpty) out.writeln('no blocks');
    for (final b in list) {
      out.writeln(
        '${b.address}  until ${b.until.toUtc().toIso8601String()}  '
        'block ${b.count}${b.rule == null ? '' : '  (${b.rule})'}',
      );
    }
    return 0;
  } finally {
    TomDataSourceInfo.datasources.remove(name);
    await info.datasource.close();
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
  const kinds = {'object-keys', 'backup-keys', 'backup-git-token'};
  if (words.length < 2 || !kinds.contains(words[1])) {
    err.writeln(_usage);
    return 64;
  }
  final kind = words[1];
  final Map<String, String> f;
  try {
    f = _flags(words, 2);
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final backup = kind != 'object-keys';
  // The values come from the environment, never the command line.
  final idVar =
      f['access-key-id-env'] ??
      (backup ? 'TSM_BACKUP_ACCESS_KEY_ID' : 'TSM_OBJECT_ACCESS_KEY_ID');
  final secretVar =
      f['secret-env'] ??
      (backup
          ? 'TSM_BACKUP_SECRET_ACCESS_KEY'
          : 'TSM_OBJECT_SECRET_ACCESS_KEY');
  final tokenVar = f['token-env'] ?? 'TSM_BACKUP_GIT_TOKEN';
  final Map<String, String> values;
  if (kind == 'backup-git-token') {
    final token = Platform.environment[tokenVar]?.trim() ?? '';
    if (token.isEmpty) {
      err.writeln('the environment variable $tokenVar holds the git token');
      return 64;
    }
    values = {tomSecretsBackupGitTokenHandle: token};
  } else {
    final id = Platform.environment[idVar]?.trim() ?? '';
    final secret = Platform.environment[secretVar]?.trim() ?? '';
    if (id.isEmpty || secret.isEmpty) {
      err.writeln(
        'the environment variables $idVar and $secretVar hold the access '
        'key id and the secret access key',
      );
      return 64;
    }
    values = backup
        ? {
            tomSecretsBackupAccessKeyHandle: id,
            tomSecretsBackupSecretKeyHandle: secret,
          }
        : {
            tomSecretsObjectAccessKeyHandle: id,
            tomSecretsObjectSecretKeyHandle: secret,
          };
  }
  final keys = await TomSecretsServerKeys.load(
    keysDir,
    ownerPublicKey: configuration.storeSettings.ownerPublicKey,
  );
  try {
    final database = await TomSecretsStoreDatabase.open(
      configuration.database,
      directory,
    );
    try {
      final secrets = TomSecretsServerSecretStore.of(keys, database);
      for (final MapEntry(:key, :value) in values.entries) {
        await secrets.write(key, value);
      }
    } finally {
      await database.close();
    }
  } finally {
    keys.dispose();
  }
  out.writeln(switch (kind) {
    'backup-git-token' =>
      'backups: the git token is kept in the store\'s secret store; the next '
          'backup to a git: target pushes with it',
    'backup-keys' =>
      'backups: the access keys (${values[tomSecretsBackupAccessKeyHandle]}) '
          'are kept in the store\'s secret store; the next backup to an '
          'object: target uses them',
    _ =>
      'object storage: the access keys '
          '(${values[tomSecretsObjectAccessKeyHandle]}) are kept in the '
          'store\'s secret store; the server reads them at its next start',
  });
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
    case 'audit list':
      final f = _flags(w, 2);
      return {
        'op': 'owner.audit',
        if (f['target'] != null) 'target': f['target'],
        if (f['client'] != null) 'client': f['client'],
        if (f['key'] != null) 'key': f['key'],
        if (f['since'] != null) 'since': f['since'],
        if (f['limit'] != null) 'limit': int.parse(f['limit']!),
      };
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
    case 'owner.auditList':
      final list = (answer['records'] as List? ?? const []).cast<Map>();
      if (list.isEmpty) return 'no records\n';
      const shown = {'writer', 'index', 'hash', 'at', 'actor', 'target'};
      for (final r in list) {
        final rest = {
          for (final e in r.entries)
            if (!shown.contains(e.key) &&
                e.key != 'event' &&
                e.key != 'key' &&
                e.key != 'tenant' &&
                e.key != 'outcome')
              e.key: e.value,
        };
        out.writeln(
          '${r['at']}  ${r['target']} ${r['key']}  ${r['event']}  '
          '${r['outcome']}${r['tenant'] == null ? '' : '  client ${r['tenant']}'}'
          '  by ${r['actor']}${rest.isEmpty ? '' : '  ${jsonEncode(rest)}'}',
        );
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
tom_secrets_relay owner keygen <file>        (a signer's own owner key)
tom_secrets_relay owner keys set threshold=<n> <label>=<public key|file> ...
tom_secrets_relay owner proposals
tom_secrets_relay owner sign <proposal id> [--yes] [--file] [--out <folder>]
tom_secrets_relay owner propose <any request below>
tom_secrets_relay owner export <file>        (the owner key held here, once)
tom_secrets_relay keys wrap --kms aws:<key>|gcp:<key name>|azure:<key URL>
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
    [--via tunnel [--relay tsm:https://<relay>] | --via e2e]
    [--file [--out <folder>]]
tom_secrets_relay invitations import <invitation>.tsm-admission [--out <folder>]
tom_secrets_relay invitations list [--client <client>]
tom_secrets_relay invitations revoke <invitation>
tom_secrets_relay audit list [--target invitation|owner|head_log|blob]
    [--client <client>] [--key <key>] [--since <RFC 3339 time>] [--limit <n>]
tom_secrets_relay backup [--to path:<folder>|object:<bucket>/<prefix>|git:<repository>]...
    [--sealed | --seal-to <age recipients file>]   (an export now, writes paused)
tom_secrets_relay backup keygen <identity file>   (a backup key; its recipient seals)
tom_secrets_relay backups
tom_secrets_relay restore <export.tar|.tsm-backup|folder|object:<bucket>/<prefix>|git:<repository>>
    [--identity <file>] [--token <client>/<realm>=<VAR>]
    (the server stopped, its keys/ put back, an empty store)
tom_secrets_relay blocks list           (on this host, from the datasource)
tom_secrets_relay blocks lift <address>
tom_secrets_relay storage object-keys [--access-key-id-env <VAR>]
    [--secret-env <VAR>]   (default TSM_OBJECT_ACCESS_KEY_ID,
    TSM_OBJECT_SECRET_ACCESS_KEY; read at the server's next start)
tom_secrets_relay storage backup-keys [--access-key-id-env <VAR>]
    [--secret-env <VAR>]   (the object: backup targets' bucket; default
    TSM_BACKUP_ACCESS_KEY_ID, TSM_BACKUP_SECRET_ACCESS_KEY)
tom_secrets_relay storage backup-git-token [--token-env <VAR>]
    (the git: backup target's token; default TSM_BACKUP_GIT_TOKEN)
(each with [config=<file>] as the server's, [key=<owner key file>] to sign
with another owner key, [server=<url>] to reach another server; owner
requests go to the running server on its configured host and port; with
several owner keys a change waits as a proposal until enough sign it)''';

/// **[D]** `restore <export> [--token <client>/<realm>=<VAR>] ...`: puts a
/// backup export back into this host's empty store, the server stopped and
/// its `keys/` put back (protocol.md 6.25). A `github` realm's token is
/// read from the variable `--token` names; without one the realm waits for
/// its token (its client admin creates or adopts it again).
Future<int> _restore(
  String from,
  List<String> words,
  TomSecretsRelayServerConfiguration configuration,
  StringSink out,
  StringSink err,
  Map<String, String> env,
  HttpClient Function() http,
) async {
  final store = configuration.storeSettings;
  if (!store.enabled) {
    err.writeln(
      'store.enabled is false in this configuration: no store to '
      'restore into',
    );
    return 78;
  }
  final tokens = <String, String>{};
  final identities = <TomSecretsAgeIdentity>[];
  // words: the command's own arguments, `restore <from>` first.
  for (var i = 2; i < words.length; i++) {
    final flag = words[i];
    if ((flag != '--token' && flag != '--identity') || i + 1 >= words.length) {
      throw FormatException('unexpected $flag');
    }
    final spec = words[++i];
    if (flag == '--identity') {
      final file = File(spec);
      if (!file.existsSync()) throw FormatException('no identity file $spec');
      for (final line in file.readAsLinesSync()) {
        final t = line.trim();
        if (t.isEmpty || t.startsWith('#')) continue;
        identities.add(
          TomSecretsAgeHybridIdentity(await TomSecretsMemberKey.parse(t)),
        );
      }
      continue;
    }
    final eq = spec.indexOf('=');
    if (eq < 0) throw FormatException('--token $spec: <client>/<realm>=<VAR>');
    final value = env[spec.substring(eq + 1)];
    if (value == null || value.isEmpty) {
      throw FormatException('${spec.substring(eq + 1)} is not set');
    }
    tokens[spec.substring(0, eq)] = value;
  }
  // The server must be stopped: two processes would write the store.
  final client = http()..connectionTimeout = const Duration(seconds: 2);
  try {
    final res = await (await client.getUrl(
      tomSecretsRelayHealthUrl(configuration),
    )).close();
    await res.drain<void>();
    err.writeln(
      'the server answers on ${tomSecretsRelayHealthUrl(configuration)}: '
      'stop it first',
    );
    return 75;
  } on SocketException {
    // Stopped.
  } on HttpException {
    // Stopped.
  } finally {
    client.close(force: true);
  }
  final directory = tomSecretsStoreDirectoryOf(configuration);
  final identity = File(
    p.join(
      configuration.storeSettings.keysDirectoryOf(directory),
      tomSecretsServerIdentityFile,
    ),
  );
  if (!identity.existsSync()) {
    err.writeln(
      'no identity key in ${identity.parent.path}: put the old '
      'server\'s keys/ there first (a server restored without its identity '
      'key is a new server every device must pin again)',
    );
    return 78;
  }
  final TomSecretsBackupExport export;
  try {
    export = await tomSecretsReadBackupFrom(
      from,
      TomSecretsBackupTargetContext(
        object: store.backupObject,
        environment: env,
      ),
      identities: identities,
    );
  } on TomSecretsBackupException catch (e) {
    err.writeln('$e');
    return 65;
  } on TomSecretsObjectStorageException catch (e) {
    err.writeln('$e');
    return 69;
  }
  final api = store.githubApi;
  final service = await TomSecretsStoreService.open(
    store,
    defaultDirectory: tomSecretsStoreDirectory(configuration.relaySettings),
    github: tomSecretsGitHubStorage(
      api == null
          ? tomSecretsGitHubClient
          : (token) => GitHubApiClient(token: token, baseUrl: api),
    ),
    checkToken: tomSecretsGitHubTokenCheck(
      baseUrl: api ?? 'https://api.github.com',
    ),
    environment: env,
  );
  try {
    final done = await service.restoreFrom(export, tokens: tokens);
    out
      ..writeln(
        'restored the export of ${tomSecretsBackupTime(export.created)}: '
        '${done.clients} client(s), ${done.realms} realm(s), '
        '${done.vaults} vault(s)',
      )
      ..writeln('server ${service.server}');
    for (final r in done.needToken) {
      out.writeln(
        'github realm $r: no token; its client admin gives it '
        'again (--token $r=<VAR> here, or the realm adopted again)',
      );
    }
    return 0;
  } on TomSecretsBackupException catch (e) {
    err.writeln('$e');
    return 65;
  } finally {
    await service.close();
  }
}

/// The arguments of [args] from the command [command] on, without the
/// server's own settings (`config=`, `port=`, `host=`) and the owner
/// options (`key=`, `server=`): a value with `=` stays (a `--token`'s).
List<String> _commandArgs(List<String> args, String command) {
  final at = args.indexOf(command);
  return [
    for (final a in at < 0 ? args : args.sublist(at))
      if (!tomSecretsConfigurationArgs([a]).contains(a) &&
          !tomSecretsOwnerGlobalOptions.any((o) => a.startsWith('$o=')))
        a,
  ];
}

/// **[D]** `backup [--to <target>]... [--sealed | --seal-to <recipients
/// file>]` as an `owner.backup.run` request (protocol.md 6.25).
Map<String, Object?> _backupRequest(List<String> w) {
  final targets = <String>[];
  var sealed = false;
  List<String>? recipients;
  for (var i = 1; i < w.length; i++) {
    switch (w[i]) {
      case '--to' when i + 1 < w.length:
        targets.add(w[++i]);
      case '--sealed':
        sealed = true;
      case '--seal-to' when i + 1 < w.length:
        sealed = true;
        final file = File(w[++i]);
        if (!file.existsSync()) {
          throw FormatException('no recipients file ${file.path}');
        }
        try {
          recipients = [
            for (final r in tomSecretsBackupRecipients(file.readAsStringSync()))
              r.encoded,
          ];
        } on TomSecretsBackupException catch (e) {
          throw FormatException(e.message);
        }
      default:
        throw FormatException('unexpected ${w[i]}');
    }
  }
  return {
    'op': 'owner.backup.run',
    if (targets.isNotEmpty) 'targets': targets,
    if (sealed) 'sealed': true,
    'recipients': ?recipients,
  };
}

/// **[D]** `backup keygen <file>`: a new backup identity (a hybrid `age`
/// identity, `AGE-SECRET-KEY-PQ-1…`) written to [file] (0600), its
/// recipient printed for `--seal-to` or `store.backupRecipients`. Keep the
/// file offline (on the emergency sheet): it is the only way to open the
/// sealed backups.
Future<int> _backupKeygen(String file, StringSink out, StringSink err) async {
  if (File(file).existsSync()) {
    err.writeln('$file exists: not overwritten');
    return 73;
  }
  final key = await TomSecretsMemberKey.generate();
  try {
    final recipient = key.recipient.encoded;
    File(file).writeAsStringSync(
      '# tsm server backup identity: opens the sealed backups (keep it '
      'offline)\n# recipient: $recipient\n${key.revealIdentity()}\n',
      flush: true,
    );
    await tomSecretsOwnerOnly(file);
    out
      ..writeln('backup identity written to $file (readable by you only)')
      ..writeln('recipient   $recipient');
  } finally {
    key.dispose();
  }
  return 0;
}
