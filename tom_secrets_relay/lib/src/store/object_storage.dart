// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The `object` storage kind (protocol.md 6.24): a tsm server's
/// realms in object storage — Amazon S3 and MinIO on premises through the
/// S3 API, Google Cloud Storage through its own JSON API with the server's
/// workload identity (or through the S3 API with HMAC keys) — one bucket per
/// server, each realm under `clients/<client>/realms/<realm>/`
/// (`blobs/<sha256>`, `index/<vault>.json`).
///
/// A vault's index is written with a conditional request (on S3 `If-Match`
/// on the index read, `If-None-Match: *` for a new vault; on Cloud Storage
/// `ifGenerationMatch`), so of two server instances writing the same vault
/// from the same head only one wins; the other answers `stale_base`. S3
/// requests are signed with SigV4, with the access keys kept in the server's
/// secret store or the credentials of the AWS role the server runs under;
/// Cloud Storage requests carry the OAuth token of the service account the
/// server runs as, from the metadata server, with no key kept.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart'
    show
        TomAwsCredentials,
        TomAwsRoleCredentials,
        TomCloudCredentialException,
        TomGoogleMetadataCredential;
import 'package:tom_core_server/tom_core_server.dart'
    show
        TomBlobStore,
        TomBucketBlobStore,
        TomGcsBlobStore,
        TomS3BlobStore,
        TomStorageException;

import '../config.dart' show TomSecretsRelayConfigException;
import 'realm_storage.dart';
import 'secret_store.dart';

/// The secret-store handle of the object storage's access key id.
const String tomSecretsObjectAccessKeyHandle = 'object.accessKeyId';

/// The secret-store handle of the object storage's secret access key.
const String tomSecretsObjectSecretKeyHandle = 'object.secretAccessKey';

/// Where the object storage's credentials come from.
enum TomSecretsObjectCredentials {
  /// Access keys kept in the server's secret store
  /// (`tom_secrets_relay storage object-keys`).
  keys,

  /// The AWS role the server runs under: an ECS task's or an EC2
  /// instance's.
  role,

  /// The Google Cloud service account the server runs as (a Compute Engine
  /// instance's, a GKE workload identity's, a Cloud Run service's): Cloud
  /// Storage's JSON API with the metadata server's OAuth token, no key
  /// kept.
  gcp,
}

/// The `storage.object` settings.
final class TomSecretsObjectStorageConfig {
  /// The settings.
  const TomSecretsObjectStorageConfig({
    required this.endpoint,
    required this.bucket,
    this.region = 'us-east-1',
    this.pathStyle = true,
    this.credentials = TomSecretsObjectCredentials.keys,
  });

  /// From the `storage.object` map, or null without one. [path] names the
  /// section in the messages; without [bucketRequired] (the backups'
  /// `store.backupObject`, whose bucket each target names) the bucket is
  /// left empty.
  static TomSecretsObjectStorageConfig? fromMap(
    Map<Object?, Object?>? m, {
    String path = 'storage.object',
    bool bucketRequired = true,
  }) {
    if (m == null) return null;
    String required(String key) {
      final v = m[key]?.toString();
      if (v == null || v.isEmpty) {
        throw TomSecretsRelayConfigException(
          '$path.$key',
          'is required with $path',
        );
      }
      return v;
    }

    final credentials = m['credentials']?.toString() ?? 'keys';
    final kind = TomSecretsObjectCredentials.values
        .where((k) => k.name == credentials)
        .firstOrNull;
    if (kind == null) {
      throw TomSecretsRelayConfigException(
        '$path.credentials',
        'keys, role or gcp is expected, not "$credentials"',
      );
    }
    final endpoint = Uri.tryParse(
      kind == TomSecretsObjectCredentials.gcp &&
              (m['endpoint']?.toString() ?? '').isEmpty
          ? TomGcsBlobStore.defaultEndpoint
          : required('endpoint'),
    );
    if (endpoint == null ||
        !(endpoint.isScheme('https') || endpoint.isScheme('http')) ||
        endpoint.host.isEmpty) {
      throw TomSecretsRelayConfigException(
        '$path.endpoint',
        'an http(s) address is expected, not "${m['endpoint']}"',
      );
    }
    final bucket = bucketRequired
        ? required('bucket')
        : (m['bucket']?.toString() ?? '');
    if (bucketRequired && !tomSecretsIsBucketName(bucket)) {
      throw TomSecretsRelayConfigException(
        '$path.bucket',
        'a bucket name (3 to 63 lower-case letters, digits, dots and '
            'hyphens) is expected, not "$bucket"',
      );
    }
    final style = m['pathStyle'];
    if (style != null &&
        style is! bool &&
        style != 'true' &&
        style != 'false') {
      throw TomSecretsRelayConfigException(
        '$path.pathStyle',
        'true or false is expected',
      );
    }
    return TomSecretsObjectStorageConfig(
      endpoint: endpoint,
      bucket: bucket,
      region: m['region']?.toString() ?? 'us-east-1',
      pathStyle: style == null ? true : style == true || style == 'true',
      credentials: kind,
    );
  }

