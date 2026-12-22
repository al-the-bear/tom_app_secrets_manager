// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** What a tsm server tells the devices of a realm as it happens
/// (protocol.md 6.17, "Subscriptions"), and the realm's own audit:
///
/// - [TomSecretsRealmAudit]: every head read, blob fetched, write, removal,
///   device-list change and refusal of a realm, with the device, the vault,
///   the version, the time and the source address (never a blob), as a hash
///   chain in `realm-audit/<client>/<realm>.jsonl` whose head the identity
///   key signs; kept until every client admin's device acknowledged it.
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

/// The close code of a subscription whose device was revoked or whose
/// session ended: subscribe again after a new sign-in, or not at all.
const int tomSecretsSubscriptionRevoked = 4401;

/// The close code of every subscription when the server stops: a normal
/// closure (1000; a WebSocket peer may send no other code below 3000), the
/// devices subscribe again once it answers.
const int tomSecretsSubscriptionStopping = 1000;

/// A realm's audit chain.
final class TomSecretsRealmAudit {
  /// The chain of [client]/[realm] kept under [directory].
  TomSecretsRealmAudit(this.directory, this.client, this.realm);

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

  String get _base => p.join(directory, 'realm-audit', client, realm);
  File get _records => File('$_base.jsonl');
  File get _state => File('$_base.state.json');

  int? _seq;
  String? _hash;
  Map<String, Object?>? _stateJson;

  Map<String, Object?> get _stateOf {
    final held = _stateJson;
    if (held != null) return held;
    Map<String, Object?> read = {};
    try {
      if (_state.existsSync()) {
        read = (jsonDecode(_state.readAsStringSync()) as Map)
            .cast<String, Object?>();
      }
    } on Object {
      read = {};
    }
    return _stateJson = read;
  }

  void _saveState() {
    _state.parent.createSync(recursive: true);
    final temp = File('${_state.path}.tmp')
      ..writeAsStringSync(jsonEncode(_stateOf), flush: true);
    temp.renameSync(_state.path);
  }

  void _loadTail() {
    if (_seq != null) return;
    final base = _stateOf['base'];
    var seq = base is Map ? (base['seq'] as int? ?? 0) : 0;
    var hash = base is Map
        ? '${base['hash'] ?? tomSecretsStoreAuditGenesis}'
        : tomSecretsStoreAuditGenesis;
    if (_records.existsSync()) {
      for (final line in _records.readAsLinesSync()) {
        if (line.isEmpty) continue;
        final r = (jsonDecode(line) as Map).cast<String, Object?>();
        seq = r['seq']! as int;
        hash = '${r['hash']}';
      }
    }
    _seq = seq;
    _hash = hash;
  }

  /// Appends a record of [fields] (its `event` and what it says) at [now];
  /// answers it with its `seq`, `prev` and `hash`. Written at once, without
  /// an await, so records of one process never interleave.
  Map<String, Object?> append(Map<String, Object?> fields, DateTime now) {
    _loadTail();
    final record = <String, Object?>{
      'seq': _seq! + 1,
      'prev': _hash,
      'at': now.toUtc().toIso8601String(),
      for (final e in fields.entries)
        if (e.value != null) e.key: e.value,
    };
    record['hash'] = tomSecretsStoreAuditHash(record);
    _records.parent.createSync(recursive: true);
    _records.writeAsStringSync(
      '${jsonEncode(record)}\n',
      mode: FileMode.append,
      flush: true,
    );
    _seq = record['seq']! as int;
    _hash = '${record['hash']}';
    return record;
  }

  /// The last record's `seq` (0 before any).
  int get seq {
    _loadTail();
    return _seq!;
  }

