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

import 'control_location.dart'
    show TomSecretsControlChoice, tomSecretsKeepControlToken;
import 'server_token.dart' show TomSecretsServerTokenKept;
import 'service_connection.dart';

/// A server group as `groups.list` names it.
@immutable
final class TomSecretsServerGroupRow {
  /// The row of [wire], an item of `groups.groups`.
  TomSecretsServerGroupRow.of(Map<String, Object?> wire)
    : group = '${wire['group']}',
      members = (wire['members'] as num?)?.toInt() ?? 0,
      control = '${wire['control'] ?? ''}',
      vaults = [for (final v in (wire['vaults'] as List?) ?? const []) '$v'],
      readOnly = wire['readOnly'] != false,
      policy = wire['policy'] as String?,
      profile = wire['profile'] as String? ?? 'production',
      tokenRepositories = [
        for (final r in (wire['tokenRepositories'] as List?) ?? const []) '$r',
      ],
      movingFrom = (wire['move'] as Map?)?['from'] as String?,
      store = switch (wire['store']) {
        {
          'server': final String server,
          'client': final String client,
          'realm': final String realm,
        } =>
          (server: server, client: client, realm: realm),
        _ => null,
      },
      followed = [
        for (final d
            in ((wire['move'] as Map?)?['followed'] as List?) ?? const [])
          '$d',
      ];

  /// The group's id.
  final String group;

  /// How many active members it has.
  final int members;

  /// Its control location.
  final String control;

  /// The vaults it serves.
  final List<String> vaults;

  /// Whether its members write to no repository.
  final bool readOnly;

  /// **[D]** Its enrollment policy's id (protocol.md 6.27), or null.
  final String? policy;

  /// The security profile its members take (protocol.md 6.12, 6.28).
  final String profile;

  /// The repositories a member's own token must reach (protocol.md 6.28).
  final List<String> tokenRepositories;

  /// While its key file moves: the old file, a pointer until every member
  /// followed; else null.
  final String? movingFrom;

  /// The members that followed a move in progress.
  final List<String> followed;

  /// The tsm server machines post their requests to (protocol.md 6.27), or
  /// null.
  final TomSecretsGroupStore? store;
}

/// **[D]** A group's tsm server as `groups.list` names it, or as the New
/// server group dialog chose it (with its identity key, whose words the
/// user compared).
typedef TomSecretsGroupStore = ({String server, String client, String realm});

/// A member of a group as `group.members` names it.
@immutable
final class TomSecretsServerGroupMember {
  /// The member of [wire].
  TomSecretsServerGroupMember.of(Map<String, Object?> wire)
    : device = '${wire['device']}',
      state = '${wire['state'] ?? 'active'}',
      added = DateTime.tryParse('${wire['added']}')?.toLocal(),
      tokenRepositories = switch (wire['token']) {
        final Map token => [
          for (final r in (token['repositories'] as List?) ?? const []) '$r',
        ],
        _ => null,
      },
      tokenExpires = switch (wire['token']) {
        final Map token => DateTime.tryParse('${token['expires']}')?.toLocal(),
        _ => null,
      };

  /// Its device name.
  final String device;

  /// `active`, `removed` or `compromised`.
  final String state;

  /// When it joined.
  final DateTime? added;

  /// What its own token reaches, or null when it has none (protocol.md
  /// 6.28).
  final List<String>? tokenRepositories;

  /// When its own token expires, or null.
  final DateTime? tokenExpires;

  /// Whether it reads with a token of its own.
  bool get hasToken => tokenRepositories != null;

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
      via = '${wire['via'] ?? ''}',
      covered = wire['covered'] == true,
      policy = wire['policy'] as String?,
      shows = {
        for (final MapEntry(:key, :value)
            in ((wire['identity'] as Map?) ?? const {}).entries)
          '$key': '$value',
      };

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

  /// How it came: `mailbox`, `store`, `control` or `file`.
  final String via;

  /// **[D]** Whether the group's enrollment policy covers it (protocol.md
  /// 6.27).
  final bool covered;

  /// **[D]** The policy that covers it, or null.
  final String? policy;