  /// **[D]** These settings with the bucket [bucket] (a backup target's).
  TomSecretsObjectStorageConfig withBucket(String bucket) =>
      TomSecretsObjectStorageConfig(
        endpoint: endpoint,
        bucket: bucket,
        region: region,
        pathStyle: pathStyle,
        credentials: credentials,
      );

  /// The service root, without the bucket (with `gcp`
  /// `https://storage.googleapis.com` unless set).
  final Uri endpoint;

  /// The server's bucket.
  final String bucket;

  /// The region the signatures name (`auto` for Google Cloud Storage
  /// through its S3 API); not used with `gcp`.
  final String region;

  /// `<endpoint>/<bucket>/<key>` (MinIO, most self-hosted stores) rather
  /// than `<bucket>.<endpoint host>/<key>`; not used with `gcp`.
  final bool pathStyle;

  /// Where the credentials come from.
  final TomSecretsObjectCredentials credentials;
}

/// **[D]** Whether [name] is a bucket name: 3 to 63 lower-case letters,
/// digits, dots and hyphens, starting and ending with a letter or digit.
bool tomSecretsIsBucketName(String name) =>
    RegExp(r'^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$').hasMatch(name);

/// The secret-store handles of the backups' object storage access keys
/// (`tom_secrets_relay storage backup-keys`).
const String tomSecretsBackupAccessKeyHandle = 'backup.accessKeyId';

/// See [tomSecretsBackupAccessKeyHandle].
const String tomSecretsBackupSecretKeyHandle = 'backup.secretAccessKey';

/// A store that cannot be used at start: no bucket, refused credentials,
/// no keys kept.
final class TomSecretsObjectStorageException implements Exception {
  /// The exception with [message].
  const TomSecretsObjectStorageException(this.message);

  /// What is wrong and what to do.
  final String message;

  @override
  String toString() => 'object storage: $message';
}

