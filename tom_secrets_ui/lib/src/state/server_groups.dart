// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The server groups this device approves for (protocol.md 6.27,
/// 6.28), as the Pairing screen shows and changes them: the groups with
/// their members, the requests of machines asking to join, the enrollment
/// tokens and bundles a deployment is given. Every change goes through the
/// service, which writes the group key file.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'service_connection.dart';

/// A server group as `groups.list` names it.
@immutable
final class TomSecretsServerGroupRow {
  /// The row of [wire], an item of `groups.groups`.
  TomSecretsServerGroupRow.of(Map<String, Object?> wire)
    : group = '${wire['group']}',
      members = (wire['members'] as num?)?.toInt() ?? 0,
      control = '${wire['control'] ?? ''}',
      vaults = [for (final v in (wire['vaults'] as List?) ?? const []) '$v'];

  /// The group's id.
  final String group;

  /// How many active members it has.
  final int members;

  /// Its control location.
  final String control;

  /// The vaults it serves.
  final List<String> vaults;
}

/// A member of a group as `group.members` names it.
@immutable
final class TomSecretsServerGroupMember {
  /// The member of [wire].
  TomSecretsServerGroupMember.of(Map<String, Object?> wire)
    : device = '${wire['device']}',
      state = '${wire['state'] ?? 'active'}',
      added = DateTime.tryParse('${wire['added']}')?.toLocal();

  /// Its device name.
  final String device;

  /// `active`, `removed` or `compromised`.
  final String state;

  /// When it joined.
  final DateTime? added;

  /// Whether it still serves.
  bool get active => state == 'active';
}

/// A machine's request to join, as `group.enrollments` names it.
@immutable
final class TomSecretsEnrollmentRequest {
  /// The request of [wire].
  TomSecretsEnrollmentRequest.of(Map<String, Object?> wire)
    : id = '${wire['id']}',
      group = '${wire['group']}',
      device = '${wire['device']}',
      proof = '${wire['proof']}',
      words = '${wire['words'] ?? ''}',
      platform = wire['platform'] as String?,
      via = '${wire['via'] ?? ''}';

  /// Its id (the first 32 hex digits of its binding).
  final String id;

  /// The group it asks to join.
  final String group;

  /// The machine's name.
  final String device;

  /// `token` (E3) or `none` (a request file, E2).
  final String proof;

  /// The machine's identity words, compared with what it printed.
  final String words;

  /// Its platform, or null.
  final String? platform;

  /// How it came: `mailbox` or `file`.
  final String via;
}

/// The server groups over [connection].
final class TomSecretsServerGroups extends ChangeNotifier {
  /// The groups of the service behind [connection].
  TomSecretsServerGroups(this.connection);

  /// The connection to this device's service.
  final TomSecretsServiceConnection connection;

  List<TomSecretsServerGroupRow> _groups = const [];
  List<TomSecretsEnrollmentRequest> _requests = const [];
  bool _disposed = false;

  /// The groups, as read last.
  List<TomSecretsServerGroupRow> get groups => _groups;

  /// The requests waiting, as read last.
  List<TomSecretsEnrollmentRequest> get requests => _requests;

  /// Reads the groups (`groups.list`) and the waiting requests
  /// (`group.enrollments`, which reads the mailboxes first).
  Future<void> load() async {
    final listed = await connection.request('groups.list');
    final waiting = await connection.request('group.enrollments');
    if (_disposed) return;
    _groups = [
      for (final g in (listed['groups'] as List? ?? const []).cast<Map>())
        TomSecretsServerGroupRow.of(g.cast<String, Object?>()),
    ];
    _requests = [
      for (final r in (waiting['requests'] as List? ?? const []).cast<Map>())
        TomSecretsEnrollmentRequest.of(r.cast<String, Object?>()),
    ];
    notifyListeners();
  }

  /// Creates [group] serving [vaults] in [control] (null: beside the
  /// primary) with [layout]; [relays] (`tsm:<url>`) carry its members' and
  /// enrolling machines' mail; members write only when [writable].
  Future<void> create(
    String group, {
    required List<String> vaults,
    String? control,
    String? layout,
    List<String> relays = const [],
    bool writable = false,
  }) async {
    await connection.request('group.create', {
      'group': group,
      'vaults': vaults,
      'control': ?control,
      'layout': ?layout,
      if (relays.isNotEmpty) 'relays': relays,
      'readOnly': !writable,
    });
    await load();
  }

  /// Sets the vaults [group] serves.
  Future<void> setVaults(String group, List<String> vaults) async {
    await connection.request('group.vaults.set', {
      'group': group,
      'vaults': vaults,
    });
    await load();
  }

  /// [group]'s members, removed and compromised ones included.
  Future<List<TomSecretsServerGroupMember>> members(String group) async {
    final answer = await connection.request('group.members', {'group': group});
    return [
      for (final m in (answer['members'] as List? ?? const []).cast<Map>())
        TomSecretsServerGroupMember.of(m.cast<String, Object?>()),
    ];
  }

  /// Removes [device] from [group] (a device change): answers whether it
  /// is done or waits for another trusted device's approval.
  Future<bool> removeMember(String group, String device) async {
    final answer = await connection.request('group.member.remove', {
      'group': group,
      'device': device,
    });
    await load();
    return answer['state'] == 'done';
  }

  /// A new enrollment token for [group], living [ttl]: shown once.
  Future<({String token, DateTime expires})> token(
    String group, {
    Duration ttl = const Duration(hours: 1),
  }) async {
    final answer = await connection.request('group.token.create', {
      'group': group,
      'ttlMinutes': ttl.inMinutes,
    });
    return (
      token: '${answer['token']}',
      expires: DateTime.parse('${answer['expires']}').toLocal(),
    );
  }

  /// [group]'s enrollment bundle as its file holds it (JSON text).
  Future<String> bundle(String group) async {
    final answer = await connection.request('group.bundle', {'group': group});
    return const JsonEncoder.withIndent(
      '  ',
    ).convert((answer['bundle']! as Map).cast<String, Object?>());
  }

  /// Approves or refuses the waiting request [id] of [group].
  Future<void> answer(String group, String id, {required bool approve}) async {
    await connection.request('group.enroll.answer', {
      'group': group,
      'request': id,
      'decision': approve ? 'approve' : 'refuse',
    });
    await load();
  }

  /// Admits a request file's [text] (E2): approved into the group it names.
  /// Throws [FormatException] for text that is no request.
  Future<String> admit(String text) async {
    final Object? json;
    try {
      json = jsonDecode(text.trim());
    } on FormatException {
      throw const FormatException('no enrollment request');
    }
    final group = json is Map ? json['group'] : null;
    final format = json is Map ? json['format'] : null;
    if (group is! String || format != 'tsm-enrollment-request') {
      throw const FormatException('no enrollment request');
    }
    await connection.request('group.enroll.answer', {
      'group': group,
      'request': text.trim(),
      'decision': 'approve',
    });
    await load();
    return group;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
