// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** K3 (protocol.md 6.26): the server's owner as a set of owner keys
/// with a threshold, and the owner requests waiting for signatures.
///
/// - The set is kept in `keys/owner-set.json`: made at the first start from
///   `owner.keys` and `owner.threshold` (or `owner.publicKey`, or the owner
///   key the server made), changed only by `owner.keys.set` meeting the old
///   threshold. A server with one owner key is a set of one, threshold 1.
/// - A request that reads needs one owner signature; one that changes
///   anything needs `threshold` signatures of different keys. With fewer it
///   is kept as a proposal (in the store's database, `tsm_owner_proposal`,
///   where every instance finds it) for 7 days, until `owner.cosign` adds the signatures still needed; the
///   last one applies it.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_core_pqc/tom_core_pqc.dart' show tomPqcIdentityKeyLength;

import '../config.dart' show TomSecretsRelayConfigException;
import 'server_keys.dart';
import 'store_database.dart';

/// The file of the owner set in the keys directory.
const String tomSecretsOwnerSetFile = 'owner-set.json';

/// The file a server before the database kept the waiting owner requests
/// in (the store directory); taken into the database at the start.
const String tomSecretsOwnerProposalsFile = 'owner-proposals.json';

/// The most owner keys a set holds.
const int tomSecretsMaxOwnerKeys = 8;

/// The most owner proposals waiting at once on a server (protocol.md 11).
const int tomSecretsMaxOwnerProposals = 64;

/// How long a proposal waits for its signatures.
const Duration tomSecretsProposalLifetime = Duration(days: 7);

/// The owner requests that only read; every other one changes something.
/// `owner.backup.run` reads the store and writes an export outside it, so
/// one owner key starts it whatever the threshold (protocol.md 6.25).
const Set<String> tomSecretsOwnerReadRequests = {
  'owner.clients',
  'owner.realms',
  'owner.invites',
  'owner.proposals',
  'owner.backups',
  'owner.backup.run',
  'owner.audit',
};

/// One owner key of the set.
final class TomSecretsOwnerKey {
  /// The key [publicKey] named [label].
  TomSecretsOwnerKey(this.label, this.publicKey);

  /// Who holds it (`operator`, `client`, ...).
  final String label;

  /// The composite public key.
  final Uint8List publicKey;

  /// Its fingerprint.
  String get fingerprint => tomSecretsKeyFingerprint(publicKey);

  /// As the set file and the answers write it.
  Map<String, Object?> toJson() => {
    'label': label,
    'publicKey': base64.encode(publicKey),
    'fingerprint': fingerprint,
  };
}

/// The owner keys and the threshold.
final class TomSecretsOwnerSet {
  /// [keys] with [threshold]; checked by [check].
  TomSecretsOwnerSet(this.keys, this.threshold);

  /// The owner keys.
  final List<TomSecretsOwnerKey> keys;

  /// The signatures of different keys a change needs.
  final int threshold;

  /// The key of [fingerprint], or null.
  TomSecretsOwnerKey? byFingerprint(String fingerprint) =>
      keys.where((k) => k.fingerprint == fingerprint).firstOrNull;

  /// The set read from its JSON ([path] names it in an error).
  factory TomSecretsOwnerSet.fromJson(Object? json, {String path = 'owner'}) {
    if (json is! Map || json['keys'] is! List) {
      throw TomSecretsRelayConfigException(path, 'keys and threshold');
    }
    final keys = <TomSecretsOwnerKey>[];
    var i = 0;
    for (final k in json['keys'] as List) {
      i++;
      if (k is! Map) {
        throw TomSecretsRelayConfigException(
          '$path.keys',
          'entry $i: {label, publicKey} is expected',
        );
      }
      final label = k['label']?.toString() ?? '';
      final Uint8List key;
      try {
        key = base64.decode('${k['publicKey']}');
      } on FormatException {
        throw TomSecretsRelayConfigException(
          '$path.keys',
          'entry $i ($label): the public key is no base64',
        );
      }
      keys.add(TomSecretsOwnerKey(label, key));
    }
    final threshold = json['threshold'] is int
        ? json['threshold'] as int
        : int.tryParse('${json['threshold'] ?? 1}') ?? 0;
    return TomSecretsOwnerSet(keys, threshold)..check(path: path);
  }

