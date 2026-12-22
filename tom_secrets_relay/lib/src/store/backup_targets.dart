// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Where a backup export goes, and where a restore reads it from
/// (protocol.md 6.25):
///
/// - `path:<folder>`: the export file in a folder of the server's host (a
///   NAS mount, another disk);
/// - `object:<bucket>/<prefix>`: the export file and `last-backup.json`
///   under the prefix in a bucket of `store.backupObject` (another account
///   or region: B2; the client's own bucket: B5);
/// - `git:<repository>`: a commit on the branch `main` of a bare repository
///   on disk (`git:/srv/backup/tsm.git`, made when missing) or of a remote
///   over smart HTTP(S) (`git:https://github.com/<owner>/<repo>.git`, its
///   token in the secret store or `TSM_BACKUP_GIT_TOKEN`) holding the
///   export unpacked under `current/` (a sealed one as `current.tsm-backup`)
///   and `last-backup.json` (B1). Pure Dart (`tom_git`): the server's image
///   has no git executable.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart' show TomBucketBlobStore;
import 'package:tom_git/io.dart';
import 'package:tom_git/tom_git.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'object_storage.dart';
import 'secret_store.dart';
import 'store_backup.dart';

/// The secret-store handle of the token the `git:` backup target pushes
/// with (`tom_secrets_relay storage backup-git-token`).
const String tomSecretsBackupGitTokenHandle = 'backup.git.token';

/// The branch a `git:` target commits to.
const String tomSecretsBackupGitBranch = 'main';

/// A backup target or restore source.
sealed class TomSecretsBackupTarget {
  const TomSecretsBackupTarget();

  /// Parses `path:<absolute folder>`, `object:<bucket>[/<prefix>]` or
  /// `git:<absolute path | https URL>`; throws [TomSecretsBackupException]
  /// with what is expected otherwise.
  factory TomSecretsBackupTarget.parse(String spec) {
    Never refuse(String why) => throw TomSecretsBackupException(
      '$why: a target is path:<absolute folder>, object:<bucket>/<prefix> '
      'or git:<absolute path | https URL>, not "$spec"',
    );
    final colon = spec.indexOf(':');
    if (colon < 0) refuse('no kind');
    final rest = spec.substring(colon + 1);
    switch (spec.substring(0, colon)) {
      case 'path':
        if (!p.isAbsolute(rest)) refuse('a relative folder');
        return TomSecretsPathTarget(rest);
      case 'object':
        final slash = rest.indexOf('/');
        final bucket = slash < 0 ? rest : rest.substring(0, slash);
        final prefix = slash < 0
            ? ''
            : rest.substring(slash + 1).replaceAll(RegExp(r'^/+|/+$'), '');
        if (!tomSecretsIsBucketName(bucket)) refuse('no bucket name');
        if (prefix.split('/').contains('..')) refuse('a prefix with ..');
        return TomSecretsObjectTarget(bucket, prefix);
      case 'git':
        final uri = Uri.tryParse(rest);
        if (uri != null && (uri.isScheme('https') || uri.isScheme('http'))) {
          final loopback = uri.host == '127.0.0.1' || uri.host == 'localhost';
          if (uri.isScheme('http') && !loopback) {
            refuse('http only on the loopback address');
          }
          return TomSecretsGitTarget(rest, remote: uri);
        }
        if (!p.isAbsolute(rest)) refuse('a relative repository path');
        return TomSecretsGitTarget(rest);
      default:
        refuse('an unknown kind');
    }
  }

  /// The target as written.
  String get spec;
}

/// `path:<folder>`.
final class TomSecretsPathTarget extends TomSecretsBackupTarget {
  /// The folder [folder].
  const TomSecretsPathTarget(this.folder);

  /// The folder.
  final String folder;

  @override
  String get spec => 'path:$folder';
}

/// `object:<bucket>/<prefix>`.
final class TomSecretsObjectTarget extends TomSecretsBackupTarget {
  /// [prefix] in [bucket].
  const TomSecretsObjectTarget(this.bucket, this.prefix);

  /// The bucket.
  final String bucket;

  /// The key prefix, without slashes at either end ('' for none).
  final String prefix;

  /// The key of [name] under the prefix.
  String key(String name) => prefix.isEmpty ? name : '$prefix/$name';

  @override
  String get spec => 'object:$bucket${prefix.isEmpty ? '' : '/$prefix'}';
}

/// `git:<repository>`.
final class TomSecretsGitTarget extends TomSecretsBackupTarget {
  /// The repository at [location]: a bare repository on disk, or [remote].
  const TomSecretsGitTarget(this.location, {this.remote});

  /// The path or URL as written.
  final String location;

  /// The remote's URL, or null for a repository on disk.
  final Uri? remote;

