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
    show TomChangeset, TomStorage;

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
}

/// The folder of a repository a `github` realm keeps its vaults in when
/// its repository names none.
const String tomSecretsGitHubRealmFolder = 'tsm';

/// A realm in a GitHub repository, written through [storage].
final class TomSecretsGitHubRealmStorage extends TomSecretsRealmStorage {
  /// The realm in [repository] (`owner/name`, or `owner/name/folder`; the
  /// folder `tsm` when it names none), written through [storage].
  TomSecretsGitHubRealmStorage(this.storage, this.repository);

  /// The GitHub backend, authenticated with the realm's token.
  final TomStorage storage;

  /// `owner/name[/folder]`.
  final String repository;

  /// The folder of the repository the realm keeps its vaults in.
  String get _container {
    final parts = repository.split('/');
    return parts.length > 2
        ? 'github:$repository'
        : 'github:$repository/$tomSecretsGitHubRealmFolder';
  }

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

  @override
  Future<List<String>> vaults() async {
    // The listing names every file below the folder by its path.
    try {
      return [
        for (final e in await storage.list(_container))
          if (e.isFile &&
              e.path.startsWith('.tsm/store/') &&
              e.path.endsWith('.json'))
            e.path.substring(
              '.tsm/store/'.length,
              e.path.length - '.json'.length,
            ),
      ]..sort();
    } on Object {
      return [];
    }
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
    final head = await storage.headOf(_container);
    await storage.commit(
      _container,
      TomChangeset(
        writes: {
          index.vault: bytes,
          _indexPath(index.vault): Uint8List.fromList(
            utf8.encode(jsonEncode(index.toJson())),
          ),
        },
      ),
      expectedHead: head,
      message: 'tsm: ${index.vault} version ${index.head!['version']}',
    );
  }

  @override
  Future<void> delete(String vault) async {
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
