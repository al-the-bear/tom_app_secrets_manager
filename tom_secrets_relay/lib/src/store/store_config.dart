// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's settings: the `store:`, `owner:` and `storage:`
/// sections of the server's configuration (protocol.md 6.16 to 6.18).
library;

import 'dart:io' show Platform;

import 'package:tom_secrets_age/tom_secrets_age.dart'
    show TomSecretsAgeRecipient;

import '../config.dart' show TomSecretsRelayConfigException;
import 'key_wrap.dart';
import 'object_storage.dart';
import 'owner_set.dart';

/// The tsm server's store settings.
final class TomSecretsStoreConfig {
  /// The settings; every argument has its default.
  const TomSecretsStoreConfig({
    this.enabled = false,
    this.directory,
    this.keysDirectory,
    this.keepVersions = 20,
    this.maxBlobBytes = 64 * 1024 * 1024,
    this.challengeLifetime = const Duration(seconds: 60),
    this.sessionLifetime = const Duration(minutes: 15),
    this.challengesPerMinute = 60,
    this.requestsPerMinute = 1200,
    this.invitationOpensPerHour = 10,
    this.uploadLifetime = const Duration(hours: 1),
    this.ownerPublicKey,
    this.ownerLoopbackOnly = false,
    this.requestClockSkew = const Duration(minutes: 5),
    this.tunnelRelay,
    this.tunnelToken,
    this.tunnelMaxBackoff = const Duration(seconds: 60),
    this.object,
    this.ownerKeys,
    this.kms,
    this.githubApi,
    this.watchInterval = const Duration(seconds: 60),
    this.database = const {},
    this.backupDirectory,
    this.backupKeep = 7,
    this.backupRecipients = const [],
    this.backupObject,
    this.awsStsRegions = const {'us-east-1'},
    this.awsStsEndpoints,
    this.confidential = const TomSecretsConfidentialReleaseConfig(),
  });

  /// These settings with the data source [database] (the `database:`
  /// section).
  TomSecretsStoreConfig withDatabase(Map<String, dynamic> database) =>
      TomSecretsStoreConfig(
        enabled: enabled,
        directory: directory,
        keysDirectory: keysDirectory,
        keepVersions: keepVersions,
        maxBlobBytes: maxBlobBytes,
        challengeLifetime: challengeLifetime,
        sessionLifetime: sessionLifetime,
        challengesPerMinute: challengesPerMinute,
        requestsPerMinute: requestsPerMinute,
        invitationOpensPerHour: invitationOpensPerHour,
        uploadLifetime: uploadLifetime,
        ownerPublicKey: ownerPublicKey,
        ownerLoopbackOnly: ownerLoopbackOnly,
        requestClockSkew: requestClockSkew,
        tunnelRelay: tunnelRelay,
        tunnelToken: tunnelToken,
        tunnelMaxBackoff: tunnelMaxBackoff,
        object: object,
        ownerKeys: ownerKeys,
        kms: kms,
        githubApi: githubApi,
        watchInterval: watchInterval,
        database: database,
        backupDirectory: backupDirectory,
        backupKeep: backupKeep,
        backupRecipients: backupRecipients,
        backupObject: backupObject,
        awsStsRegions: awsStsRegions,
        awsStsEndpoints: awsStsEndpoints,
        confidential: confidential,
      );

