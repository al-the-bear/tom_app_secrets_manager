// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's backup export (protocol.md 6.25, B1): a tar archive
/// whose first member is `manifest.json`, then the server's public keys and
/// every client's records, realms, device lists, kept vault versions, head
/// log and realm audit. It never holds a vault key, a GitHub realm's token,
/// the server's or owner's secret keys, or an invitation.
///
/// Layout (the protocol's vectors, `vectors/backups.json`):
///
/// ```text
/// manifest.json
/// server/identity.pub                      the identity key's public half
/// server/owner.json                        the owner keys and threshold
/// clients/<client>/client.json             name, policy, state, admins
/// clients/<client>/realms/<realm>/realm.json
/// clients/<client>/realms/<realm>/lists/<list>.json
/// clients/<client>/realms/<realm>/heads/<vault>.json   the kept versions
/// clients/<client>/realms/<realm>/blobs/<sha256>
/// clients/<client>/realms/<realm>/log/leaves.json      the head log
/// clients/<client>/realms/<realm>/log/audit.jsonl      the realm's audit
/// clients/<client>/realms/<realm>/log/audit.state.json
/// ```
///
/// A list or vault name is written with every character outside
/// `A-Z a-z 0-9 . _ ~ -` as `%XX` (a vault's folders stay folders), so the
/// export unpacks on every file system, Windows' included. A `github` realm
/// keeps its vaults in its repository: the export holds its record and
/// lists, not its files.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import 'realm_storage.dart';
import 'tenancy.dart';

/// The manifest's format name.
const String tomSecretsBackupManifestFormat = 'tsm-backup-manifest';

/// The file name of an export made at [created]:
/// `tsm-backup-<yyyymmdd>T<hhmmss>Z.tar`.
String tomSecretsBackupFileName(DateTime created) {
  final t = created.toUtc().toIso8601String();
  final stamp = t.substring(0, 19).replaceAll('-', '').replaceAll(':', '');
  return 'tsm-backup-${stamp}Z.tar';
}

final RegExp _backupName = RegExp(r'^tsm-backup-(\d{8})T(\d{6})Z\.tar$');

/// The time an export's file [name] says it was made, or null for another
/// file.
DateTime? tomSecretsBackupCreatedOf(String name) {
  final m = _backupName.firstMatch(name);
  if (m == null) return null;
  final d = m.group(1)!;
  final t = m.group(2)!;
  return DateTime.utc(
    int.parse(d.substring(0, 4)),
    int.parse(d.substring(4, 6)),
    int.parse(d.substring(6, 8)),
    int.parse(t.substring(0, 2)),
    int.parse(t.substring(2, 4)),
    int.parse(t.substring(4, 6)),
  );
}