  @override
  String get spec => 'git:$location';
}

/// What a target needs beyond the export: the backups' object storage, the
/// secret store (keys, the git token), the environment, an HTTP client (a
/// test's).
final class TomSecretsBackupTargetContext {
  /// The context.
  const TomSecretsBackupTargetContext({
    this.object,
    this.secrets,
    this.environment,
    this.client,
  });

  /// `store.backupObject`, or null.
  final TomSecretsObjectStorageConfig? object;

  /// The server's secret store, or null (a restore on a new host).
  final TomSecretsServerSecretStore? secrets;

  /// The environment (default the process's).
  final Map<String, String>? environment;

  /// The HTTP client of the object store and the git remote.
  final http.Client? client;

  Map<String, String> get _env => environment ?? Platform.environment;

  Future<TomBucketBlobStore> _bucket(TomSecretsObjectTarget t) {
    final config = object;
    if (config == null) {
      throw TomSecretsBackupException(
        '${t.spec} needs store.backupObject (endpoint, region, pathStyle, '
        'credentials) in the server\'s configuration',
      );
    }
    return tomSecretsOpenObjectStore(
      config.withBucket(t.bucket),
      secrets,
      environment: environment,
      client: client,
      forBackup: true,
    );
  }

  Future<String?> _gitToken() async =>
      await secrets?.read(tomSecretsBackupGitTokenHandle) ??
      _env['TSM_BACKUP_GIT_TOKEN'];
}

/// One export to send: its file [name] and [bytes] (the tar archive or the
/// sealed file), its [members] (a plain export unpacked in a repository),
/// and [info] (`last-backup.json`).
typedef TomSecretsBackupOut = ({
  String name,
  Uint8List bytes,
  List<({String path, Uint8List bytes})> members,
  TomSecretsBackupInfo info,
});

/// Sends [out] to [target].
Future<void> tomSecretsSendBackup(
  TomSecretsBackupTarget target,
  TomSecretsBackupOut out,
  TomSecretsBackupTargetContext context,
) async {
  final last = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(out.info.toJson()),
  );
  switch (target) {
    case TomSecretsPathTarget(:final folder):
      final dir = Directory(folder)..createSync(recursive: true);
      final temp = File(p.join(dir.path, '.${out.name}.part'))
        ..writeAsBytesSync(out.bytes, flush: true);
      temp.renameSync(p.join(dir.path, out.name));
    case TomSecretsObjectTarget():
      final store = await context._bucket(target);
      try {
        await store.putBytes(key: target.key(out.name), bytes: out.bytes);
        await store.putBytes(key: target.key('last-backup.json'), bytes: last);
      } finally {
        await store.close();
      }
    case TomSecretsGitTarget():
      await _sendToGit(target, out, last, context);
  }
}

Future<void> _sendToGit(
  TomSecretsGitTarget target,
  TomSecretsBackupOut out,
  List<int> last,
  TomSecretsBackupTargetContext context,
) async {
  final sealed = out.info.sealed;
  final writes = <String, List<int>>{
    'last-backup.json': last,
    if (sealed) 'current.tsm-backup': out.bytes,
    if (!sealed)
      for (final m in out.members) 'current/${m.path}': m.bytes,
  };
  // The previous export goes whole: a plain one's folder, a sealed file.
  final deletes = {'current', 'current.tsm-backup'};
  final author = GitPerson.now('tsm server backup', 'backup@tsm.invalid');
  final message = 'backup ${out.name}';
  final remoteUrl = target.remote;
  if (remoteUrl == null) {
    final repo = _localRepository(target.location, create: true);
    const ref = 'refs/heads/$tomSecretsBackupGitBranch';
    final tip = await repo.refs.read(ref);
    final base = tip == null ? null : (await repo.readCommit(tip)).tree;
    final tree = await repo.editTree(base, writes: writes, deletes: deletes);
    final commit = await repo.commit(
      tree: tree,
      parents: [?tip],
      message: message,
      author: author,
    );
    await repo.refs.write(ref, commit, expected: tip ?? GitObjectId.zero);
    return;
  }
  final token = await context._gitToken();
  final remote = GitHttpRemote(
    remoteUrl,
    client: context.client,
    credentials: token == null
        ? null
        : (_) async => GitCredentials.token(token),
  );
  try {
    final repo = GitRepository.memory();
    final fetched = await repo.fetchBranch(remote, tomSecretsBackupGitBranch);
    final tip = fetched.tip;
    final base = tip == null ? null : (await repo.readCommit(tip)).tree;
    final tree = await repo.editTree(base, writes: writes, deletes: deletes);
    final commit = await repo.commit(
      tree: tree,
      parents: [?tip],
      message: message,
      author: author,
    );
    final pushed = await repo.pushBranch(
      remote,
      tomSecretsBackupGitBranch,
      commit,
      remoteTip: tip,
    );
    if (!pushed.ok) {
      throw TomSecretsBackupException(
        '${target.spec} refused the push: $pushed',
      );
    }
  } finally {
    remote.close();
  }
}