/// The server's object store for [config]: its credentials read from
/// [secrets] (or the AWS role, [environment] naming a container endpoint;
/// or the Google Cloud service account, [environment] naming a metadata
/// server in `GCE_METADATA_HOST`), the bucket checked (a missing bucket,
/// refused credentials or no token throw
/// [TomSecretsObjectStorageException]), and [warn] told when the bucket
/// keeps no versions.
///
/// **[D]** A backup target's store ([forBackup]) takes its keys from the
/// backup handles ([tomSecretsBackupAccessKeyHandle]), else from the
/// environment (`TSM_BACKUP_ACCESS_KEY_ID`, `TSM_BACKUP_SECRET_ACCESS_KEY`:
/// a restore on a new host), and skips the conditional-write probe and the
/// versioning warning.
Future<TomBucketBlobStore> tomSecretsOpenObjectStore(
  TomSecretsObjectStorageConfig config,
  TomSecretsServerSecretStore? secrets, {
  Map<String, String>? environment,
  http.Client? client,
  void Function(String warning)? warn,
  bool forBackup = false,
}) async {
  final TomBucketBlobStore store;
  final env = environment ?? Platform.environment;
  switch (config.credentials) {
    case TomSecretsObjectCredentials.keys:
      var id = await secrets?.read(
        forBackup
            ? tomSecretsBackupAccessKeyHandle
            : tomSecretsObjectAccessKeyHandle,
      );
      var secret = await secrets?.read(
        forBackup
            ? tomSecretsBackupSecretKeyHandle
            : tomSecretsObjectSecretKeyHandle,
      );
      if (forBackup && (id == null || secret == null)) {
        id = env['TSM_BACKUP_ACCESS_KEY_ID'];
        secret = env['TSM_BACKUP_SECRET_ACCESS_KEY'];
      }
      if (forBackup && (id == null || secret == null)) {
        throw const TomSecretsObjectStorageException(
          'no access keys for the backup bucket: run `tom_secrets_relay '
          'storage backup-keys` on the server\'s host (or set '
          'TSM_BACKUP_ACCESS_KEY_ID and TSM_BACKUP_SECRET_ACCESS_KEY for a '
          'restore), or set store.backupObject.credentials: role',
        );
      }
      if (id == null || secret == null) {
        throw const TomSecretsObjectStorageException(
          'no access keys are kept: run `tom_secrets_relay storage '
          'object-keys` on the server\'s host (the keys read from '
          'TSM_OBJECT_ACCESS_KEY_ID and TSM_OBJECT_SECRET_ACCESS_KEY), or '
          'set storage.object.credentials: role in AWS',
        );
      }
      store = TomS3BlobStore(
        endpoint: config.endpoint,
        bucket: config.bucket,
        region: config.region,
        pathStyle: config.pathStyle,
        credentials: TomAwsCredentials(
          accessKeyId: id,
          secretAccessKey: secret,
        ),
        client: client,
      );
    case TomSecretsObjectCredentials.role:
      final role = TomAwsRoleCredentials(environment: env);
      store = TomS3BlobStore(
        endpoint: config.endpoint,
        bucket: config.bucket,
        region: config.region,
        pathStyle: config.pathStyle,
        credentialsSource: role.source,
        client: client,
      );
    case TomSecretsObjectCredentials.gcp:
      final account = TomGoogleMetadataCredential(
        environment: env,
        httpClient: client,
      );
      store = TomGcsBlobStore(
        endpoint: config.endpoint,
        bucket: config.bucket,
        accessToken: account.token,
        client: client,
      );
  }
  final where = '${config.bucket} at ${config.endpoint}';
  try {
    await store.checkBucket();
  } on TomStorageException catch (e) {
    await store.close();
    throw TomSecretsObjectStorageException(
      TomBucketBlobStore.isNoSuchBucket(e)
          ? 'the bucket $where does not exist: create it (one bucket per '
                'server, versioning on)'
          : TomBucketBlobStore.isAccessDenied(e)
          ? 'the credentials are refused for $where: check '
                '${config.credentials == TomSecretsObjectCredentials.gcp ? 'the bucket\'s IAM binding of the service account (roles/storage.objectAdmin)' : 'the access keys or the role\'s bucket policy'}'
          : '$where cannot be reached: ${e.defaultUserMessage}',
    );
  } on TomCloudCredentialException catch (e) {
    await store.close();
    throw TomSecretsObjectStorageException(
      'no credentials for $where: ${e.defaultUserMessage} (credentials: '
      '${config.credentials.name})',
    );
  } on Object catch (e) {
    await store.close();
    throw TomSecretsObjectStorageException('$where cannot be reached: $e');
  }
  if (forBackup) return store;
  await _checkConditionalWrites(store, where);
  final versioning = await store.bucketVersioning().catchError(
    (Object _) => 'unknown',
  );
  if (versioning != 'Enabled') {
    (warn ?? (_) {})(
      'object storage: versioning is ${versioning ?? 'off'} on the bucket '
      '$where: a vault overwritten or removed by mistake cannot be brought '
      'back from the bucket. Turn versioning on.',
    );
  }
  return store;
}

