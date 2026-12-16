// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's tenants (protocol.md 6.16): its clients with
/// their policies, states and admin lists, and their realms with their
/// storage and device lists. Kept in one JSON file of the storage
/// directory (`tenancy.json`), written whole and atomically, one change at
/// a time; no token or key is in it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'server_keys.dart';

/// A client or realm id: `[a-z0-9][a-z0-9-]{2,31}` (protocol.md 6.16).
final RegExp tomSecretsStoreIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{2,31}$');

/// A vault path inside a realm (protocol.md 6.16).
bool tomSecretsIsVaultPath(String path) {
  if (path.isEmpty || path.length > 255) return false;
  for (final segment in path.split('/')) {
    if (segment.isEmpty || segment == '.' || segment == '..') return false;
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(segment)) return false;
  }
  return true;
}

/// The storage kinds of a realm.
enum TomSecretsStorageKind {
  /// A directory the server makes.
  local,

  /// A GitHub repository the server reaches with its own token.
  github,

  /// A directory the owner maps.
  path,

  /// **[D]** The server's bucket in S3-compatible object storage
  /// (`storage.object`, protocol.md 6.24).
  object,
}

/// A client's policy (protocol.md 6.16).
final class TomSecretsClientPolicy {
  /// A policy.
  const TomSecretsClientPolicy({
    this.maxRealms = 1,
    this.storageKinds = const {TomSecretsStorageKind.local},
    this.quotaBytes,
    this.maxVaults = 256,
    this.maxBlobBytes,
    this.keepVersions,
  });

  /// From its JSON; throws [FormatException] for one that does not read.
  factory TomSecretsClientPolicy.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('policy: an object');
    int? positive(String key) {
      final v = json[key];
      if (v == null) return null;
      if (v is! int || v < 1) {
        throw FormatException('policy.$key: a positive whole number');
      }
      return v;
    }

    final kinds = json['storageKinds'];
    if (kinds is! List || kinds.isEmpty) {
      throw const FormatException('policy.storageKinds: a list');
    }
    final parsed = <TomSecretsStorageKind>{};
    for (final k in kinds) {
      final kind = TomSecretsStorageKind.values
          .where((v) => v.name == k && v != TomSecretsStorageKind.path)
          .firstOrNull;
      if (kind == null) {
        throw FormatException('policy.storageKinds: $k is no storage kind');
      }
      parsed.add(kind);
    }
    return TomSecretsClientPolicy(
      maxRealms: positive('maxRealms') ?? 1,
      storageKinds: parsed,
      quotaBytes: positive('quotaBytes'),
      maxVaults: positive('maxVaults') ?? 256,
      maxBlobBytes: positive('maxBlobBytes'),
      keepVersions: positive('keepVersions'),
    );
  }

  /// How many realms the client may have.
  final int maxRealms;

  /// The storage kinds a client admin may choose (`path` only the owner).
  final Set<TomSecretsStorageKind> storageKinds;

  /// All the client's realms' stored bytes, the kept versions included;
  /// null: no quota.
  final int? quotaBytes;

  /// Vaults per realm.
  final int maxVaults;

  /// The largest blob; null: the server's.
  final int? maxBlobBytes;

  /// Versions kept per vault in `local` and `path` realms; null: the
  /// server's.
  final int? keepVersions;

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'maxRealms': maxRealms,
    'storageKinds': [for (final k in storageKinds) k.name],
    'quotaBytes': ?quotaBytes,
    'maxVaults': maxVaults,
    'maxBlobBytes': ?maxBlobBytes,
    'keepVersions': ?keepVersions,
  };
}

/// A client's state.
enum TomSecretsClientState {
  /// Served.
  active,

  /// Every request refused.
  suspended,
}

/// A client (a tenant).
final class TomSecretsClientRecord {
  /// A client.
  TomSecretsClientRecord({
    required this.id,
    required this.name,
    required this.policy,
    this.state = TomSecretsClientState.active,
    this.admins,
    required this.created,
  });