/// The repository on disk at [path]: a bare one (made when missing and
/// [create]), or a working repository whose `main` is not checked out (a
/// commit moved onto it would leave the working tree describing the one
/// before).
GitRepository _localRepository(String path, {bool create = false}) {
  if (!Directory(path).existsSync() ||
      File(p.join(path, 'HEAD')).existsSync()) {
    if (!Directory(path).existsSync() && !create) {
      throw TomSecretsBackupException('no repository at $path');
    }
    return gitOpenDirectory(path, create: create);
  }
  final local = GitLocalRepository.open(path);
  if (local.checkedOutBranches().contains(tomSecretsBackupGitBranch)) {
    throw TomSecretsBackupException(
      '$path has $tomSecretsBackupGitBranch checked out: back up into a bare '
      'repository (git init --bare) and clone it where you read it',
    );
  }
  return local.repository;
}

/// The newest export [source] holds: a file or a folder (`path:` or a plain
/// path), an object target's (its `last-backup.json`, or the file it
/// names when the prefix ends in one), a git target's `current/` or
/// `current.tsm-backup`; opened with [identities] when sealed.
Future<TomSecretsBackupExport> tomSecretsReadBackupFrom(
  String source,
  TomSecretsBackupTargetContext context, {
  Iterable<TomSecretsAgeIdentity> identities = const [],
}) async {
  if (!source.startsWith('object:') && !source.startsWith('git:')) {
    final path = source.startsWith('path:') ? source.substring(5) : source;
    return TomSecretsBackupExport.read(path, identities: identities);
  }
  final target = TomSecretsBackupTarget.parse(source);
  switch (target) {
    case TomSecretsObjectTarget():
      final direct = tomSecretsBackupCreatedOf(p.posix.basename(target.prefix));
      final where = direct == null
          ? target
          : TomSecretsObjectTarget(
              target.bucket,
              p.posix.dirname(target.prefix) == '.'
                  ? ''
                  : p.posix.dirname(target.prefix),
            );
      final store = await context._bucket(where);
      try {
        var name = direct == null ? null : p.posix.basename(target.prefix);
        if (name == null) {
          final last = await store.getBytes(where.key('last-backup.json'));
          name = TomSecretsBackupInfo.fromJson(
            (jsonDecode(utf8.decode(last)) as Map).cast<String, Object?>(),
          ).file;
        }
        final bytes = await store.getBytes(where.key(name));
        return await TomSecretsBackupExport.fromBytes(
          Uint8List.fromList(bytes),
          identities: identities,
        );
      } finally {
        await store.close();
      }
    case TomSecretsGitTarget():
      return _readFromGit(target, context, identities);
    case TomSecretsPathTarget():
      throw StateError('unreachable');
  }
}

Future<TomSecretsBackupExport> _readFromGit(
  TomSecretsGitTarget target,
  TomSecretsBackupTargetContext context,
  Iterable<TomSecretsAgeIdentity> identities,
) async {
  GitRepository repo;
  GitObjectId? tip;
  GitHttpRemote? remote;
  final remoteUrl = target.remote;
  try {
    if (remoteUrl == null) {
      repo = _localRepository(target.location);
      tip = await repo.refs.read('refs/heads/$tomSecretsBackupGitBranch');
    } else {
      final token = await context._gitToken();
      remote = GitHttpRemote(
        remoteUrl,
        client: context.client,
        credentials: token == null
            ? null
            : (_) async => GitCredentials.token(token),
      );
      repo = GitRepository.memory();
      tip = (await repo.fetchBranch(remote, tomSecretsBackupGitBranch)).tip;
    }
    if (tip == null) {
      throw TomSecretsBackupException(
        '${target.spec} has no branch $tomSecretsBackupGitBranch',
      );
    }
    final tree = (await repo.readCommit(tip)).tree;
    final sealed = await repo.entryAt(tree, 'current.tsm-backup');
    if (sealed != null) {
      return await TomSecretsBackupExport.fromBytes(
        await repo.readBlob(sealed.id),
        identities: identities,
      );
    }
    final files = await repo.listFiles(tree, 'current');
    if (files.isEmpty) {
      throw TomSecretsBackupException('${target.spec} holds no export');
    }
    return TomSecretsBackupExport.fromFiles({
      for (final f in files) f.path: await repo.readBlob(f.id),
    });
  } finally {
    remote?.close();
  }
}
