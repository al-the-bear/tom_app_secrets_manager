// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's settings: the `store:`, `owner:` and `storage:`
/// sections of the server's configuration (protocol.md 6.16 to 6.18).
library;

import '../config.dart' show TomSecretsRelayConfigException;

/// The tsm server's store settings.
final class TomSecretsStoreConfig {
  /// The settings; every argument has its default.
  const TomSecretsStoreConfig({
    this.enabled = true,
    this.directory,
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
  });

  /// The settings of the configuration's `store`, `owner` and `storage`
  /// sections (null: defaults).
  factory TomSecretsStoreConfig.fromMaps({
    Map<Object?, Object?>? store,
    Map<Object?, Object?>? owner,
    Map<Object?, Object?>? storage,
  }) {
    const d = TomSecretsStoreConfig();
    final s = store ?? const {};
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
      enabled: flag(s, 'enabled', d.enabled),
      directory: g['directory']?.toString(),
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
      ownerLoopbackOnly: flag(o, 'loopbackOnly', d.ownerLoopbackOnly),
    );
  }

  /// Whether the server keeps vaults at all.
  final bool enabled;

  /// Where the store keeps its keys, tenancy and realms (`storage.directory`);
  /// null: `store` below the relay's storage directory.
  final String? directory;

  /// Versions kept per vault in `local` and `path` realms, unless a
  /// client's policy says fewer.
  final int keepVersions;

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

  /// Owner requests only on the loopback address.
  final bool ownerLoopbackOnly;

  /// How far a signed request's time may be from the server's.
  final Duration requestClockSkew;
}