/// Writes a probe object twice, the second only if none is there (S3's
/// `If-None-Match: *`, Cloud Storage's `ifGenerationMatch=0`): a store that takes
/// the second write ignores the condition, and two server instances could
/// then both win a vault's write, so the start is refused.
Future<void> _checkConditionalWrites(
  TomBucketBlobStore store,
  String where,
) async {
  final r = Random.secure();
  final key =
      'server/conditional-probe-'
      '${[for (var i = 0; i < 8; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
  try {
    await store.putIfAbsent(key, const [1]);
    try {
      await store.putIfAbsent(key, const [2]);
    } on TomStorageException catch (e) {
      if (TomBlobStore.isPreconditionFailed(e)) return;
      rethrow;
    }
    await store.close();
    throw TomSecretsObjectStorageException(
      '$where ignores conditional writes: two server '
      'instances could both win a write. Use a store that honours them '
      '(Amazon S3, MinIO, Google Cloud Storage).',
    );
  } on TomStorageException catch (e) {
    await store.close();
    throw TomSecretsObjectStorageException(
      'a conditional write to $where failed: ${e.defaultUserMessage}',
    );
  } finally {
    await store.delete(key).catchError((Object _) => false);
  }
}

/// How old an unreferenced blob is before it is deleted: a younger one may
/// belong to a write another server instance has not finished.
const Duration tomSecretsObjectBlobGrace = Duration(hours: 1);

/// A realm in the server's bucket, under
/// `clients/<client>/realms/<realm>/`.
final class TomSecretsObjectRealmStorage extends TomSecretsRealmStorage {
  /// The realm [realm] of [client] in [store]; [clock] dates the blobs'
  /// grace.
  TomSecretsObjectRealmStorage(
    this.store,
    String client,
    String realm, {
    DateTime Function()? clock,
  }) : prefix = tomSecretsObjectRealmPrefix(client, realm),
       _clock = clock ?? DateTime.now;

  /// The server's bucket.
  final TomBucketBlobStore store;

  /// `clients/<client>/realms/<realm>/`.
  final String prefix;

  final DateTime Function() _clock;

  /// The version (S3's `ETag`, Cloud Storage's generation) of each index
  /// this instance read (null: read as absent), the
  /// precondition of its write.
  final Map<String, String?> _read = {};

  String _indexKey(String vault) => '${prefix}index/$vault.json';
  String _blobKey(String blob) => '${prefix}blobs/$blob';

  @override
  Future<TomSecretsVaultIndex?> index(String vault) async {
    final got = await store.getVersioned(_indexKey(vault));
    _read[vault] = got?.version;
    if (got == null) return null;
    return TomSecretsVaultIndex.fromJson(
      (jsonDecode(utf8.decode(got.bytes)) as Map).cast<String, Object?>(),
    );
  }

  /// [prefix] as a path segment: listings and prefix deletes match whole
  /// segments (`.../main` never lists `.../main2`).
  String get _segment => prefix.substring(0, prefix.length - 1);

  @override
  Future<List<String>> vaults() async {
    final index = '${prefix}index';
    return [
      for (final k in await store.listKeys(index))
        if (k.endsWith('.json'))
          k.substring(index.length + 1, k.length - '.json'.length),
    ]..sort();
  }

  @override
  Future<Uint8List?> blob(String vault, String blob) async {
    final key = _blobKey(blob);
    if (!await store.exists(key)) return null;
    return store.getBytes(key);
  }

  @override
  Future<bool> hasBlob(String vault, String blob) =>
      store.exists(_blobKey(blob));

