// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What the Clients and Settings screens read and write through the service
/// (part-app, Screens › Clients and Settings; protocol.md 6.3, 7.3, 7.5): the
/// allow list of every host, pre-approvals, revocations, approval tokens, the
/// audit log, the command-line approval switch (DP-19) and the device
/// settings.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        TomSecretsGrantDevice,
        TomSecretsGrantInfo,
        tomSecretsSettingKey;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsDeviceSettings, TomSecretsSshGrantSecret;

import 'service_connection.dart';
import 'text_ref.dart';

/// A grant of the allow list (protocol.md 7.3).
@immutable
final class TomSecretsGrant {
  const TomSecretsGrant._(this.wire);

  /// The grant as `grants.list` answers it.
  factory TomSecretsGrant.fromWire(Map<String, Object?> wire) =>
      TomSecretsGrant._(Map.unmodifiable(wire));

  /// The grant as the service sent it.
  final Map<String, Object?> wire;

  /// Its id.
  String get id => wire['id'] as String? ?? '';

  /// The host it holds on.
  String get host => wire['host'] as String? ?? '';

  /// Who it covers: `exe <path>`, `script <interpreter> <path>`,
  /// `interpreter <path>`, `folder <path> [interpreter]`, `tsm-command …` or
  /// `exe-token <path> <tokenId>`.
  String get subject => wire['subject'] as String? ?? '';

  /// What it covers: a reference, `store <name>` or `all`; for the
  /// ssh-agent `ssh-key [host …] [forward] <target>` (protocol.md 7.6).
  String get secret => wire['secret'] as String? ?? '';

  /// The agent grant's keys, hosts and forwarding, or null for a value
  /// grant.
  TomSecretsSshGrantSecret? get ssh => TomSecretsSshGrantSecret.parse(secret);

  /// What it covers, in words (`grantGroups.secretMessage`): a value
  /// grant's secret as written; an agent grant's keys, its hosts and
  /// whether it allows forwarding.
  TomSecretsTextRef get secretTextRef {
    final s = ssh;
    // A value grant's secret as written (data).
    if (s == null) return tomSecretsLiteral(secret);
    final target = s.target;
    return tomSecretsRef(
      'grantGroups.secretMessage',
      params: {
        'allKeys': target == 'all',
        'store': target.startsWith('store ') ? target.substring(6) : null,
        'key': target,
        'hosts': s.hosts.isEmpty
            ? null
            : tomSecretsRef(
                'grantGroups.hostsMessage',
                params: {
                  'hostCount': s.hosts.length,
                  'host': s.hosts.length == 1 ? s.hosts.single : null,
                },
              ),
        'forward': s.forward,
      },
    );
  }

  /// `allow`, `never` or `confirm` (allowed, each use confirmed).
  String get decision => wire['decision'] as String? ?? '';

  /// When it was made.
  DateTime? get created => DateTime.tryParse(wire['created'] as String? ?? '');

  /// When it was last used.
  DateTime? get lastUsed =>
      DateTime.tryParse(wire['lastUsed'] as String? ?? '');

  /// The trusted device that made it.
  String? get approver => wire['approver'] as String?;

  /// Whether its signatures verify against a key the service recorded: only
  /// an accepted grant decides anything.
  bool get accepted => wire['accepted'] == true;

  /// The kind of its subject (`exe`, `script`, `folder`, …).
  String get subjectKind => subject.split(' ').first;

  /// The grant as the filter model reads it (its kind, programs, store,
  /// pin state).
  TomSecretsGrantInfo get info => TomSecretsGrantInfo(wire);

  /// The key it is selected by: host and id.
  String get key => '$host/$id';

  /// A browser grant's group: the browser host started by its browser for
  /// its extension (`<family>:<id> <browser> => <host>`, protocol.md 5.5).
  TomSecretsTextRef _extensionGroup(String rest) {
    final space = rest.indexOf(' ');
    final cut = rest.indexOf(' => ');
    if (space <= 0 || cut <= space) return _subjectGroup;
    return tomSecretsRef(
      'grantGroups.extensionMessage',
      params: {
        'browser': rest.substring(space + 1, cut),
        'extension': rest.substring(0, space),
      },
    );
  }

  /// A helper grant's group: `tsm` started by its tool, started by who
  /// (`<launcher> => <tool> => <exe>`, tsm_vuln6).
  TomSecretsTextRef _chainGroup(String rest) {
    final parts = rest.split(' => ');
    if (parts.length != 3) return _subjectGroup;
    return tomSecretsRef(
      'grantGroups.chainMessage',
      params: {'path': parts[2], 'tool': parts[1], 'launcher': parts[0]},
    );
  }

  /// **[D]** A profile grant's group: the profile and its dimensions, the
  /// folder and the command (after the digest,
  /// `<tsm> => <folder> => <command> => <arguments>`).
  TomSecretsTextRef _tsmEnvGroup(String rest) {
    final parts = rest.split(' => ');
    if (parts.length < 4) return _subjectGroup;
    final profile = tomSecretsProfileOfArguments(
      parts.sublist(3).join(' => '),
    );
    if (profile == null) return _tsmRunGroup(rest);
    final dims = profile.dimensions.entries
        .map((e) => '${e.key}=${e.value}')
        .join(', ');
    return tomSecretsRef(
      'grantGroups.tsmEnvMessage',
      params: {
        'profile': profile.profile,
        'dimensions': dims.isEmpty ? null : dims,
        'folder': parts[1],
        'command': parts[2],
      },
    );
  }

