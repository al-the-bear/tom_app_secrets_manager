// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A tsm server's two signing keys (protocol.md 6.16): the
/// **identity key**, which devices pin and which signs challenges, and the
/// **owner key**, which alone administers clients. Both are composite
/// ML-DSA-65 with Ed25519 keys (RFC 10073, `tom_pqc`), made at the first
/// start and kept in the server's storage directory, readable by the
/// server's account only. With `owner.publicKey` configured the server
/// holds only the owner's public key (the client or the operator keeps the
/// secret elsewhere).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:tom_pqc/tom_pqc.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart'
    show TomSecretsServerLinkKey, tomSecretsHkdf, tomSecretsServerKeyStatement;
import 'package:tom_secrets_client/admin.dart' show tomSecretsIdentityWords;

/// The file of the server identity key in the storage directory.
const String tomSecretsServerIdentityFile = 'server-identity.json';

/// The file of the owner key in the storage directory.
const String tomSecretsOwnerKeyFile = 'owner-key.json';

/// **[D]** The file of the server link key (protocol.md 6.22).
const String tomSecretsServerLinkKeyFile = 'server-link-key.json';

/// A composite key whose file could not be read.
final class TomSecretsServerKeyException implements Exception {
  /// [file] could not be read, told by [message].
  const TomSecretsServerKeyException(this.file, this.message);

  /// The key file.
  final String file;

  /// For the operator.
  final String message;

  @override
  String toString() => '$file: $message';
}

/// One composite key: its public key and, where this server holds it, its
/// secret.
final class TomSecretsCompositeKey {
  TomSecretsCompositeKey._(this.publicKey, this._secret);

  /// The public key, [MlDsa65Ed25519.publicKeyLength] bytes.
  final Uint8List publicKey;

  final SecretBytes? _secret;

  /// Whether this server holds the secret (signs with it).
  bool get canSign => _secret != null;

  /// The key's fingerprint: the SHA-256 of the public key, lower-case hex.
  String get fingerprint => tomSecretsKeyFingerprint(publicKey);

  /// The fingerprint as eight words (protocol.md 6.1).
  String get words => tomSecretsIdentityWords(publicKey);

  /// The composite signature of [message] under [context].
  Future<Uint8List> sign(Uint8List message, String context) {
    final secret = _secret;
    if (secret == null) {
      throw StateError('this server holds only the public key');
    }
    return MlDsa65Ed25519.sign(
      message,
      secret,
      context: Uint8List.fromList(utf8.encode(context)),
    );
  }

  /// A 32-byte key derived from the secret with HKDF-SHA-256 under [info];
  /// the server's sealed stores use it.
  Uint8List derive(String info) {
    final secret = _secret;
    if (secret == null) {
      throw StateError('this server holds only the public key');
    }
    return Uint8List.fromList(
      tomSecretsHkdf(
        secret.extractBytes(),
        salt: const [],
        info: utf8.encode(info),
        length: 32,
      ),
    );
  }

  /// Forgets the secret.
  void dispose() => _secret?.dispose();
}

/// The SHA-256 of [publicKey], lower-case hex.
String tomSecretsKeyFingerprint(List<int> publicKey) =>
    crypto.sha256.convert(publicKey).toString();

/// Whether [signature] is a composite signature of [message] under
/// [publicKey] and [context].
Future<bool> tomSecretsCompositeVerify(
  Uint8List message,
  Uint8List signature,
  Uint8List publicKey,
  String context,
) => MlDsa65Ed25519.verify(
  message,
  signature,
  publicKey,
  context: Uint8List.fromList(utf8.encode(context)),
);

/// The server's identity key and owner key.
final class TomSecretsServerKeys {
  TomSecretsServerKeys._(this.identity, this.owner);

  /// The keys kept in [directory]: made there at the first start. With
  /// [ownerPublicKey] (base64) the owner key is that public key alone, and
  /// no owner key file is made.
  static Future<TomSecretsServerKeys> load(
    String directory, {
    String? ownerPublicKey,
  }) async {
    Directory(directory).createSync(recursive: true);
    final identity = await _loadOrMake(
      p.join(directory, tomSecretsServerIdentityFile),
    );
    final TomSecretsCompositeKey owner;
    if (ownerPublicKey != null && ownerPublicKey.isNotEmpty) {
      final bytes = base64.decode(ownerPublicKey);
      if (bytes.length != MlDsa65Ed25519.publicKeyLength) {
        throw TomSecretsServerKeyException(
          'owner.publicKey',
          'a composite public key of ${MlDsa65Ed25519.publicKeyLength} '
              'bytes (base64) is expected',
        );
      }
      owner = TomSecretsCompositeKey._(bytes, null);
    } else {
      owner = await _loadOrMake(p.join(directory, tomSecretsOwnerKeyFile));
    }
    return TomSecretsServerKeys._(identity, owner);
  }

