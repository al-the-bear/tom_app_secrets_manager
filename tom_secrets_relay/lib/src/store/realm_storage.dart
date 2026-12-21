// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Where a realm's vaults are kept (protocol.md 6.16, 6.17): the
/// blobs, named by their SHA-256, and per vault an index of its kept
/// versions with their signed write records.
///
/// - `local` and `path`: a [TomDirectoryBlobStore] under the realm's
///   directory (`blobs/<sha256>`, `index/<vault>.json`), the last
///   `keepVersions` versions kept;
/// - `github`: through [TomGitHubStorage], the vault file at its path in
///   the repository and its index at `.tsm/store/<vault>.json`, written in
///   one commit; the repository's history keeps the older versions.
///
/// Uploads wait under the server's upload directory until a write takes
/// them or an hour passes.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart'
    show TomDirectoryBlobStore;
import 'package:tom_core_storage/tom_core_storage.dart'
    show TomCasConflictException, TomChangeset, TomStorage;

/// One kept version of a vault: its write record (protocol.md 6.17).
typedef TomSecretsWriteRecord = Map<String, Object?>;

/// A vault's index: its kept versions, newest first.
final class TomSecretsVaultIndex {
  /// The index of [vault] with [versions], newest first.
  TomSecretsVaultIndex(this.vault, this.versions);

  /// From its JSON.
  factory TomSecretsVaultIndex.fromJson(Map<String, Object?> json) =>
      TomSecretsVaultIndex(json['vault']! as String, [
        for (final v in (json['versions']! as List))
          (v as Map).cast<String, Object?>(),
      ]);

  /// The vault path.
  final String vault;

  /// The write records, newest first.
  final List<TomSecretsWriteRecord> versions;

  /// The head's write record, or null for an index without versions.
  TomSecretsWriteRecord? get head => versions.isEmpty ? null : versions.first;

  /// Its JSON.
  Map<String, Object?> toJson() => {'vault': vault, 'versions': versions};
}

/// A [TomSecretsRealmStorage] write that lost to another writer: another
/// server instance wrote the index (object storage), or a device committed
/// to the repository directly (a `github` realm under parallel access).
final class TomSecretsRealmWriteConflict implements Exception {
  /// The conflict on [vault].
  const TomSecretsRealmWriteConflict(this.vault);

  /// The vault written.
  final String vault;

  @override
  String toString() => 'the vault $vault was written by another writer';
}

/// The SHA-256 of [bytes], lower-case hex (a blob's name).
String tomSecretsBlobId(List<int> bytes) =>
    crypto.sha256.convert(bytes).toString();

/// A realm's storage.
abstract class TomSecretsRealmStorage {
  /// The index of [vault], or null when the vault does not exist.
  Future<TomSecretsVaultIndex?> index(String vault);

  /// Every vault of the realm.
  Future<List<String>> vaults();

  /// The bytes of [blob] (of [vault], for a store that keeps blobs per
  /// vault), or null when it is not kept.
  Future<Uint8List?> blob(String vault, String blob);

  /// Whether [blob] is kept for [vault].
  Future<bool> hasBlob(String vault, String blob);

  /// Makes [index]'s head (whose bytes are [bytes]) the vault's, keeping
  /// at most [keep] versions; the caller holds the realm's lock and checked
  /// the previous head.
  Future<void> write(TomSecretsVaultIndex index, Uint8List bytes, int keep);

  /// Removes [vault] with its versions.
  Future<void> delete(String vault);

  /// The bytes the realm keeps (every distinct blob counted once).
  Future<int> bytes();

  /// Removes everything the realm keeps (a realm removed with `purge`).
  Future<void> removeAll();

  /// **[D]** Puts a vault back as a backup holds it (protocol.md 6.25):
  /// every kept version's blob of [blobs], then [index], into a realm that
  /// holds no such vault. A store that keeps its vaults elsewhere (a
  /// `github` realm's repository) has none to put back.
  Future<void> restore(
    TomSecretsVaultIndex index,
    Map<String, Uint8List> blobs,
  ) => throw UnsupportedError('this realm\'s vaults are not restored');
}

