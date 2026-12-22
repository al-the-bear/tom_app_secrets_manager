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
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'realm_storage.dart';
import 'tenancy.dart';

/// The manifest's format name.
const String tomSecretsBackupManifestFormat = 'tsm-backup-manifest';

/// The file name of an export made at [created]:
/// `tsm-backup-<yyyymmdd>T<hhmmss>Z.tar`, or `.tsm-backup` when [sealed]
/// (protocol.md 6.25, B3).
String tomSecretsBackupFileName(DateTime created, {bool sealed = false}) {
  final t = created.toUtc().toIso8601String();
  final stamp = t.substring(0, 19).replaceAll('-', '').replaceAll(':', '');
  return 'tsm-backup-${stamp}Z.${sealed ? 'tsm-backup' : 'tar'}';
}

final RegExp _backupName = RegExp(
  r'^tsm-backup-(\d{8})T(\d{6})Z\.(tar|tsm-backup)$',
);

/// Whether the export file [name] is a sealed one (`.tsm-backup`).
bool tomSecretsBackupIsSealedName(String name) => name.endsWith('.tsm-backup');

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
    this.sealed = false,
    this.targets = const [],
  });

  /// From its JSON (`last.json`, `owner.backupInfo`).
  factory TomSecretsBackupInfo.fromJson(Map<String, Object?> json) =>
      TomSecretsBackupInfo(
        file: json['file']! as String,
        size: (json['size']! as num).toInt(),
        created: DateTime.parse(json['created']! as String),
        sealed: json['sealed'] == true,
        targets: [for (final t in (json['targets'] as List?) ?? []) '$t'],
      );

  /// Whether it is sealed to the owner's backup recipients (B3).
  final bool sealed;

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
    'sealed': sealed,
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
///
/// A sealed export's manifest carries [headerHash], the SHA-256 of its
/// header line ([tomSecretsBackupHeaderLine]).
Future<List<({String path, Uint8List bytes})>> tomSecretsBackupMembers(
  TomSecretsBackupSource source,
  DateTime created, {
  String? headerHash,
}) async {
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
    'headerHash': ?headerHash,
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

  /// Reads the export at [path]: a `.tar` file, a sealed `.tsm-backup`
  /// file (opened with [identities], the owner's backup keys), or a folder
  /// a plain export was unpacked into (`manifest.json` at its top).
  /// Refuses a manifest of another format or version, a file it lists that
  /// is missing or differs, a file outside the export's layout, and a
  /// sealed export without a key that opens it or whose manifest does not
  /// name its header.
  static Future<TomSecretsBackupExport> read(
    String path, {
    Iterable<TomSecretsAgeIdentity> identities = const [],
  }) async {
    if (FileSystemEntity.isDirectorySync(path)) {
      return fromFiles({
        for (final f in Directory(path).listSync(recursive: true))
          if (f is File)
            p.relative(f.path, from: path).replaceAll(r'\', '/'): f
                .readAsBytesSync(),
      });
    }
    return fromBytes(File(path).readAsBytesSync(), identities: identities);
  }

  /// The export in [bytes]: a tar archive, or a sealed export (its header
  /// line, then an `age` file) opened with [identities].
  static Future<TomSecretsBackupExport> fromBytes(
    Uint8List bytes, {
    Iterable<TomSecretsAgeIdentity> identities = const [],
  }) async {
    if (bytes.isNotEmpty && bytes.first == 0x7b) {
      final header = tomSecretsParseBackupHeader(bytes);
      if (identities.isEmpty) {
        throw const TomSecretsBackupException(
          'the export is sealed: give the backup identity that opens it '
          '(--identity <file>)',
        );
      }
      final Uint8List tar;
      try {
        tar = await tomSecretsAgeDecrypt(
          Uint8List.sublistView(bytes, header.ageOffset),
          identities,
        );
      } on TomSecretsAgeException catch (e) {
        throw TomSecretsBackupException(
          e.reason == TomSecretsAgeFailure.noMatch
              ? 'no backup identity given opens this sealed export'
              : 'the sealed export is damaged: ${e.message}',
        );
      }
      return fromFiles(_untar(tar), headerHash: header.headerHash);
    }
    return fromFiles(_untar(bytes));
  }

  static Map<String, Uint8List> _untar(Uint8List bytes) {
    final Archive archive;
    try {
      archive = TarDecoder().decodeBytes(bytes);
    } on Object catch (e) {
      throw TomSecretsBackupException('not an export archive: $e');
    }
    return {
      for (final f in archive.files)
        if (f.isFile) f.name: f.readBytes()!,
    };
  }

  /// The export of the files [raw] by path (`manifest.json` among them);
  /// a sealed export's manifest must name [headerHash].
  static TomSecretsBackupExport fromFiles(
    Map<String, Uint8List> raw, {
    String? headerHash,
  }) {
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
    if (headerHash != null && manifest['headerHash'] != headerHash) {
      throw const TomSecretsBackupException(
        'the sealed export\'s manifest does not name its header: refused',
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

// --- [D] the sealed backup (B3, protocol.md 6.25) -----------------------------

/// The header line of a sealed export made at [created] with [id] (16
/// random bytes): the canonical JSON `{"created","format","id","version"}`
/// (members sorted, no white space) and a line feed.
Uint8List tomSecretsBackupHeaderLine(DateTime created, List<int> id) {
  if (id.length != 16) throw ArgumentError('an id is 16 bytes');
  final text =
      '{"created":"${tomSecretsBackupTime(created)}","format":"tsm-backup",'
      '"id":"${base64Url.encode(id).replaceAll('=', '')}","version":1}\n';
  return Uint8List.fromList(utf8.encode(text));
}

/// A sealed export's header as read.
typedef TomSecretsBackupHeader = ({
  DateTime created,
  String id,
  String headerHash,
  int ageOffset,
});

/// The header of the sealed export [bytes]: refused unless its first line
/// is exactly the canonical header (at most 1,024 bytes: the members
/// `created` (UTC, whole seconds, `Z`), `format` `tsm-backup`, `id` (16
/// bytes, base64url without padding), `version` 1, sorted, no white space)
/// and an `age` file follows.
TomSecretsBackupHeader tomSecretsParseBackupHeader(Uint8List bytes) {
  Never refuse(String why) =>
      throw TomSecretsBackupException('not a sealed export: $why');
  final end = bytes.indexOf(0x0a);
  if (end < 0 || end >= 1024) refuse('no header line');
  final line = Uint8List.sublistView(bytes, 0, end + 1);
  Map<String, Object?> json;
  try {
    json = (jsonDecode(utf8.decode(line)) as Map).cast<String, Object?>();
  } on Object {
    refuse('the header is not JSON');
  }
  if (json.keys.toList().join(',') != 'created,format,id,version') {
    refuse('the header names other members, or out of order');
  }
  if (json['format'] != 'tsm-backup' || json['version'] != 1) {
    refuse('another format or version');
  }
  final created = '${json['created']}';
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$').hasMatch(created)) {
    refuse('a time that is not UTC in whole seconds');
  }
  final id = '${json['id']}';
  if (!RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(id)) refuse('a short id');
  final canonical = tomSecretsBackupHeaderLine(
    DateTime.parse(created),
    base64Url.decode('$id=='),
  );
  if (!_sameBytes(canonical, line)) refuse('the header is not canonical');
  final rest = Uint8List.sublistView(bytes, end + 1);
  const ageMagic = 'age-encryption.org/v1';
  if (rest.length < ageMagic.length ||
      utf8.decode(rest.sublist(0, ageMagic.length), allowMalformed: true) !=
          ageMagic) {
    refuse('no age file after the header');
  }
  return (
    created: DateTime.parse(created),
    id: id,
    headerHash: _sha(line),
    ageOffset: end + 1,
  );
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The sealed export: [header] (from [tomSecretsBackupHeaderLine]) and the
/// export [tar] (whose manifest names the header's hash) as an `age` file
/// to the owner's backup [recipients] (hybrid `age1pq1…`).
Future<Uint8List> tomSecretsSealBackup(
  Uint8List header,
  Uint8List tar,
  List<TomSecretsAgeRecipient> recipients,
) async {
  if (recipients.isEmpty || recipients.any((r) => !r.isHybrid)) {
    throw const TomSecretsBackupException(
      'a sealed backup needs hybrid age recipients (age1pq1…)',
    );
  }
  final sealed = await tomSecretsAgeEncrypt(tar, recipients);
  return Uint8List.fromList([...header, ...sealed]);
}

/// The recipients of an `age` recipients file [text]: one per line, blank
/// lines and `#` comments skipped; each a hybrid recipient (`age1pq1…`).
List<TomSecretsAgeRecipient> tomSecretsBackupRecipients(String text) {
  final out = <TomSecretsAgeRecipient>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final TomSecretsAgeRecipient r;
    try {
      r = TomSecretsAgeRecipient.parse(line);
    } on Object {
      throw TomSecretsBackupException('not an age recipient: $line');
    }
    if (!r.isHybrid) {
      throw TomSecretsBackupException(
        'a backup recipient is hybrid (age1pq1…), not $line',
      );
    }
    out.add(r);
  }
  if (out.isEmpty) {
    throw const TomSecretsBackupException('the recipients file names none');
  }
  return out;
}