  /// The settings of the configuration's `store`, `owner` and `storage`
  /// sections (null: defaults).
  factory TomSecretsStoreConfig.fromMaps({
    Map<Object?, Object?>? store,
    Map<Object?, Object?>? owner,
    Map<Object?, Object?>? storage,
    Map<Object?, Object?>? tunnel,
    Map<Object?, Object?>? keys,
    Map<Object?, Object?>? database,
  }) {
    const d = TomSecretsStoreConfig();
    final db = <String, dynamic>{
      for (final e in (database ?? const {}).entries) '${e.key}': e.value,
    };
    final dbType = db['type']?.toString();
    if (dbType != null &&
        !const {
          'sqlite',
          'mariadb',
          'mariadb_xa',
          'postgresql',
          'postgresql_xa',
        }.contains(dbType)) {
      throw TomSecretsRelayConfigException(
        'database.type',
        'sqlite, mariadb or postgresql is expected, not "$dbType"',
      );
    }
    final t = tunnel ?? const {};
    final relay = t['relay']?.toString();
    if (relay != null && !RegExp(r'^tsm:https?://[^/]+/?$').hasMatch(relay)) {
      throw TomSecretsRelayConfigException(
        'tunnel.relay',
        'a relay server, tsm:https://<host>[:<port>], is expected, not '
            '"$relay"',
      );
    }
    final s = store ?? const {};
    final githubApi = s['githubApi']?.toString();
    if (githubApi != null) {
      final u = Uri.tryParse(githubApi);
      final loopback =
          u != null &&
          (u.host == '127.0.0.1' || u.host == 'localhost' || u.host == '::1');
      if (u == null ||
          u.host.isEmpty ||
          !(u.scheme == 'https' || (u.scheme == 'http' && loopback))) {
        throw TomSecretsRelayConfigException(
          'store.githubApi',
          'the GitHub API address, https://<host>[/api/v3] (http only on '
              'the loopback address), is expected, not "$githubApi"',
        );
      }
    }
    final awsStsRegions = _strings(s['awsStsRegions'], 'store.awsStsRegions');
    for (final r in awsStsRegions) {
      if (!RegExp(r'^[a-z]{2}(-[a-z]+)+-\d$').hasMatch(r)) {
        throw TomSecretsRelayConfigException(
          'store.awsStsRegions',
          'an AWS region such as us-east-1 or eu-central-1 is expected, not '
              '"$r"',
        );
      }
    }
    final awsStsEndpoints = s['awsStsEndpoints'] == null
        ? null
        : {
            for (final e in _strings(
              s['awsStsEndpoints'],
              'store.awsStsEndpoints',
            ))
              _stsEndpoint(e),
          };
    final o = owner ?? const {};
    final g = storage ?? const {};
    int number(Map<Object?, Object?> m, String path, String key, int def) {
      final v = m[key];
      if (v == null) return def;
      final n = v is int ? v : int.tryParse('$v');
      if (n == null || n <= 0) {
        throw TomSecretsRelayConfigException(
          '$path.$key',
          'a positive whole number is expected, not "$v"',
        );
      }
      return n;
    }

    bool flag(Map<Object?, Object?> m, String key, bool def) {
      final v = m[key];
      if (v == null) return def;
      if (v is bool) return v;
      if (v == 'true' || v == 'false') return v == 'true';
      throw TomSecretsRelayConfigException(key, 'true or false is expected');
    }

    return TomSecretsStoreConfig(
      githubApi: githubApi,
      awsStsRegions: awsStsRegions.isEmpty ? d.awsStsRegions : awsStsRegions,
      awsStsEndpoints: awsStsEndpoints,
      confidential: TomSecretsConfidentialReleaseConfig.fromMap(
        switch (s['confidential']) {
          null => null,
          final Map m => m.cast<Object?, Object?>(),
          final v => throw TomSecretsRelayConfigException(
            'store.confidential',
            'a map (kds, pcs, pcsRootCrl, amdArks, tdxRoots) is expected, '
                'not "$v"',
          ),
        },
      ),
      watchInterval: Duration(
        seconds: number(s, 'store', 'watchSeconds', d.watchInterval.inSeconds),
      ),
      database: db,
      backupDirectory: s['backupDirectory']?.toString(),
      backupKeep: number(s, 'store', 'backupKeep', d.backupKeep),
      backupRecipients: _recipients(s['backupRecipients']),
      backupObject: TomSecretsObjectStorageConfig.fromMap(
        switch (s['backupObject']) {
          null => null,
          final Map m => m.cast<Object?, Object?>(),
          final v => throw TomSecretsRelayConfigException(
            'store.backupObject',
            'a map (endpoint, region, pathStyle, credentials) is expected, '
                'not "$v"',
          ),
        },
        path: 'store.backupObject',
        bucketRequired: false,
      ),
      enabled: flag(s, 'enabled', d.enabled),
      directory: g['directory']?.toString(),
      keysDirectory: g['keysDirectory']?.toString(),
      object: TomSecretsObjectStorageConfig.fromMap(switch (g['object']) {
        null => null,
        final Map m => m.cast<Object?, Object?>(),
        final v => throw TomSecretsRelayConfigException(
          'storage.object',
          'a map (endpoint, bucket, region, pathStyle, credentials) is '
              'expected, not "$v"',
        ),
      }),
      keepVersions: number(s, 'store', 'keepVersions', d.keepVersions),
      maxBlobBytes: number(s, 'store', 'maxBlobBytes', d.maxBlobBytes),
      challengeLifetime: Duration(
        seconds: number(
          s,
          'store',
          'challengeSeconds',
          d.challengeLifetime.inSeconds,
        ),
      ),
      sessionLifetime: Duration(
        minutes: number(
          s,
          'store',
          'sessionMinutes',
          d.sessionLifetime.inMinutes,
        ),
      ),
      challengesPerMinute: number(
        s,
        'store',
        'challengesPerMinute',
        d.challengesPerMinute,
      ),
      requestsPerMinute: number(
        s,
        'store',
        'requestsPerMinute',
        d.requestsPerMinute,
      ),
      invitationOpensPerHour: number(
        s,
        'store',
        'invitationOpensPerHour',
        d.invitationOpensPerHour,
      ),
      ownerPublicKey: o['publicKey']?.toString(),
      ownerKeys: o['keys'] == null
          ? null
          : TomSecretsOwnerSet.fromJson({
              'keys': o['keys'],
              'threshold': o['threshold'] ?? 1,
            }, path: 'owner'),
      kms: TomSecretsKmsConfig.fromMap(keys),
      ownerLoopbackOnly: flag(o, 'loopbackOnly', d.ownerLoopbackOnly),
      tunnelRelay: relay?.replaceFirst(RegExp(r'/$'), ''),
      tunnelToken: t['token']?.toString(),
      tunnelMaxBackoff: Duration(
        seconds: number(
          t,
          'tunnel',
          'maxBackoffSeconds',
          d.tunnelMaxBackoff.inSeconds,
        ),
      ),
    );
  }