/// A realm in a directory: `local` and `path`.
final class TomSecretsDirectoryRealmStorage extends TomSecretsRealmStorage {
  /// The realm kept in [directory].
  TomSecretsDirectoryRealmStorage(this.directory)
    : _store = TomDirectoryBlobStore(directory);

  /// The realm's directory.
  final Directory directory;
  final TomDirectoryBlobStore _store;

  static String _indexKey(String vault) => 'index/$vault.json';
  static String _blobKey(String blob) => 'blobs/$blob';

  @override
  Future<TomSecretsVaultIndex?> index(String vault) async {
    final key = _indexKey(vault);
    if (!await _store.exists(key)) return null;
    return TomSecretsVaultIndex.fromJson(
      (jsonDecode(utf8.decode(await _store.getBytes(key))) as Map)
          .cast<String, Object?>(),
    );
  }

  @override
  Future<List<String>> vaults() async {
    final dir = Directory(p.join(directory.path, 'index'));
    if (!dir.existsSync()) return [];
    return [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.json'))
          p
              .relative(f.path, from: dir.path)
              .replaceAll(r'\', '/')
              .replaceFirst(RegExp(r'\.json$'), ''),
    ]..sort();
  }

  @override
  Future<Uint8List?> blob(String vault, String blob) async {
    final key = _blobKey(blob);
    if (!await _store.exists(key)) return null;
    return _store.getBytes(key);
  }

  @override
  Future<bool> hasBlob(String vault, String blob) =>
      _store.exists(_blobKey(blob));

  @override
  Future<void> write(
    TomSecretsVaultIndex index,
    Uint8List bytes,
    int keep,
  ) async {
    final head = index.head!['blob']! as String;
    if (!await _store.exists(_blobKey(head))) {
      await _store.putBytes(key: _blobKey(head), bytes: bytes);
    }
    final dropped = index.versions.length > keep
        ? index.versions.sublist(keep)
        : const <TomSecretsWriteRecord>[];
    final kept = TomSecretsVaultIndex(
      index.vault,
      index.versions.take(keep).toList(),
    );
    await _store.putBytes(
      key: _indexKey(index.vault),
      bytes: utf8.encode(jsonEncode(kept.toJson())),
    );
    await _dropUnreferenced({for (final d in dropped) d['blob']! as String});
  }

  @override
  Future<void> delete(String vault) async {
    final old = await index(vault);
    await _store.delete(_indexKey(vault));
    if (old != null) {
      await _dropUnreferenced({
        for (final v in old.versions) v['blob']! as String,
      });
    }
  }

  /// Deletes those of [blobs] no kept version of any vault names.
  Future<void> _dropUnreferenced(Set<String> blobs) async {
    if (blobs.isEmpty) return;
    final used = <String>{};
    for (final vault in await vaults()) {
      for (final v in (await index(vault))!.versions) {
        used.add(v['blob']! as String);
      }
    }
    for (final b in blobs.difference(used)) {
      await _store.delete(_blobKey(b));
    }
  }

  @override
  Future<int> bytes() async {
    final sizes = <String, int>{};
    for (final vault in await vaults()) {
      for (final v in (await index(vault))!.versions) {
        sizes[v['blob']! as String] = (v['size']! as num).toInt();
      }
    }
    return sizes.values.fold<int>(0, (a, b) => a + b);
  }

  @override
  Future<void> removeAll() async {
    if (directory.existsSync()) await directory.delete(recursive: true);
  }

  @override
  Future<void> restore(
    TomSecretsVaultIndex index,
    Map<String, Uint8List> blobs,
  ) async {
    for (final MapEntry(:key, :value) in blobs.entries) {
      await _store.putBytes(key: _blobKey(key), bytes: value);
    }
    await _store.putBytes(
      key: _indexKey(index.vault),
      bytes: utf8.encode(jsonEncode(index.toJson())),
    );
  }
}

/// The folder of a repository a `github` realm keeps its vaults in when
/// its repository names none.
const String tomSecretsGitHubRealmFolder = 'tsm';

/// A realm in a GitHub repository, written through [storage].
///
/// A realm the server made keeps its vaults in one folder (`tsm`, or the
/// folder its repository names), each write one commit of the vault file
/// and its write records. An adopted direct-access realm ([root]) keeps
/// them where the devices put them, at the repository's root: each vault
/// file is then committed as a file of its own (GitHub refuses the commit
/// when the file is not the one it replaces) and its write records under
/// `.tsm/store/` in a second commit.
final class TomSecretsGitHubRealmStorage extends TomSecretsRealmStorage {
  /// The realm in [repository] (`owner/name`, or `owner/name/folder`; the
  /// folder `tsm` when it names none, the repository's root with [root]:
  /// an adopted direct-access realm), written through [storage]; [known]
  /// names the vaults of an adopted realm the server has not written yet
  /// (those its device lists name).
  TomSecretsGitHubRealmStorage(
    this.storage,
    this.repository, {
    this.root = false,
    Iterable<String> Function()? known,
  }) : _known = known ?? (() => const []);