  /// The group of a subject no other group fits: the subject as written.
  TomSecretsTextRef get _subjectGroup =>
      tomSecretsRef('grantGroups.subjectMessage', params: {'subject': subject});

  /// The group the allow list shows it in (part-app, Clients), as a text
  /// (`grantGroups.<kind>Message`): by executable (a token grant under its
  /// executable), by interpreter and script, by folder, by interpreter, by
  /// `tsm` command. Grants of one group render the same text.
  TomSecretsTextRef get groupText {
    final rest = subject.contains(' ')
        ? subject.substring(subject.indexOf(' ') + 1)
        : '';
    TomSecretsTextRef executable(String path) =>
        tomSecretsRef('grantGroups.executableMessage', params: {'path': path});
    return switch (subjectKind) {
      'exe' => executable(rest),
      'exe-from' =>
        rest.contains(' => ')
            ? tomSecretsRef(
                'grantGroups.startedByMessage',
                params: {
                  'path': rest.substring(rest.indexOf(' => ') + 4),
                  'launcher': rest.substring(0, rest.indexOf(' => ')),
                },
              )
            : _subjectGroup,
      'exe-from-extension' => _extensionGroup(rest),
      'exe-from-chain' => _chainGroup(rest),
      'exe-token' => executable(
        rest.contains(' ') ? rest.substring(0, rest.lastIndexOf(' ')) : rest,
      ),
      'script' => tomSecretsRef(
        'grantGroups.scriptMessage',
        params: {'script': rest},
      ),
      'folder' => tomSecretsRef(
        'grantGroups.folderMessage',
        params: {'folder': rest},
      ),
      'interpreter' => tomSecretsRef(
        'grantGroups.interpreterMessage',
        params: {'interpreter': rest},
      ),
      'tsm-command' => tomSecretsRef(
        'grantGroups.tsmCommandMessage',
        params: {'command': rest},
      ),
      'tsm-get' => _tsmGetGroup(rest),
      'tsm-run' => _tsmRunGroup(rest),
      // [D] `tsm-env <digest> <tsm> => …` (protocol.md 7.3): a profile
      // grant, named by the profile and its dimensions its arguments give.
      'tsm-env' when rest.contains(' ') => _tsmEnvGroup(
        rest.substring(rest.indexOf(' ') + 1),
      ),
      _ => _subjectGroup,
    };
  }

  /// A `tsm get` grant's group: the chain that called `tsm`
  /// (`<launcher or -> => <caller> => <tsm>`, protocol.md 7.3); the text
  /// imports `grantGroups.tsmGetChainMessage` with the same parameters.
  TomSecretsTextRef _tsmGetGroup(String rest) {
    final parts = rest.split(' => ');
    if (parts.length != 3) return _subjectGroup;
    final chain = tomSecretsTsmGetChain(caller: parts[1], launcher: parts[0]);
    return tomSecretsRef('grantGroups.tsmGetMessage', params: chain.params);
  }

  /// A `tsm run` grant's group: the folder and the command it starts
  /// (`<tsm> => <folder> => <command> => <arguments>`).
  TomSecretsTextRef _tsmRunGroup(String rest) {
    final parts = rest.split(' => ');
    if (parts.length != 4) return _subjectGroup;
    final args = parts[3].trim();
    return tomSecretsRef(
      'grantGroups.tsmRunMessage',
      params: {
        'folder': parts[1],
        'command': parts[2],
        'arguments': args.isEmpty ? null : args,
      },
    );
  }
}

/// The chain that called the service's own `tsm get`, readable: who started
/// the caller (`-` or null: it could not be read, as over SSH, where sshd
/// starts it), the caller (a script, or an executable), `tsm get`. The same
/// script started another way (directly over SSH, inside `bash -c`) is
/// another chain, so another grant: the prompt and Clients › Grants show it.
TomSecretsTextRef tomSecretsTsmGetChain({
  required String caller,
  String? launcher,
}) => tomSecretsRef(
  'grantGroups.tsmGetChainMessage',
  params: {'caller': caller, 'launcher': launcher == '-' ? null : launcher},
);

/// A host's audit chain as this device holds it (protocol.md 7.7).
@immutable
final class TomSecretsAuditHost {
  const TomSecretsAuditHost._(this.wire);

  /// An `audit.hosts` item.
  factory TomSecretsAuditHost.fromWire(Map<String, Object?> wire) =>
      TomSecretsAuditHost._(Map.unmodifiable(wire));

  /// The item as the service sent it.
  final Map<String, Object?> wire;

  /// The host.
  String get host => wire['host'] as String? ?? '';

  /// The last entry held and verified.
  int get seq => wire['seq'] as int? ?? 0;

  /// The entry the held chain starts after.
  int get baseSeq => wire['baseSeq'] as int? ?? 0;

  /// The last entry a signed head covers.
  int get signedSeq => wire['signedSeq'] as int? ?? 0;

