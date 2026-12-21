// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A tsm server's two signing keys (protocol.md 6.16): the
/// **identity key**, which devices pin and which signs challenges, and the
/// **owner key**, which alone administers clients. Both are composite
/// ML-DSA-65 with Ed25519 keys (RFC 10073, `tom_pqc`), made at the first
/// start and kept in the server's storage directory, readable by the
/// server's account only. With `owner.publicKey` or `owner.keys` configured
/// the server holds only the owners' public keys (the client or the operator
/// keeps the secrets elsewhere; K2, K3: `owner_set.dart`). With `keys.kms`
/// the secrets are kept only wrapped by a cloud KMS (K4: `key_wrap.dart`).
///
/// The composite keys, their signatures, fingerprints and words are the
/// framework's server identity primitives (`tom_core_pqc`'s
/// `TomPqcServerIdentity`, `tom_core_kernel`'s `tomServerIdentityFingerprint`
/// and `tomServerIdentityWords`); the key files, the owner set, the KMS
/// wrap and the link key stay tsm's.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show
        TomServerIdentitySigningKey,
        tomServerIdentityFingerprint,
        tomServerIdentityWords;
import 'package:tom_core_pqc/tom_core_pqc.dart';
import 'package:tom_crypto/tom_crypto.dart' show TomHkdf;
import 'package:tom_secrets_age/tom_secrets_age.dart'
    show TomSecretsServerLinkKey, tomSecretsServerKeyStatement;

import 'key_wrap.dart';
import 'owner_set.dart';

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
/// secret (the framework's composite identity key, `TomPqcServerIdentity`).
final class TomSecretsCompositeKey {
  TomSecretsCompositeKey._(this._key) : publicKey = _key!.publicKey;

  /// The public key [publicKey] alone (a key held elsewhere).
  TomSecretsCompositeKey.publicOnly(this.publicKey) : _key = null;

  /// The public key, [tomPqcIdentityKeyLength] bytes.
  final Uint8List publicKey;

  final TomServerIdentitySigningKey? _key;

  /// Whether this server holds the secret (signs with it).
  bool get canSign => _key != null;

  /// The key's fingerprint: the SHA-256 of the public key, lower-case hex.
  String get fingerprint => tomSecretsKeyFingerprint(publicKey);

  /// The fingerprint as eight words (protocol.md 6.1).
  String get words => tomServerIdentityWords(publicKey);

  /// The composite signature of [message] under [context].
  Future<Uint8List> sign(Uint8List message, String context) {
    final key = _key;
    if (key == null) {
      throw StateError('this server holds only the public key');
    }
    return key.sign(message, Uint8List.fromList(utf8.encode(context)));
  }

