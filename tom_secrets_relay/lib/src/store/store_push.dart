// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** What a tsm server tells the devices of a realm as it happens
/// (protocol.md 6.17, "Subscriptions"), and the realm's own audit:
///
/// - [TomSecretsRealmAudit]: every head read, blob fetched, write, removal,
///   device-list change and refusal of a realm, with the device, the vault,
///   the version, the time and the source address (never a blob), as a hash
///   chain in the store's database whose head the identity key signs, one
///   chain for every instance; kept until every client admin's device
///   acknowledged it.
/// - [TomSecretsStorePush]: the devices' subscriptions
///   (`GET /v1/store/subscribe`, a WebSocket): new heads of the vaults each
///   may read, new device lists, the revocation of the device itself (its
///   connections closed), alerts and the audit for client admins; a
///   keepalive `ping` every interval. Events reach the other instances of
///   the server over `tom_core_server`'s cluster invalidation bus.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'server_keys.dart';
import 'store_database.dart';

/// The close code of a subscription whose device was revoked or whose
/// session ended: subscribe again after a new sign-in, or not at all.
const int tomSecretsSubscriptionRevoked = 4401;

/// The close code of every subscription when the server stops: a normal
/// closure (1000; a WebSocket peer may send no other code below 3000), the
/// devices subscribe again once it answers.
const int tomSecretsSubscriptionStopping = 1000;

/// A realm's audit chain, kept in the store's database
/// (`tsm_realm_audit`, its acknowledgements and base in
/// `tsm_realm_audit_state`), so every instance of the server appends to the
/// same chain and signs the same head.
final class TomSecretsRealmAudit {
  /// The chain of [client]/[realm] in [database]; an older server's files
  /// of it under [directory] (`realm-audit/<client>/<realm>.jsonl` and
  /// `.state.json`) are taken in at its first use.
  TomSecretsRealmAudit(this.database, this.directory, this.client, this.realm);

  /// The store's database.
  final TomSecretsStoreDatabase database;

  /// The store's directory.
  final String directory;

  /// The client.
  final String client;

  /// The realm.
  final String realm;

  /// How long acknowledged records are still kept.
  static const Duration keepAcknowledged = Duration(days: 30);

  /// The most records a batch carries.
  static const int maxBatch = 500;

  /// The chain's key in the database: `<client>/<realm>`.
  String get key => '$client/$realm';

  bool _migrated = false;

  /// An older server's files of the chain taken in once: into an empty
  /// chain its records and state; the files kept as `.migrated` either way.
  Future<void> _migrate() async {
    if (_migrated) return;
    _migrated = true;
    final base = p.join(directory, 'realm-audit', client, realm);
    final records = File('$base.jsonl');
    final state = File('$base.state.json');
    if (!records.existsSync() && !state.existsSync()) return;
    final empty =
        await database.realmAuditLast(key) == null &&
        (await database.realmAuditState(key)).isEmpty;
    if (empty) {
      if (state.existsSync()) {
        await database.putRealmAuditState(
          key,
          (jsonDecode(state.readAsStringSync()) as Map).cast<String, Object?>(),
        );
      }
      if (records.existsSync()) {
        for (final line in records.readAsLinesSync()) {
          if (line.isEmpty) continue;
          final r = (jsonDecode(line) as Map).cast<String, Object?>();
          await database.appendRealmAudit(
            key,
            tomSecretsStoreAuditGenesis,
            (seq, prev) => r,
          );
        }
      }
    } else {
      tomLog.warn(
        'store: the audit of $key is in the database already; $base.* kept '
        'as .migrated only',
      );
    }
    for (final f in [records, state]) {
      if (f.existsSync()) f.renameSync('${f.path}.migrated');
    }
  }

  /// Appends a record of [fields] (its `event` and what it says) at [now];
  /// answers it with its `seq`, `prev` and `hash`. Every instance appends to
  /// the one chain, in order.
  Future<Map<String, Object?>> append(
    Map<String, Object?> fields,
    DateTime now,
  ) async {
    await _migrate();
    return database.appendRealmAudit(key, tomSecretsStoreAuditGenesis, (
      seq,
      prev,
    ) {
      final record = <String, Object?>{
        'seq': seq,
        'prev': prev,
        'at': now.toUtc().toIso8601String(),
        for (final e in fields.entries)
          if (e.value != null) e.key: e.value,
      };
      record['hash'] = tomSecretsStoreAuditHash(record);
      return record;
    });
  }