  /// When the newest head was signed, or null.
  DateTime? get signedTime =>
      DateTime.tryParse(wire['signedTime'] as String? ?? '');

  /// The alert now (`lag`, `broken`, `unsigned`), or null.
  String? get alertKind => (wire['alert'] as Map?)?['kind'] as String?;

  /// The alert in words, or null.
  String? get alert => (wire['alert'] as Map?)?['message'] as String?;
}

/// **[D]** A tsm server realm's audit as this client admin's device holds
/// it (`audit.stores`, protocol.md 6.17).
@immutable
final class TomSecretsStoreAuditRealm {
  const TomSecretsStoreAuditRealm._(this.wire);

  /// An `audit.stores` item.
  factory TomSecretsStoreAuditRealm.fromWire(Map<String, Object?> wire) =>
      TomSecretsStoreAuditRealm._(Map.unmodifiable(wire));

  /// The item as the service sent it.
  final Map<String, Object?> wire;

  /// The realm's audit id, `<address>/<client>/<realm>`.
  String get realm => wire['audit'] as String? ?? '';

  /// The realm in short: `<server host>/<client>/<realm>`.
  String get label {
    final address = Uri.tryParse(wire['address'] as String? ?? '');
    final client = wire['client'];
    final serverRealm = wire['serverRealm'];
    if (address == null || client == null || serverRealm == null) {
      return realm;
    }
    return '${address.host}/$client/$serverRealm';
  }

  /// The last record held and checked.
  int get seq => wire['records'] as int? ?? 0;

  /// When the last record arrived, or null.
  DateTime? get received =>
      DateTime.tryParse(wire['received'] as String? ?? '');

  /// What a batch that did not check showed (`gap`, `changed`, ...), or
  /// null.
  String? get problem => wire['problem'] as String?;
}

/// A record of the audit log (`audit.query`).
@immutable
final class TomSecretsAuditLine {
  const TomSecretsAuditLine._(this.wire);

  /// The record as `audit.query` answers it.
  factory TomSecretsAuditLine.fromWire(Map<String, Object?> wire) =>
      TomSecretsAuditLine._(Map.unmodifiable(wire));

  /// The record as the service sent it.
  final Map<String, Object?> wire;

  /// When.
  DateTime get time =>
      DateTime.tryParse(wire['time'] as String? ?? '') ?? DateTime(0);

  /// The host.
  String get host => wire['host'] as String? ?? '';

  /// The client's identity.
  Map<String, Object?> get identity =>
      (wire['identity'] as Map? ?? const {}).cast<String, Object?>();

  /// The client in one line.
  String get client {
    final script = identity['script'];
    final exe = identity['exe'] as String? ?? '';
    return script is String ? '${identity['interpreter'] ?? exe} $script' : exe;
  }

  /// The references asked for.
  List<String> get refs => (wire['refs'] as List? ?? const []).cast<String>();

  /// The outcome (`allowed`, `denied`, `timeout`, …).
  String get outcome => wire['outcome'] as String? ?? '';

  /// The grant that decided it, or null.
  String? get grantId => wire['grantId'] as String?;

  /// Its number in a host's audit chain (protocol.md 7.7), for a host's
  /// record this device holds; null for this device's own.
  int? get seq => wire['seq'] as int?;

  /// The device that approved it, or null.
  String? get approver => wire['approver'] as String?;

  /// **[D]** Why the program said it read (protocol.md 5.2), or null.
  String? get purpose => wire['purpose'] as String?;

  /// An ssh-agent signature's key, destination and purpose (protocol.md
  /// 7.6), in words (`clients.audit.sshMessage`), or null for a value
  /// request.
  TomSecretsTextRef? get sshText {
    final ssh = wire['ssh'];
    if (ssh is! Map) return null;
    final namespace = ssh['namespace'];
    return tomSecretsRef(
      'clients.audit.sshMessage',
      params: {
        'key': '${ssh['title'] ?? ssh['key']}',
        'names': (ssh['hostNames'] as List? ?? const []).cast<String>(),
        'host': ssh['host'],
        'forwarded': ssh['forwarded'] == true,
        'signing': ssh['purpose'] == 'sshsig',
        'namespace': namespace == null ? null : '$namespace',
      },
    );
  }
}

/// A key the service knows a due date of (`keys`, protocol.md 6.3;
/// part-key-rotation, Keys and their expiry).
@immutable
final class TomSecretsKeyInfo {
  const TomSecretsKeyInfo._({
    required this.kind,
    required this.key,
    required this.vault,
    required this.expiresAt,
    required this.daysLeft,
    required this.reminding,
    required this.own,
  });

  /// From a `keyList.keys[]` item.
  factory TomSecretsKeyInfo.fromWire(Map<String, Object?> wire) =>
      TomSecretsKeyInfo._(
        kind: wire['kind'] as String? ?? '',
        key: wire['key'] as String? ?? '',
        vault: wire['vault'] as String?,
        expiresAt:
            DateTime.tryParse(wire['expiresAt'] as String? ?? '') ??
            DateTime(0),
        daysLeft: wire['daysLeft'] is int ? wire['daysLeft']! as int : 0,
        reminding: wire['reminding'] == true,
        own: wire['own'] == true,
      );

