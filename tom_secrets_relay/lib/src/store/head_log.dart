// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A realm's head log on the server (protocol.md 6.21): the leaf
/// hashes of every write record and device-signed head the server accepted,
/// append-only, kept in `logs/<client>/<realm>.json` under the store's
/// directory, each leaf once; the tree head signed with the server's
/// identity key after every append and at least every minute; the audit
/// and consistency paths a device checks.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'server_keys.dart';

/// The head log of one realm.
final class TomSecretsRealmHeadLog {
  TomSecretsRealmHeadLog._(this._file, this.client, this.realm, this._leaves)
    : _index = {for (var i = 0; i < _leaves.length; i++) _hex(_leaves[i]): i};

  /// The log of [client]'s [realm] kept under [directory] (the store's).
  factory TomSecretsRealmHeadLog.open(
    String directory,
    String client,
    String realm,
  ) {
    final file = File(p.join(directory, 'logs', client, '$realm.json'));
    final leaves = <Uint8List>[];
    if (file.existsSync()) {
      final json = jsonDecode(file.readAsStringSync());
      for (final l in (json is Map ? json['leaves'] as List? : null) ?? []) {
        leaves.add(tomSecretsHexBytes('$l'));
      }
    }
    return TomSecretsRealmHeadLog._(file, client, realm, leaves);
  }

  final File _file;

  /// The client.
  final String client;

  /// The realm.
  final String realm;

  final List<Uint8List> _leaves;
  final Map<String, int> _index;
  Map<String, Object?>? _sth;

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  /// How old a tree head may be before it is signed again.
  static const Duration treeHeadInterval = Duration(minutes: 1);

  /// The number of leaves.
  int get size => _leaves.length;

  /// The index of the leaf [leaf] (hex), or null.
  int? indexOf(String leaf) => _index[leaf];

  /// Appends the leaf [leaf] (hex) unless it is in the log; whether it was
  /// added.
  bool append(String leaf) {
    if (_index.containsKey(leaf)) return false;
    _index[leaf] = _leaves.length;
    _leaves.add(tomSecretsHexBytes(leaf));
    _sth = null;
    _file.parent.createSync(recursive: true);
    final temp = File('${_file.path}.tmp')
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'leaves': [for (final l in _leaves) _hex(l)],
        }),
        flush: true,
      );
    temp.renameSync(_file.path);
    return true;
  }

  /// The root of the tree of the first [size] leaves (hex).
  String rootAt(int size) =>
      _hex(tomSecretsMerkleRoot(_leaves.sublist(0, size)));

  /// The signed tree head of the log as it is, signed by [identity] for the
  /// server [server] at [now] (made again after an append).
  Future<Map<String, Object?>> treeHead(
    TomSecretsCompositeKey identity,
    String server,
    DateTime now,
  ) async {
    final held = _sth;
    // A fresh tree head after every append, and at least every minute: a
    // device sees how recent the log it checks against is.
    if (held != null &&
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