  /// The chain's tail: the last record's `seq` and `hash`, else the base's,
  /// else 0 and the genesis.
  Future<({int seq, String hash})> _tail() async {
    await _migrate();
    final last = await database.realmAuditLast(key);
    if (last != null) {
      return (seq: last['seq']! as int, hash: '${last['hash']}');
    }
    final base = (await database.realmAuditState(key))['base'];
    return (
      seq: base is Map ? (base['seq'] as int? ?? 0) : 0,
      hash: base is Map
          ? '${base['hash'] ?? tomSecretsStoreAuditGenesis}'
          : tomSecretsStoreAuditGenesis,
    );
  }

  /// The last record's `seq` (0 before any).
  Future<int> seq() async => (await _tail()).seq;

  /// The records after [from], at most [limit].
  Future<List<Map<String, Object?>>> since(
    int from, {
    int limit = maxBatch,
  }) async {
    await _migrate();
    return database.realmAuditSince(key, from, limit: limit);
  }

  /// The `seq` [device] acknowledged (0 before any).
  Future<int> acknowledged(String device) async {
    await _migrate();
    final acks = (await database.realmAuditState(key))['acks'];
    return acks is Map ? (acks[device] as int? ?? 0) : 0;
  }

  /// Records that [device] (a client admin's `<device>/<keyId>`) holds the
  /// records up to [upTo], and drops the records every one of [admins]
  /// acknowledged that are older than [keepAcknowledged]; under the realm
  /// audits' lock across every instance.
  Future<void> acknowledge(
    String device,
    int upTo,
    Iterable<String> admins,
    DateTime now,
  ) async {
    final tail = await _tail();
    await database.lockedRealmAudit(() async {
      final state = await database.realmAuditState(key);
      final acks = (state['acks'] as Map? ?? {}).cast<String, Object?>();
      final at = upTo.clamp(0, tail.seq);
      if ((acks[device] as int? ?? 0) < at) acks[device] = at;
      state['acks'] = acks;
      final all = admins.toList();
      if (all.isNotEmpty) {
        var floor = tail.seq;
        for (final a in all) {
          final v = acks[a] as int? ?? 0;
          if (v < floor) floor = v;
        }
        final before = now.toUtc().subtract(keepAcknowledged);
        int? dropTo;
        for (final r in await database.realmAuditTimes(key, floor)) {
          final made = DateTime.tryParse(r.at);
          if (made == null || !made.isBefore(before)) break;
          dropTo = r.seq;
        }
        if (dropTo != null) {
          final last = (await database.realmAuditSince(
            key,
            dropTo - 1,
            limit: 1,
          )).single;
          state['base'] = {'seq': last['seq'], 'hash': last['hash']};
          await database.putRealmAuditState(key, state);
          await database.dropRealmAudit(key, dropTo);
          return;
        }
      }
      await database.putRealmAuditState(key, state);
    });
  }

  /// The chain's head signed with [identity] (the server's [server]).
  Future<Map<String, Object?>> head(
    TomSecretsCompositeKey identity,
    String server,
    DateTime now,
  ) async {
    final tail = await _tail();
    final time = now.toUtc().toIso8601String().replaceFirst(
      RegExp(r'\.\d+'),
      '',
    );
    final signature = await identity.sign(
      tomSecretsStoreAuditHeadBytes(
        server: server,
        client: client,
        realm: realm,
        seq: tail.seq,
        hash: tail.hash,
        time: time,
      ),
      tomSecretsStoreAuditHeadContext,
    );
    return {
      'server': server,
      'client': client,
      'realm': realm,
      'seq': tail.seq,
      'hash': tail.hash,
      'time': time,
      'signature': base64.encode(signature),
    };
  }
}

/// One device's subscription.
final class TomSecretsStoreSubscriber {
  TomSecretsStoreSubscriber._(
    this.socket,
    this.client,
    this.realm,
    this.device,
    this.keyId,
    this.admin,
    this.address,
    this.check,
  );

  /// Its socket.
  final TomWebSocketConnection socket;

  /// Its client.
  final String client;

  /// Its realm.
  final String realm;

  /// The device.
  final String device;