  /// `github_token`, `vault_keys`, `approver_key` or `link_key`.
  final String kind;

  /// Its id: `github-token:<owner>/<repository>`, `vault-keys:<vault>`,
  /// `approver-key:<device>`, `link-key:<device>`.
  final String key;

  /// The vault it belongs to, when one.
  final String? vault;

  /// When it expires or is due for rotation.
  final DateTime expiresAt;

  /// Whole days left (negative once expired).
  final int daysLeft;

  /// Whether a reminder is due now.
  final bool reminding;

  /// Whether it is one of this device's own key pairs (rotated here,
  /// `keys.rotate`).
  final bool own;

  /// What follows the kind in [key]: the repository, vault or device.
  String get subject =>
      key.contains(':') ? key.substring(key.indexOf(':') + 1) : key;

  /// The key's use, for the user (`keyInfo.<kind>Message`); a kind this
  /// app does not know is named by its key (data).
  TomSecretsTextRef get title {
    return switch (kind) {
      'github_token' => tomSecretsRef(
        'keyInfo.gitHubTokenMessage',
        params: {'subject': subject},
      ),
      'server_token' => tomSecretsRef(
        'keyInfo.serverTokenMessage',
        params: {'subject': subject},
      ),
      'vault_keys' => tomSecretsRef(
        'keyInfo.vaultKeysMessage',
        params: {'subject': subject},
      ),
      'approver_key' => tomSecretsRef(
        'keyInfo.approverKeyMessage',
        params: {'subject': subject},
      ),
      'link_key' => tomSecretsRef(
        'keyInfo.linkKeyMessage',
        params: {'subject': subject},
      ),
      'member_key' => tomSecretsRef(
        'keyInfo.memberKeyMessage',
        params: {'subject': subject},
      ),
      'certificate' => tomSecretsRef(
        'keyInfo.certificateMessage',
        params: {'subject': subject},
      ),
      'pgp_key' => tomSecretsRef(
        'keyInfo.pgpKeyMessage',
        params: {'subject': subject},
      ),
      'secret_age' => tomSecretsRef(
        'keyInfo.secretAgeMessage',
        params: {'subject': subject},
      ),
      _ => tomSecretsLiteral(key),
    };
  }

  /// Whether it is past its date.
  bool get expired => daysLeft < 0;

  /// Its reminder step now: `first`, `7`, `1` or `expired <date>` (the
  /// service's steps; a snooze lasts until the step changes); a secret's
  /// age a week at a time.
  String get step => tomSecretsReminderStep(
    daysLeft,
    DateTime.now(),
    weekly: kind == 'secret_age',
  );
}

/// What `keys.rotate` did.
@immutable
final class TomSecretsPairsRotation {
  /// The result.
  const TomSecretsPairsRotation({
    required this.approverKeyId,
    required this.resigned,
    required this.delivered,
    required this.pending,
  });

  /// The new approver key's id, or null.
  final String? approverKeyId;

  /// The grants and revocations signed again with the new key.
  final int resigned;

  /// The hosts that took the new keys over the approval link.
  final List<String> delivered;

  /// The hosts not reached: they take the key change from the vault at
  /// their next refresh, and the new link key is sent again later.
  final List<String> pending;

  /// The result in words (`keyInfo.pairsRotatedMessage`).
  TomSecretsTextRef get description => tomSecretsRef(
    'keyInfo.pairsRotatedMessage',
    params: {
      'approverKeyId': approverKeyId,
      'resigned': resigned > 0 ? resigned : null,
      'delivered': delivered,
      'pending': pending,
    },
  );
}

/// The reminder step of a key [daysLeft] days from its date at [now]: `first`,
/// `7`, `1`, or `expired <date>` (once a day once expired); [weekly] (a
/// secret's age, tsm_vuln28): `week <n>`, one a week from 30 days before.
String tomSecretsReminderStep(
  int daysLeft,
  DateTime now, {
  bool weekly = false,
}) => weekly
    ? 'week ${(30 - daysLeft) ~/ 7}'
    : daysLeft < 0
    ? 'expired ${now.toUtc().toIso8601String().substring(0, 10)}'
    : daysLeft <= 1
    ? '1'
    : daysLeft <= 7
    ? '7'
    : 'first';

/// The device settings as `settings.get` answers them.
@immutable
final class TomSecretsSettingsReport {
  const TomSecretsSettingsReport({
    required this.device,
    required this.cliApprovals,
    required this.stores,
  });

  /// From a `deviceSettings` answer.
  factory TomSecretsSettingsReport.fromWire(Map<String, Object?> wire) =>
      TomSecretsSettingsReport(
        device: TomSecretsDeviceSettings.fromJson(
          (wire['device'] as Map? ?? const {}).cast<String, Object?>(),
        ),
        cliApprovals: wire['cliApprovals'] == true,
        stores: (wire['stores'] as List? ?? const []).cast<String>(),
      );

  /// The settings.
  final TomSecretsDeviceSettings device;

  /// Whether `tsm` may pre-approve and issue approval tokens (DP-19).
  final bool cliApprovals;

  /// The stores the primary names, the primary first.
  final List<String> stores;
}

