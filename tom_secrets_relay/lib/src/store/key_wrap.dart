// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** K4 (protocol.md 6.26): a tsm server's key files kept only
/// wrapped by a cloud KMS. Each secret (the identity key's, the owner key's,
/// the server link key's seed) is sealed with AES-256-GCM under a data key
/// of its own, and only the data key is wrapped by the KMS key `keys.kms`
/// names: AWS KMS `Encrypt` / `Decrypt`, Google Cloud KMS `encrypt` /
/// `decrypt`, Azure Key Vault `wrapkey` / `unwrapkey`, through their REST
/// APIs (`tom_core_secrets_providers`) with the server's cloud identity. The
/// file's purpose and public key are bound into both the KMS call (its
/// encryption context, associated data or framed id) and the seal, so one
/// wrapped file cannot stand in for another. At start the data key is
/// unwrapped and the secret held in memory only; a server copied to
/// another account cannot start, as the KMS refuses its identity.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart'
    show
        TomAwsCredentials,
        TomAwsCredentialsSource,
        TomAwsRoleCredentials,
        TomGoogleMetadataCredential;
import 'package:tom_core_secrets/tom_core_secrets.dart'
    show TomKeyEncryptionKey;
import 'package:tom_core_secrets_providers/aws.dart'
    show TomAwsKmsKeyEncryptionKey;
import 'package:tom_core_secrets_providers/azure.dart'
    show
        TomAzureKeyVaultKeyEncryptionKey,
        TomAzureCredential,
        TomAzureKeyVaultSecretsProvider;
import 'package:tom_core_secrets_providers/gcp.dart'
    show TomGcpKmsKeyEncryptionKey;

import '../config.dart' show TomSecretsRelayConfigException;

/// The version of a key file whose secret is wrapped by a KMS.
const int tomSecretsWrappedKeyVersion = 2;

/// The KMS providers `keys.kms` may name.
enum TomSecretsKmsProvider {
  /// AWS KMS: `aws:<key id, ARN or alias>`.
  aws,

  /// Google Cloud KMS: `gcp:projects/<p>/locations/<l>/keyRings/<r>/cryptoKeys/<k>`.
  gcp,

  /// Azure Key Vault: `azure:https://<vault>.vault.azure.net/keys/<name>[/<version>]`.
  azure,
}

/// The `keys` settings: the KMS key the server's key files are wrapped by.
final class TomSecretsKmsConfig {
  /// [kms] `<provider>:<key id>`, with an AWS [region], an [endpoint]
  /// override and an Azure [algorithm].
  const TomSecretsKmsConfig({
    required this.provider,
    required this.keyId,
    this.region,
    this.endpoint,
    this.algorithm,
  });

  /// From the `keys` map, or null without `keys.kms`.
  static TomSecretsKmsConfig? fromMap(Map<Object?, Object?>? m) {
    final kms = m?['kms']?.toString();
    if (kms == null || kms.isEmpty) return null;
    final config = parse(kms, path: 'keys.kms');
    final endpoint = m?['kmsEndpoint']?.toString();
    if (endpoint != null &&
        endpoint.isNotEmpty &&
        !(Uri.tryParse(endpoint)?.hasScheme ?? false)) {
      throw TomSecretsRelayConfigException(
        'keys.kmsEndpoint',
        'an http(s) address is expected, not "$endpoint"',
      );
    }
    final algorithm = m?['kmsAlgorithm']?.toString();
    if (algorithm != null &&
        algorithm.isNotEmpty &&
        !TomAzureKeyVaultKeyEncryptionKey.algorithms.contains(algorithm)) {
      throw TomSecretsRelayConfigException(
        'keys.kmsAlgorithm',
        'one of ${TomAzureKeyVaultKeyEncryptionKey.algorithms.join(', ')}',
      );
    }
    return TomSecretsKmsConfig(
      provider: config.provider,
      keyId: config.keyId,
      region: m?['kmsRegion']?.toString(),
      endpoint: endpoint == null || endpoint.isEmpty
          ? null
          : Uri.parse(endpoint),
      algorithm: algorithm == null || algorithm.isEmpty ? null : algorithm,
    );
  }

