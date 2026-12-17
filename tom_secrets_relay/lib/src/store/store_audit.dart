// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's audit on `tom_core_server`'s audit trail: the
/// invitations (made, used, a wrong code, burnt, revoked, expired), the
/// owner's changes (with the owner keys that signed them), every leaf the
/// head log appends (with the tree head it signs) and every blob fetched,
/// each a `TomAuditRecord` in the hash-chained trail `tom_audit_trail` of
/// the store's database (`TomSqlAuditSink`, one chain per instance). An
/// anchor of the chain's head, signed with the server's identity key, is
/// written to `audit-anchors/` every hour and at a stop
/// (`TomAuditAnchorPublisher`). The owner asks the trail through
/// `owner.audit` (`TomAuditView` across every instance's chain). Never a
/// secret: ids, keys' fingerprints, hashes, sizes, times and addresses.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart';

import 'server_keys.dart';

/// The context the identity key signs the audit's anchors under.
const String tomSecretsAuditAnchorContext = 'tsm-audit-anchor-v1';

/// What a store audit record is about: its `target`.
abstract final class TomSecretsAuditTargets {
  /// An invitation (protocol.md 6.19); the key its id.
  static const String invitation = 'invitation';

  /// An owner request (protocol.md 6.18, 6.26); the key its op.
  static const String owner = 'owner';

  /// A realm's head log (protocol.md 6.21); the key `<client>/<realm>`.
  static const String headLog = 'head_log';

  /// A blob fetched (protocol.md 6.17); the key `<client>/<realm>/<blob>`.
  static const String blob = 'blob';
}

/// Signs the audit's anchors with the server's identity key.
final class TomSecretsAuditAnchorSigner implements TomAuditAnchorSigner {
  /// The signer of [identity].
  TomSecretsAuditAnchorSigner(this.identity);

  /// The server's identity key.
  final TomSecretsCompositeKey identity;

  @override
  String get keyId => identity.fingerprint;

  @override
  Future<String> sign(String payload) async => base64.encode(
    await identity.sign(
      Uint8List.fromList(utf8.encode(payload)),
      tomSecretsAuditAnchorContext,
    ),
  );
}

/// Checks the audit's anchors against the server's identity public key.
final class TomSecretsAuditAnchorVerifier implements TomAuditAnchorVerifier {
  /// The verifier of the identity key [publicKey] with [fingerprint].
  const TomSecretsAuditAnchorVerifier(this.fingerprint, this.publicKey);

  /// The identity key's fingerprint (the anchors' key id).
  final String fingerprint;

  /// The identity key's public half.
  final Uint8List publicKey;

  @override
  Future<bool> verify(TomAuditAnchor anchor) async {
    final keyId = anchor.keyId;
    final signature = anchor.signature;
    if (keyId == null || signature == null) return false;
    return verifyPayload(keyId, anchor.signedPayload, signature);
  }

  @override
  Future<bool> verifyPayload(
    String keyId,
    String payload,
    String signature,
  ) async {
    if (keyId != fingerprint) return false;
    try {
      return await tomSecretsCompositeVerify(
        Uint8List.fromList(utf8.encode(payload)),
        base64.decode(signature),
        publicKey,
        tomSecretsAuditAnchorContext,
      );
    } on Object {
      return false;
    }
  }
}

/// The store's audit.
final class TomSecretsStoreAudit {
  TomSecretsStoreAudit._(
    this.sink,
    this.anchors,
    this.view,
    this.writer,
    this._clock,
  );

  /// Opens the trail in [datasource] (its table made when missing) as the
  /// chain [writer] (default `store@<host name>`; give every instance on one
  /// host a name of its own, see [writerOf]), installs it as the
  /// process's audit trail, and starts publishing anchors signed with
  /// [identity] into `audit-anchors/` under [directory] every [anchorEvery].
  static Future<TomSecretsStoreAudit> open({
    required TomDataSource datasource,
    required String directory,
    required TomSecretsCompositeKey identity,
    String? writer,
    Duration anchorEvery = const Duration(hours: 1),
    DateTime Function()? clock,
  }) async {
    final name = writer ?? 'store@${Platform.localHostname}';
    final sink = TomSqlAuditSink(datasource, writer: name);
    final anchors = TomAuditAnchorPublisher(
      sink: sink,
      store: TomFileAuditAnchorStore(
        directory: Directory(p.join(directory, 'audit-anchors')),
      ),
      writer: name,
      signer: TomSecretsAuditAnchorSigner(identity),
      interval: anchorEvery,
    );
    TomAuditTrail.install(sink);
    await anchors.start();
    return TomSecretsStoreAudit._(
      sink,
      anchors,
      TomAuditView(TomSqlAuditTrailSource(datasource)),
      name,
      clock ?? DateTime.now,
    );
  }