/// The requests of the Clients and Settings screens over [connection].
final class TomSecretsClientsApi {
  /// The requests over [connection]; **[D]** [realm] names the realm they
  /// are sent in (protocol.md 6.15), null for the realm worked in.
  const TomSecretsClientsApi(this.connection, {this.realm});

  /// The admin connection.
  final TomSecretsServiceConnection connection;

  /// **[D]** The realm every request names, or null for the realm worked
  /// in.
  final String? realm;

  Future<Map<String, Object?>> _request(
    String op, [
    Map<String, Object?> args = const {},
  ]) => connection.request(
    op,
    realm == null || args.containsKey('realm') ? args : {...args, 'realm': realm},
  );

  /// The allow list of [host], or of every host.
  Future<List<TomSecretsGrant>> grants({String? host}) async {
    final answer = await _request('grants.list', {'host': ?host});
    return [
      for (final g in (answer['grants'] as List? ?? const []).cast<Map>())
        TomSecretsGrant.fromWire(g.cast<String, Object?>()),
    ];
  }

  /// Revokes [grant] (of any host).
  Future<void> revoke(TomSecretsGrant grant) => _request(
    'grants.revoke',
    {'host': grant.host, 'grantId': grant.id},
  );

  /// The paired devices as the grant filters know them: their addresses
  /// and labels (`pair.list`).
  Future<Map<String, TomSecretsGrantDevice>> grantDevices() async {
    final answer = await _request('pair.list');
    return {
      for (final d in (answer['devices'] as List? ?? const []).cast<Map>())
        d['device'] as String? ?? '': TomSecretsGrantDevice.fromJson(
          d.cast<String, Object?>(),
        ),
    };
  }

  /// Revokes [grants] in one write of the primary (`grants.revokeMany`);
  /// answers how many their hosts took at once (the others take them at
  /// their next refresh).
  Future<({int revoked, int delivered})> revokeMany(
    List<TomSecretsGrant> grants,
  ) async {
    final answer = await _request('grants.revokeMany', {
      'grants': [
        for (final g in grants) {'host': g.host, 'grantId': g.id},
      ],
    });
    final revoked = (answer['revoked'] as List? ?? const []).cast<Map>();
    return (
      revoked: revoked.length,
      delivered: revoked.where((r) => r['delivered'] == true).length,
    );
  }

  /// Turns [grants] into `confirm` ([confirm]) or makes them end at
  /// [expires] (`grants.update`); answers how many changed and why the
  /// others did not (`never`, `not_approver`, `not_found`).
  Future<({int updated, List<String> refused})> updateGrants(
    List<TomSecretsGrant> grants, {
    bool confirm = false,
    DateTime? expires,
  }) async {
    final answer = await _request('grants.update', {
      'grants': [
        for (final g in grants) {'host': g.host, 'grantId': g.id},
      ],
      if (confirm) 'decision': 'confirm',
      if (expires != null) 'expires': expires.toUtc().toIso8601String(),
    });
    return (
      updated: (answer['updated'] as List? ?? const []).length,
      refused: [
        for (final r in (answer['refused'] as List? ?? const []).cast<Map>())
          '${r['reason']}',
      ],
    );
  }

  /// **[D]** Approves the next version of [grant] ahead of the deploy
  /// (`grants.prepare`, protocol.md 7.3): [hash] its pinned state, or an
  /// image digest for a pod's grant. Answers the grants prepared.
  Future<List<String>> prepareGrant(TomSecretsGrant grant, String hash) async {
    final answer = await _request('grants.prepare', {
      'host': grant.host,
      'grantId': grant.id,
      'hash': hash,
    });
    return [for (final g in answer['grants'] as List? ?? const []) '$g'];
  }

  /// **[D]** The release keys this approver can read and the statements
  /// published and taken (`releaseKeys.list`, protocol.md 6.31).
  Future<TomSecretsReleaseKeyList> releaseKeys() async =>
      TomSecretsReleaseKeyList.fromWire(
        await _request('releaseKeys.list'),
      );

  /// **[D]** Registers the release key [keyId] ([key], the pipeline's
  /// public half) for [target] with the program patterns [programs] until
  /// [expires] (`group.releaseKey.set` or `host.releaseKey.set`).
  Future<void> addReleaseKey(
    TomSecretsReleaseTarget target, {
    required String keyId,
    required Map<String, Object?> key,
    required List<String> programs,
    DateTime? expires,
  }) => _request('${target.prefix}releaseKey.set', {
    ...target.field,
    'keyId': keyId,
    'key': key,
    'scope': {
      'programs': programs,
      'expires': ?expires?.toUtc().toIso8601String(),
    },
  });

  /// **[D]** Removes the release key [keyId] of [target]: its statements
  /// stop counting at the next refresh.
  Future<void> removeReleaseKey(TomSecretsReleaseTarget target, String keyId) =>
      _request('${target.prefix}releaseKey.set', {
        ...target.field,
        'keyId': keyId,
        'remove': true,
      });

  /// Gives the paired [device] the [labels] (`device.label`).
  Future<void> setDeviceLabels(String device, List<String> labels) =>
      _request('device.label', {'device': device, 'labels': labels});