  /// Whether the server keeps vaults at all (`store.enabled`, default
  /// false): without it the server is the relay alone (pairing, approval
  /// links, mailboxes, tunnels), answers no store path and needs no owner
  /// key.
  final bool enabled;

  /// **[D]** Where `owner.backup.run` writes its exports
  /// (`store.backupDirectory`; default `backups` beside the store's
  /// directory, outside its owner-only folder, so a backup account of the
  /// host can read them through the folder's group; protocol.md 6.25).
  final String? backupDirectory;

  /// **[D]** The owner's backup recipients (`store.backupRecipients`,
  /// hybrid `age1pq1…`): a sealed backup (B3, protocol.md 6.25) is sealed
  /// to them unless the request names its own.
  final List<String> backupRecipients;

  /// **[D]** The object storage of the `object:<bucket>/<prefix>` backup
  /// targets (`store.backupObject`: endpoint, region, pathStyle,
  /// credentials; the bucket is each target's), or null.
  final TomSecretsObjectStorageConfig? backupObject;

  /// **[D]** How many exports the backup folder keeps
  /// (`store.backupKeep`, default 7): the oldest go after each backup.
  final int backupKeep;

  /// Where the store keeps its keys, tenancy and realms (`storage.directory`);
  /// null: `store` below the relay's storage directory.
  final String? directory;

  /// **[D]** Where the server's key files are (`storage.keysDirectory`);
  /// null: `keys` in the store's directory. Several instances of one store
  /// take the same keys from a folder of their own, e.g. a Kubernetes
  /// Secret mounted read-only.
  final String? keysDirectory;

  /// The key folder of a store whose directory is [storeDirectory].
  String keysDirectoryOf(String storeDirectory) =>
      keysDirectory ?? '$storeDirectory${Platform.pathSeparator}keys';

  /// **[D]** The server's bucket for `object` realms (`storage.object`,
  /// protocol.md 6.24), or null: the server keeps no `object` realm.
  final TomSecretsObjectStorageConfig? object;

  /// Versions kept per vault in `local`, `path` and `object` realms, unless a
  /// client's policy says fewer.
  final int keepVersions;