  /// `<provider>:<key id>` read; [path] names the setting in an error.
  static TomSecretsKmsConfig parse(String kms, {String path = 'kms'}) {
    final colon = kms.indexOf(':');
    final provider = colon < 0
        ? null
        : TomSecretsKmsProvider.values
              .where((p) => p.name == kms.substring(0, colon))
              .firstOrNull;
    final keyId = colon < 0 ? '' : kms.substring(colon + 1);
    if (provider == null || keyId.isEmpty) {
      throw TomSecretsRelayConfigException(
        path,
        '<provider>:<key id> with the provider aws, gcp or azure is '
        'expected, not "$kms"',
      );
    }
    final ok = switch (provider) {
      TomSecretsKmsProvider.aws => true,
      TomSecretsKmsProvider.gcp =>
        TomGcpKmsKeyEncryptionKey.keyNamePattern.hasMatch(keyId),
      TomSecretsKmsProvider.azure => RegExp(
        r'^https?://[^/]+/keys/[^/]+(/[^/]+)?/?$',
      ).hasMatch(keyId),
    };
    if (!ok) {
      throw TomSecretsRelayConfigException(path, switch (provider) {
        TomSecretsKmsProvider.gcp =>
          'gcp:projects/<p>/locations/<l>/keyRings/<r>/cryptoKeys/<k> is '
              'expected, not "$kms"',
        _ =>
          'azure:https://<vault>.vault.azure.net/keys/<name>[/<version>] '
              'is expected, not "$kms"',
      });
    }
    return TomSecretsKmsConfig(provider: provider, keyId: keyId);
  }

  /// The provider.
  final TomSecretsKmsProvider provider;

  /// The key's id at the provider.
  final String keyId;

  /// AWS: the region (default: the ARN's, else `AWS_REGION`).
  final String? region;

  /// The KMS endpoint, replacing the provider's public one (a VPC or
  /// private endpoint, an emulator, a test). Azure takes the vault from
  /// the key id.
  final Uri? endpoint;

  /// Azure: the wrapping algorithm (default `RSA-OAEP-256`).
  final String? algorithm;

  /// `<provider>:<key id>`, as a wrapped file records it.
  String get name => '${provider.name}:$keyId';

  /// The key-encryption key this names, reached with the cloud identity
  /// [environment] describes: AWS the static `AWS_ACCESS_KEY_ID` /
  /// `AWS_SECRET_ACCESS_KEY` when set, else the role it runs under; Google
  /// Cloud the workload's service account from the metadata server; Azure
  /// the pod's own identity under AKS workload identity
  /// (`AZURE_FEDERATED_TOKEN_FILE`, `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`),
  /// else the managed identity (the user-assigned one `AZURE_CLIENT_ID`
  /// names, else the host's).
  TomKeyEncryptionKey keyEncryptionKey(Map<String, String> environment) {
    switch (provider) {
      case TomSecretsKmsProvider.aws:
        final arn = RegExp(r'^arn:aws[^:]*:kms:([^:]+):').firstMatch(keyId);
        final region =
            this.region ??
            arn?.group(1) ??
            environment['AWS_REGION'] ??
            environment['AWS_DEFAULT_REGION'];
        if (region == null || region.isEmpty) {
          throw const TomSecretsRelayConfigException(
            'keys.kmsRegion',
            'the AWS region is needed: a key ARN names it, else set '
                'keys.kmsRegion or AWS_REGION',
          );
        }
        return TomAwsKmsKeyEncryptionKey(
          id: 'tsm-server',
          kmsKeyId: keyId,
          region: region,
          credentials: _awsCredentials(environment),
          endpoint: endpoint,
        );
      case TomSecretsKmsProvider.gcp:
        return TomGcpKmsKeyEncryptionKey(
          id: 'tsm-server',
          keyName: keyId,
          token: TomGoogleMetadataCredential(environment: environment).source,
          endpoint: endpoint,
        );
      case TomSecretsKmsProvider.azure:
        final uri = Uri.parse(keyId);
        final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
        return TomAzureKeyVaultKeyEncryptionKey(
          id: 'tsm-server',
          provider: TomAzureKeyVaultSecretsProvider(
            vaultUri: uri.replace(path: '/'),
            credential: TomAzureCredential.fromEnvironment(environment),
          ),
          keyName: segments[1],
          keyVersion: segments.length > 2 ? segments[2] : null,
          algorithm: algorithm ?? 'RSA-OAEP-256',
        );
    }
  }

  static TomAwsCredentialsSource _awsCredentials(Map<String, String> env) {
    final id = env['AWS_ACCESS_KEY_ID'];
    final secret = env['AWS_SECRET_ACCESS_KEY'];
    if (id != null && id.isNotEmpty && secret != null && secret.isNotEmpty) {
      final credentials = TomAwsCredentials(
        accessKeyId: id,
        secretAccessKey: secret,
        sessionToken: env['AWS_SESSION_TOKEN'],
      );
      return () async => credentials;
    }
    return TomAwsRoleCredentials(environment: env).source;
  }
}