/// One segment of a list or vault name as a file name.
String tomSecretsBackupSegment(String name) {
  final out = StringBuffer();
  for (final b in utf8.encode(name)) {
    final c = String.fromCharCode(b);
    if (RegExp(r'[A-Za-z0-9._~-]').hasMatch(c) && b < 128) {
      out.write(c);
    } else {
      out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  final s = out.toString();
  // `.` and `..` are no names a file system keeps.
  return s == '.' || s == '..' ? s.replaceAll('.', '%2E') : s;
}

/// A vault or list name as a relative path: its `/` kept, each segment
/// encoded ([tomSecretsBackupSegment]).
String tomSecretsBackupPath(String name) =>
    name.split('/').map(tomSecretsBackupSegment).join('/');

/// The name [tomSecretsBackupPath] wrote.
String tomSecretsBackupName(String path) =>
    path.split('/').map(Uri.decodeComponent).join('/');

/// What a backup reads of the store: its records and the storage of each
/// realm, given by the store service.
abstract interface class TomSecretsBackupSource {
  /// The identity key's fingerprint (the manifest's `server`).
  String get server;

  /// The identity key's public half.
  Uint8List get identityPublicKey;

  /// The owner keys and threshold (`/v1/identity`'s `owners`).
  Map<String, Object?> get owners;

  /// The clients and realms.
  TomSecretsTenancy get tenancy;

  /// The storage of [realm].
  TomSecretsRealmStorage storageOf(TomSecretsRealmRecord realm);

  /// The store's directory (the head logs and realm audits live there).
  String get directory;
}

/// A backup export written.
final class TomSecretsBackupInfo {
  /// The export [file] of [size] bytes made at [created].
  const TomSecretsBackupInfo({
    required this.file,
    required this.size,
    required this.created,
    this.targets = const [],
  });

  /// From its JSON (`last.json`, `owner.backupInfo`).
  factory TomSecretsBackupInfo.fromJson(Map<String, Object?> json) =>
      TomSecretsBackupInfo(
        file: json['file']! as String,
        size: (json['size']! as num).toInt(),
        created: DateTime.parse(json['created']! as String),
        targets: [for (final t in (json['targets'] as List?) ?? []) '$t'],
      );

  /// The file name.
  final String file;

  /// Its size in bytes.
  final int size;

  /// When the snapshot was taken.
  final DateTime created;

  /// Where it was written besides the server's backup folder.
  final List<String> targets;

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'file': file,
    'size': size,
    'created': _time(created),
    'sealed': false,
    if (targets.isNotEmpty) 'targets': targets,
  };
}

/// [t] as an export names times: RFC 3339 in UTC, whole seconds.
String tomSecretsBackupTime(DateTime t) =>
    t.toUtc().toIso8601String().replaceFirst(RegExp(r'\.\d+'), '');

String _time(DateTime t) => tomSecretsBackupTime(t);

String _sha(List<int> bytes) => crypto.sha256.convert(bytes).toString();

Uint8List _json(Object value) => Uint8List.fromList(
  utf8.encode(const JsonEncoder.withIndent('  ').convert(value)),
);

/// The members of an export of [source] made at [created], in order:
/// `manifest.json` first. Read while the store's writes wait.
Future<List<({String path, Uint8List bytes})>> tomSecretsBackupMembers(
  TomSecretsBackupSource source,
  DateTime created,
) async {
  final files = <({String path, Uint8List bytes})>[];
  void add(String path, List<int> bytes) =>
      files.add((path: path, bytes: Uint8List.fromList(bytes)));

  add('server/identity.pub', source.identityPublicKey);
  add('server/owner.json', _json(source.owners));
  final tenancy = source.tenancy;
  final clients = tenancy.clients.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  for (final client in clients) {
    final base = 'clients/${client.id}';
    add('$base/client.json', _json(client.toJson()));
    final realms = tenancy.realmsOf(client.id)
      ..sort((a, b) => a.id.compareTo(b.id));
    for (final realm in realms) {
      final r = '$base/realms/${realm.id}';
      add('$r/realm.json', _json(realm.toJson()..remove('deviceLists')));
      final lists = realm.deviceLists.keys.toList()..sort();
      for (final list in lists) {
        add(
          '$r/lists/${tomSecretsBackupPath(list)}.json',
          _json(realm.deviceLists[list]!),
        );
      }
      if (realm.storage != TomSecretsStorageKind.github) {
        final storage = source.storageOf(realm);
        final blobs = <String>{};
        for (final vault in await storage.vaults()) {
          final index = await storage.index(vault);
          if (index == null) continue;
          add(
            '$r/heads/${tomSecretsBackupPath(vault)}.json',
            _json(index.toJson()),
          );
          for (final v in index.versions) {
            final blob = v['blob']! as String;
            if (!blobs.add(blob)) continue;
            final bytes = await storage.blob(vault, blob);
            // A version whose blob is gone (an older version dropped by
            // another instance meanwhile) is restored without it.
            if (bytes != null) add('$r/blobs/$blob', bytes);
          }
        }
      }
      // The head log and the realm's audit: read in one piece each (their
      // appends are synchronous, so a read never sees half a line).
      final logFile = File(
        p.join(source.directory, 'logs', client.id, '${realm.id}.json'),
      );
      if (logFile.existsSync()) {
        add('$r/log/leaves.json', logFile.readAsBytesSync());
      }
      final audit = p.join(source.directory, 'realm-audit', client.id);
      for (final (file, name) in [
        ('${realm.id}.jsonl', 'audit.jsonl'),
        ('${realm.id}.state.json', 'audit.state.json'),
      ]) {
        final f = File(p.join(audit, file));
        if (f.existsSync()) add('$r/log/$name', f.readAsBytesSync());
      }
    }
  }
  final manifest = {
    'format': tomSecretsBackupManifestFormat,
    'version': 1,
    'server': source.server,
    'created': _time(created),
    'clients': [for (final c in clients) c.id],
    'files': [
      for (final f in files)
        {'path': f.path, 'size': f.bytes.length, 'sha256': _sha(f.bytes)},
    ],
  };
  return [(path: 'manifest.json', bytes: _json(manifest)), ...files];
}

/// The tar archive of [members].
Uint8List tomSecretsBackupTar(List<({String path, Uint8List bytes})> members) {
  final archive = Archive();
  for (final m in members) {
    archive.addFile(ArchiveFile.bytes(m.path, m.bytes)..mode = 420);
  }
  return TarEncoder().encodeBytes(archive);
}

/// A [TomSecretsBackupExport] that cannot be restored.
final class TomSecretsBackupException implements Exception {
  /// Refused for [message].
  const TomSecretsBackupException(this.message);

  /// Why.
  final String message;

  @override
  String toString() => 'backup: $message';
}

/// An export read back: its manifest and files, every file's size and
/// hash checked against the manifest.
final class TomSecretsBackupExport {
  TomSecretsBackupExport._(this.manifest, this.files);

  /// Reads the export at [path]: a `.tar` file, or a folder it was unpacked
  /// into (`manifest.json` at its top). Refuses a manifest of another
  /// format or version, a file it lists that is missing or differs, and a
  /// file outside the export's layout.
  static TomSecretsBackupExport read(String path) {
    final Map<String, Uint8List> raw;
    if (FileSystemEntity.isDirectorySync(path)) {
      raw = {
        for (final f in Directory(path).listSync(recursive: true))
          if (f is File)
            p.relative(f.path, from: path).replaceAll(r'\', '/'): f
                .readAsBytesSync(),
      };
    } else {
      final archive = TarDecoder().decodeBytes(File(path).readAsBytesSync());
      raw = {
        for (final f in archive.files)
          if (f.isFile) f.name: f.readBytes()!,
      };
    }
    final manifestBytes = raw['manifest.json'];
    if (manifestBytes == null) {
      throw const TomSecretsBackupException('no manifest.json');
    }
    final manifest = (jsonDecode(utf8.decode(manifestBytes)) as Map)
        .cast<String, Object?>();
    if (manifest['format'] != tomSecretsBackupManifestFormat ||
        manifest['version'] != 1) {
      throw TomSecretsBackupException(
        'not a backup export of version 1 (${manifest['format']} '
        '${manifest['version']})',
      );
    }
    final files = <String, Uint8List>{};
    for (final f in (manifest['files']! as List).cast<Map>()) {
      final path = '${f['path']}';
      if (path.startsWith('/') ||
          path.split('/').contains('..') ||
          !(path.startsWith('server/') || path.startsWith('clients/'))) {
        throw TomSecretsBackupException('a file outside the layout: $path');
      }
      final bytes = raw[path];
      if (bytes == null) {
        throw TomSecretsBackupException('missing: $path');
      }
      if (bytes.length != f['size'] || _sha(bytes) != f['sha256']) {
        throw TomSecretsBackupException('changed: $path');
      }
      files[path] = bytes;
    }
    return TomSecretsBackupExport._(manifest, files);
  }

  /// The manifest.
  final Map<String, Object?> manifest;

  /// The files by path.
  final Map<String, Uint8List> files;

  /// The identity key's fingerprint it was made under.
  String get server => '${manifest['server']}';

  /// When it was made.
  DateTime get created => DateTime.parse('${manifest['created']}');

  Map<String, Object?> _object(String path) =>
      (jsonDecode(utf8.decode(files[path]!)) as Map).cast<String, Object?>();

  /// Its clients.
  List<TomSecretsClientRecord> get clients => [
    for (final id in (manifest['clients']! as List).cast<String>())
      TomSecretsClientRecord.fromJson(_object('clients/$id/client.json')),
  ];

  /// The realms of [client], each with its device lists.
  List<TomSecretsRealmRecord> realmsOf(String client) {
    final prefix = 'clients/$client/realms/';
    final ids = {
      for (final f in files.keys)
        if (f.startsWith(prefix) && f.endsWith('/realm.json'))
          f.substring(prefix.length, f.length - '/realm.json'.length),
    }.toList()..sort();
    return [
      for (final id in ids)
        TomSecretsRealmRecord.fromJson({
          ..._object('$prefix$id/realm.json'),
          'deviceLists': {
            for (final f in files.keys)
              if (f.startsWith('$prefix$id/lists/') && f.endsWith('.json'))
                tomSecretsBackupName(
                  f.substring(
                    '$prefix$id/lists/'.length,
                    f.length - '.json'.length,
                  ),
                ): _object(
                  f,
                ),
          },
        }),
    ];
  }

  /// The kept vault versions of [client]'s [realm], with the blobs they
  /// name that the export holds.
  List<({TomSecretsVaultIndex index, Map<String, Uint8List> blobs})> vaultsOf(
    String client,
    String realm,
  ) {
    final base = 'clients/$client/realms/$realm';
    final out =
        <({TomSecretsVaultIndex index, Map<String, Uint8List> blobs})>[];
    for (final f in files.keys.toList()..sort()) {
      if (!f.startsWith('$base/heads/') || !f.endsWith('.json')) continue;
      final index = TomSecretsVaultIndex.fromJson(_object(f));
      out.add((
        index: index,
        blobs: {
          for (final v in index.versions)
            '${v['blob']}': ?files['$base/blobs/${v['blob']}'],
        },
      ));
    }
    return out;
  }

  /// The file [name] of [client]'s [realm]'s `log/`, or null.
  Uint8List? logOf(String client, String realm, String name) =>
      files['clients/$client/realms/$realm/log/$name'];
}

/// **[D]** The newest backup written into [backupDirectory] (its
/// `last.json`), or null before the first.
TomSecretsBackupInfo? tomSecretsLastBackup(String backupDirectory) {
  final file = File(p.join(backupDirectory, 'last.json'));
  if (!file.existsSync()) return null;
  try {
    return TomSecretsBackupInfo.fromJson(
      (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>(),
    );
  } on Object {
    return null;
  }
}