  @override
  Future<void> restore(
    TomSecretsVaultIndex index,
    Map<String, Uint8List> blobs,
  ) async {
    for (final MapEntry(:key, :value) in blobs.entries) {
      await store.putBytes(key: _blobKey(key), bytes: value);
    }
    _read[index.vault] = await store.putIfAbsent(
      _indexKey(index.vault),
      utf8.encode(jsonEncode(index.toJson())),
      mediaType: 'application/json',
    );
  }

  @override
  Future<void> write(
    TomSecretsVaultIndex index,
    Uint8List bytes,
    int keep,
  ) async {
    final head = index.head!['blob']! as String;
    // Written every time, never skipped when it exists: the write renews
    // the blob's date, so another instance's clean-up leaves it alone.
    await store.putBytes(key: _blobKey(head), bytes: bytes);
    final kept = TomSecretsVaultIndex(
      index.vault,
      index.versions.take(keep).toList(),
    );
    if (!_read.containsKey(index.vault)) await this.index(index.vault);
    final etag = _read[index.vault];
    try {
      final body = utf8.encode(jsonEncode(kept.toJson()));
      _read[index.vault] = etag == null
          ? await store.putIfAbsent(
              _indexKey(index.vault),
              body,
              mediaType: 'application/json',
            )
          : await store.putIfMatch(
              _indexKey(index.vault),
              etag,
              body,
              mediaType: 'application/json',
            );
    } on TomStorageException catch (e) {
      if (TomBlobStore.isPreconditionFailed(e)) {
        _read.remove(index.vault);
        throw TomSecretsRealmWriteConflict(index.vault);
      }
      rethrow;
    }
    await _dropUnreferenced();
  }

  /// A blob uploaded for a write, kept in the bucket among the realm's
  /// blobs, so the instance the write comes to finds it. One no write
  /// names is deleted with the other unreferenced blobs once older than
  /// [tomSecretsObjectBlobGrace].
  Future<void> upload(String blob, Uint8List bytes) =>
      store.putBytes(key: _blobKey(blob), bytes: bytes);

  /// Deletes the blobs no kept version names that are older than
  /// [tomSecretsObjectBlobGrace] (uploads no write took among them).
  Future<void> dropUnreferenced() => _dropUnreferenced();

  @override
  Future<void> delete(String vault) async {
    await store.delete(_indexKey(vault));
    _read.remove(vault);
    await _dropUnreferenced();
  }

  /// Deletes the blobs no kept version of any vault names, once they are
  /// older than [tomSecretsObjectBlobGrace].
  Future<void> _dropUnreferenced() async {
    final used = <String>{};
    for (final vault in await vaults()) {
      for (final v in (await index(vault))?.versions ?? const []) {
        used.add(v['blob']! as String);
      }
    }
    final blobs = '${prefix}blobs';
    final before = _clock().toUtc().subtract(tomSecretsObjectBlobGrace);
    for (final key in await store.listKeys(blobs)) {
      if (used.contains(key.substring(blobs.length + 1))) continue;
      final described = await store.describe(key);
      if (described == null || described.storedAt.isAfter(before)) continue;
      await store.delete(key);
    }
  }

  @override
  Future<int> bytes() async {
    final sizes = <String, int>{};
    for (final vault in await vaults()) {
      for (final v in (await index(vault))?.versions ?? const []) {
        sizes[v['blob']! as String] = (v['size']! as num).toInt();
      }
    }
    return sizes.values.fold<int>(0, (a, b) => a + b);
  }

  @override
  Future<void> removeAll() async {
    await store.deletePrefix(_segment);
  }

  /// Copies the realm under [to] (a realm removed without purge), then
  /// removes it here.
  Future<void> moveTo(String to) async {
    for (final key in await store.listKeys(_segment)) {
      await store.copy(key, '$to${key.substring(prefix.length)}');
    }
    await removeAll();
  }
}

/// The prefix of a realm in the server's bucket.
String tomSecretsObjectRealmPrefix(String client, String realm) =>
    'clients/$client/realms/$realm/';