  /// Adds a grant for [host] before a client asks (a pre-approval): [subject]
  /// (`exe <path>`, `script <interpreter> <path>`, `interpreter <path>`,
  /// `folder <path>`), [secret] (a reference, `store <name>` or `all`),
  /// [decision] (`allow`, `confirm` or `never`), [pin] (`hash`, `off`).
  Future<void> addGrant({
    required String host,
    required String subject,
    required String secret,
    required String decision,
    String? pin,
  }) => _request('grants.add', {
    'grant': {
      'host': host,
      'subject': subject,
      'secret': secret,
      'decision': decision,
      'pin': ?pin,
    },
  });

  /// The approval token for [code] shown on [host] with [decision]
  /// (`approval.issue`, protocol.md 9.6).
  Future<String> issueToken({
    required String host,
    required String code,
    required String decision,
  }) async {
    final answer = await _request('approval.issue', {
      'host': host,
      'code': code.toUpperCase().replaceAll(RegExp(r'\s'), ''),
      'decision': decision,
    });
    return answer['token']! as String;
  }

  /// The audit records between [from] and [to], filtered by the service by
  /// [subject] and [ref].
  Future<List<TomSecretsAuditLine>> audit({
    required DateTime from,
    required DateTime to,
    String? subject,
    String? ref,
  }) async {
    final answer = await _request('audit.query', {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
      'subject': ?subject,
      'ref': ?ref,
    });
    return [
      for (final r in (answer['records'] as List? ?? const []).cast<Map>())
        TomSecretsAuditLine.fromWire(r.cast<String, Object?>()),
    ]..sort((a, b) => b.time.compareTo(a.time));
  }

  /// The audit chains this device holds of the hosts it approves for
  /// (`audit.hosts`, protocol.md 7.7).
  Future<List<TomSecretsAuditHost>> auditHosts() async {
    final answer = await _request('audit.hosts');
    return [
      for (final h in (answer['hosts'] as List? ?? const []).cast<Map>())
        TomSecretsAuditHost.fromWire(h.cast<String, Object?>()),
    ];
  }

  /// [host]'s audit records this device holds between [from] and [to]
  /// (`audit.host.query`), newest first.
  Future<List<TomSecretsAuditLine>> hostAudit(
    String host, {
    required DateTime from,
    required DateTime to,
    String? ref,
  }) async {
    final answer = await _request('audit.host.query', {
      'host': host,
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
      'ref': ?ref,
    });
    return [
      for (final r in (answer['records'] as List? ?? const []).cast<Map>())
        TomSecretsAuditLine.fromWire(r.cast<String, Object?>()),
    ]..sort((a, b) => b.time.compareTo(a.time));
  }

  /// **[D]** The tsm server realms whose audit this device keeps as a
  /// client admin (`audit.stores`); none from a service before it.
  Future<List<TomSecretsStoreAuditRealm>> storeAudits() async {
    final Map<String, Object?> answer;
    try {
      answer = await _request('audit.stores');
    } on TomSecretsAdminException {
      return const [];
    }
    return [
      for (final r in (answer['stores'] as List? ?? const []).cast<Map>())
        TomSecretsStoreAuditRealm.fromWire(r.cast<String, Object?>()),
    ];
  }

  /// **[D]** The records of the realm's audit whose id is [realm] between
  /// [from] and [to]
  /// (`audit.store.query`) as lines of the audit log, newest first: the
  /// device as the client, the source address as the host, the vault and
  /// version as the reference, the event (and a refusal's reason) as the
  /// outcome.
  Future<List<TomSecretsAuditLine>> storeAudit(
    String realm, {
    required DateTime from,
    required DateTime to,
  }) async {
    final answer = await _request('audit.store.query', {
      'audit': realm,
    });
    return [
      for (final r in (answer['records'] as List? ?? const []).cast<Map>())
        if (DateTime.tryParse(r['at'] as String? ?? '') case final at?
            when !at.isBefore(from) && !at.isAfter(to))
          TomSecretsAuditLine.fromWire({
            'time': r['at'],
            'seq': r['seq'],
            'host': r['address'] ?? '',
            'identity': {
              if (r['device'] != null)
                'exe': '${r['device']}/${r['keyId']}'
              // The tenant key service's caller (protocol.md 6.33).
              else if (r['principal'] != null)
                'exe': 'principal ${r['principal']}',
            },
            'refs': [
              if (r['vault'] != null)
                r['version'] == null
                    ? '${r['vault']}'
                    : '${r['vault']} v${r['version']}',
              for (final v in (r['vaults'] as List? ?? const []))
                if (v is Map)
                  v['version'] == null
                      ? '${v['vault']}'
                      : '${v['vault']} v${v['version']}',
              for (final d in (r['removed'] as List? ?? const [])) '- $d',
              for (final d in (r['added'] as List? ?? const [])) '+ $d',
              if (r['key'] != null)
                r['version'] == null
                    ? 'key ${r['key']}'
                    : 'key ${r['key']} v${r['version']}',
              if (r['requestId'] != null) 'request ${r['requestId']}',
            ],
            'outcome': r['reason'] == null
                ? (r['kind'] == null
                      ? '${r['event']}'
                      : '${r['event']}: ${r['kind']}')
                : '${r['event']}: ${r['reason']}',
            'store': true,
          }),
    ]..sort((a, b) => b.time.compareTo(a.time));
  }