  /// Its key's id.
  final String keyId;

  /// Whether it is a client admin's session (it gets the audit and the
  /// alerts).
  final bool admin;

  /// Where it connected from.
  final String address;

  /// Whether its device may read [vault] (`null`: is it still listed at
  /// all).
  final Future<bool> Function(String? vault) check;

  bool _closed = false;

  /// `<device>/<keyId>`, as the audit names it.
  String get actor => '$device/$keyId';

  void _send(Map<String, Object?> event) {
    if (_closed) return;
    try {
      socket.sendText(jsonEncode(event));
    } on Object {
      _closed = true;
    }
  }

  Future<void> _close(int code, String reason) async {
    if (_closed) return;
    _closed = true;
    try {
      await socket.close(code, reason);
    } on Object {
      // Gone already.
    }
  }
}

/// A subscription's cache-shaped receiver on the cluster invalidation bus:
/// an event another instance published is "removed" here, which delivers
/// it. The bus carries a short note of the event (its kind, client, realm,
/// vault; a key of at most 512 characters), which [TomSecretsStorePush.expand]
/// makes the event again from the shared storage.
final class _PushReceiver extends TomCache {
  _PushReceiver(super.name, this.deliver)
    : super(deletionIntervalSeconds: null);

  final void Function(Map<String, Object?> event) deliver;

  @override
  bool removeEntry(String key) {
    try {
      deliver((jsonDecode(key) as Map).cast<String, Object?>());
    } on Object catch (e) {
      tomLog.warn('store: a push event was not delivered: $e');
    }
    return false;
  }
}

/// The subscriptions of this instance.
final class TomSecretsStorePush {
  /// The subscriptions of the server [server], each pinged every
  /// [pingEvery] (zero: never).
  TomSecretsStorePush(this.server, {required this.pingEvery}) {
    _receiver = _PushReceiver('tsm-store-push:$server', _deliver);
    TomCacheManager.addCache(_receiver);
  }

  /// The server's fingerprint.
  final String server;

  /// The keepalive interval.
  final Duration pingEvery;

  late final _PushReceiver _receiver;
  final Set<TomSecretsStoreSubscriber> _subscribers = {};

  /// Called when the first subscriber of a realm arrives (answers what
  /// ends it when the last leaves): the `github` realms' head watch,
  /// started before the subscriber is told it is subscribed.
  Future<void Function()> Function(String client, String realm)? onFirstOfRealm;
  final Map<String, Future<void Function()>> _realmWatches = {};

  /// The subscriptions open on this instance.
  Iterable<TomSecretsStoreSubscriber> get subscribers => _subscribers;

  /// Serves [socket] as the subscription of a device until it or the
  /// session ends: [hello] is sent first, then [backlog] (the audit a
  /// client admin has not acknowledged); [onAck] takes the acknowledgements
  /// it sends; at [ends] (its session's end) it is closed.
  Future<void> serve({
    required TomWebSocketConnection socket,
    required String client,
    required String realm,
    required String device,
    required String keyId,
    required bool admin,
    required String address,
    required DateTime ends,
    required Future<bool> Function(String? vault) check,
    required Map<String, Object?> hello,
    Future<Map<String, Object?>?> Function()? backlog,
    Future<void> Function(int upTo)? onAck,
  }) async {
    final sub = TomSecretsStoreSubscriber._(
      socket,
      client,
      realm,
      device,
      keyId,
      admin,
      address,
      check,
    );
    _subscribers.add(sub);
    final realmKey = '$client/$realm';
    final first = onFirstOfRealm;
    if (first != null) {
      try {
        await _realmWatches.putIfAbsent(realmKey, () => first(client, realm));
      } on Object catch (e) {
        _realmWatches.remove(realmKey)?.ignore();
        tomLog.warn('store: the head watch of $realmKey did not start: $e');
      }
    }
    final ping = pingEvery == Duration.zero
        ? null
        : Timer.periodic(pingEvery, (_) {
            if (sub._closed) return;
            try {
              socket.sendText('ping');
            } on Object {
              sub._closed = true;
            }
          });
    final left = ends.difference(DateTime.now().toUtc());
    final end = Timer(left.isNegative ? Duration.zero : left, () {
      sub._send({'op': 'store.push', 'kind': 'session_ended'});
      unawaited(sub._close(tomSecretsSubscriptionRevoked, 'session ended'));
    });
    try {
      sub._send(hello);
      final b = await backlog?.call();
      if (b != null) sub._send(b);
      await for (final m in socket.messages) {
        if (m is! String || m == 'ping' || m == 'pong') continue;
        try {
          final json = (jsonDecode(m) as Map).cast<String, Object?>();
          if (json['op'] == 'store.audit.ack' && json['upTo'] is int) {
            await onAck?.call(json['upTo']! as int);
          }
        } on Object {
          // A malformed message is dropped.
        }
      }
    } finally {
      ping?.cancel();
      end.cancel();
      sub._closed = true;
      _subscribers.remove(sub);
      if (!_subscribers.any((s) => '${s.client}/${s.realm}' == realmKey)) {
        final end = _realmWatches.remove(realmKey);
        if (end != null) unawaited(end.then((f) => f(), onError: (_) {}));
      }
    }
  }