  /// The chain name of the instance listening on [port] of this host:
  /// `store@<host name>:<port>`, the same after a restart, so the chain
  /// goes on; a port chosen by the system (0) gets the process id.
  static String writerOf(int port) =>
      'store@${Platform.localHostname}:${port == 0 ? 'pid$pid' : '$port'}';

  /// This instance's chain.
  final TomSqlAuditSink sink;

  /// Its anchors.
  final TomAuditAnchorPublisher anchors;

  /// Every instance's chains, for the owner's questions.
  final TomAuditView view;

  /// This instance's chain's name.
  final String writer;

  final DateTime Function() _clock;
  final _random = Random.secure();

  /// Records [event] about [target] [key] (`invitation_used`, ...): who
  /// ([actor], a key's fingerprint or a device; else the server itself),
  /// the client ([tenant]), what it says ([details], never a secret).
  Future<void> record({
    required String target,
    required String key,
    required String event,
    TomAuditAction action = TomAuditAction.execute,
    TomAuditOutcome outcome = TomAuditOutcome.succeeded,
    String? actor,
    String? tenant,
    Map<String, Object?> details = const {},
    String? detail,
  }) => TomAuditTrail.record(
    TomAuditRecord(
      id: 'tsm-${[for (var i = 0; i < 12; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}',
      timestamp: _clock(),
      actor: actor == null
          ? TomAuditActor.system
          : TomAuditActor(username: actor, authenticated: true),
      action: action,
      target: target,
      targetKey: key,
      outcome: outcome,
      tenant: tenant,
      after: {'event': event, ...details},
      detail: detail,
    ),
  );

  /// The records the owner asks for, newest first, across every instance's
  /// chain: about [target], [key], of the client [tenant], since [from], at
  /// most [limit].
  Future<List<Map<String, Object?>>> query({
    String? target,
    String? key,
    String? tenant,
    DateTime? from,
    int limit = 100,
  }) async {
    final result = await view.query(
      TomAuditQuery(
        target: target,
        targetKey: key,
        tenant: tenant,
        from: from,
        limit: limit,
      ),
    );
    return [
      for (final e in result.entries)
        {
          'writer': e.writer,
          'index': e.entry.index,
          'hash': e.entry.hash,
          'at': e.entry.record.timestamp.toIso8601String(),
          'actor': e.entry.record.actor.username,
          'target': e.entry.record.target,
          'key': e.entry.record.targetKey,
          'tenant': e.entry.record.tenant,
          'outcome': e.entry.record.outcome.name,
          ...e.entry.record.after,
          if (e.entry.record.detail != null) 'detail': e.entry.record.detail,
        },
    ];
  }

  /// Whether this instance's chain verifies.
  Future<bool> verify() async => (await sink.verify()).isValid;

  /// Takes the invitation audit an older server kept in [file]
  /// (`audit.jsonl`, one JSON object per line with `at` and `event`) into
  /// the trail, and keeps the file as `audit.jsonl.migrated`; answers how
  /// many records. Nothing when the file is not there.
  Future<int> migrateFile(File file) async {
    if (!file.existsSync()) return 0;
    var taken = 0;
    for (final line in file.readAsLinesSync()) {
      if (line.trim().isEmpty) continue;
      final Map<String, Object?> e;
      try {
        e = (jsonDecode(line) as Map).cast<String, Object?>();
      } on FormatException {
        continue;
      }
      final at = DateTime.tryParse('${e['at']}') ?? _clock();
      await TomAuditTrail.record(
        TomAuditRecord(
          id: 'tsm-migrated-${taken + 1}-${at.microsecondsSinceEpoch}',
          timestamp: at,
          actor: TomAuditActor.system,
          action: TomAuditAction.execute,
          target: TomSecretsAuditTargets.invitation,
          targetKey: '${e['invitation'] ?? ''}',
          outcome: TomAuditOutcome.succeeded,
          after: {
            for (final x in e.entries)
              if (x.key != 'at') x.key: x.value,
          },
          detail: 'migrated from audit.jsonl',
        ),
      );
      taken++;
    }
    file.renameSync('${file.path}.migrated');
    return taken;
  }

  /// Publishes a last anchor, stops publishing and uninstalls the trail.
  Future<void> close() async {
    try {
      await anchors.publishNow();
    } on Object catch (e) {
      tomLog.warn('store: the last audit anchor was not written: $e');
    }
    anchors.stop();
    if (identical(TomAuditTrail.sink, sink)) TomAuditTrail.uninstall();
  }
}