  /// The owner key kept in [directory] (the owner tool on the server's
  /// host), or null when there is none.
  static Future<TomSecretsCompositeKey?> loadOwner(String directory) async {
    final file = File(p.join(directory, tomSecretsOwnerKeyFile));
    if (!file.existsSync()) return null;
    return _read(file);
  }

  /// The identity key devices pin.
  final TomSecretsCompositeKey identity;

  /// The owner key (its public half at least).
  final TomSecretsCompositeKey owner;

  TomSecretsServerLinkKey? _link;
  Map<String, Object?>? _linkStatement;

  /// **[D]** The server link key (protocol.md 6.22), made at the first use
  /// in [directory] and kept there (`server-link-key.json`), with its
  /// statement signed by the identity key.
  Future<({TomSecretsServerLinkKey key, Map<String, Object?> statement})>
  linkKey(String directory) async {
    final held = _link;
    if (held != null) return (key: held, statement: _linkStatement!);
    final file = File(p.join(directory, tomSecretsServerLinkKeyFile));
    final TomSecretsServerLinkKey key;
    final String created;
    if (file.existsSync()) {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final seed = base64.decode(json['seed']! as String);
      key = await TomSecretsServerLinkKey.fromSeed(seed);
      seed.fillRange(0, seed.length, 0);
      created = json['created']! as String;
    } else {
      key = await TomSecretsServerLinkKey.generate();
      created = DateTime.now().toUtc().toIso8601String().replaceFirst(
        RegExp(r'\.\d+'),
        '',
      );
      final seed = key.seed;
      final temp = File('${file.path}.tmp')
        ..writeAsStringSync(
          jsonEncode({
            'version': 1,
            'seed': base64.encode(seed),
            'publicKey': base64.encode(key.publicKey),
            'created': created,
          }),
          flush: true,
        );
      seed.fillRange(0, seed.length, 0);
      await tomSecretsOwnerOnly(temp.path);
      temp.renameSync(file.path);
    }
    final statement = await tomSecretsServerKeyStatement(
      server: identity.fingerprint,
      key: key.publicKey,
      created: created,
      sign: (bytes) => identity.sign(bytes, 'tsm-server-key-v1'),
    );
    _link = key;
    _linkStatement = statement;
    return (key: key, statement: statement);
  }

  /// Forgets the secrets.
  void dispose() {
    identity.dispose();
    owner.dispose();
    _link?.dispose();
  }

  static Future<TomSecretsCompositeKey> _loadOrMake(String path) async {
    final file = File(path);
    if (file.existsSync()) return _read(file);
    final pair = await MlDsa65Ed25519.generateKeyPair();
    final secret = pair.secretKey.extractBytes();
    final temp = File('$path.tmp');
    temp.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'publicKey': base64.encode(pair.publicKey),
        'secretKey': base64.encode(secret),
      }),
      flush: true,
    );
    secret.fillRange(0, secret.length, 0);
    await tomSecretsOwnerOnly(temp.path);
    temp.renameSync(path);
    return TomSecretsCompositeKey._(pair.publicKey, pair.secretKey);
  }

  static Future<TomSecretsCompositeKey> _read(File file) async {
    final Map<String, Object?> json;
    try {
      json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    } on Object catch (e) {
      throw TomSecretsServerKeyException(file.path, 'cannot be read: $e');
    }
    final secret = base64.decode(json['secretKey']! as String);
    final pair = await MlDsa65Ed25519.keyPairFromSecretKey(
      SecretBytes.fromBytes(secret),
    );
    secret.fillRange(0, secret.length, 0);
    if (base64.encode(pair.publicKey) != json['publicKey']) {
      pair.dispose();
      throw TomSecretsServerKeyException(
        file.path,
        'the public key does not match the secret',
      );
    }
    return TomSecretsCompositeKey._(pair.publicKey, pair.secretKey);
  }
}

/// Makes [path] readable and writable by its owner alone (POSIX; on
/// Windows the storage directory's own permissions apply).
Future<void> tomSecretsOwnerOnly(String path, {bool directory = false}) async {
  if (Platform.isWindows) return;
  await Process.run('chmod', [directory ? '700' : '600', path]);
}