  /// **[D]** What its platform proof showed (account, role, namespace,
  /// ...); empty without one.
  final Map<String, String> shows;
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

  /// Creates [group] serving [vaults] in the control location [control]
  /// (null: beside the primary; its token for a repository without a vault
  /// kept first); [relays] (`tsm:<url>`) carry its members' and enrolling
  /// machines' mail; members write only when [writable].
  ///
  /// [store] is the tsm server machines post their requests to, with its
  /// identity key [storeIdentity] (base64) whose words the user compared;
  /// this device must be an admin of its client.
  Future<void> create(
    String group, {
    required List<String> vaults,
    TomSecretsControlChoice? control,
    List<String> relays = const [],
    bool writable = false,
    TomSecretsGroupStore? store,
    String? storeIdentity,
  }) async {
    await tomSecretsKeepControlToken(connection, control);
    await connection.request('group.create', {
      'group': group,
      'vaults': vaults,
      'control': ?control?.control,
      'layout': ?control?.layout.wireName,
      if (store != null && storeIdentity != null)
        'store': {
          'server': store.server,
          'client': store.client,
          'realm': store.realm,
          'serverIdentity': storeIdentity,
        },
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

  /// Checks [token] as [device]'s own (protocol.md 6.28) and seals it to
  /// that member in [group]'s key file (`group.member.token.set`, sealed
  /// under the bundle key). Throws `TomSecretsAdminException` (`malformed`
  /// reason `token` with `problem`, as `tomSecretsServerTokenProblem` words
  /// it).
  Future<TomSecretsServerTokenKept> keepMemberToken(
    String group,
    String device,
    String token, {
    bool allowWrite = false,
  }) async => TomSecretsServerTokenKept.fromJson(
    await connection.requestSealed(
      'group.member.token.set',
      fields: {
        'group': group,
        'device': device,
        if (allowWrite) 'allowWrite': true,
      },
      sealed: {'token': utf8.encode(token)},
    ),
  );

  /// Takes [device]'s own token out of [group]'s key file.
  Future<void> clearMemberToken(String group, String device) async {
    await connection.request('group.member.token.set', {
      'group': group,
      'device': device,
      'clear': true,
    });
  }

  /// Moves [group]'s key file to [choice] (`group.control.move`, protocol.md
  /// 6.28): its members follow at their next fetch.
  Future<void> moveControl(String group, TomSecretsControlChoice choice) async {
    await tomSecretsKeepControlToken(connection, choice);
    await connection.request('group.control.move', {
      'group': group,
      'control': choice.control,
      'layout': choice.layout.wireName,
    });
    await load();
  }

  /// **[D]** Sets [group]'s enrollment policy (`group.policy.set`,
  /// protocol.md 6.27) from [spec] (`rules`, `maxMembers`, `expires?`,
  /// `confirm?`, `autoscaling?`, `staleAfter?`); null removes it. The
  /// service signs it. Answers the policy's id, or null.
  Future<String?> setPolicy(String group, Map<String, Object?>? spec) async {
    final answer = await connection.request('group.policy.set', {
      'group': group,
      'policy': ?spec,
    });
    await load();
    return answer['policy'] as String?;
  }

  /// Sets the security profile [group]'s members take (`group.profile`,
  /// protocol.md 6.12, 6.28): a development profile with the master
  /// [password] typed again, `production` without. Answers the vaults the
  /// profile may not serve, taken off the group. Throws
  /// `TomSecretsAdminException` (reason `password_needed`, `bad_password`).
  Future<List<String>> setProfile(
    String group,
    String profile, {
    String? password,
  }) async {
    final fields = {'group': group, 'profile': profile};
    final answer = password == null
        ? await connection.request('group.profile', fields)
        : await connection.requestSealed(
            'group.profile',
            fields: fields,
            sealed: {'password': utf8.encode(password)},
          );
    await load();
    return [for (final v in (answer['removed'] as List?) ?? const []) '$v'];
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
    return const JsonEncoder.withIndent('  ')
        .convert((answer['bundle']! as Map).cast<String, Object?>());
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