/// A key file whose secret cannot be read: in the clear where a KMS is
/// configured, wrapped where none is, or the KMS refused to unwrap it.
final class TomSecretsKeyWrapException implements Exception {
  /// [file] cannot be read, told by [message].
  const TomSecretsKeyWrapException(this.file, this.message);

  /// The key file.
  final String file;

  /// What is wrong and what to do.
  final String message;

  @override
  String toString() => '$file: $message';
}

/// The KMS a server's key files are wrapped by: [config] with the key
/// [kek] it names.
final class TomSecretsKeyWrapper {
  /// The wrapper of [config], reaching the KMS with [kek].
  TomSecretsKeyWrapper(this.config, this.kek);

  /// The wrapper [config] names, reached with the cloud identity
  /// [environment] describes.
  factory TomSecretsKeyWrapper.of(
    TomSecretsKmsConfig config,
    Map<String, String> environment,
  ) => TomSecretsKeyWrapper(config, config.keyEncryptionKey(environment));

  /// The configuration.
  final TomSecretsKmsConfig config;

  /// The key-encryption key at the KMS.
  final TomKeyEncryptionKey kek;

  static final _aead = AesGcm.with256bits();

  static List<int> _aad(String purpose, String publicKey) =>
      utf8.encode('tsm-server-key-v1|$purpose|$publicKey');

  /// The wrapped form of [secret] for [purpose] (`identity`, `owner`,
  /// `link`): a fresh data key seals it, the KMS wraps the data key.
  /// [publicKey] (base64) and [extra] go into the file in the clear.
  Future<Map<String, Object?>> seal(
    String purpose,
    List<int> secret, {
    required String publicKey,
    Map<String, Object?> extra = const {},
  }) async {
    final r = Random.secure();
    final dataKey = Uint8List.fromList([
      for (var i = 0; i < 32; i++) r.nextInt(256),
    ]);
    try {
      final box = await _aead.encrypt(
        secret,
        secretKey: SecretKey(dataKey),
        aad: _aad(purpose, publicKey),
      );
      final wrapped = await kek.wrap(dataKey, keyId: 'tsm-server:$purpose');
      return {
        'version': tomSecretsWrappedKeyVersion,
        'publicKey': publicKey,
        ...extra,
        'kms': config.name,
        'wrappedKey': base64.encode(wrapped),
        'nonce': base64.encode(box.nonce),
        'ciphertext': base64.encode(box.cipherText),
        'mac': base64.encode(box.mac.bytes),
      };
    } finally {
      dataKey.fillRange(0, dataKey.length, 0);
    }
  }

  /// The secret of the wrapped key file [json] (read from [file]) for
  /// [purpose]. Throws [TomSecretsKeyWrapException] when it names another
  /// KMS key or the KMS refuses.
  Future<Uint8List> open(
    String file,
    String purpose,
    Map<String, Object?> json,
  ) async {
    if (json['kms'] != config.name) {
      throw TomSecretsKeyWrapException(
        file,
        'wrapped by ${json['kms']}, but keys.kms names ${config.name}',
      );
    }
    final List<int> dataKey;
    try {
      dataKey = await kek.unwrap(
        base64.decode(json['wrappedKey']! as String),
        keyId: 'tsm-server:$purpose',
      );
    } on Object catch (e) {
      throw TomSecretsKeyWrapException(
        file,
        'the KMS refused to unwrap it with ${config.name} ($e): this '
        'server\'s cloud identity may not use the key (a server copied to '
        'another account cannot start), or the key is disabled',
      );
    }
    try {
      final plain = await _aead.decrypt(
        SecretBox(
          base64.decode(json['ciphertext']! as String),
          nonce: base64.decode(json['nonce']! as String),
          mac: Mac(base64.decode(json['mac']! as String)),
        ),
        secretKey: SecretKey(dataKey),
        aad: _aad(purpose, '${json['publicKey']}'),
      );
      return Uint8List.fromList(plain);
    } on SecretBoxAuthenticationError {
      throw TomSecretsKeyWrapException(
        file,
        'the sealed secret does not open under its data key: the file was '
        'changed or belongs to another key',
      );
    } finally {
      if (dataKey is Uint8List) dataKey.fillRange(0, dataKey.length, 0);
    }
  }
}

/// Whether the key file [json] is wrapped by a KMS.
bool tomSecretsIsWrappedKeyFile(Map<String, Object?> json) =>
    json['version'] == tomSecretsWrappedKeyVersion && json['kms'] is String;

/// Reads [file] as JSON.
Map<String, Object?> tomSecretsReadKeyJson(File file) =>
    (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
