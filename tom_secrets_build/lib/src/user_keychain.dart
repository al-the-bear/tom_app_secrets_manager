// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The user's own items in the OS keychain on Windows and Linux (the
/// Credential Manager, libsecret), as the CI checks them (tsm_do16b): a
/// snapshot before the suites and the smoke run, compared after. Only the
/// items' names and when they were last written are kept, never a secret.
///
/// The user's own items are those of [tomSecretsKeychainService]; a test's
/// or a scratch installation's live under `tom-secrets-manager.<16 hex>`
/// (`tomSecretsOsKeychainService`) and are not the user's.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:tom_secrets_client/admin.dart' show tomSecretsKeychainService;

/// The user's own items: handle → when it was last written (an opaque
/// stamp), as [secretsUserKeychainItems] reads them.
typedef SecretsKeychainSnapshot = Map<String, String>;

/// The user's own items in this machine's OS keychain, or null where none
/// can be read (macOS, which has its own check; Linux without a D-Bus
/// session or `secret-tool`; a Windows session without the Credential
/// Manager).
SecretsKeychainSnapshot? secretsUserKeychainItems() {
  if (Platform.isWindows) {
    final all = _windowsTargets();
    if (all == null) return null;
    return secretsUserItemsOfTargets(all);
  }
  if (Platform.isLinux) {
    if ((Platform.environment['DBUS_SESSION_BUS_ADDRESS'] ?? '').isEmpty) {
      return null;
    }
    try {
      final r = Process.runSync('secret-tool', [
        'search',
        '--all',
        'service',
        tomSecretsKeychainService,
      ]);
      // No item found answers exit code 1 and nothing on standard output.
      if (r.exitCode != 0 && '${r.stdout}'.trim().isNotEmpty) return null;
      return secretsParseSecretToolSearch('${r.stdout}\n${r.stderr}');
    } on ProcessException {
      return null;
    }
  }
  return null;
}

/// The user's own items of the Credential Manager targets [targets]
/// (target → last written): `tom-secrets-manager/<handle>` only.
SecretsKeychainSnapshot secretsUserItemsOfTargets(
  Map<String, String> targets,
) => {
  for (final MapEntry(:key, :value) in targets.entries)
    if (key.startsWith('$tomSecretsKeychainService/'))
      key.substring(tomSecretsKeychainService.length + 1): value,
};

/// The scratch items of the Credential Manager targets [targets]: those a
/// test's or a scratch installation's keychain left
/// (`tom-secrets-manager.<16 hex>/<handle>`), never the user's.
List<String> secretsScratchTargets(Iterable<String> targets) => [
  for (final t in targets)
    if (RegExp(
      '^${RegExp.escape(tomSecretsKeychainService)}\\.[0-9a-f]{16}/',
    ).hasMatch(t))
      t,
]..sort();

/// The items `secret-tool search --all` printed in [output]: handle →
/// modified. The `secret = …` lines are never kept.
SecretsKeychainSnapshot secretsParseSecretToolSearch(String output) {
  final items = <String, String>{};
  String? handle;
  String? modified;
  void flush() {
    if (handle != null) items[handle!] = modified ?? '';
    handle = null;
    modified = null;
  }

  for (final raw in output.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('[') && line.endsWith(']')) {
      flush();
      continue;
    }
    final eq = line.indexOf(' = ');
    if (eq < 0) continue;
    final key = line.substring(0, eq);
    final value = line.substring(eq + 3);
    if (key == 'attribute.handle') handle = value;
    if (key == 'modified') modified = value;
  }
  flush();
  return items;
}

/// What changed between [before] and [after]: each removed, added or
/// rewritten handle, as one line; empty when nothing did.
List<String> secretsKeychainChanges(
  SecretsKeychainSnapshot before,
  SecretsKeychainSnapshot after,
) => [
  for (final h in before.keys.toList()..sort())
    if (!after.containsKey(h))
      'removed: $h'
    else if (after[h] != before[h])
      'rewritten: $h',
  for (final h in after.keys.toList()..sort())
    if (!before.containsKey(h)) 'added: $h',
];

/// Deletes the Credential Manager's scratch items ([secretsScratchTargets]),
/// which tests and scratch installations leave; answers their targets.
/// Elsewhere nothing.
List<String> secretsDeleteScratchKeychainItems() {
  if (!Platform.isWindows) return const [];
  final all = _windowsTargets();
  if (all == null) return const [];
  final scratch = secretsScratchTargets(all.keys);
  final advapi = DynamicLibrary.open('advapi32.dll');
  final delete = advapi
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Uint32, Uint32),
        int Function(Pointer<Utf16>, int, int)
      >('CredDeleteW');
  for (final t in scratch) {
    final target = t.toNativeUtf16();
    try {
      delete(target, _credTypeGeneric, 0);
    } finally {
      calloc.free(target);
    }
  }
  return scratch;
}

const int _credTypeGeneric = 1;

/// Every generic Credential Manager item of the product (`tom-secrets-
/// manager*`): target → last written (the FILETIME as a number). The secrets
/// are never read out. Null when the Credential Manager does not answer.
Map<String, String>? _windowsTargets() {
  final advapi = DynamicLibrary.open('advapi32.dll');
  final enumerate = advapi
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Pointer<Pointer<_Credential>>>,
        ),
        int Function(
          Pointer<Utf16>,
          int,
          Pointer<Uint32>,
          Pointer<Pointer<Pointer<_Credential>>>,
        )
      >('CredEnumerateW', isLeaf: true);
  final free = advapi
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CredFree');
  final filter = '$tomSecretsKeychainService*'.toNativeUtf16();
  final count = calloc<Uint32>();
  final list = calloc<Pointer<Pointer<_Credential>>>();
  try {
    // Leaf calls, so the VM leaves the thread's last error as the call set
    // it.
    final kernel = DynamicLibrary.open('kernel32.dll');
    final lastError = kernel.lookupFunction<Uint32 Function(), int Function()>(
      'GetLastError',
      isLeaf: true,
    );
    if (enumerate(filter, 0, count, list) == 0) {
      // ERROR_NOT_FOUND: no item; any other error (an SSH logon's
      // ERROR_NO_SUCH_LOGON_SESSION): no Credential Manager.
      return lastError() == 1168 ? <String, String>{} : null;
    }
    final items = <String, String>{};
    for (var i = 0; i < count.value; i++) {
      final c = list.value[i].ref;
      if (c.type != _credTypeGeneric) continue;
      final stamp = (c.lastWrittenHigh << 32) | c.lastWrittenLow;
      items[c.targetName.toDartString()] = '$stamp';
    }
    free(list.value.cast());
    return items;
  } finally {
    calloc.free(filter);
    calloc.free(count);
    calloc.free(list);
  }
}

/// `CREDENTIALW`: the fields up to `LastWritten` are read; the blob is not.
final class _Credential extends Struct {
  @Uint32()
  external int flags;
  @Uint32()
  external int type;
  external Pointer<Utf16> targetName;
  external Pointer<Utf16> comment;
  @Uint32()
  external int lastWrittenLow;
  @Uint32()
  external int lastWrittenHigh;
  @Uint32()
  external int credentialBlobSize;
  external Pointer<Uint8> credentialBlob;
  @Uint32()
  external int persist;
  @Uint32()
  external int attributeCount;
  external Pointer<Void> attributes;
  external Pointer<Utf16> targetAlias;
  external Pointer<Utf16> userName;
}