  /// From its JSON.
  factory TomSecretsClientRecord.fromJson(Map<String, Object?> json) =>
      TomSecretsClientRecord(
        id: json['id']! as String,
        name: json['name']! as String,
        policy: TomSecretsClientPolicy.fromJson(json['policy']),
        state: TomSecretsClientState.values.byName(json['state']! as String),
        admins: (json['admins'] as Map?)?.cast<String, Object?>(),
        created: DateTime.parse(json['created']! as String),
      );

  /// Its id.
  final String id;

  /// Its name.
  String name;

  /// Its policy.
  TomSecretsClientPolicy policy;

  /// Whether it is served.
  TomSecretsClientState state;

  /// Its admin list (`tsm-store-admins-v1`, protocol.md 6.17), or null
  /// before a device was admitted.
  Map<String, Object?>? admins;

  /// When it was added.
  final DateTime created;

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'policy': policy.toJson(),
    'state': state.name,
    'admins': ?admins,
    'created': created.toUtc().toIso8601String(),
  };
}

/// **[D]** How a realm is reached (protocol.md 6.18, 6.20).
enum TomSecretsRealmMode {
  /// Through the server, and for a `github` realm also directly
  /// (parallel access).
  direct,

  /// A `github` realm only through the server: a commit the server did
  /// not make raises `outside_write`.
  serverOnly,

  /// Being moved to another storage kind: writes are refused.
  migrating,
}

/// A realm on the server.
final class TomSecretsRealmRecord {
  /// A realm.
  TomSecretsRealmRecord({
    required this.client,
    required this.id,
    required this.storage,
    this.repository,
    this.path,
    Map<String, Map<String, Object?>>? deviceLists,
    required this.created,
    this.mode = TomSecretsRealmMode.direct,
    this.root = false,
    this.adopted,
    List<Map<String, Object?>>? outsideWrites,
    Set<String>? knownOutside,
  }) : deviceLists = deviceLists ?? {},
       outsideWrites = outsideWrites ?? [],
       knownOutside = knownOutside ?? {};

  /// **[D]** This realm moved to [storage] (in [repository] for `github`,
  /// at the repository's root with [root]), its device lists kept; mode
  /// [mode].
  TomSecretsRealmRecord movedTo(
    TomSecretsStorageKind storage, {
    String? repository,
    bool root = false,
    TomSecretsRealmMode mode = TomSecretsRealmMode.direct,
  }) => TomSecretsRealmRecord(
    client: client,
    id: id,
    storage: storage,
    repository: repository,
    deviceLists: deviceLists,
    created: created,
    mode: mode,
    root: root,
  );

  /// From its JSON.
  factory TomSecretsRealmRecord.fromJson(Map<String, Object?> json) =>
      TomSecretsRealmRecord(
        client: json['client']! as String,
        id: json['id']! as String,
        storage: TomSecretsStorageKind.values.byName(
          json['storage']! as String,
        ),
        repository: json['repository'] as String?,
        path: json['path'] as String?,
        deviceLists: {
          for (final e in ((json['deviceLists'] as Map?) ?? const {}).entries)
            '${e.key}': (e.value as Map).cast<String, Object?>(),
        },
        created: DateTime.parse(json['created']! as String),
        mode:
            TomSecretsRealmMode.values
                .where((m) => m.name == json['mode'])
                .firstOrNull ??
            TomSecretsRealmMode.direct,
        root: json['root'] == true,
        adopted: json['adopted'] == null
            ? null
            : DateTime.parse(json['adopted']! as String),
        outsideWrites: [
          for (final w in (json['outsideWrites'] as List?) ?? const [])
            (w as Map).cast<String, Object?>(),
        ],
        knownOutside: {
          for (final b in (json['knownOutside'] as List?) ?? const []) '$b',
        },
      );

  /// Its client.
  final String client;

  /// Its id, unique within the client.
  final String id;

  /// Its storage kind.
  final TomSecretsStorageKind storage;