  /// "Verify the audit of [host]" (`audit.verify`): its held chain walked
  /// again.
  Future<Map<String, Object?>> verifyAudit(String host) =>
      _request('audit.verify', {'host': host});

  /// Every key the service knows a due date of, soonest first.
  Future<List<TomSecretsKeyInfo>> keys() async {
    final answer = await _request('keys');
    return [
      for (final k in (answer['keys'] as List? ?? const []).cast<Map>())
        TomSecretsKeyInfo.fromWire(k.cast<String, Object?>()),
    ]..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
  }

  /// Rotates this device's own approver and approval-link key pairs
  /// (`keys.rotate`, part-key-rotation §4): both together, as an approver
  /// device does.
  Future<TomSecretsPairsRotation> rotateKeyPairs() async {
    final answer = await _request('keys.rotate', {
      'approver': true,
      'link': true,
    });
    List<String> names(String key) => [
      for (final h in (answer[key] as List? ?? const [])) '$h',
    ];
    return TomSecretsPairsRotation(
      approverKeyId: answer['approverKeyId'] as String?,
      resigned: answer['resigned'] as int? ?? 0,
      delivered: names('delivered'),
      pending: names('pending'),
    );
  }

  /// Switches command-line approvals on this device (DP-19).
  Future<void> setCliApprovals(bool on) =>
      _request('approvers.cliSwitch', {'on': on});

  /// The device settings.
  Future<TomSecretsSettingsReport> settings() async =>
      TomSecretsSettingsReport.fromWire(
        await _request('settings.get'),
      );

  /// Writes [device] as the device settings; answers the settings that
  /// apply at the next unlock.
  Future<List<String>> writeSettings(TomSecretsDeviceSettings device) async {
    final answer = await _request('settings.set', {
      'device': device.toJson(),
    });
    return (answer['nextUnlock'] as List? ?? const []).cast<String>();
  }
}

/// A setting the service names (`settings.set`'s `nextUnlock`: a setting
/// key or a group of them, `serviceLock`, `security`) as a person reads it
/// in a sentence (`settingNames.<key>Message`); never the dotted key. A
/// setting this app has no words of its own for is named by
/// `tom_secrets_client`'s label (data).
TomSecretsTextRef tomSecretsSettingName(String key) {
  const none = <String, Object?>{};
  return switch (key) {
    'servedStores' => tomSecretsRef(
      'settingNames.servedStoresMessage',
      params: none,
    ),
    'servePrimary' => tomSecretsRef(
      'settingNames.servePrimaryMessage',
      params: none,
    ),
    'defaultEnvironment' => tomSecretsRef(
      'settingNames.defaultEnvironmentMessage',
      params: none,
    ),
    'approvalLink' => tomSecretsRef(
      'settingNames.approvalLinkMessage',
      params: none,
    ),
    'serviceLock' => tomSecretsRef(
      'settingNames.serviceLockMessage',
      params: none,
    ),
    'approvalTimeoutSeconds' => tomSecretsRef(
      'settingNames.approvalTimeoutMessage',
      params: none,
    ),
    'codeTimeoutSeconds' => tomSecretsRef(
      'settingNames.codeTimeoutMessage',
      params: none,
    ),
    'refreshMinutes' => tomSecretsRef(
      'settingNames.refreshMinutesMessage',
      params: none,
    ),
    'offlineCache' => tomSecretsRef(
      'settingNames.offlineCacheMessage',
      params: none,
    ),
    'keyExpiryWarningDays' => tomSecretsRef(
      'settingNames.keyExpiryWarningMessage',
      params: none,
    ),
    'allowedInjectionVariables' => tomSecretsRef(
      'settingNames.injectionVariablesMessage',
      params: none,
    ),
    'security' => tomSecretsRef('settingNames.securityMessage', params: none),
    'browserDevelopmentExtension' => tomSecretsRef(
      'settingNames.developmentExtensionMessage',
      params: none,
    ),
    _ => switch (tomSecretsSettingKey(key)) {
      final setting? => tomSecretsLiteral(setting.label.toLowerCase()),
      null => tomSecretsRef('settingNames.otherMessage', params: none),
    },
  };
}

/// **[D]** Where a release key counts (protocol.md 6.31): a server group,
/// or a host outside a group.
@immutable
final class TomSecretsReleaseTarget {
  /// The group [group].
  const TomSecretsReleaseTarget.group(String group)
    : name = group,
      isGroup = true;

  /// The host [host].
  const TomSecretsReleaseTarget.host(String host)
    : name = host,
      isGroup = false;

  /// The target as typed: `group:<group>`, else a host's name; null for
  /// an empty text.
  static TomSecretsReleaseTarget? parse(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    if (t.startsWith('group:')) {
      final g = t.substring(6);
      return g.isEmpty ? null : TomSecretsReleaseTarget.group(g);
    }
    return TomSecretsReleaseTarget.host(t);
  }

  /// The group's or the host's name.
  final String name;

  /// Whether it is a group.
  final bool isGroup;

  /// The admin requests' prefix.
  String get prefix => isGroup ? 'group.' : 'host.';