  /// **[D]** The `database:` section: the SQL data source of the store's
  /// tenancy, secrets and nonces, in `tom_core_server`'s data-source
  /// settings (`type`: `sqlite`, the default, with `databaseName` a file in
  /// the store's directory, `store.sqlite` unless named; `mariadb` or
  /// `postgresql` with `host`, `port`, `databaseName`, `username`,
  /// `password`, for several instances, protocol.md 6.24).
  final Map<String, dynamic> database;

  /// **[D]** The GitHub API the `github` realms are reached through
  /// **[D]** The STS regions an AWS identity proof of the tenant key service
  /// may be signed for (`store.awsStsRegions`, protocol.md 6.33; default
  /// `us-east-1`, the global endpoint).
  final Set<String> awsStsRegions;

  /// **[D]** The STS endpoints such a proof may be sent to
  /// (`store.awsStsEndpoints`; null: the regions' own,
  /// `https://sts.amazonaws.com/` and `https://sts.<region>.amazonaws.com/`).
  /// A proof naming any other endpoint is refused before anything is sent.
  final Set<Uri>? awsStsEndpoints;

  /// **[D]** Where a confidential server's evidence is checked against
  /// (`store.confidential`, protocol.md 6.11).
  final TomSecretsConfidentialReleaseConfig confidential;

  /// (`store.githubApi`): GitHub Enterprise Server's `https://<host>/api/v3`;
  /// null: `https://api.github.com`.
  final String? githubApi;

  /// **[D]** How often a subscribed `github` realm's repository is asked
  /// for its head (`store.watchSeconds`, default 60; protocol.md 6.20): a
  /// commit the server did not make is pushed to the subscribed devices
  /// within this time. A conditional request: an unchanged head costs no
  /// GitHub quota.
  final Duration watchInterval;

  /// The largest blob, unless a client's policy says less.
  final int maxBlobBytes;

  /// How long a challenge's nonce lives (it is single use).
  final Duration challengeLifetime;

  /// How long a store session lives.
  final Duration sessionLifetime;

  /// Challenges one address may ask for in a minute.
  final int challengesPerMinute;

  /// Requests one session may make in a minute.
  final int requestsPerMinute;

  /// Redemption connections (`/v1/invite/<invitation>`) one address may
  /// open in an hour, refused or not (protocol.md 6.19).
  final int invitationOpensPerHour;

  /// How long an upload waits for the write that takes it.
  final Duration uploadLifetime;

  /// The owner's composite public key (base64) when the owner key is kept
  /// elsewhere; null: the server makes and keeps it.
  final String? ownerPublicKey;

  /// **[D]** The owner keys and threshold of `owner.keys` /
  /// `owner.threshold` (K3, protocol.md 6.26): taken at the first start;
  /// later the set kept in the store's `keys/owner-set.json` wins.
  final TomSecretsOwnerSet? ownerKeys;

  /// **[D]** The KMS key the server's key files are wrapped by (`keys.kms`,
  /// K4), or null: kept in the clear.
  final TomSecretsKmsConfig? kms;

  /// Owner requests only on the loopback address.
  final bool ownerLoopbackOnly;

  /// **[D]** The relay the server keeps its outbound tunnel to
  /// (`tunnel.relay`, `tsm:https://<relay>`, protocol.md 6.22 R3), or null.
  final String? tunnelRelay;

  /// The relay's instance token the tunnel registers with
  /// (`tunnel.token`).
  final String? tunnelToken;

  /// The longest wait before the tunnel connects again
  /// (`tunnel.maxBackoffSeconds`; 1, 2, 4 ... up to it).
  final Duration tunnelMaxBackoff;

  /// The address of this server through its tunnel,
  /// `tunnel+https://<relay>/<server>` for the server id [server], or null
  /// without a tunnel.
  String? tunnelAddress(String server) => tunnelRelay == null
      ? null
      : 'tunnel+${tunnelRelay!.substring('tsm:'.length)}/$server';

  /// How far a signed request's time may be from the server's.
  final Duration requestClockSkew;
}