  /// `github`: `owner/name`.
  final String? repository;

  /// `path`: the directory the owner mapped.
  final String? path;

  /// The device list of each vault (`tsm-store-devices-v1`), by vault path.
  final Map<String, Map<String, Object?>> deviceLists;

  /// When it was created.
  final DateTime created;

  /// **[D]** How it is reached.
  TomSecretsRealmMode mode;

  /// **[D]** A `github` realm whose vaults are at the root of its
  /// repository (an adopted direct-access realm), not in the folder `tsm`.
  final bool root;

  /// **[D]** When an existing direct-access realm was adopted, or null.
  final DateTime? adopted;

  /// **[D]** The commits the server did not make seen while the realm was
  /// server-only (`outside_write`): `{vault, blob, seen}` each, newest
  /// last, at most [maxOutsideWrites].
  final List<Map<String, Object?>> outsideWrites;

  /// **[D]** The blobs of the heads devices had written directly when the
  /// realm became server-only: their last direct saves, which raise no
  /// `outside_write`.
  final Set<String> knownOutside;

  /// The most outside writes a realm remembers.
  static const int maxOutsideWrites = 50;

  /// Whether devices may still reach its repository directly.
  bool get parallelAccess =>
      storage == TomSecretsStorageKind.github &&
      mode != TomSecretsRealmMode.serverOnly;

  /// The handle of its GitHub token in the secret store.
  String get tokenHandle => 'github-token/$client/$id';

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'client': client,
    'id': id,
    'storage': storage.name,
    'repository': ?repository,
    'path': ?path,
    'deviceLists': deviceLists,
    'created': created.toUtc().toIso8601String(),
    if (mode != TomSecretsRealmMode.direct) 'mode': mode.name,
    if (root) 'root': true,
    'adopted': ?adopted?.toUtc().toIso8601String(),
    if (outsideWrites.isNotEmpty) 'outsideWrites': outsideWrites,
    if (knownOutside.isNotEmpty) 'knownOutside': knownOutside.toList(),
  };
}

/// An invitation's state (protocol.md 6.19).
enum TomSecretsInvitationState {
  /// Waiting for its device.
  open,

  /// Redeemed: its device was admitted.
  used,

  /// Burnt by the fifth wrong code, or its client was removed.
  burnt,

  /// Past its validity.
  expired,

  /// Revoked by the owner.
  revoked,
}

/// An invitation (protocol.md 6.19): never its link secret or code; its
/// password scalar `w` is kept sealed in the secret store under [wHandle]
/// while it is open.
final class TomSecretsInvitationRecord {
  /// An invitation.
  TomSecretsInvitationRecord({
    required this.id,
    required this.client,
    required this.created,
    required this.expires,
    this.state = TomSecretsInvitationState.open,
    this.failures = 0,
    this.code = 'digits',
    this.firstRealm,
    this.note,
    this.redeemed,
    this.ended,
    this.endReason,
    this.via = 'direct',
    this.relay,
  });

  /// From its JSON.
  factory TomSecretsInvitationRecord.fromJson(Map<String, Object?> json) =>
      TomSecretsInvitationRecord(
        id: json['invitation']! as String,
        client: json['client']! as String,
        created: DateTime.parse(json['created']! as String),
        expires: DateTime.parse(json['expires']! as String),
        state: TomSecretsInvitationState.values.byName(
          json['state']! as String,
        ),
        failures: (json['failures'] as num?)?.toInt() ?? 0,
        code: json['code'] as String? ?? 'digits',
        firstRealm: json['firstRealm'] as String?,
        note: json['note'] as String?,
        redeemed: (json['redeemed'] as Map?)?.cast<String, Object?>(),
        ended: json['ended'] == null
            ? null
            : DateTime.parse(json['ended']! as String),
        endReason: json['endReason'] as String?,
        via: json['via'] as String? ?? 'direct',
        relay: json['relay'] as String?,
      );

  /// Its id: 16 characters of lower-case base32.
  final String id;