  /// The requests' field naming it.
  Map<String, Object?> get field => {isGroup ? 'group' : 'host': name};

  @override
  String toString() => isGroup ? 'group:$name' : name;
}

/// **[D]** A release key as `releaseKeys.list` names it.
@immutable
final class TomSecretsReleaseKeyRow {
  const TomSecretsReleaseKeyRow._(this.wire);

  /// The item as the service sent it.
  final Map<String, Object?> wire;

  /// Its id.
  String get keyId => wire['keyId'] as String? ?? '';

  /// Where it counts.
  TomSecretsReleaseTarget get target => wire['group'] is String
      ? TomSecretsReleaseTarget.group(wire['group']! as String)
      : TomSecretsReleaseTarget.host(wire['host'] as String? ?? '');

  /// The program patterns it may speak for.
  List<String> get programs => [
    for (final p in wire['programs'] as List? ?? const []) '$p',
  ];

  /// When it stops counting, or null.
  DateTime? get expires => DateTime.tryParse(wire['expires'] as String? ?? '');

  /// The approver that registered it, or null.
  String? get addedBy => wire['addedBy'] as String?;
}

/// **[D]** A statement published or taken, as `releaseKeys.list` names it.
@immutable
final class TomSecretsReleaseRow {
  const TomSecretsReleaseRow._(this.wire);

  /// The item as the service sent it.
  final Map<String, Object?> wire;

  /// The device whose audit names it.
  String get host => wire['host'] as String? ?? '';

  /// When.
  DateTime? get time => DateTime.tryParse(wire['time'] as String? ?? '');

  /// Its id.
  String? get release => wire['release'] as String?;

  /// Its version.
  String? get version => wire['version'] as String?;

  /// The program or image.
  String? get program => wire['program'] as String?;

  /// The group or host it was published for.
  String? get target => wire['group'] as String? ?? wire['target'] as String?;
}

/// **[D]** The answer of `releaseKeys.list`.
@immutable
final class TomSecretsReleaseKeyList {
  const TomSecretsReleaseKeyList._(this.keys, this.published, this.taken);

  /// From the answer [wire].
  factory TomSecretsReleaseKeyList.fromWire(Map<String, Object?> wire) {
    List<Map<String, Object?>> rows(String name) => [
      for (final r in wire[name] as List? ?? const [])
        (r as Map).cast<String, Object?>(),
    ];
    return TomSecretsReleaseKeyList._(
      [for (final r in rows('keys')) TomSecretsReleaseKeyRow._(r)],
      [for (final r in rows('published')) TomSecretsReleaseRow._(r)],
      [for (final r in rows('taken')) TomSecretsReleaseRow._(r)],
    );
  }

  /// The release keys.
  final List<TomSecretsReleaseKeyRow> keys;

  /// The statements published from this device.
  final List<TomSecretsReleaseRow> published;

  /// The statements the hosts took.
  final List<TomSecretsReleaseRow> taken;
}

final RegExp _profileShortForm = RegExp(
  r'^(.+)@([A-Za-z_][A-Za-z0-9_.-]*=[^,=]*(?:,[A-Za-z_][A-Za-z0-9_.-]*=[^,=]*)*)$',
);

/// **[D]** The environment profile and its dimensions a `tsm env` (or `tsm
/// run --profile`, `tsm run --env-file env://…`) command line names, as its
/// arguments read (`env fleet/Profiles/Web@env=prod --dim region=eu -- x`),
/// or null when it names none. A `--dim` wins over the short form, as in
/// `tsm`.
({String profile, Map<String, String> dimensions})? tomSecretsProfileOfArguments(
  String arguments,
) {
  final words = arguments.split(' ');
  final cut = words.indexOf('--');
  final own = cut < 0 ? words : words.sublist(0, cut);
  String? spec;
  final dims = <String, String>{};
  for (var i = 0; i < own.length; i++) {
    final w = own[i];
    final next = i + 1 < own.length ? own[i + 1] : null;
    if (i == 1 && own.first == 'env' && !w.startsWith('-')) spec = w;
    if (w == '--profile' && next != null) spec = next;
    if (w == '--env-file' && next != null && next.startsWith('env://')) {
      final rest = next.substring('env://'.length);
      final q = rest.indexOf('?');
      spec = Uri.decodeComponent(q < 0 ? rest : rest.substring(0, q));
      if (q >= 0) {
        for (final part in rest.substring(q + 1).split('&')) {
          final eq = part.indexOf('=');
          if (eq > 0) {
            dims[Uri.decodeQueryComponent(part.substring(0, eq))] =
                Uri.decodeQueryComponent(part.substring(eq + 1));
          }
        }
      }
    }
    if (w == '--dim' && next != null && next.contains('=')) {
      final eq = next.indexOf('=');
      dims[next.substring(0, eq)] = next.substring(eq + 1);
    }
  }
  if (spec == null) return null;
  var profile = spec;
  final short = <String, String>{};
  if (_profileShortForm.firstMatch(spec) case final m?) {
    profile = m.group(1)!;
    for (final d in m.group(2)!.split(',')) {
      final eq = d.indexOf('=');
      short[d.substring(0, eq)] = d.substring(eq + 1);
    }
  }
  return (profile: profile, dimensions: {...short, ...dims});
}
