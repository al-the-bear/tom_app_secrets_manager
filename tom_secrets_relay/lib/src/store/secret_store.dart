// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's secret store (protocol.md 6.16): the GitHub
/// tokens of its `github` realms, the invitations' password values and the
/// object storage's access keys, each sealed with AES-256-GCM under a key
/// derived from the server identity key (`tsm-server-store-v1`, the handle
/// the associated data), kept in the store's database (`tsm_secret`), never
/// in the tenancy records. A copy of the database without the identity key
/// gives no secret; every instance of the server reads the same ones.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_crypto/tom_crypto.dart' show TomAead;

import 'server_keys.dart';
import 'store_database.dart';

/// The HKDF info of the secret store's key.
const String tomSecretsServerStoreInfo = 'tsm-server-store-v1';

/// A [TomSecretStore] of sealed entries in the store's database.
final class TomSecretsServerSecretStore implements TomSecretStore {
  /// The store in [database], sealed under [key] (32 bytes).
  TomSecretsServerSecretStore(this.database, List<int> key)
    : _key = Uint8List.fromList(key);

  /// The store of [keys]' identity key in [database].
  factory TomSecretsServerSecretStore.of(
    TomSecretsServerKeys keys,
    TomSecretsStoreDatabase database,
  ) => TomSecretsServerSecretStore(
    database,
    keys.identity.derive(tomSecretsServerStoreInfo),
  );

  /// The database.
  final TomSecretsStoreDatabase database;

  final Uint8List _key;
  static const _aead = TomAead.aes256Gcm;

  @override
  Future<String?> read(String handle) async {
    final text = await database.secret(handle);
    if (text == null) return null;
    final entry = jsonDecode(text) as Map;
    final plain = _aead.open(
      _key,
      base64.decode(entry['ciphertext']! as String),
      nonce: base64.decode(entry['nonce']! as String),
      tag: base64.decode(entry['mac']! as String),
      aad: utf8.encode(handle),
    );
    return utf8.decode(plain);
  }

  @override
  Future<void> write(String handle, String secret) async {
    final box = _aead.seal(_key, utf8.encode(secret), aad: utf8.encode(handle));
    await database.putSecret(
      handle,
      jsonEncode({
        'nonce': base64.encode(box.nonce),
        'ciphertext': base64.encode(box.ciphertext),
        'mac': base64.encode(box.tag),
      }),
    );
  }

  @override
  Future<void> delete(String handle) => database.deleteSecret(handle);

  /// Takes the entries of the file a server before the database kept them
  /// in (`secrets.json`, sealed the same way) into the database, and keeps
  /// the file as `secrets.json.migrated`; answers how many. Nothing when
  /// the file is not there.
  static Future<int> migrateFile(
    File file,
    TomSecretsStoreDatabase database,
  ) async {
    if (!file.existsSync()) return 0;
    final entries = (jsonDecode(file.readAsStringSync()) as Map)
        .cast<String, Object?>();
    for (final MapEntry(:key, :value) in entries.entries) {
      if (value is Map) await database.putSecret(key, jsonEncode(value));
    }
    file.renameSync('${file.path}.migrated');
    return entries.length;
  }
}
