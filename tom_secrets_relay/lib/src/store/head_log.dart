// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A realm's head log on the server (protocol.md 6.21): the leaf
/// hashes of every write record and device-signed head the server accepted,
/// append-only, each leaf once, kept in the store's database
/// (`tsm_head_leaf`), so every instance of the server appends to and signs
/// the same log; the tree head signed with the server's identity key after
/// every append and at least every minute; the audit and consistency paths
/// a device checks.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart' show tomLog;
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'server_keys.dart';
import 'store_database.dart';

/// The head log of one realm.
final class TomSecretsRealmHeadLog {
  /// The log of [client]'s [realm] in [database]; an older server's file of
  /// it under [directory] (`logs/<client>/<realm>.json`) is taken in at its
  /// first use.
  TomSecretsRealmHeadLog(
    this.database,
    this.directory,
    this.client,
    this.realm,
  );

  /// The store's database.
  final TomSecretsStoreDatabase database;

  /// The store's directory.
  final String directory;

  /// The client.
  final String client;

  /// The realm.
  final String realm;

  /// The log's key in the database: `<client>/<realm>`.
  String get key => '$client/$realm';

  final List<Uint8List> _leaves = [];
  final Map<String, int> _index = {};
  Map<String, Object?>? _sth;
  bool _migrated = false;

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  /// How old a tree head may be before it is signed again.
  static const Duration treeHeadInterval = Duration(minutes: 1);

  /// The number of leaves as last read ([sync]).
  int get size => _leaves.length;

  /// Reads the leaves other instances (or this one) appended since the last
  /// read. Every other member answers what this read gave. One read at a
  /// time: two at once would both read from the same index and keep the
  /// leaves twice.
  Future<void> sync() {
    final next = _reading.then((_) async {
      await _migrate();
      for (final leaf in await database.headLeaves(key, from: _leaves.length)) {
        _index[leaf] = _leaves.length;
        _leaves.add(tomSecretsHexBytes(leaf));
      }
    });
    _reading = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _reading = Future<void>.value();

  /// An older server's file of the log taken in once: into an empty log its
  /// leaves in order; the file kept as `.migrated` either way (a log the
  /// database holds already is the one every instance serves).
  Future<void> _migrate() async {
    if (_migrated) return;
    _migrated = true;
    final file = File(p.join(directory, 'logs', client, '$realm.json'));
    if (!file.existsSync()) return;
    final json = jsonDecode(file.readAsStringSync());
    final leaves = [
      for (final l in (json is Map ? json['leaves'] as List? : null) ?? [])
        '$l',
    ];
    if (await database.headLogSize(key) == 0) {
      for (final leaf in leaves) {
        await database.appendHeadLeaf(key, leaf);
      }
    } else if (leaves.isNotEmpty) {
      tomLog.warn(
        'store: the head log of $key is in the database already; '
        '${file.path} (${leaves.length} leaves) kept as .migrated only',
      );
    }
    file.renameSync('${file.path}.migrated');
  }

  /// The index of the leaf [leaf] (hex), or null.
  int? indexOf(String leaf) => _index[leaf];

  /// Appends the leaf [leaf] (hex) unless it is in the log; whether it was
  /// added. The log is read again after it, so [size] counts every
  /// instance's appends up to this one.
  Future<bool> append(String leaf) async {
    await sync();
    if (_index.containsKey(leaf)) return false;
    final added = await database.appendHeadLeaf(key, leaf);
    await sync();
    return added;
  }

  /// The root of the tree of the first [size] leaves (hex).
  String rootAt(int size) =>
      _hex(tomSecretsMerkleRoot(_leaves.sublist(0, size)));

  /// The signed tree head of the log as it is now, signed by [identity] for
  /// the server [server] at [now]: signed again when the log grew (at any
  /// instance) and at least every minute. Every instance signs the same
  /// size and root for the same leaves.
  Future<Map<String, Object?>> treeHead(
    TomSecretsCompositeKey identity,
    String server,
    DateTime now,
  ) async {
    await sync();
    final held = _sth;
    if (held != null &&
        held['size'] == size &&
        now.difference(DateTime.parse('${held['time']}')) < treeHeadInterval) {
      return held;
    }
    final root = rootAt(size);
    final time = now.toUtc().toIso8601String().replaceFirst(
      RegExp(r'\.\d+'),
      '',
    );
    final signature = await identity.sign(
      tomSecretsTreeHeadBytes(
        server: server,
        client: client,
        realm: realm,
        size: size,
        root: root,
        time: time,
      ),
      tomSecretsTreeHeadContext,
    );
    return _sth = {
      'server': server,
      'client': client,
      'realm': realm,
      'size': size,
      'root': root,
      'time': time,
      'signature': base64.encode(signature),
    };
  }

  /// The consistency proof from [from] leaves to [to] (hex nodes).
  List<String> consistency(int from, int to) => [
    for (final n in tomSecretsConsistencyProof(_leaves.sublist(0, to), from))
      _hex(n),
  ];

  /// The audit path of [leaf] (hex) in the tree of [to] leaves, or null
  /// when it is not among them.
  Map<String, Object?>? inclusion(String leaf, int to) {
    final index = _index[leaf];
    if (index == null || index >= to) return null;
    return {
      'leaf': leaf,
      'index': index,
      'path': [
        for (final n in tomSecretsInclusionPath(_leaves.sublist(0, to), index))
          _hex(n),
      ],
    };
  }
}