  /// The client it admits a device of.
  final String client;

  /// When it was made.
  final DateTime created;

  /// When it ends unless redeemed.
  final DateTime expires;

  /// Its state.
  TomSecretsInvitationState state;

  /// The wrong codes so far.
  int failures;

  /// `digits` or `words`.
  final String code;

  /// The storage kind the owner chose for the client's first realm, or null
  /// (the device's choice within the policy).
  final String? firstRealm;

  /// The owner's note.
  final String? note;

  /// Once used: `{device, platform, keyId, address, at, realm}`.
  Map<String, Object?>? redeemed;

  /// When it was used, burnt, revoked or expired.
  DateTime? ended;

  /// Why it ended that way (`wrong_code`, `client_removed`, ...).
  String? endReason;

  /// How its link reaches the server: `direct` or `tunnel`.
  final String via;

  /// With [via] `tunnel`: the relay, `tsm:https://<relay>`.
  final String? relay;

  /// The handle of its `w` in the secret store.
  String get wHandle => 'invitation-w/$id';

  /// The handle of its offline admission's proof key K in the secret store
  /// (protocol.md 6.23).
  String get proofKeyHandle => 'invitation-k/$id';

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'invitation': id,
    'client': client,
    'created': created.toUtc().toIso8601String(),
    'expires': expires.toUtc().toIso8601String(),
    'state': state.name,
    'failures': failures,
    'code': code,
    'firstRealm': ?firstRealm,
    'note': ?note,
    'redeemed': ?redeemed,
    'ended': ?ended?.toUtc().toIso8601String(),
    'endReason': ?endReason,
    'via': via,
    'relay': ?relay,
  };
}

/// Every client and realm of the server.
final class TomSecretsTenancy {
  TomSecretsTenancy._(this.file, this.clients, this.realms, this.invitations);

  /// The tenancy kept in [file] (an empty one when it is not there).
  static TomSecretsTenancy load(File file) {
    if (!file.existsSync()) return TomSecretsTenancy._(file, {}, {}, {});
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final clients = {
      for (final c in (json['clients']! as List).cast<Map<String, Object?>>())
        c['id']! as String: TomSecretsClientRecord.fromJson(c),
    };
    final realms = {
      for (final r in (json['realms']! as List).cast<Map<String, Object?>>())
        '${r['client']}/${r['id']}': TomSecretsRealmRecord.fromJson(r),
    };
    final invitations = {
      for (final i
          in ((json['invitations'] as List?) ?? const [])
              .cast<Map<String, Object?>>())
        i['invitation']! as String: TomSecretsInvitationRecord.fromJson(i),
    };
    return TomSecretsTenancy._(file, clients, realms, invitations);
  }

  /// The file.
  final File file;

  /// The clients by id.
  final Map<String, TomSecretsClientRecord> clients;

  /// The realms by `<client>/<realm>`.
  final Map<String, TomSecretsRealmRecord> realms;

  /// The invitations by id.
  final Map<String, TomSecretsInvitationRecord> invitations;

  Future<void> _last = Future.value();

  /// The realm [realm] of [client], or null.
  TomSecretsRealmRecord? realm(String client, String realm) =>
      realms['$client/$realm'];

  /// The realms of [client].
  List<TomSecretsRealmRecord> realmsOf(String client) => [
    for (final r in realms.values)
      if (r.client == client) r,
  ];

  /// Runs [change] alone (one change at a time) and writes the file after
  /// it.
  Future<T> change<T>(FutureOr<T> Function() change) {
    final result = _last.then((_) async {
      final value = await change();
      await _save();
      return value;
    });
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _save() async {
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'version': 1,
        'clients': [for (final c in clients.values) c.toJson()],
        'realms': [for (final r in realms.values) r.toJson()],
        'invitations': [for (final i in invitations.values) i.toJson()],
      }),
      flush: true,
    );
    await tomSecretsOwnerOnly(temp.path);
    temp.renameSync(file.path);
  }
}