  /// The records after [from], at most [limit].
  List<Map<String, Object?>> since(int from, {int limit = maxBatch}) {
    if (!_records.existsSync()) return const [];
    final out = <Map<String, Object?>>[];
    for (final line in _records.readAsLinesSync()) {
      if (line.isEmpty) continue;
      final r = (jsonDecode(line) as Map).cast<String, Object?>();
      if ((r['seq']! as int) <= from) continue;
      out.add(r);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// The `seq` [device] acknowledged (0 before any).
  int acknowledged(String device) {
    final acks = _stateOf['acks'];
    return acks is Map ? (acks[device] as int? ?? 0) : 0;
  }

  /// Records that [device] (a client admin's `<device>/<keyId>`) holds the
  /// records up to [upTo], and drops the records every one of [admins]
  /// acknowledged that are older than [keepAcknowledged].
  void acknowledge(
    String device,
    int upTo,
    Iterable<String> admins,
    DateTime now,
  ) {
    _loadTail();
    final state = _stateOf;
    final acks = (state['acks'] as Map? ?? {}).cast<String, Object?>();
    final at = upTo.clamp(0, _seq!);
    if ((acks[device] as int? ?? 0) < at) acks[device] = at;
    state['acks'] = acks;
    _saveState();
    final all = admins.toList();
    if (all.isEmpty) return;
    var floor = _seq!;
    for (final a in all) {
      final v = acks[a] as int? ?? 0;
      if (v < floor) floor = v;
    }
    _prune(floor, now.toUtc().subtract(keepAcknowledged));
  }

  void _prune(int upTo, DateTime before) {
    if (!_records.existsSync()) return;
    final keep = <String>[];
    Map<String, Object?>? lastDropped;
    for (final line in _records.readAsLinesSync()) {
      if (line.isEmpty) continue;
      final r = (jsonDecode(line) as Map).cast<String, Object?>();
      final at = DateTime.tryParse('${r['at']}');
      if (keep.isEmpty &&
          (r['seq']! as int) <= upTo &&
          at != null &&
          at.isBefore(before)) {
        lastDropped = r;
        continue;
      }
      keep.add(line);
    }
    if (lastDropped == null) return;
    _stateOf['base'] = {'seq': lastDropped['seq'], 'hash': lastDropped['hash']};
    _saveState();
    final temp = File('${_records.path}.tmp')
      ..writeAsStringSync(keep.map((l) => '$l\n').join(), flush: true);
    temp.renameSync(_records.path);
  }

  /// The chain's head signed with [identity] (the server's [server]).
  Future<Map<String, Object?>> head(
    TomSecretsCompositeKey identity,
    String server,
    DateTime now,
  ) async {
    _loadTail();
    final time = now.toUtc().toIso8601String().replaceFirst(
      RegExp(r'\.\d+'),
      '',
    );
    final signature = await identity.sign(
      tomSecretsStoreAuditHeadBytes(
        server: server,
        client: client,
        realm: realm,
        seq: _seq!,
        hash: _hash!,
        time: time,
      ),
      tomSecretsStoreAuditHeadContext,
    );
    return {
      'server': server,
      'client': client,
      'realm': realm,
      'seq': _seq,
      'hash': _hash,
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
  /// seen), from the storage the instances share; null drops it.
  Future<Map<String, Object?>?> Function(Map<String, Object?> note)? expand;

  /// The longest note the bus carries (the invalidation table's key).
  static const int maxNote = 500;

  /// Tells this instance's subscribers of [event] (`kind`, `client`,
  /// `realm` and what it says) and the other instances, by a note on the
  /// cluster bus. The realm's audit stays with this instance's chain:
  /// another instance's subscribers hear of its own records only.
  Future<void> raise(Map<String, Object?> event) async {
    unawaited(_deliverAsync({'op': 'store.push', ...event}));
    if (event['kind'] == 'audit') return;
    final head = event['head'];
    final note = jsonEncode({
      'k': event['kind'],
      'c': event['client'],
      'r': event['realm'],
      'v': ?(head is Map ? head['vault'] : event['vault']),
      'a': ?event['alert'],
      'b': ?event['blob'],
      's': ?event['seen'],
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