  /// Refuses a set that is empty, larger than [tomSecretsMaxOwnerKeys],
  /// names a key twice or a label twice, holds a key that is no composite
  /// public key, or whose threshold is below 1 or above the keys.
  void check({String path = 'owner'}) {
    if (keys.isEmpty || keys.length > tomSecretsMaxOwnerKeys) {
      throw TomSecretsRelayConfigException(
        '$path.keys',
        '1 to $tomSecretsMaxOwnerKeys owner keys are expected, not '
            '${keys.length}',
      );
    }
    for (final k in keys) {
      if (k.label.isEmpty ||
          !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(k.label)) {
        throw TomSecretsRelayConfigException(
          '$path.keys',
          'a label (letters, digits, ., _ and -, at most 64) is expected, '
              'not "${k.label}"',
        );
      }
      if (k.publicKey.length != tomPqcIdentityKeyLength) {
        throw TomSecretsRelayConfigException(
          '$path.keys',
          '${k.label}: a composite public key of '
              '$tomPqcIdentityKeyLength bytes is expected',
        );
      }
    }
    if (keys.map((k) => k.fingerprint).toSet().length != keys.length) {
      throw TomSecretsRelayConfigException('$path.keys', 'a key twice');
    }
    if (keys.map((k) => k.label).toSet().length != keys.length) {
      throw TomSecretsRelayConfigException('$path.keys', 'a label twice');
    }
    if (threshold < 1 || threshold > keys.length) {
      throw TomSecretsRelayConfigException(
        '$path.threshold',
        '1 to ${keys.length} is expected, not $threshold',
      );
    }
  }

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'version': 1,
    'keys': [for (final k in keys) k.toJson()],
    'threshold': threshold,
  };

  /// Whether [other] holds the same keys and threshold.
  bool sameAs(TomSecretsOwnerSet other) =>
      threshold == other.threshold &&
      keys
          .map((k) => '${k.label}=${k.fingerprint}')
          .toSet()
          .containsAll(other.keys.map((k) => '${k.label}=${k.fingerprint}')) &&
      keys.length == other.keys.length;

  /// The set kept in [keysDirectory], or null before the first start.
  static TomSecretsOwnerSet? load(String keysDirectory) {
    final file = File(p.join(keysDirectory, tomSecretsOwnerSetFile));
    if (!file.existsSync()) return null;
    return TomSecretsOwnerSet.fromJson(
      jsonDecode(file.readAsStringSync()),
      path: file.path,
    );
  }

  /// Writes it to [keysDirectory].
  Future<void> save(String keysDirectory) async {
    final file = File(p.join(keysDirectory, tomSecretsOwnerSetFile));
    final temp = File('${file.path}.tmp')
      ..writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(toJson())}\n',
        flush: true,
      );
    await tomSecretsOwnerOnly(temp.path);
    temp.renameSync(file.path);
  }
}

/// An owner request waiting for signatures.
final class TomSecretsOwnerProposal {
  /// The proposal [id] of the request [body], signed over its [nonce] and
  /// [time], with the [signatures] so far.
  TomSecretsOwnerProposal({
    required this.id,
    required this.body,
    required this.nonce,
    required this.time,
    required this.signatures,
    required this.proposedBy,
    required this.created,
    required this.expires,
  });

  /// From its JSON.
  factory TomSecretsOwnerProposal.fromJson(Map<String, Object?> j) =>
      TomSecretsOwnerProposal(
        id: j['id']! as String,
        body: j['body']! as String,
        nonce: j['nonce']! as String,
        time: j['time']! as String,
        signatures: (j['signatures']! as Map).cast<String, String>(),
        proposedBy: j['proposedBy']! as String,
        created: DateTime.parse(j['created']! as String),
        expires: DateTime.parse(j['expires']! as String),
      );

  /// The proposal's id.
  final String id;

  /// The request's JSON text.
  final String body;