  /// The GitHub backend, authenticated with the realm's token.
  final TomStorage storage;

  /// `owner/name[/folder]`.
  final String repository;

  /// **[D]** Whether the vaults are at the repository's root (adopted).
  final bool root;

  final Iterable<String> Function() _known;

  bool get _atRoot => root && repository.split('/').length == 2;

  /// The folder of the repository the realm keeps its vaults in.
  String get _container {
    final parts = repository.split('/');
    return parts.length > 2 || root
        ? 'github:$repository'
        : 'github:$repository/$tomSecretsGitHubRealmFolder';
  }

  String get _indexContainer => '$_container/.tsm/store';

  /// Whether [path] (relative to the folder) is a vault file a device
  /// wrote directly: a `.kdbx` or `.kdbx.tsmx` file outside `.tsm/`.
  static bool _isVaultFile(String path) =>
      !path.startsWith('.tsm/') &&
      (path.endsWith('.kdbx') || path.endsWith('.kdbx.tsmx'));

  static String _indexPath(String vault) => '.tsm/store/$vault.json';

  Future<Uint8List?> _read(String path) async {
    try {
      return await storage.readBytes('$_container/$path');
    } on Object {
      return null;
    }
  }

  @override
  Future<TomSecretsVaultIndex?> index(String vault) async {
    final bytes = await _read(_indexPath(vault));
    final file = await _read(vault);
    if (bytes == null && file == null) return null;
    final index = bytes == null
        ? TomSecretsVaultIndex(vault, [])
        : TomSecretsVaultIndex.fromJson(
            (jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>(),
          );
    if (file == null) return index;
    final actual = tomSecretsBlobId(file);
    if (index.head?['blob'] == actual) return index;
    // A commit the server did not make (parallel access, protocol.md
    // 6.20): its head has no write record.
    return TomSecretsVaultIndex(vault, [
      {
        'blob': actual,
        'size': file.length,
        'written': DateTime.now().toUtc().toIso8601String(),
        'outside': true,
      },
      ...index.versions,
    ]);
  }

  /// The vaults whose write records are under `.tsm/store/`.
  Future<Set<String>> _indexed() async {
    try {
      return {
        for (final e in await storage.list(_indexContainer))
          if (e.isFile && e.path.endsWith('.json'))
            e.path.substring(0, e.path.length - '.json'.length),
      };
    } on Object {
      return {};
    }
  }

  @override
  Future<List<String>> vaults() async {
    final found = await _indexed();
    if (_atRoot) {
      // The repository's root is no folder the storage lists: the vaults
      // are those the server wrote and those the device lists name.
      for (final vault in _known()) {
        if (!found.contains(vault) && await _read(vault) != null) {
          found.add(vault);
        }
      }
      return found.toList()..sort();
    }
    // The listing names every file below the folder by its path: under
    // parallel access also the vault files devices wrote directly.
    try {
      for (final e in await storage.list(_container)) {
        if (e.isFile && _isVaultFile(e.path)) found.add(e.path);
      }
    } on Object {
      // An empty folder: only what the index names.
    }
    return found.toList()..sort();
  }

  @override
  Future<Uint8List?> blob(String vault, String blob) async {
    final file = await _read(vault);
    if (file == null || tomSecretsBlobId(file) != blob) return null;
    return file;
  }

  @override
  Future<bool> hasBlob(String vault, String blob) async =>
      (await this.blob(vault, blob)) != null;

  @override
  Future<void> write(
    TomSecretsVaultIndex index,
    Uint8List bytes,
    int keep,
  ) async {
    // The non-fast-forward rule under parallel access (protocol.md 6.20):
    // the commit goes on the file that is the write's previous blob; a
    // device that committed directly since the index was read (or while
    // this commit is made) refuses it, and the writer merges.
    final vault = index.vault;
    final records = Uint8List.fromList(utf8.encode(jsonEncode(index.toJson())));
    final message = 'tsm: $vault version ${index.head!['version']}';
    final fileLocator = '$_container/$vault';
    final head = await storage.headOf(_atRoot ? fileLocator : _container);
    final previous = '${index.head!['previousBlob'] ?? ''}';
    final now = await _read(vault);
    if ((now == null ? '' : tomSecretsBlobId(now)) != previous) {
      throw TomSecretsRealmWriteConflict(vault);
    }
    try {
      if (_atRoot) {
        await storage.commit(
          fileLocator,
          TomChangeset.singleFile(bytes),
          expectedHead: head,
          message: message,
        );
        await storage.commit(
          _indexContainer,
          TomChangeset(writes: {'$vault.json': records}),
          expectedHead: await storage.headOf(_indexContainer),
          message: message,
        );
        return;
      }
      await storage.commit(
        _container,
        TomChangeset(writes: {vault: bytes, _indexPath(vault): records}),
        expectedHead: head,
        message: message,
      );
    } on TomCasConflictException {
      throw TomSecretsRealmWriteConflict(vault);
    }
  }

  @override
  Future<void> delete(String vault) async {
    if (_atRoot) {
      final slash = vault.lastIndexOf('/');
      if (slash < 0) {
        // GitHub's storage commits no deletion of a file at the root alone.
        throw UnsupportedError(
          'a vault at the root of an adopted repository is removed there',
        );
      }
      final folder = '$_container/${vault.substring(0, slash)}';
      await storage.commit(
        folder,
        TomChangeset(deletes: {vault.substring(slash + 1)}),
        expectedHead: await storage.headOf(folder),
        message: 'tsm: remove $vault',
      );
      if ((await _indexed()).contains(vault)) {
        await storage.commit(
          _indexContainer,
          TomChangeset(deletes: {'$vault.json'}),
          expectedHead: await storage.headOf(_indexContainer),
          message: 'tsm: remove $vault',
        );
      }
      return;
    }
    final head = await storage.headOf(_container);
    await storage.commit(
      _container,
      TomChangeset(deletes: {vault, _indexPath(vault)}),
      expectedHead: head,
      message: 'tsm: remove $vault',
    );
  }

  @override
  Future<int> bytes() async {
    var total = 0;
    for (final vault in await vaults()) {
      total += ((await index(vault))?.head?['size'] as num?)?.toInt() ?? 0;
    }
    return total;
  }

  @override
  Future<void> removeAll() async {
    // The repository is the client's: it is left as it is (protocol.md
    // 6.18), only the server's token is forgotten.
  }
}