/// The `store.backupRecipients` list: each a hybrid `age` recipient.
List<String> _recipients(Object? v) {
  if (v == null) return const [];
  if (v is! List) {
    throw TomSecretsRelayConfigException(
      'store.backupRecipients',
      'a list of age recipients (age1pq1…) is expected',
    );
  }
  return [
    for (final r in v)
      () {
        try {
          final parsed = TomSecretsAgeRecipient.parse('$r');
          if (parsed.isHybrid) return parsed.encoded;
        } on Object {
          // Refused below.
        }
        throw TomSecretsRelayConfigException(
          'store.backupRecipients',
          'a hybrid age recipient (age1pq1…) is expected, not "$r"',
        );
      }(),
  ];
}

Set<String> _strings(Object? value, String path) => switch (value) {
  null => const {},
  final List<Object?> list => {for (final v in list) '$v'},
  final String one => {one},
  _ => throw TomSecretsRelayConfigException(path, 'a list is expected'),
};

Uri _stsEndpoint(String text) {
  final u = Uri.tryParse(text);
  final loopback =
      u != null &&
      (u.host == '127.0.0.1' || u.host == 'localhost' || u.host == '::1');
  if (u == null ||
      u.host.isEmpty ||
      !(u.scheme == 'https' || (u.scheme == 'http' && loopback))) {
    throw TomSecretsRelayConfigException(
      'store.awsStsEndpoints',
      'an STS endpoint, https://<host>/ (http only on the loopback '
          'address), is expected, not "$text"',
    );
  }
  return u.path.isEmpty ? u.replace(path: '/') : u;
}

/// **[D]** What the server checks a confidential server's evidence against
/// before it releases its slot key (`store.confidential`, protocol.md
/// 6.11): AMD's key distribution service ([kds]) and Intel's provisioning
/// certification service ([pcs], [pcsRootCrl]) for the collateral, and the
/// roots it trusts ([amdArks], product → SHA-256; [tdxRoots]), by default
/// AMD's and Intel's. Other services and roots are for a private
/// collateral cache or tests.
final class TomSecretsConfidentialReleaseConfig {
  /// The settings; null: the vendors'.
  const TomSecretsConfidentialReleaseConfig({
    this.kds,
    this.pcs,
    this.pcsRootCrl,
    this.amdArks,
    this.tdxRoots,
  });

  /// AMD's KDS.
  final Uri? kds;

  /// Intel's PCS.
  final Uri? pcs;

  /// Intel's root CA revocation list.
  final Uri? pcsRootCrl;

  /// The AMD root keys trusted.
  final Map<String, String>? amdArks;

  /// The Intel roots trusted.
  final Set<String>? tdxRoots;

  /// From `store.confidential`. Throws [TomSecretsRelayConfigException].
  static TomSecretsConfidentialReleaseConfig fromMap(Map<Object?, Object?>? m) {
    if (m == null) return const TomSecretsConfidentialReleaseConfig();
    Uri? url(String key) {
      final v = m[key];
      if (v == null) return null;
      final u = Uri.tryParse('$v');
      if (u == null || (u.scheme != 'https' && u.scheme != 'http')) {
        throw TomSecretsRelayConfigException(
          'store.confidential.$key',
          'an https URL is expected, not "$v"',
        );
      }
      return u;
    }

    final fp = RegExp(r'^[0-9a-f]{64}$');
    Map<String, String>? arks;
    if (m['amdArks'] case final Map a) {
      arks = {for (final e in a.entries) '${e.key}': '${e.value}'};
      if (arks.values.any((v) => !fp.hasMatch(v))) {
        throw const TomSecretsRelayConfigException(
          'store.confidential.amdArks',
          'product: SHA-256 fingerprint (64 hex) is expected',
        );
      }
    }
    Set<String>? roots;
    if (m['tdxRoots'] case final List r) {
      roots = {for (final v in r) '$v'};
      if (roots.any((v) => !fp.hasMatch(v))) {
        throw const TomSecretsRelayConfigException(
          'store.confidential.tdxRoots',
          'SHA-256 fingerprints (64 hex) are expected',
        );
      }
    }
    return TomSecretsConfidentialReleaseConfig(
      kds: url('kds'),
      pcs: url('pcs'),
      pcsRootCrl: url('pcsRootCrl'),
      amdArks: arks,
      tdxRoots: roots,
    );
  }
}