  /// Makes an event another instance published again from its note
  /// (`k` kind, `c` client, `r` realm, `v` vault, `a` alert, `b` blob, `s`
  /// seen, `q` / `n` an audit event's first record and count), from the
  /// storage the instances share; null drops it.
  Future<Map<String, Object?>?> Function(Map<String, Object?> note)? expand;

  /// The longest note the bus carries (the invalidation table's key).
  static const int maxNote = 500;

  /// Tells this instance's subscribers of [event] (`kind`, `client`,
  /// `realm` and what it says) and the other instances, by a note on the
  /// cluster bus. An audit event's note names its first record's `seq`
  /// (`q`) and how many it carries (`n`): the chain is the database's, so
  /// every instance reads the same records again from it.
  Future<void> raise(Map<String, Object?> event) async {
    unawaited(_deliverAsync({'op': 'store.push', ...event}));
    final head = event['head'];
    final records = event['records'];
    final audit = event['kind'] == 'audit' && records is List ? records : null;
    final note = jsonEncode({
      'k': event['kind'],
      'c': event['client'],
      'r': event['realm'],
      'v': ?(head is Map ? head['vault'] : event['vault']),
      'a': ?event['alert'],
      'b': ?event['blob'],
      's': ?event['seen'],
      if (audit != null && audit.isNotEmpty) ...{
        'q': (audit.first as Map)['seq'],
        'n': audit.length,
      },
    });
    if (note.length > maxNote) {
      tomLog.warn('store: a push event reached this instance only (too long)');
      return;
    }
    try {
      // Published only: delivered here above, and a channel never hands a
      // node its own invalidations back.
      await TomCacheInvalidator.channel.publish(
        TomCacheInvalidation.cacheEntry(_receiver.cacheName, note),
      );
    } on Object catch (e) {
      tomLog.warn('store: a push event reached this instance only: $e');
    }
  }

  void _deliver(Map<String, Object?> note) => unawaited(() async {
    final event = await expand?.call(note);
    if (event != null) await _deliverAsync({'op': 'store.push', ...event});
  }());

  Future<void> _deliverAsync(Map<String, Object?> event) async {
    final client = event['client'];
    final realm = event['realm'];
    for (final sub in _subscribers.toList()) {
      if (sub.client != client || sub.realm != realm) continue;
      switch (event['kind']) {
        case 'head' || 'deleted':
          final head = event['head'];
          final vault = head is Map ? '${head['vault']}' : '${event['vault']}';
          if (await sub.check(vault)) sub._send(event);
        case 'devices' || 'admins':
          // A device the lists no longer name is revoked: told, and its
          // connection closed at once.
          if (!await sub.check(null)) {
            sub._send({...event, 'kind': 'revoked'});
            await sub._close(tomSecretsSubscriptionRevoked, 'revoked');
          } else {
            sub._send(event);
          }
        case 'alert' || 'audit':
          if (sub.admin) sub._send(event);
        default:
          sub._send(event);
      }
    }
  }

  /// Closes every subscription.
  Future<void> close() async {
    for (final s in _subscribers.toList()) {
      await s._close(tomSecretsSubscriptionStopping, 'the server stops');
    }
    for (final end in _realmWatches.values) {
      unawaited(end.then((f) => f(), onError: (_) {}));
    }
    _realmWatches.clear();
    TomCacheManager.removeCache(_receiver.cacheName);
  }
}