  /// A 32-byte key derived from the secret with HKDF-SHA-256 under [info];
  /// the server's sealed stores use it.
  Uint8List derive(String info) {
    final key = _key;
    if (key == null) {
      throw StateError('this server holds only the public key');
    }
    final secret = key.extractSecretKey();
    try {
      return Uint8List.fromList(
        TomHkdf.sha256.derive(
          secret,
          salt: const [],
          info: utf8.encode(info),
          length: 32,
        ),
      );
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// Forgets the secret.
  void dispose() => _key?.dispose();
}

/// The SHA-256 of [publicKey], lower-case hex.
String tomSecretsKeyFingerprint(List<int> publicKey) =>
    tomServerIdentityFingerprint(publicKey);

/// Whether [signature] is a composite signature of [message] under
/// [publicKey] and [context].
Future<bool> tomSecretsCompositeVerify(
  Uint8List message,
  Uint8List signature,
  Uint8List publicKey,
  String context,
) => const TomPqcServerIdentityCrypto().verify(
  publicKey: publicKey,
  message: message,
  signature: signature,
  context: Uint8List.fromList(utf8.encode(context)),
);

/// The server's identity key and owner keys.
final class TomSecretsServerKeys {
  TomSecretsServerKeys._(
    this.identity,
    this.owner,
    this.ownerSet,
    this.wrapper,
    this.directory,
    this.ownerSetNote,
  );

  /// The keys kept in [directory]: made there at the first start.
  ///
  /// The owner set is the one kept in `owner-set.json`; at the first start
  /// it is made from [ownerKeys] (`owner.keys`, `owner.threshold`), else
  /// [ownerPublicKey] (base64), else the owner key the server makes, as a
  /// set of one. A configured set that differs from the kept one is
  /// ignored and named in [ownerSetNote]: the kept set changes only by an
  /// owner request meeting its threshold.
  ///
  /// With [wrapper] (`keys.kms`) every secret is written and read wrapped
  /// by the KMS; a key file in the clear is refused, as is a wrapped one
  /// without [wrapper] (TomSecretsKeyWrapException).
  static Future<TomSecretsServerKeys> load(
    String directory, {
    String? ownerPublicKey,
    TomSecretsOwnerSet? ownerKeys,
    TomSecretsKeyWrapper? wrapper,
  }) async {
    Directory(directory).createSync(recursive: true);
    final identity = await _loadOrMake(
      p.join(directory, tomSecretsServerIdentityFile),
      'identity',
      wrapper,
    );
    final ownerFile = File(p.join(directory, tomSecretsOwnerKeyFile));
    var stored = TomSecretsOwnerSet.load(directory);
    TomSecretsOwnerSet? configured = ownerKeys;
    if (configured == null &&
        ownerPublicKey != null &&
        ownerPublicKey.isNotEmpty) {
      final Uint8List bytes;
      try {
        bytes = base64.decode(ownerPublicKey);
      } on FormatException {
        throw const TomSecretsServerKeyException(
          'owner.publicKey',
          'a composite public key (base64) is expected',
        );
      }
      if (bytes.length != tomPqcIdentityKeyLength) {
        throw TomSecretsServerKeyException(
          'owner.publicKey',
          'a composite public key of $tomPqcIdentityKeyLength '
              'bytes (base64) is expected',
        );
      }
      configured = TomSecretsOwnerSet([TomSecretsOwnerKey('owner', bytes)], 1);
    }
    // The owner key the server holds itself: an existing file, or made
    // when nothing else names the owner.
    TomSecretsCompositeKey? held;
    if (ownerFile.existsSync()) {
      held = await _read(ownerFile, 'owner', wrapper);
    } else if (stored == null && configured == null) {
      held = await _loadOrMake(ownerFile.path, 'owner', wrapper);
    }
    String? note;
    if (stored == null) {
      stored =
          configured ??
          TomSecretsOwnerSet([TomSecretsOwnerKey('owner', held!.publicKey)], 1);
      await stored.save(directory);
    } else if (configured != null && !configured.sameAs(stored)) {
      note =
          'the configured owner keys differ from the owner set kept in '
          '${p.join(directory, tomSecretsOwnerSetFile)}, which stays: it '
          'changes only by an owner request meeting its threshold '
          '(owner.keys.set)';
    }
    final owner =
        held ?? TomSecretsCompositeKey.publicOnly(stored.keys.first.publicKey);
    return TomSecretsServerKeys._(
      identity,
      owner,
      stored,
      wrapper,
      directory,
      note,
    );
  }

  /// The owner key kept in [directory] (the owner tool on the server's
  /// host), or null when there is none; read through [wrapper] when the
  /// keys are wrapped.
  static Future<TomSecretsCompositeKey?> loadOwner(
    String directory, {
    TomSecretsKeyWrapper? wrapper,
  }) async {
    final file = File(p.join(directory, tomSecretsOwnerKeyFile));
    if (!file.existsSync()) return null;
    return _read(file, 'owner', wrapper);
  }

  /// An owner key file in the clear at [path], as `owner keygen` writes it
  /// (a signer's own machine); a wrapped one is refused.
  static Future<TomSecretsCompositeKey> readKeyFile(String path) =>
      _read(File(path), 'owner', null);

  /// **[D]** Writes the owner key kept in [directory] to [target] in the
  /// clear (0600), as `owner keygen` writes one: `owner export`, once on the
  /// server's host, for the owner's own key store (the app's Servers
  /// screen). A wrapped key (K4) is opened through [wrapper]. Refuses an
  /// existing [target] and a server that holds no owner key.
  static Future<TomSecretsCompositeKey> exportOwner(
    String directory,
    String target, {
    TomSecretsKeyWrapper? wrapper,
  }) async {
    if (File(target).existsSync()) {
      throw TomSecretsServerKeyException(target, 'exists: not overwritten');
    }
    final file = File(p.join(directory, tomSecretsOwnerKeyFile));
    if (!file.existsSync()) {
      throw TomSecretsServerKeyException(
        file.path,
        'this server holds no owner key',
      );
    }
    final json = tomSecretsReadKeyJson(file);
    final secret = await _secretOf(file.path, 'owner', json, wrapper);
    try {
      await _write(target, {
        'version': 1,
        'publicKey': json['publicKey'],
        'secretKey': base64.encode(secret),
      });
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
    return readKeyFile(target);
  }

  /// Makes a new composite key and writes it to [path] in the clear (0600):
  /// `owner keygen` on a signer's machine. Refuses an existing file.
  static Future<TomSecretsCompositeKey> makeKeyFile(String path) async {
    if (File(path).existsSync()) {
      throw TomSecretsServerKeyException(path, 'exists: not overwritten');
    }
    return _loadOrMake(path, 'owner', null);
  }

  /// The identity key devices pin.
  final TomSecretsCompositeKey identity;

  /// The owner key this server holds (`owner-key.json`), or the first owner
  /// key's public half when it holds none.
  final TomSecretsCompositeKey owner;

  /// The owner keys and the threshold (K3); changed by [setOwnerSet].
  TomSecretsOwnerSet ownerSet;

  /// The KMS the key files are wrapped by (K4), or null.
  final TomSecretsKeyWrapper? wrapper;

  /// The keys directory.
  final String directory;

  /// Why a configured owner set was not taken, or null.
  final String? ownerSetNote;

  /// Replaces the owner set and writes it (an `owner.keys.set` applied).
  Future<void> setOwnerSet(TomSecretsOwnerSet set) async {
    set.check();
    await set.save(directory);
    ownerSet = set;
  }

  TomSecretsServerLinkKey? _link;
  Map<String, Object?>? _linkStatement;

  /// **[D]** The server link key (protocol.md 6.22), made at the first use
  /// in [directory] and kept there (`server-link-key.json`, its seed wrapped
  /// with [wrapper] when there is one), with its statement signed by the
  /// identity key.
  Future<({TomSecretsServerLinkKey key, Map<String, Object?> statement})>
  linkKey(String directory) async {
    final held = _link;
    if (held != null) return (key: held, statement: _linkStatement!);
    final file = File(p.join(directory, tomSecretsServerLinkKeyFile));
    final TomSecretsServerLinkKey key;
    final String created;
    if (file.existsSync()) {
      final json = tomSecretsReadKeyJson(file);
      final seed = await _secretOf(file.path, 'link', json, wrapper);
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
      final w = wrapper;
      final json = w == null
          ? {
              'version': 1,
              'seed': base64.encode(seed),
              'publicKey': base64.encode(key.publicKey),
              'created': created,
            }
          : await w.seal(
              'link',
              seed,
              publicKey: base64.encode(key.publicKey),
              extra: {'created': created},
            );
      seed.fillRange(0, seed.length, 0);
      await _write(file.path, json);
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

  /// **[D]** `keys wrap` (K4): rewrites the key files of [directory] that
  /// are in the clear (identity, owner, link) wrapped by [wrapper]; each new
  /// file is read back through the KMS before it replaces the old one.
  /// Answers the files written; a file already wrapped by the same KMS key
  /// is left alone, one wrapped by another is refused.
  static Future<List<String>> wrapKeyFiles(
    String directory,
    TomSecretsKeyWrapper wrapper,
  ) async {
    final written = <String>[];
    for (final (name, purpose) in const [
      (tomSecretsServerIdentityFile, 'identity'),
      (tomSecretsOwnerKeyFile, 'owner'),
      (tomSecretsServerLinkKeyFile, 'link'),
    ]) {
      final file = File(p.join(directory, name));
      if (!file.existsSync()) continue;
      final json = tomSecretsReadKeyJson(file);
      if (tomSecretsIsWrappedKeyFile(json)) {
        if (json['kms'] != wrapper.config.name) {
          throw TomSecretsKeyWrapException(
            file.path,
            'already wrapped by ${json['kms']}',
          );
        }
        continue;
      }
      final secret = base64.decode(
        (purpose == 'link' ? json['seed'] : json['secretKey'])! as String,
      );
      try {
        final wrapped = await wrapper.seal(
          purpose,
          secret,
          publicKey: json['publicKey']! as String,
          extra: {if (json['created'] != null) 'created': json['created']},
        );
        final check = await wrapper.open(file.path, purpose, wrapped);
        final same =
            check.length == secret.length &&
            List.generate(
              check.length,
              (i) => check[i] == secret[i],
            ).every((b) => b);
        check.fillRange(0, check.length, 0);
        if (!same) {
          throw TomSecretsKeyWrapException(
            file.path,
            'the KMS answered another secret than the one wrapped',
          );
        }
        await _write(file.path, wrapped);
        written.add(file.path);
      } finally {
        secret.fillRange(0, secret.length, 0);
      }
    }
    return written;
  }

  static Future<void> _write(String path, Map<String, Object?> json) async {
    final temp = File('$path.tmp');
    temp.writeAsStringSync(jsonEncode(json), flush: true);
    await tomSecretsOwnerOnly(temp.path);
    temp.renameSync(path);
  }

  static Future<TomSecretsCompositeKey> _loadOrMake(
    String path,
    String purpose,
    TomSecretsKeyWrapper? wrapper,
  ) async {
    final file = File(path);
    if (file.existsSync()) return _read(file, purpose, wrapper);
    final key = await const TomPqcServerIdentity().generate();
    final secret = key.extractSecretKey();
    try {
      final publicKey = base64.encode(key.publicKey);
      await _write(
        path,
        wrapper == null
            ? {
                'version': 1,
                'publicKey': publicKey,
                'secretKey': base64.encode(secret),
              }
            : await wrapper.seal(purpose, secret, publicKey: publicKey),
      );
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
    return TomSecretsCompositeKey._(key);
  }

  /// The secret of key file [json] at [path]: wrapped (through [wrapper])
  /// or in the clear, each refused where the other is expected.
  static Future<Uint8List> _secretOf(
    String path,
    String purpose,
    Map<String, Object?> json,
    TomSecretsKeyWrapper? wrapper,
  ) async {
    if (tomSecretsIsWrappedKeyFile(json)) {
      if (wrapper == null) {
        throw TomSecretsKeyWrapException(
          path,
          'wrapped by ${json['kms']}: set keys.kms to it in the server\'s '
          'configuration',
        );
      }
      return wrapper.open(path, purpose, json);
    }
    if (wrapper != null) {
      throw TomSecretsKeyWrapException(
        path,
        'kept in the clear while keys.kms names ${wrapper.config.name}: run '
        '`tom_secrets_relay keys wrap --kms ${wrapper.config.name}` first',
      );
    }
    return base64.decode(
      (purpose == 'link' ? json['seed'] : json['secretKey'])! as String,
    );
  }

  static Future<TomSecretsCompositeKey> _read(
    File file,
    String purpose,
    TomSecretsKeyWrapper? wrapper,
  ) async {
    final Map<String, Object?> json;
    try {
      json = tomSecretsReadKeyJson(file);
    } on Object catch (e) {
      throw TomSecretsServerKeyException(file.path, 'cannot be read: $e');
    }
    final secret = await _secretOf(file.path, purpose, json, wrapper);
    final TomServerIdentitySigningKey key;
    try {
      key = await const TomPqcServerIdentity().fromSecretKey(secret);
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
    if (base64.encode(key.publicKey) != json['publicKey']) {
      key.dispose();
      throw TomSecretsServerKeyException(
        file.path,
        'the public key does not match the secret',
      );
    }
    return TomSecretsCompositeKey._(key);
  }
}

/// Makes [path] readable and writable by its owner alone (POSIX, libc's
/// `chmod`: a server image on `scratch` has no chmod program; on Windows
/// the storage directory's own permissions apply). Throws when it fails.
Future<void> tomSecretsOwnerOnly(String path, {bool directory = false}) =>
    tomSecretsChmod(path, directory ? 448 : 384); // 0700, 0600

/// **[D]** Sets [path]'s POSIX permissions to [mode] (libc's `chmod`, as
/// [tomSecretsOwnerOnly]); nothing on Windows. Throws when it fails.
Future<void> tomSecretsChmod(String path, int mode) async {
  if (Platform.isWindows) return;
  final native = path.toNativeUtf8();
  try {
    if (_chmod(native, mode) != 0) {
      throw FileSystemException('chmod ${mode.toRadixString(8)} failed', path);
    }
  } finally {
    malloc.free(native);
  }
}

final int Function(Pointer<Utf8>, int) _chmod = DynamicLibrary.process()
    .lookupFunction<
      Int32 Function(Pointer<Utf8>, Uint32),
      int Function(Pointer<Utf8>, int)
    >('chmod');
