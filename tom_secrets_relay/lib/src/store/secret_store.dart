// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's secret store (protocol.md 6.16): the GitHub
/// tokens of its `github` realms, sealed with AES-256-GCM under a key
/// derived from the server identity key (`tsm-server-store-v1`), in one
/// file of the storage directory, never in the tenancy records. A copy of
/// the storage without the identity key gives no token.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:tom_core_storage/settings.dart' show TomSecretStore;

import 'server_keys.dart';

/// The HKDF info of the secret store's key.
const String tomSecretsServerStoreInfo = 'tsm-server-store-v1';

/// A [TomSecretStore] in one sealed file.
final class TomSecretsServerSecretStore implements TomSecretStore {
  /// The store in [file], sealed under [key] (32 bytes).
  TomSecretsServerSecretStore(this.file, List<int> key)
    : _key = SecretKey(List<int>.of(key));

  /// The store of [keys]' identity key in [file].
  factory TomSecretsServerSecretStore.of(
    TomSecretsServerKeys keys,
    File file,
  ) => TomSecretsServerSecretStore(
    file,
    keys.identity.derive(tomSecretsServerStoreInfo),
  );

  /// The sealed file.
  final File file;

  final SecretKey _key;
  final _aead = AesGcm.with256bits();

  Future<Map<String, Object?>> _entries() async {
    if (!file.existsSync()) return {};
    return (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
  }

  Future<void> _save(Map<String, Object?> entries) async {
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(jsonEncode(entries), flush: true);
    await tomSecretsOwnerOnly(temp.path);
    temp.renameSync(file.path);
  }

  @override
  Future<String?> read(String handle) async {
    final entry = (await _entries())[handle];
    if (entry is! Map) return null;
    final box = SecretBox(
      base64.decode(entry['ciphertext']! as String),
      nonce: base64.decode(entry['nonce']! as String),
      mac: Mac(base64.decode(entry['mac']! as String)),
    );
    final plain = await _aead.decrypt(
      box,
      secretKey: _key,
      aad: utf8.encode(handle),
    );
    return utf8.decode(plain);
  }

  @override
  Future<void> write(String handle, String secret) async {
    final entries = await _entries();
    final box = await _aead.encrypt(
      Uint8List.fromList(utf8.encode(secret)),
      secretKey: _key,
      aad: utf8.encode(handle),
    );
    entries[handle] = {
      'nonce': base64.encode(box.nonce),
      'ciphertext': base64.encode(box.cipherText),
      'mac': base64.encode(box.mac.bytes),
    };
    await _save(entries);
  }

  @override
  Future<void> delete(String handle) async {
    final entries = await _entries();
    if (entries.remove(handle) != null) await _save(entries);
  }
}