  /// The envelope's nonce and time, which every signature covers.
  final String nonce;

  /// See [nonce].
  final String time;

  /// The signatures so far: owner key fingerprint to base64 signature.
  final Map<String, String> signatures;

  /// The fingerprint of the key that proposed it.
  final String proposedBy;

  /// When it was proposed.
  final DateTime created;

  /// When it is dropped.
  final DateTime expires;

  /// The request.
  Map<String, Object?> get request =>
      (jsonDecode(body) as Map).cast<String, Object?>();

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'id': id,
    'body': body,
    'nonce': nonce,
    'time': time,
    'signatures': signatures,
    'proposedBy': proposedBy,
    'created': created.toUtc().toIso8601String(),
    'expires': expires.toUtc().toIso8601String(),
  };
}

/// The waiting owner requests, kept in the store's database
/// (`tsm_owner_proposal`, protocol.md 6.24, 6.26), so every instance of the
/// server finds and cosigns them.
final class TomSecretsOwnerProposals {
  /// The proposals of [database].
  TomSecretsOwnerProposals(this.database);

  /// The store's database.
  final TomSecretsStoreDatabase database;

  /// The proposals not expired at [now], oldest first; the expired ones
  /// are dropped.
  Future<List<TomSecretsOwnerProposal>> open(DateTime now) async => [
    for (final j in await database.ownerProposals(now))
      TomSecretsOwnerProposal.fromJson(j),
  ]..sort((a, b) => a.created.compareTo(b.created));

  /// The proposal [id] when it is there and not expired at [now].
  Future<TomSecretsOwnerProposal?> find(String id, DateTime now) async {
    final json = await database.ownerProposal(id, now);
    return json == null ? null : TomSecretsOwnerProposal.fromJson(json);
  }

  /// Keeps a new proposal of [body] signed by [signatures].
  Future<TomSecretsOwnerProposal> add({
    required String body,
    required String nonce,
    required String time,
    required Map<String, String> signatures,
    required DateTime now,
  }) async {
    // 16 characters of lower-case base32 (80 random bits), the id
    // owner.proposal's schema names.
    const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
    final r = Random.secure();
    final id = [for (var i = 0; i < 16; i++) alphabet[r.nextInt(32)]].join();
    final proposal = TomSecretsOwnerProposal(
      id: id,
      body: body,
      nonce: nonce,
      time: time,
      signatures: Map.of(signatures),
      proposedBy: signatures.keys.first,
      created: now,
      expires: now.add(tomSecretsProposalLifetime),
    );
    await database.putOwnerProposal(proposal.toJson(), onlyNew: true);
    return proposal;
  }

  /// Saves the signatures [proposal] holds now.
  Future<void> update(TomSecretsOwnerProposal proposal) =>
      database.putOwnerProposal(proposal.toJson());

  /// Drops [id]; whether it was there (of two instances dropping it, only
  /// one is told so).
  Future<bool> remove(String id) => database.deleteOwnerProposal(id);

  /// Drops every proposal (the owner set changed: their signatures were
  /// made under the old one).
  Future<int> clear() => database.clearOwnerProposals();

  /// Takes the proposals of the file a server before the database kept
  /// them in (`owner-proposals.json` in the store directory) into the
  /// database, and keeps the file as `owner-proposals.json.migrated`;
  /// answers how many were taken. Nothing when the file is not there; a
  /// proposal the database holds already (or one expired at [now]) is left
  /// as it is.
  Future<int> migrateFile(File file, DateTime now) async {
    if (!file.existsSync()) return 0;
    final json = jsonDecode(file.readAsStringSync());
    var taken = 0;
    if (json is Map && json['proposals'] is List) {
      for (final e in json['proposals'] as List) {
        final proposal = TomSecretsOwnerProposal.fromJson(
          (e as Map).cast<String, Object?>(),
        );
        if (!proposal.expires.isAfter(now)) continue;
        if (await database.putOwnerProposal(proposal.toJson(), onlyNew: true)) {
          taken++;
        }
      }
    }
    file.renameSync('${file.path}.migrated');
    return taken;
  }
}
