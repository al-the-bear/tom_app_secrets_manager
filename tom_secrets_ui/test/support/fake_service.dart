// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A stand-in for the secrets service's admin side, in memory: demo vaults
/// as stored files, `unlock`, `lock`, `status`, `vaultKeys`, `vaultFile`,
/// `save` (with the revision check) and the events. Demo data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsUnlockBundle;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

/// The demo master password.
const demoPassword = 'demo-master-password';

/// The floor's Argon2id (`tomSecretsKdfFloor`), the lightest a vault may
/// have, so a test opens a vault quickly.
const testArgon2 = KdbxArgon2(
  type: KdbxArgon2Type.argon2id,
  memory: 19 << 20,
  iterations: 2,
);

/// One demo store.
final class FakeStore {
  FakeStore(
    this.name,
    this.password,
    this.stored, {
    this.state = 'current',
    String? location,
    this.keyFile,
    this.outerKey,
  }) : revision = tomSecretsBlobId(stored),
       location = location ?? 'file:/demo/$name.kdbx';

  final String name;

  /// The keys the service holds (a re-keyed save replaces them); a shared
  /// vault has no password.
  String? password;
  Uint8List? keyFile;
  String? outerKey;

  /// **[C]** The old repository key a two-slot file keeps during a guided
  /// rotation's migration period.
  String? previousOuterKey;
  Uint8List stored;
  String revision;
  String state;

  /// The file on GitHub after a force push ([FakeService.forcePush]), and
  /// the rewritten head; a save meets it.
  Uint8List? remote;
  String? forcedHead;

  /// The rewritten head reported while the service waits for an answer.
  String? rewrittenHead;

  /// Whether GitHub cannot take a save now: as the service with its
  /// offline cache off, a save is kept in memory ([unwritten]), answered
  /// `pending` and counted in `notPushed` until
  /// [FakeService.writeWaiting] writes it.
  bool waitsForGitHub = false;

  /// The save kept in memory, not written yet.
  Uint8List? unwritten;

  /// In `rolled_back` (protocol.md 6.8): `{known, found}`.
  Map<String, Object?>? rollback;

  /// Whether the service holds no newer copy: `take: merge` is refused.
  bool rollbackNoCopy = false;

  /// The refused edit the service holds meanwhile.
  Uint8List? held;

  /// Its locator (`vault.move` changes it).
  String location;

  /// Whether the service opened it with an OS unlock's composite key, which
  /// it then holds in place of the password (protocol.md 6.4).
  bool viaComposite = false;

  /// Its composite key.
  Uint8List get compositeKey =>
      tomSecretsCompositeKey(password: password, keyFile: keyFile);

  /// The keys as `vaultKeySet` carries them.
  Map<String, Object?> get wireKeys => {
    if (viaComposite)
      'compositeKey': base64.encode(compositeKey)
    else
      'password': ?password,
    if (keyFile != null) 'keyFile': base64.encode(keyFile!),
    'outerKey': ?outerKey,
    'previousOuterKey': ?previousOuterKey,
  };
}

/// A vault [name] under [password] with entries added by [fill].
Future<Uint8List> demoVault(
  String name,
  String password,
  void Function(KdbxFile file) fill,
) async {
  final file = tomSecretsNewVault(
    tomSecretsVaultCredentials(password: password),
    name,
    argon2: testArgon2,
  );
  fill(file);
  return file.save();
}

/// Adds an entry at [path] (groups then title) with [fields].
KdbxEntry addEntry(
  KdbxFile file,
  String path, {
  String? password,
  Map<String, String> fields = const {},
}) {
  final parts = path.split('/');
  var group = file.body.rootGroup;
  for (final name in parts.sublist(0, parts.length - 1)) {
    group =
        group.groups.where((g) => g.name.get() == name).firstOrNull ??
        file.createGroup(parent: group, name: name);
  }
  final entry = KdbxEntry.create(file, group)..label = parts.last;
  group.addEntry(entry);
  if (password != null) {
    entry.setString(
      KdbxKeyCommon.PASSWORD,
      ProtectedValue.fromString(password),
    );
  }
  for (final MapEntry(:key, :value) in fields.entries) {
    entry.setString(KdbxKey(key), PlainValue(value));
  }
  return entry;
}

/// The fake service.
final class FakeService implements TomSecretsAdminChannel {
  FakeService(
    this.stores, {
    this.locked = true,
    this.unserved = const [],
    this.masterPassword = demoPassword,
  });

  /// The primary's master password the unlock takes.
  final String masterPassword;

  final List<FakeStore> stores;

  /// The vaults the primary lists that this machine does not serve
  /// (protocol.md 6.4): editable by name, never in `status`.
  final List<FakeStore> unserved;
  bool locked;

  /// The service's lock mode letter (`status`).
  String lockMode = 'a';

  /// The quick unlock (protocol.md 6.4), as plain values in this fake: the
  /// switch, the PIN sealed (here: kept), the token, the attempts left.
  bool quickPinOn = false;
  String? quickPin;
  List<int>? quickToken;
  int quickAttempts = 5;

  /// Simulates a service restart: what the memory held is gone, the switch
  /// stays.
  void restartQuick() {
    quickPin = null;
    quickToken = null;
    quickAttempts = 5;
  }

  /// Whether a save GitHub cannot take waits in memory
  /// (`statusReport.keepsUnwritten`, the offline cache off).
  bool keepsUnwritten = false;

  /// The bundles `unlock {vault, bundle}` was given, in order.
  final List<({String vault, Uint8List compositeKey, String? outerKey})>
  bundles = [];

  @override
  Future<void> unlockWithBundle(
    String vault,
    TomSecretsUnlockBundle bundle, {
    String? realm,
  }) async {
    if (sealedUnsupported) {
      throw TomSecretsAdminException(
        'unsupported',
        'a connection that claimed the service cannot send a key bundle',
      );
    }
    requests.add({'op': 'unlock', 'vault': vault, 'bundle': '(sealed)'});
    bundles.add((
      vault: vault,
      compositeKey: Uint8List.fromList(bundle.compositeKey),
      outerKey: bundle.outerKey,
    ));
    final primary = stores.first;
    if (vault != primary.name) {
      throw TomSecretsAdminException('not_found', 'no primary $vault');
    }
    if (base64.encode(bundle.compositeKey) !=
        base64.encode(primary.compositeKey)) {
      throw TomSecretsAdminException(
        'denied',
        'the key bundle no longer opens the vault',
        details: {'reason': 'bad_password'},
      );
    }
    primary.viaComposite = true;
    locked = false;
    emit({'op': 'unlocked'});
  }

  final StreamController<Map<String, Object?>> _events =
      StreamController.broadcast();
  final List<Map<String, Object?>> requests = [];

  /// The hosts' audit chains `audit.hosts` lists, by host.
  final Map<String, Map<String, Object?>> auditHosts = {};

  /// What the hosts sent over their approval links (`hosts.state`,
  /// protocol.md 9.7), by host.
  final Map<String, Map<String, Object?>> hostStates = {};

  /// The `host.adminRisk` requests received (protocol.md 6.11).
  final List<Map<String, Object?>> adminRisks = [];

  /// The records `audit.host.query` answers, by host.
  final Map<String, List<Map<String, Object?>>> hostAudit = {};

  /// **[D]** The tsm server realms' audit (`audit.stores`,
  /// `audit.store.query`, protocol.md 6.17): the records by realm.
  final Map<String, List<Map<String, Object?>>> storeAudit = {};

  /// The open development vaults `settings.get` names (protocol.md 7.8).
  final List<String> developmentStores = [];

  /// What `derive.test` answers (`kind`, `expires`); null refuses it.
  Map<String, Object?>? deriveTest;

  /// The prompts waiting (`approval_needed`), by approval id.
  final Map<String, Map<String, Object?>> waiting = {};

  /// The answers given (`approve`).
  final List<Map<String, Object?>> approvals = [];

  /// The primary's repository when GitHub refuses this device's token for
  /// it: an unlock answers `token_expired` (reason `no_copy`) until a
  /// `token.set` for that repository, which is taken while locked.
  String? refusedPrimaryToken;

  /// The repository key the primary needs while this device's keychain
  /// lost it: an unlock without it answers `denied` reason `needs_key`
  /// (tsm_do16b); one carrying it (`outerKey`) unlocks.
  String? missingRepositoryKey;

  /// Whether an `approve` is followed by `approval_closed`, as the service
  /// sends it once the answer ended the request.
  bool closeOnApprove = false;

  /// **[D]** `grants.prepare` requests as sent.
  final List<Map<String, Object?>> prepared = [];

  /// **[D]** The release keys `releaseKeys.list` answers.
  final List<Map<String, Object?>> releaseKeys = [];

  /// **[D]** The statements published and taken `releaseKeys.list` answers.
  final List<Map<String, Object?>> releasesPublished = [];
  final List<Map<String, Object?>> releasesTaken = [];

  /// The allow list, every host.
  final List<Map<String, Object?>> grants = [
    {
      'id': 'g-1',
      'host': 'demo-host',
      'subject': 'exe /usr/bin/demo-app',
      'secret': 'telegram.bot_token',
      'decision': 'allow',
      'created': '2026-11-01T00:00:00Z',
      'lastUsed': '2026-11-14T09:00:00Z',
      'accepted': true,
    },
    {
      'id': 'g-2',
      'host': 'bomber',
      'subject': 'script /usr/bin/python3 /srv/demo/job.py',
      'secret': 'all',
      'decision': 'never',
      'created': '2026-11-02T00:00:00Z',
      'accepted': true,
    },
  ];

  /// The audit log.
  final List<Map<String, Object?>> audit = [
    {
      'time': '2026-11-15T07:00:00Z',
      'host': 'demo-host',
      'identity': {'kind': 'exe', 'exe': '/usr/bin/demo-app'},
      'refs': ['telegram.bot_token'],
      'outcome': 'allowed',
      'grantId': 'g-1',
    },
    {
      'time': '2026-11-15T06:00:00Z',
      'host': 'bomber',
      'identity': {
        'kind': 'script',
        'exe': '/usr/bin/python3',
        'interpreter': '/usr/bin/python3',
        'script': '/srv/demo/job.py',
      },
      'refs': ['primary/Db/Main'],
      'outcome': 'denied',
    },
  ];

  /// The keys with a date (`keys`), as the service would compute them.
  List<Map<String, Object?>> keys = [];

  /// What `github.app` answers (the GitHub App sign-in).
  Map<String, Object?> githubApp = {'state': 'not_configured'};

  /// The user entered the device code on GitHub: signed in as [login].
  void signedIn(String login) {
    githubApp = {
      ...githubApp,
      'state': 'signed_in',
      'login': login,
      'refreshExpiresAt': '2027-05-15T09:00:00Z',
    };
    emit({'op': 'github_sign_in', 'outcome': 'signed_in', 'login': login});
  }

  /// The ssh-agent endpoint `status` reports (`{socket}`), or null.
  Map<String, Object?>? agent;

  /// The answers `history.resolve` got.
  final List<Map<String, Object?>> resolutions = [];

  /// **[D]** The open split views `status` reports (protocol.md 6.21).
  final List<Map<String, Object?>> splitViews = [];

  /// The `splitView.resolve` requests it got.
  final List<Map<String, Object?>> splitResolutions = [];

  /// GitHub's branch of [name] is force-pushed to [head] with [file]: the
  /// next save is refused as rewritten.
  void forcePush(String name, Uint8List file, String head) => store(name)
    ..remote = file
    ..forcedHead = head;

  Map<String, Object?> _storeState(FakeStore s) => {
    'op': 'store_state',
    'store': s.name,
    'state': s.state,
    'source': 'github',
    'notPushed': s.unwritten == null ? 0 : 1,
    if (s.rewrittenHead != null) 'rewritten': {'head': s.rewrittenHead},
    'rollback': ?s.rollback,
  };

  /// How many times `reload` was asked for.
  int reloads = 0;

  /// How often the service was asked to stop (`shutdown`).
  int shutdowns = 0;

  /// While set, `reload` is refused with it (GitHub unreachable).
  TomSecretsAdminException? failReloads;

  /// The hosts paired with this device (an approval token can be made).
  final Set<String> pairedHosts = {'bomber'};

  /// The requests each paired host published (protocol.md 7.5), and the
  /// answers given to them (`approvals.watch.answer`).
  final Map<String, List<Map<String, Object?>>> published = {};
  final List<Map<String, Object?>> watchAnswers = [];

  /// **[D]** The server groups (protocol.md 6.28): each group's record
  /// (`group`, `control`, `vaults`, `members`: device to state).
  final Map<String, Map<String, Object?>> serverGroups = {};

  /// **[D]** The enrollment requests waiting (`group.enrollments` items).
  final List<Map<String, Object?>> enrollments = [];

  /// **[D]** The tenant key service (protocol.md 6.33) of each client,
  /// by `<server>/<client>`: its keys (path → `{state, current, versions}`),
  /// trusts (id → trust) and grants (path → principal → ops), as
  /// `serverRealm.keys` changes them; [tenantAdmins] the clients this
  /// device is an admin of (any other is refused as the server would).
  final Map<String, Map<String, Map<String, Object?>>> tenants = {};

  /// See [tenants].
  final Set<String> tenantAdmins = {};

  Map<String, Object?> _tenantKeys(Map<String, Object?> args) {
    final id = '${args['server']}/${args['client']}';
    if (!tenantAdmins.contains(id)) {
      throw TomSecretsAdminException(
        'denied',
        'this device is no admin of the client',
        details: const {'reason': 'admin'},
      );
    }
    final t = tenants.putIfAbsent(
      id,
      () => {'keys': {}, 'trusts': {}, 'grants': {}},
    );
    final keys = t['keys']!;
    final trusts = t['trusts']!;
    final grants = t['grants']!;
    final request = (args['request']! as Map).cast<String, Object?>();
    final path = '${request['key']}';
    Never invalid(String m) => throw TomSecretsAdminException(
      'invalid_input',
      m,
      details: const {'reason': 'key'},
    );
    Map<String, Object?> key() =>
        (keys[path] as Map<String, Object?>?) ?? invalid('no key at $path');
    switch (request['op']) {
      case 'key.list':
        return {
          'op': 'key.listed',
          'keys': [
            for (final MapEntry(:key, :value) in keys.entries)
              {
                'key': key,
                ...(value! as Map<String, Object?>),
                'grants': grants[key] ?? const {},
              },
          ],
          'trusts': trusts.values.toList(),
        };
      case 'key.create':
        if (keys.containsKey(path)) invalid('a key is at $path already');
        keys[path] = {
          'state': 'enabled',
          'current': 1,
          'versions': [
            {
              'version': 1,
              'created': '2026-12-23T08:00:00Z',
              'state': 'enabled',
            },
          ],
        };
      case 'key.disable':
        key()['state'] = 'disabled';
      case 'key.enable':
        key()['state'] = 'enabled';
      case 'key.rotate':
        final k = key();
        final next = (k['current']! as int) + 1;
        k['current'] = next;
        k['versions'] = [
          ...(k['versions']! as List),
          {
            'version': next,
            'created': '2026-12-23T09:00:00Z',
            'state': 'enabled',
          },
        ];
      case 'key.delete':
        if (request['confirm'] != path) invalid('confirm names the path');
        final k = key()..['state'] = 'deleted';
        k['versions'] = [
          for (final v in (k['versions']! as List).cast<Map>())
            {...v, 'state': 'destroyed'},
        ];
      case 'key.trust.set':
        final trust = (request['trust']! as Map).cast<String, Object?>();
        trusts['${trust['id']}'] = trust;
      case 'key.trust.remove':
        if (trusts.remove(request['id']) == null) invalid('no such trust');
        for (final g in grants.values) {
          (g! as Map).remove(request['id']);
        }
      case 'key.grant.set':
        if (!trusts.containsKey(request['principal'])) {
          invalid('a grant names a trust');
        }
        ((grants[path] ??= <String, Object?>{})
            as Map)['${request['principal']}'] = [
          ...(request['ops']! as List),
        ];
      case 'key.grant.revoke':
        final forKey = grants[path] as Map?;
        if (forKey?.remove(request['principal']) == null) {
          invalid('no grant of this principal');
        }
        if (forKey!.isEmpty) grants.remove(path);
      default:
        invalid('no key service operation ${request['op']}');
    }
    return {'op': 'key.done', 'key': path};
  }

  /// **[D]** The enrollment tokens made, by group.
  final List<String> enrollTokens = [];

  /// **[D]** The members' own tokens (`group.member.token.set`), by device.
  final Map<String, String> memberTokens = {};

  /// **[D]** The `group.policy.set` policies, as sent (null: removed).
  final List<Map<String, Object?>?> policySets = [];

  /// **[D]** The `group.control.move` requests, as sent.
  final List<Map<String, Object?>> groupMoves = [];

  /// The device settings, as the service keeps them.
  Map<String, Object?> device = const TomSecretsDeviceSettings().toJson();

  /// Whether command-line approvals are on.
  bool cliApprovals = false;

  /// A request waits for an approval: the event goes out.
  void ask(Map<String, Object?> prompt) {
    final event = {'op': 'approval_needed', ...prompt};
    waiting[prompt['approvalId']! as String] = event;
    emit(event);
  }

  /// The prompt [approvalId] ends elsewhere.
  void endPrompt(String approvalId, String outcome) {
    waiting.remove(approvalId);
    emit({
      'op': 'approval_closed',
      'approvalId': approvalId,
      'outcome': outcome,
    });
  }

  final List<Map<String, Object?>> saves = [];
  bool closed = false;

  FakeStore store(String name) =>
      [...stores, ...unserved].firstWhere((s) => s.name == name);

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  void emit(Map<String, Object?> event) => _events.add(event);

  /// **[D]** The device's further realms (protocol.md 6.15), each answered
  /// by a service of its own; its events reach this one's subscribers
  /// naming the realm.
  final Map<String, FakeService> realms = {};

  /// **[D]** Whether this fake answers for a further realm's engine.
  bool isRealmEngine = false;

  /// **[D]** Each further realm's kind (`file`, `github`, `tsm`).
  final Map<String, String> realmKinds = {};

  /// **[D]** The device's own requests, answered here whatever realm they
  /// name.
  static const Set<String> _deviceOps = {
    'subscribe',
    'lock',
    'stop',
    'realm.list',
    'realm.add',
    'realm.create',
    'realm.remove',
    'realm.rename',
    'realm.default',
    'realm.pair',
    'realm.leave',
    'invite.redeem',
    'invite.admission',
    'invite.import',
  };

  /// **[D]** Adds the further realm [name] answered by [service].
  void addRealm(String name, FakeService service, {String kind = 'file'}) {
    realms[name] = service..isRealmEngine = true;
    realmKinds[name] = kind;
    service.events.listen((e) => emit({...e, 'realm': name}));
  }

  static const Set<String> _serverRealmOps = {
    'serverRealm.create',
    'serverRealm.adopt',
    'serverRealm.migrate',
  };

  /// **[D]** The repositories of this realm's primary adopted by a tsm
  /// server (`serverRealm.adopted`): each `{repository, server, client,
  /// realm, serverOnly, viaServer, storage}`.
  final List<Map<String, Object?>> adopted = [];

  /// **[D]** The repositories not adopted yet.
  final List<String> adoptCandidates = ['al-the-bear/demo-vaults'];

  /// **[D]** The other devices' states of an adopted repository, as their
  /// records say (`server`, `direct`, `unknown`).
  final Map<String, String> adoptDevices = {
    'bomber': 'direct',
    'demo-phone': 'unknown',
  };

  /// **[D]** What a migration leaves behind (`store.migration` `loss`).
  Map<String, Object?> migrationLoss = {'storage': 'github', 'commits': 42};

  /// **[D]** The tsm server realms of the client this device is an admin
  /// of (`serverRealm.list`) and its policy.
  final List<String> serverRealms = ['main'];
  Map<String, Object?> serverPolicy = {
    'maxRealms': 3,
    'storageKinds': ['local', 'github'],
  };

  /// **[D]** The invitation (`invite.server`, `invite.redeem`): the
  /// server's words, the code it takes (null: any), the tries left, and why
  /// it can no longer be redeemed (`expired`, `used`, `revoked`, `burnt`),
  /// or null.
  String inviteWords = 'demo words of the server';
  String? inviteCode;
  int inviteTriesLeft = 5;
  String? inviteEnded;

  /// **[D]** The realm name the giver of a `realm.pair` names, and its
  /// server realm (`{address, client, realm}`), or null.
  String pairGiverRealm = 'work';
  Map<String, Object?>? pairServerRealm;

  /// **[D]** The realm list (`realm.list`, `realms_changed`).
  List<Map<String, Object?>> realmList() => [
    {
      'name': 'default',
      'kind': 'file',
      'locator': stores.first.location,
      'default': true,
      'locked': locked,
    },
    for (final MapEntry(key: name, value: r) in realms.entries)
      {
        'name': name,
        'kind': realmKinds[name] ?? 'file',
        // A realm on a tsm server: its primary there.
        'locator': realmKinds[name] == 'tsm'
            ? 'tsm:https://tsm.example.org/acme/$name/primary.kdbx'
            : r.stores.first.location,
        'default': false,
        'locked': r.locked,
      },
  ];

  void _realmsChanged() =>
      emit({'op': 'realms_changed', 'realms': realmList()});

  /// **[D]** The further realm a request names, or null: this one answers.
  FakeService? _realmOf(String op, Map<String, Object?> args) {
    // [D] A server realm request names the device realm as deviceRealm.
    if (_serverRealmOps.contains(op)) {
      final device = args['deviceRealm'];
      if (realms.isEmpty || device is! String || device == 'default') {
        return null;
      }
      return realms[device] ??
          (throw TomSecretsAdminException(
            'not_found',
            'no realm $device',
            details: {'reason': 'realm'},
          ));
    }
    final realm = args['realm'];
    // A fake without further realms answers whatever realm a request names.
    if (realms.isEmpty ||
        realm is! String ||
        realm == 'default' ||
        _deviceOps.contains(op)) {
      return null;
    }
    return realms[realm] ??
        (throw TomSecretsAdminException(
          'not_found',
          'no realm $realm',
          details: {'reason': 'realm'},
        ));
  }

  /// GitHub answers again: store [name]'s save kept in memory is written,
  /// as the service's next refresh does (`store_state` without it, then
  /// `store_changed`).
  void writeWaiting(String name) {
    final s = store(name);
    final bytes = s.unwritten;
    if (bytes == null) return;
    s
      ..waitsForGitHub = false
      ..unwritten = null
      ..stored = bytes
      ..revision = tomSecretsBlobId(bytes);
    emit(_storeState(s));
    emit({'op': 'store_changed', 'store': s.name, 'revision': s.revision});
  }

  /// The service dies: the event stream ends.
  Future<void> die() => _events.close();

  /// Another device changed [name]: its file is replaced and announced.
  Future<void> changeElsewhere(
    String name,
    void Function(KdbxFile file) change, {
    bool emit = true,
  }) async {
    final s = store(name);
    final file = await KdbxFormat().read(
      s.stored,
      tomSecretsVaultCredentials(password: s.password),
    );
    change(file);
    s.stored = await file.save();
    s.revision = tomSecretsBlobId(s.stored);
    // Without [emit]: moved on before the app hears of it (a save on its
    // way meanwhile is then refused as stale).
    if (emit) {
      this.emit({'op': 'store_changed', 'store': name, 'revision': s.revision});
    }
  }

  /// How many saves to come are refused `stale_base` whatever revision
  /// they name (a file that keeps moving on).
  int staleSaves = 0;

  /// Whether a save answers its revision (a service before 0.25.10 did
  /// not: the app then reads the file back).
  bool saveAnswersRevision = true;

  /// Whether saves answer `merged` (the file had moved on another device).
  bool mergeNextSave = false;

  /// What a request reports as its progress (sent, total), in order, each
  /// before its answer (a large save going in chunks).
  List<(int, int)> progressSteps = const [];

  /// While set, a `save` waits for it before it is answered (a commit to
  /// GitHub takes seconds).
  Completer<void>? holdSaves;

  /// While set, a `status` waits for it before it is answered: the refresh
  /// that ends an unlock comes after the gate was rebuilt.
  Completer<void>? holdStatus;

  @override
  Future<Map<String, Object?>> request(
    String op, [
    Map<String, Object?> args = const {},
    void Function(int sent, int total)? onProgress,
  ]) async {
    requests.add({'op': op, ...args});
    for (final (sent, total) in progressSteps) {
      onProgress?.call(sent, total);
      await Future<void>.delayed(Duration.zero);
    }
    // [D] A further realm's request goes to its service (protocol.md 6.15).
    if (_realmOf(op, args) case final realm?) {
      return realm.request(op, {...args}..remove('realm'));
    }
    switch (op) {
      case 'subscribe':
        return {'op': 'ok'};
      case 'realm.list':
        return {'op': 'realms', 'realms': realmList()};
      case 'realm.rename':
        final from = args['realm']! as String;
        final to = args['to']! as String;
        final r = realms.remove(from)!;
        realms[to] = r..locked = true;
        realmKinds[to] = realmKinds.remove(from) ?? 'file';
        _realmsChanged();
        return {'op': 'ok'};
      case 'realm.default':
        return {'op': 'ok', 'restart': true};
      case 'status':
        await holdStatus?.future;
        return {
          'op': 'statusReport',
          'locked': locked,
          'lockMode': lockMode,
          'protocol': 1,
          'service': {'version': '0.1.0', 'start': 1763100000000},
          'quickUnlock': {
            // The switch is in the device settings: read while unlocked.
            'pin': !locked && quickPinOn,
            'pinArmed': quickPin != null,
            'token': quickToken != null,
            'attemptsLeft': quickAttempts,
          },
          'identity': {'words': identityWords, 'fingerprint': '5c1e' * 16},
          'realm': 'default',
          // The default realm's status lists every realm; a further
          // realm's engine lists none.
          if (!isRealmEngine) 'realms': realmList(),
          'slotKey': ?slotKey,
          'slotKeyId': ?slotKeyId,
          'stores': [
            if (!locked)
              for (final s in stores)
                {
                  'name': s.name,
                  'state': s.state,
                  'source': s.state == 'offline' ? 'cache' : 'file',
                  'fetchedAt': '2026-11-14T08:00:00Z',
                  'notPushed': s.unwritten == null ? 0 : 1,
                  if (s.rewrittenHead != null)
                    'rewritten': {'head': s.rewrittenHead},
                  'rollback': ?s.rollback,
                },
          ],
          'admins': 1,
          'agent': ?agent,
          'hardening': {'noCoreDumps': true},
          'expiring': [
            for (final k in keys)
              if (k['reminding'] == true)
                {
                  'kind': k['kind'],
                  'key': k['key'],
                  'vault': ?k['vault'],
                  'expiresAt': k['expiresAt'],
                  'daysLeft': k['daysLeft'],
                },
          ],
          if (!locked) 'links': links,
          if (!locked && splitViews.isNotEmpty) 'splitViews': splitViews,
          if (!locked && keepsUnwritten) 'keepsUnwritten': true,
        };
      case 'splitView.resolve':
        _unlocked();
        splitResolutions.add(args);
        final ended = [
          for (final v in splitViews)
            if (v['store'] == args['store'] ||
                (v['stores'] as List? ?? const []).contains(args['store']))
              v,
        ];
        if (ended.isEmpty) {
          throw TomSecretsAdminException(
            'not_found',
            'no split view',
            details: {'reason': 'split_view'},
          );
        }
        for (final v in ended) {
          splitViews.remove(v);
          emit({'op': 'split_view', ...v, 'resolved': true});
        }
        return {'op': 'ok', 'store': args['store'], 'revision': 'f' * 64};
      case 'unlock':
        if (args['password'] != masterPassword) {
          throw TomSecretsAdminException(
            'denied',
            'wrong password',
            details: {'reason': 'bad_password'},
          );
        }
        final missingKey = missingRepositoryKey;
        if (missingKey != null) {
          if (args['outerKey'] != missingKey) {
            throw TomSecretsAdminException(
              'denied',
              'this device holds no key that opens the primary vault\'s file',
              details: {'reason': 'needs_key', 'key': 'repositoryKey'},
            );
          }
          missingRepositoryKey = null;
        }
        final repository = refusedPrimaryToken;
        if (repository != null) {
          throw TomSecretsAdminException(
            'token_expired',
            'GitHub refused this device\'s token for the primary vault',
            details: {'reason': 'no_copy', 'repository': repository},
          );
        }
        locked = false;
        emit({'op': 'unlocked'});
        return {'op': 'ok'};
      case 'lock':
        locked = true;
        // [D] A lock locks every realm (protocol.md 6.15).
        for (final r in realms.values) {
          if (!r.locked) {
            r.locked = true;
            r.emit({'op': 'locked'});
          }
        }
        if (args['completely'] == true) restartQuick();
        emit({'op': 'locked'});
        return {'op': 'ok'};
      case 'quickUnlock.remove':
        if (args['pin'] == true) {
          quickPin = null;
          quickPinOn = false;
        }
        if (args['token'] == true) quickToken = null;
        return {'op': 'ok'};
      case 'vaultKeys':
        _unlocked();
        final only = (args['stores'] as List?)?.cast<String>();
        return {
          'op': 'vaultKeySet',
          'stores': [
            for (final s in stores)
              if (only == null || only.contains(s.name))
                {'store': s.name, 'location': s.location, 'keys': s.wireKeys},
            for (final s in unserved)
              if (only != null && only.contains(s.name))
                {
                  'store': s.name,
                  'location': s.location,
                  'served': false,
                  'keys': s.wireKeys,
                },
          ],
          'unserved': [
            for (final s in unserved) {'store': s.name, 'location': s.location},
          ],
          if (selfSlot case final self?)
            'slots': {
              'self': self.secretBase64(),
              'devices': [for (final d in slotDevices) d.toBase64()],
              if (slotScoped.isNotEmpty)
                'scoped': {
                  for (final MapEntry(:key, :value) in slotScoped.entries)
                    key: [for (final d in value) d.toBase64()],
                },
            },
        };
      case 'vaultFile':
        _unlocked();
        final s = store(args['store']! as String);
        return {
          'op': 'vaultFileData',
          'store': s.name,
          'location': s.location,
          'revision': s.revision,
          if (unserved.contains(s)) 'served': false,
          'bytes': base64.encode(s.stored),
        };
      case 'save':
        _unlocked();
        await holdSaves?.future;
        final s = store(args['store']! as String);
        if (s.forcedHead != null) {
          // The branch was rewritten without a compaction: refused, held,
          // reported (protocol.md 6.4).
          s.rewrittenHead = s.forcedHead;
          s.held = base64.decode(args['bytes']! as String);
          emit(_storeState(s));
          throw TomSecretsAdminException(
            'denied',
            'the branch was rewritten without a compaction',
            details: {'reason': 'history_rewritten'},
          );
        }
        if (s.state == 'offline') {
          throw TomSecretsAdminException('offline', 'served from the cache');
        }
        if (staleSaves > 0 || args['baseRevision'] != s.revision) {
          if (staleSaves > 0) staleSaves--;
          throw TomSecretsAdminException(
            'denied',
            'stale',
            details: {'reason': 'stale_base'},
          );
        }
        if (failNextSaveOf == s.name) {
          failNextSaveOf = null;
          throw TomSecretsAdminException(
            'offline',
            'the store cannot be reached',
            details: {
              'stores': [s.name],
            },
          );
        }
        final bytes = base64.decode(args['bytes']! as String);
        if (s.waitsForGitHub) {
          // Kept in memory: the revision stays the one it was made on.
          s.unwritten = bytes;
          saves.add({'op': op, ...args});
          emit({
            'op': 'store_changed',
            'store': s.name,
            'revision': s.revision,
          });
          return {'op': 'ok', 'revision': s.revision, 'pending': true};
        }
        final rekeyedBefore = rekeyedSaves.length;
        await _takeKeys(s, bytes, args['keys'] as Map?);
        if (args['recipients'] case final String r) {
          if (rekeyedSaves.length == rekeyedBefore) {
            throw TomSecretsAdminException(
              'malformed',
              'a recipients file goes with a re-keyed save only',
              details: {'reason': 'recipients'},
            );
          }
          recipientsFiles[s.location] = base64.decode(r);
        }
        saves.add({'op': op, ...args});
        s.stored = bytes;
        s.revision = tomSecretsBlobId(s.stored);
        emit({'op': 'store_changed', 'store': s.name, 'revision': s.revision});
        // As the service answers (protocol.md 6.4): the revision now, and
        // whether the file was merged with another device's.
        return {
          'op': 'ok',
          if (saveAnswersRevision) 'revision': s.revision,
          if (mergeNextSave) 'merged': true,
        };
      case 'approve':
        _unlocked();
        final id = args['approvalId'];
        if (waiting.remove(id) == null) {
          throw TomSecretsAdminException('not_found', 'no prompt $id');
        }
        approvals.add(args);
        if (closeOnApprove) {
          // After the answer, as the service's event follows its reply.
          Timer(const Duration(milliseconds: 30), () {
            emit({
              'op': 'approval_closed',
              'approvalId': id,
              'outcome': 'approved',
            });
          });
        }
        return {'op': 'ok'};
      case 'github.app':
        return {'op': 'githubApp', ...githubApp};
      case 'github.app.configure':
        _unlocked();
        final id = args['clientId']! as String;
        githubApp = {
          ...githubApp,
          'state': id.isEmpty ? 'not_configured' : 'signed_out',
          'clientId': ?(id.isEmpty ? null : id),
        };
        if (id.isEmpty) githubApp.remove('clientId');
        return {'op': 'ok'};
      case 'github.signIn':
        githubApp = {...githubApp, 'state': 'pending'};
        return {
          'op': 'deviceCode',
          'userCode': 'WDJB-MJHT',
          'verificationUri': 'https://github.com/login/device',
          'expiresIn': 900,
          'interval': 5,
        };
      case 'github.signOut':
        githubApp = {'state': 'signed_out', 'clientId': ?githubApp['clientId']};
        emit({'op': 'github_sign_in', 'outcome': 'signed_out'});
        return {'op': 'ok'};
      case 'grants.list':
        _unlocked();
        final host = args['host'];
        return {
          'op': 'grantList',
          'grants': [
            for (final g in grants)
              if (host == null || g['host'] == host) g,
          ],
        };
      case 'grants.add':
        _unlocked();
        final grant = (args['grant']! as Map).cast<String, Object?>();
        grants.add({
          ...grant,
          'id': 'g-${grants.length + 1}',
          'created': '2026-11-15T08:00:00Z',
          'accepted': true,
        });
        return {'op': 'ok'};
      case 'grants.revoke':
        _unlocked();
        grants.removeWhere(
          (g) => g['host'] == args['host'] && g['id'] == args['grantId'],
        );
        return {'op': 'ok'};
      case 'grants.revokeMany':
        _unlocked();
        final ids = (args['grants']! as List).cast<Map>();
        grants.removeWhere(
          (g) =>
              ids.any((i) => i['host'] == g['host'] && i['grantId'] == g['id']),
        );
        return {
          'op': 'grantsRevoked',
          'revoked': [
            for (final i in ids) {...i, 'delivered': i['host'] == 'demo-host'},
          ],
        };
      // [D] The next version approved ahead (protocol.md 7.3).
      case 'grants.prepare':
        _unlocked();
        prepared.add(Map.of(args));
        return {
          'op': 'ok',
          'grants': [
            for (final g in grants)
              if (g['id'] == args['grantId'] && g['host'] == args['host'])
                g['id'],
          ],
        };
      // [D] Release keys (protocol.md 6.31).
      case 'releaseKeys.list':
        _unlocked();
        return {
          'op': 'releaseKeys',
          'keys': releaseKeys,
          'published': releasesPublished,
          'taken': releasesTaken,
        };
      case 'group.releaseKey.set' || 'host.releaseKey.set':
        _unlocked();
        final target = args['group'] ?? args['host'];
        final field = args['group'] != null ? 'group' : 'host';
        releaseKeys.removeWhere(
          (k) => k[field] == target && k['keyId'] == args['keyId'],
        );
        if (args['remove'] != true) {
          releaseKeys.add({
            field: target,
            'keyId': args['keyId'],
            'programs': (args['scope'] as Map?)?['programs'] ?? const [],
            'expires': ?(args['scope'] as Map?)?['expires'],
            'addedBy': 'demo-host',
          });
        }
        return {'op': 'ok', 'where': field == 'host' ? 'primary' : null};
      case 'grants.update':
        _unlocked();
        final updated = <Map<String, Object?>>[];
        final refused = <Map<String, Object?>>[];
        for (final i in (args['grants']! as List).cast<Map>()) {
          final at = grants.indexWhere(
            (g) => g['host'] == i['host'] && g['id'] == i['grantId'],
          );
          if (at < 0) {
            refused.add({...i, 'reason': 'not_found'});
          } else if (i['host'] != 'demo-host') {
            refused.add({...i, 'reason': 'not_approver'});
          } else if (args['decision'] != null &&
              grants[at]['decision'] == 'never') {
            refused.add({...i, 'reason': 'never'});
          } else {
            grants[at] = {
              ...grants[at],
              'decision': ?args['decision'],
              'expires': ?args['expires'],
            };
            updated.add({...i, 'delivered': true});
          }
        }
        return {'op': 'grantsUpdated', 'updated': updated, 'refused': refused};
      // The admin-breach warning acknowledged (protocol.md 6.11).
      case 'host.adminRisk':
        _unlocked();
        final host = '${args['host']}';
        final at = pairedDevices.indexWhere((d) => d.device == host);
        if (at < 0) {
          throw TomSecretsAdminException('not_found', 'no paired device');
        }
        adminRisks.add(args);
        pairedDevices[at] = pairedDevices[at].copy(
          adminRisk: (args['adminRisk']! as Map).cast<String, Object?>(),
        );
        return {'op': 'ok', 'changed': true};
      case 'host.serverMode':
        _unlocked();
        final host = '${args['host']}';
        final at = pairedDevices.indexWhere((d) => d.device == host);
        if (at < 0) {
          throw TomSecretsAdminException('not_found', 'no paired device');
        }
        final control = args['control'] as String?;
        pairedDevices[at] = pairedDevices[at].copy(
          serverMode: true,
          heldPrimary: DateTime.now().toUtc(),
          control: control,
          layout: TomSecretsServerLayout.of(args['layout'] as String?),
        );
        serverVaults[host] = [for (final n in args['vaults']! as List) '$n'];
        serverKeysVersions[host] = 1;
        return {
          'op': 'ok',
          'hostKeys': '${control ?? 'file:/demo'}/hosts/$host.tsmx',
          'version': 1,
        };
      // A server's control files moved (protocol.md 6.14).
      case 'host.control.move':
        _unlocked();
        controlMoves.add(args);
        final host = '${args['host']}';
        final at = pairedDevices.indexWhere(
          (d) => d.device == host && d.serverMode,
        );
        if (at < 0) {
          throw TomSecretsAdminException('not_found', 'no server $host');
        }
        final was = pairedDevices[at];
        pairedDevices[at] = was.copy(
          control: args['control'],
          layout: TomSecretsServerLayout.of(args['layout'] as String?),
          controlMovedFrom: '${was.control ?? 'file:/demo'}/hosts/$host.tsmx',
        );
        serverKeysVersions[host] = (serverKeysVersions[host] ?? 0) + 2;
        return {'op': 'ok', 'version': serverKeysVersions[host]};
      case 'host.keys.get' || 'host.keys.set':
        _unlocked();
        final host = '${args['host']}';
        if (!pairedDevices.any((d) => d.device == host && d.serverMode)) {
          throw TomSecretsAdminException('not_found', 'no server $host');
        }
        if (op == 'host.keys.set') {
          hostKeysSets.add(args);
          if (args['vaults'] case final List vaults) {
            serverVaults[host] = [for (final n in vaults) '$n'];
          }
          if (args['readOnly'] case final bool readOnly) {
            serverReadOnly[host] = readOnly;
          }
          if (args['relays'] case final List relays) {
            serverRelays[host] = [for (final r in relays) '$r'];
          }
          serverKeysVersions[host] = (serverKeysVersions[host] ?? 0) + 1;
          return {'op': 'ok', 'version': serverKeysVersions[host]};
        }
        final served = serverVaults[host];
        return {
          'op': 'hostKeys',
          'host': host,
          'exists': served != null,
          if (served != null) ...{
            'version': serverKeysVersions[host],
            'vaults': [
              for (final n in served) {'name': n, 'locator': 'file:/demo/$n'},
            ],
          },
          'server': {
            'control': 'file:/demo',
            'layout': 'per_server',
            'readOnly': serverReadOnly[host] ?? false,
            'relays': serverRelays[host] ?? const <String>[],
          },
          'available': [
            for (final n in serverVaultsAvailable)
              {'name': n, 'locator': 'file:/demo/$n'},
          ],
        };
      case 'device.label':
        _unlocked();
        final at = pairedDevices.indexWhere((d) => d.device == args['device']);
        if (at < 0) {
          throw TomSecretsAdminException('not_found', 'no device');
        }
        pairedDevices[at] = pairedDevices[at].copy(
          labels: [for (final l in (args['labels']! as List)) '$l'],
        );
        return {'op': 'ok'};
      case 'approvals.watch':
        _unlocked();
        if (!pairedHosts.contains(args['host'])) {
          throw TomSecretsAdminException('not_found', 'no paired host');
        }
        return {
          'op': 'watchedApprovals',
          'host': args['host'],
          'requests': [...?published[args['host']]],
        };
      case 'approvals.watch.answer':
        _unlocked();
        final list = published[args['host']] ?? [];
        if (!list.any((r) => r['approvalId'] == args['approvalId'])) {
          throw TomSecretsAdminException('not_found', 'no such request');
        }
        list.removeWhere((r) => r['approvalId'] == args['approvalId']);
        watchAnswers.add(args);
        return {'op': 'ok'};
      case 'approval.issue':
        _unlocked();
        if (!pairedHosts.contains(args['host'])) {
          throw TomSecretsAdminException('not_found', 'no paired host');
        }
        return {'op': 'approvalToken', 'token': 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'};
      case 'audit.query':
        _unlocked();
        final ref = args['ref'];
        return {
          'op': 'auditRecords',
          'records': [
            for (final r in audit)
              if (ref == null || (r['refs']! as List).contains(ref)) r,
          ],
        };
      // The hosts' audit chains this device holds (protocol.md 7.7).
      case 'hosts.state':
        _unlocked();
        return {
          'op': 'hostsState',
          'hosts': [for (final h in hostStates.values) h],
        };
      case 'audit.hosts':
        _unlocked();
        return {
          'op': 'auditHosts',
          'hosts': [for (final h in auditHosts.values) h],
        };
      case 'audit.stores':
        _unlocked();
        return {
          'op': 'auditStores',
          'stores': [
            for (final e in storeAudit.entries)
              {
                'audit': e.key,
                'address': 'https://${Uri.parse(e.key).host}',
                'client': Uri.parse(e.key).pathSegments.first,
                'serverRealm': Uri.parse(e.key).pathSegments.last,
                'records': e.value.isEmpty ? 0 : e.value.last['seq'],
                'connected': true,
                'admin': true,
              },
          ],
        };
      case 'audit.store.query':
        _unlocked();
        final from = args['from'] as int? ?? 0;
        return {
          'op': 'auditStore',
          'audit': args['audit'],
          'records': [
            for (final r in storeAudit[args['audit']] ?? const [])
              if ((r['seq']! as int) > from) r,
          ],
        };
      case 'audit.host.query':
        _unlocked();
        final ref = args['ref'];
        return {
          'op': 'auditRecords',
          'host': args['host'],
          'records': [
            for (final r in hostAudit[args['host']] ?? const [])
              if (ref == null || (r['refs']! as List).contains(ref)) r,
          ],
        };
      case 'audit.verify':
        _unlocked();
        final h = auditHosts[args['host']];
        if (h == null) {
          throw TomSecretsAdminException('not_found', 'no such host');
        }
        return {
          'op': 'auditVerified',
          'host': args['host'],
          'ok': h['brokenSeq'] == null,
          'baseSeq': h['baseSeq'] ?? 0,
          'seq': h['seq'],
          'signedSeq': h['signedSeq'],
          if (h['brokenSeq'] != null) ...{
            'brokenSeq': h['brokenSeq'],
            'brokenReason': h['brokenReason'],
          },
        };
      case 'approvers.cliSwitch':
        _unlocked();
        cliApprovals = args['on']! as bool;
        return {'op': 'ok'};
      case 'history.resolve':
        _unlocked();
        final s = store(args['store']! as String);
        if (s.state == 'rolled_back') {
          if (args['take'] == 'merge' && s.rollbackNoCopy) {
            throw TomSecretsAdminException(
              'denied',
              'no newer copy held',
              details: {'reason': 'rolled_back'},
            );
          }
          resolutions.add(args);
          s
            ..state = 'current'
            ..rollback = null;
          emit(_storeState(s));
          return {'op': 'ok', 'revision': s.revision, 'conflicts': 0};
        }
        if (s.rewrittenHead == null) {
          throw TomSecretsAdminException('not_found', 'nothing waits');
        }
        resolutions.add(args);
        // The fake does not merge: a merge keeps the held edit.
        s.stored = args['take'] == 'remote' ? s.remote! : s.held!;
        s.revision = tomSecretsBlobId(s.stored);
        s
          ..rewrittenHead = null
          ..forcedHead = null
          ..remote = null
          ..held = null;
        emit(_storeState(s));
        emit({'op': 'store_changed', 'store': s.name, 'revision': s.revision});
        return {'op': 'ok', 'revision': s.revision, 'conflicts': 0};
      case 'keys':
        _unlocked();
        return {'op': 'keyList', 'keys': keys};
      case 'vault.move':
        _unlocked();
        final s = store(args['store']! as String);
        moves.add(args);
        final to = args['location']! as String;
        final expected = s.location.endsWith(tomSecretsOuterSuffix)
            ? s.location.substring(
                0,
                s.location.length - tomSecretsOuterSuffix.length,
              )
            : '${s.location}$tomSecretsOuterSuffix';
        if (to != expected) {
          throw TomSecretsAdminException(
            'malformed',
            'location',
            details: {'reason': 'location'},
          );
        }
        if (args['baseRevision'] != s.revision) {
          throw TomSecretsAdminException(
            'denied',
            'stale',
            details: {'reason': 'stale_base'},
          );
        }
        final keys = (args['keys']! as Map).cast<String, Object?>();
        final kf = keys['keyFile'] as String?;
        final bytes = base64.decode(args['bytes']! as String);
        try {
          await tomSecretsDecodeStored(
            to,
            bytes,
            tomSecretsVaultCredentials(
              password: keys['password'] as String?,
              keyFile: kf == null ? null : base64.decode(kf),
            ),
            outerKey: keys['outerKey'] as String?,
          );
        } on Object {
          throw TomSecretsAdminException(
            'malformed',
            'bytes',
            details: {'reason': 'bytes'},
          );
        }
        s
          ..location = to
          ..outerKey = keys['outerKey'] as String?
          ..stored = bytes
          ..revision = tomSecretsBlobId(bytes);
        final primary = stores.first;
        if (s != primary) {
          // The service writes the vault's entry in the primary.
          final file = await tomSecretsDecodeStored(
            primary.location,
            primary.stored,
            tomSecretsVaultCredentials(
              password: primary.password,
              keyFile: primary.keyFile,
            ),
            outerKey: primary.outerKey,
          );
          final list = TomSecretsPrimaryVaults(file);
          final old = list.byName(s.name);
          if (old != null) {
            list.put(
              TomSecretsVaultKeys(
                name: old.name,
                locator: to,
                password: old.password,
                keyFile: old.keyFile,
                outerKey: s.outerKey,
                githubToken: old.githubToken,
                expires: old.expires,
              ),
            );
          }
          primary
            ..stored = await tomSecretsEncodeStored(
              primary.location,
              file,
              outerKey: primary.outerKey,
            )
            ..revision = tomSecretsBlobId(primary.stored);
        }
        emit({'op': 'store_changed', 'store': s.name, 'revision': s.revision});
        return {'op': 'ok', 'location': to, 'revision': s.revision};
      case 'vault.relocate':
        _unlocked();
        relocations.add(args);
        final s = store(args['store']! as String);
        final to = args['location']! as String;
        final primary = stores.first;
        if (s == primary ||
            to == s.location ||
            to.endsWith(tomSecretsOuterSuffix) !=
                s.location.endsWith(tomSecretsOuterSuffix)) {
          throw TomSecretsAdminException(
            'malformed',
            'location',
            details: {'reason': 'relocate'},
          );
        }
        if (to.startsWith('tsm:') && args['serverIdentity'] == null) {
          throw TomSecretsAdminException(
            'malformed',
            'serverIdentity',
            details: {'reason': 'relocate'},
          );
        }
        final previous = s.location;
        movedCopies.add(previous);
        s.location = to;
        // [D] A shared vault's recipients file goes along, as written for
        // the new place.
        if (args['recipients'] case final String r) {
          recipientsFiles[to] = base64.decode(r);
        } else if (recipientsFiles[previous] case final kept?) {
          recipientsFiles[to] = kept;
        }
        // The service names the new place in the primary's entry.
        await _putPrimaryEntry(
          s.name,
          (old) => old.copyWith(
            locator: to,
            serverIdentity: args['serverIdentity'] as String?,
            realmDevice: (args['sharedKey'] as Map?)?['device'] as String?,
            realmKey: (args['sharedKey'] as Map?)?['seeds'] as String?,
          ),
        );
        return {
          'op': 'ok',
          'store': s.name,
          'location': to,
          'revision': s.revision,
          'previous': previous,
          'keptSource': true,
        };
      // [D] A server vault's mirror on GitHub (protocol.md 6.17).
      case 'vault.mirror':
        _unlocked();
        mirrorRequests.add(args);
        final s = store(args['store']! as String);
        final mirror = args['mirror'] as String?;
        if (!s.location.startsWith('tsm:') ||
            (mirror != null && !mirror.startsWith('github:'))) {
          throw TomSecretsAdminException(
            'malformed',
            'mirror',
            details: {'reason': 'mirror'},
          );
        }
        await _putPrimaryEntry(
          s.name,
          (old) => old.copyWith(mirror: mirror, removeMirror: mirror == null),
        );
        return {
          'op': 'ok',
          'store': s.name,
          if (mirror != null)
            'mirror': {'locator': mirror, 'state': 'current', 'version': 4},
        };
      case 'vault.restoreFromMirror':
        _unlocked();
        restoreRequests.add(args);
        final s = store(args['store']! as String);
        // [D] Onto another server: the entry names the new place.
        final to = args['location'] as String?;
        if (to != null) {
          s.location = to;
          await _putPrimaryEntry(
            s.name,
            (old) => old.copyWith(
              locator: to,
              serverIdentity: args['serverIdentity'] as String?,
            ),
          );
        }
        return {
          'op': 'ok',
          'store': s.name,
          'version': 4,
          'revision': s.revision,
          'location': ?to,
          'logRestarted': true,
        };
      case 'vault.dropCopy':
        _unlocked();
        final location = args['location']! as String;
        if (!movedCopies.remove(location)) {
          throw TomSecretsAdminException(
            'denied',
            'not moved',
            details: {'reason': 'not_moved'},
          );
        }
        droppedCopies.add(location);
        return {'op': 'ok', 'location': location};
      case 'vault.remove':
        _unlocked();
        removals.add(args);
        final name = args['store']! as String;
        if (name == stores.first.name) {
          throw TomSecretsAdminException(
            'malformed',
            'the primary',
            details: {'reason': 'store'},
          );
        }
        final gone = stores.where((s) => s.name == name).firstOrNull;
        if (gone == null) {
          throw TomSecretsAdminException('not_found', 'no $name');
        }
        stores.remove(gone);
        if (args['deleteFile'] == true) deletedFiles.add(gone.location);
        if (args['keepKeys'] == true) keptVaults[gone.location] = gone;
        final cut =
            args['cutHistory'] == true && gone.location.startsWith('github:');
        return {
          'op': 'vaultRemoved',
          'store': name,
          'location': gone.location,
          'historyCut': cut,
        };
      case 'vault.candidates':
        _unlocked();
        return {
          'op': 'vaultCandidates',
          'vaults': [
            for (final k in keptVaults.values)
              {'location': k.location, 'name': k.name, 'keysKept': true},
            for (final f in strayFiles)
              {'location': f.location, 'name': f.name, 'keysKept': false},
          ],
          'unreachable': const <String>[],
        };
      case 'vault.add':
        _unlocked();
        final name = args['store']! as String;
        final location = args['location']! as String;
        final keys = (args['keys'] as Map?)?.cast<String, Object?>();
        final kept = keptVaults[location];
        final stray = strayFiles
            .where((f) => f.location == location)
            .firstOrNull;
        final file = kept ?? stray;
        if (file == null) {
          throw TomSecretsAdminException(
            'not_found',
            'no file',
            details: {'reason': 'file'},
          );
        }
        if (keys == null && kept == null) {
          throw TomSecretsAdminException(
            'malformed',
            'keys',
            details: {'reason': 'keys'},
          );
        }
        if (keys != null && keys['password'] != file.password) {
          throw TomSecretsAdminException(
            'denied',
            'bad password',
            details: {'reason': 'bad_password'},
          );
        }
        keptVaults.remove(location);
        strayFiles.remove(stray);
        final added = FakeStore(
          name,
          file.password,
          file.stored,
          location: location,
        );
        stores.add(added);
        return {
          'op': 'ok',
          'store': name,
          'location': location,
          'revision': added.revision,
        };
      case 'vault.create':
        _unlocked();
        creations.add(args);
        final name = args['store']! as String;
        final location = args['location']! as String;
        if ([...stores, ...unserved].any((s) => s.name == name)) {
          throw TomSecretsAdminException(
            'malformed',
            'store',
            details: {'reason': 'store'},
          );
        }
        if ([...stores, ...unserved].any((s) => s.location == location)) {
          throw TomSecretsAdminException(
            'malformed',
            'location',
            details: {'reason': 'location'},
          );
        }
        final keys = (args['keys']! as Map).cast<String, Object?>();
        final kf = keys['keyFile'] as String?;
        final keyFile = kf == null ? null : base64.decode(kf);
        final outerKey = keys['outerKey'] as String?;
        final bytes = base64.decode(args['bytes']! as String);
        try {
          await tomSecretsDecodeStored(
            location,
            bytes,
            tomSecretsVaultCredentials(
              password: keys['password'] as String?,
              keyFile: keyFile,
            ),
            outerKey: outerKey,
          );
        } on Object {
          throw TomSecretsAdminException(
            'malformed',
            'bytes',
            details: {'reason': 'bytes'},
          );
        }
        final created = FakeStore(
          name,
          keys['password'] as String?,
          bytes,
          location: location,
          keyFile: keyFile,
          outerKey: outerKey,
        );
        stores.add(created);
        if (args['recipients'] case final String r) {
          recipientsFiles[location] = base64.decode(r);
        }
        // The service lists the new vault in the primary.
        final primary = stores.first;
        final file = await tomSecretsDecodeStored(
          primary.location,
          primary.stored,
          tomSecretsVaultCredentials(
            password: primary.password,
            keyFile: primary.keyFile,
          ),
          outerKey: primary.outerKey,
        );
        final due = args['keysDue'] as String?;
        TomSecretsPrimaryVaults(file).put(
          TomSecretsVaultKeys(
            name: name,
            locator: location,
            password: created.password,
            keyFile: keyFile,
            outerKey: outerKey,
            githubToken: args['githubToken'] as String?,
            expires: due == null ? null : DateTime.parse(due),
            // [D] A tsm: vault's server key; a shared one's own key there.
            serverIdentity: args['serverIdentity'] as String?,
            realmDevice: (args['sharedKey'] as Map?)?['device'] as String?,
            realmKey: (args['sharedKey'] as Map?)?['seeds'] as String?,
          ),
        );
        primary
          ..stored = await tomSecretsEncodeStored(
            primary.location,
            file,
            outerKey: primary.outerKey,
          )
          ..revision = tomSecretsBlobId(primary.stored);
        emit({
          'op': 'store_changed',
          'store': primary.name,
          'revision': primary.revision,
        });
        emit({
          'op': 'store_changed',
          'store': name,
          'revision': created.revision,
        });
        return {
          'op': 'ok',
          'store': name,
          'location': location,
          'revision': created.revision,
        };
      case 'keys.rotate':
        _unlocked();
        pairRotations.add(args);
        if (args['identity'] == true) {
          identityWords =
              'walrus-dahlia-cherry-bronze-ladder-canyon-mint-quill';
          return {
            'op': 'keysRotated',
            'resigned': 0,
            'delivered': const <String>[],
            'pending': const <String>[],
            'identity': {'words': identityWords},
          };
        }
        return {
          'op': 'keysRotated',
          'approverKeyId': 'fedcba98765432100123456789abcdef',
          'resigned': 2,
          'delivered': ['bigbeast'],
          'pending': ['legiondary01'],
        };
      case 'token.set':
        // Locked, only the primary's own repository (protocol.md 6.3).
        if (locked && args['repository'] != refusedPrimaryToken) _unlocked();
        tokenRequests.add(args);
        final reason = refusedTokens[args['token']];
        if (reason != null) {
          throw TomSecretsAdminException(
            'denied',
            'refused',
            details: {'reason': reason},
          );
        }
        if (args['repository'] == refusedPrimaryToken) {
          refusedPrimaryToken = null;
        }
        return {
          'op': 'tokenSet',
          'repository': args['repository'],
          'where': 'keychain',
          'expiresAt': '2027-02-13T09:00:00.000Z',
        };
      case 'pair.identity':
        _unlocked();
        final relay = args['relay'] as String?;
        return {
          'op': 'pairIdentity',
          'device': 'mbp',
          ...?pairIdentity,
          if (relay != null) ...{
            'linkRelay': relay,
            'linkId': 'giver-link-0123456789',
          },
        };
      case 'relay.token.set':
        final relay = args['relay']! as String;
        if (!relay.startsWith('tsm:')) {
          throw TomSecretsAdminException(
            'malformed',
            'not a relay server',
            details: {'reason': 'relay'},
          );
        }
        final token = args['token'] as String?;
        if (token == null || token.isEmpty) {
          relayTokens.remove(relay);
        } else {
          relayTokens[relay] = token;
        }
        return {'op': 'ok'};
      case 'relay.put':
        final refusal = relayPutRefusal;
        if (refusal != null) {
          throw TomSecretsAdminException(
            'unavailable',
            refusal,
            details: {'reason': 'relay', 'relay': args['relay']},
          );
        }
        final name = tomSecretsNewInboxName();
        final members = (args['members']! as List).cast<String>();
        final bytes = base64.decode(args['bytes']! as String);
        relayPuts.add((
          relay: args['relay']! as String,
          members: members,
          name: name,
          bytes: bytes,
        ));
        await onRelayPut?.call(args['relay']! as String, members, name, bytes);
        return {'op': 'relayPut', 'name': name};
      case 'relay.token.list':
        return {
          'op': 'relayTokens',
          'relays': {
            for (final r in (args['relays']! as List).cast<String>())
              r: relayTokens.containsKey(r),
          },
        };
      case 'pair.record':
        _unlocked();
        pairRecords.add(args);
        final record = (args['record'] as Map?)?.cast<String, Object?>();
        pairedDevices
          ..removeWhere((d) => d.device == args['device'])
          ..add(
            TomSecretsDeviceRecord(
              device: args['device']! as String,
              platform: record?['platform'] as String?,
              paired: DateTime.utc(2026, 11, 15),
              pairedBy: 'mbp',
              keyIds: [
                for (final k in (record?['keyIds'] as List? ?? [])) '$k',
              ],
              approverKeyId: args['approver'] == null ? null : 'a1b2c3d4',
              linkKeySince: DateTime.utc(2026, 11, 15),
              serviceKey: record?['serviceKey'] as String?,
              outerKey: record?['slotKey'] as String?,
              serverMode: record?['serverMode'] == true,
              group: record?['group'] as String?,
            ),
          );
        return {'op': 'ok'};
      // [C] Device changes (tsm_d15): with [changeApprovers] the change
      // waits for one of them (resolved by [approveChange]); without, the
      // master password (requestSealed) carries it out.
      case 'device.change':
        _unlocked();
        deviceChanges.add(args);
        if (!pairedDevices.any((d) => d.device == args['device'])) {
          throw TomSecretsAdminException(
            'not_found',
            'no paired device',
            details: {'device': args['device']},
          );
        }
        if (changeApprovers.isEmpty) {
          throw TomSecretsAdminException(
            'denied',
            'the master password does',
            details: {'reason': 'password_needed'},
          );
        }
        final changeId = 'dc-${deviceChanges.length}';
        emit({
          'op': 'device_change',
          'changeId': changeId,
          'action': args['action'],
          'device': args['device'],
          'state': 'pending',
          'approvers': changeApprovers,
        });
        return {
          'op': 'deviceChange',
          'changeId': changeId,
          'state': 'pending',
          'approvers': changeApprovers,
        };
      case 'devicechange.approve':
        _unlocked();
        deviceChangeAnswers.add(args);
        return {'op': 'ok'};
      case 'pair.revoke':
        _unlocked();
        final at = pairedDevices.indexWhere((d) => d.device == args['device']);
        if (at < 0) {
          throw TomSecretsAdminException(
            'not_found',
            'no such device',
            details: {'device': args['device']},
          );
        }
        final d = pairedDevices[at];
        pairedDevices[at] = TomSecretsDeviceRecord(
          device: d.device,
          platform: d.platform,
          paired: d.paired,
          pairedBy: d.pairedBy,
          keyIds: d.keyIds,
          approverKeyId: d.approverKeyId,
          approverKeySince: d.approverKeySince,
          linkKeySince: d.linkKeySince,
          revoked: DateTime.utc(2026, 11, 16),
        );
        return {'op': 'ok'};
      // [D] A client's realms on a tsm server and its policy (6.18).
      case 'serverRealm.list':
        _unlocked();
        return {
          'op': 'ok',
          'realms': [
            for (final r in serverRealms) {'realm': r, 'storage': 'local'},
          ],
          'policy': serverPolicy,
        };
      // [D] Repositories served through a tsm server (protocol.md 6.20).
      case 'serverRealm.adopted':
        _unlocked();
        return {
          'op': 'ok',
          'adopted': [
            for (final a in adopted)
              () {
                final only = a['serverOnly'] == true;
                final mine = only || a['viaServer'] == true;
                final devices = [
                  {
                    'device': 'demo-host',
                    'self': true,
                    'state': mine ? 'server' : 'direct',
                  },
                  for (final MapEntry(key: d, value: state)
                      in adoptDevices.entries)
                    {'device': d, 'state': only ? 'server' : state},
                ];
                return {
                  ...a,
                  'primary': a['repository'] == 'al-the-bear/demo-vaults',
                  'viaServer': mine,
                  'parallelAccess':
                      !only && devices.any((d) => d['state'] != 'server'),
                  'devices': devices,
                }..remove('storage');
              }(),
          ],
          'candidates': adoptCandidates,
        };
      case 'serverRealm.adopt':
        _unlocked();
        final repository =
            args['repository'] as String? ?? 'al-the-bear/demo-vaults';
        if (adopted.any((a) => a['repository'] == repository)) {
          throw TomSecretsAdminException(
            'denied',
            '$repository is adopted already',
            details: {'reason': 'exists'},
          );
        }
        adoptCandidates.remove(repository);
        adopted.add({
          'repository': repository,
          'server': args['server'],
          'client': args['client'],
          'realm': args['realm'],
          'serverOnly': false,
          'viaServer': false,
          'storage': 'github',
        });
        return {'op': 'ok', 'repository': repository, 'realms': const []};
      case 'serverRealm.useServer' || 'serverRealm.serverOnly':
        _unlocked();
        final a = adopted.firstWhere(
          (a) => a['repository'] == (args['repository'] ?? a['repository']),
        );
        final on = args['on'] != false;
        if (op == 'serverRealm.useServer') {
          if (!on && a['serverOnly'] == true) {
            throw TomSecretsAdminException(
              'denied',
              '${a['repository']} is server-only',
              details: {'reason': 'server_only'},
            );
          }
          a['viaServer'] = on;
          return {'op': 'ok', 'repository': a['repository'], 'on': on};
        }
        if (on && a['viaServer'] != true) {
          throw TomSecretsAdminException(
            'denied',
            'use the server for it first',
            details: {'reason': 'use_server_first'},
          );
        }
        a['serverOnly'] = on;
        return {
          'op': 'ok',
          'repository': a['repository'],
          'serverOnly': on,
          'revoke': on
              ? [
                  {'device': 'demo-host', 'githubAuth': 'app'},
                  {
                    'device': 'bomber',
                    'githubAuth': 'token',
                    'githubTokenExpires': '2027-03-01T00:00:00.000Z',
                  },
                  {'device': 'demo-phone'},
                ]
              : const [],
        };
      case 'serverRealm.migrate':
        _unlocked();
        final a = adopted.firstWhere((a) => a['realm'] == args['realm']);
        final to = args['storage']! as String;
        final migration = {
          'realm': a['realm'],
          'from': a['storage'],
          'to': to,
          'vaults': 2,
          'loss': {...migrationLoss, 'storage': a['storage']},
        };
        if (args['dryRun'] != true) a['storage'] = to;
        return {'op': 'ok', 'migration': migration};
      // [D] The tenant key service (protocol.md 6.33).
      case 'serverRealm.keys':
        _unlocked();
        return {'op': 'ok', 'keyService': _tenantKeys(args)};
      // [D] Server groups and enrollment (protocol.md 6.27, 6.28).
      case 'groups.list':
        _unlocked();
        return {
          'op': 'groups',
          'groups': [
            for (final g in serverGroups.values)
              {
                'group': g['group'],
                'members': (g['members']! as Map).values
                    .where((s) => s == 'active')
                    .length,
                'control': g['control'],
                'vaults': g['vaults'],
                'readOnly': true,
                'tokenRepositories': const ['demo/vaults'],
                'policy': ?(g['policy'] as Map?)?['id'],
                'profile': g['profile'] ?? 'production',
                if (g['movedFrom'] case final String from)
                  'move': {'from': from, 'followed': const <String>[]},
                if (g['store'] case final Map store)
                  'store': {
                    'server': store['server'],
                    'client': store['client'],
                    'realm': store['realm'],
                  },
              },
          ],
        };
      case 'group.create':
        _unlocked();
        final group = '${args['group']}';
        if (serverGroups.containsKey(group)) {
          throw TomSecretsAdminException('exists', 'the group exists');
        }
        serverGroups[group] = {
          'group': group,
          'control': args['control'] ?? 'github:demo/vaults',
          'vaults': [...?(args['vaults'] as List?)],
          'members': <String, String>{},
          'store': ?args['store'],
        };
        return {'op': 'ok', 'version': 1};
      case 'group.vaults.set':
        _unlocked();
        serverGroups['${args['group']}']!['vaults'] = [
          ...?(args['vaults'] as List?),
        ];
        return {'op': 'ok', 'version': 2};
      case 'group.members':
        _unlocked();
        final members =
            serverGroups['${args['group']}']!['members']!
                as Map<String, String>;
        return {
          'op': 'groupMembers',
          'group': args['group'],
          'members': [
            for (final MapEntry(:key, :value) in members.entries)
              {
                'device': key,
                'state': value,
                'added': '2026-12-16T11:00:00Z',
                if (memberTokens.containsKey(key))
                  'token': {
                    'repositories': const ['demo/vaults'],
                    'readOnly': true,
                    'expires': '2027-12-16T00:00:00.000Z',
                  },
              },
          ],
        };
      case 'group.member.token.set' when args['clear'] == true:
        _unlocked();
        memberTokens.remove('${args['device']}');
        return {'op': 'ok', 'version': 4};
      // [D] The group's enrollment policy (protocol.md 6.27).
      case 'group.policy.set':
        _unlocked();
        final g = serverGroups['${args['group']}']!;
        final spec = args['policy'] as Map?;
        policySets.add(spec?.cast<String, Object?>());
        final id = spec == null ? null : 'pol-${args['group']}-0a1b2c3d';
        g['policy'] = spec == null ? null : {...spec, 'id': id};
        return {'op': 'ok', 'version': 6, 'policy': ?id};
      case 'group.profile':
        _unlocked();
        if (args['profile'] != 'production') {
          throw TomSecretsAdminException(
            'denied',
            'the master password is needed',
            details: {'reason': 'password_needed'},
          );
        }
        serverGroups['${args['group']}']!['profile'] = 'production';
        return {'op': 'ok', 'profile': 'production', 'version': 7};
      case 'group.control.move':
        _unlocked();
        final g = serverGroups['${args['group']}']!;
        final tokened = [
          for (final d in (g['members']! as Map<String, String>).keys)
            if (memberTokens.containsKey(d)) d,
        ];
        final repository = RegExp(r'^github:([^/]+/[^/]+)')
            .firstMatch('${args['control']}')?[1];
        if (repository != null &&
            repository != 'demo/vaults' &&
            tokened.isNotEmpty) {
          throw TomSecretsAdminException(
            'malformed',
            'the own tokens do not reach $repository',
            details: {
              'reason': 'token',
              'problem': 'token_missing_repository',
              'repositories': [repository],
              'members': tokened,
            },
          );
        }
        groupMoves.add({...args});
        g['movedFrom'] = '${g['control']}/hosts/groups/${args['group']}.tsmx';
        g['control'] = args['control'];
        return {'op': 'ok', 'version': 5};
      case 'group.member.remove':
        _unlocked();
        final members =
            serverGroups['${args['group']}']!['members']!
                as Map<String, String>;
        members['${args['device']}'] = 'removed';
        return {
          'op': 'deviceChange',
          'changeId': 'chg-1',
          'state': 'done',
          'approvers': <String>[],
        };
      case 'group.token.create':
        _unlocked();
        final token =
            'tsmenroll1.${args['group']}.y77tjflv753tzhze.'
            '0iZfiiDtbH8RfWxVojChKxJU9fbyMKoRgS6t55l6lvo';
        enrollTokens.add(token);
        return {
          'op': 'enrollToken',
          'token': token,
          'expires': '2026-12-16T12:00:00Z',
        };
      case 'group.bundle':
        _unlocked();
        final g = serverGroups['${args['group']}']!;
        return {
          'op': 'enrollBundle',
          'bundle': {
            'format': 'tsm-enrollment-bundle',
            'version': 1,
            'group': g['group'],
            'keyFile': '${g['control']}/hosts/groups/${g['group']}.tsmx',
            if (g['store'] case final Map store)
              'store': {
                'server': store['server'],
                'identity': store['serverIdentity'],
                'client': store['client'],
                'realm': store['realm'],
              },
            'approvers': [
              {
                'device': 'mbp',
                'approverKey': {'ed25519': 'AA==', 'mlDsa65': 'AA=='},
                'slotKey': 'AA==',
              },
            ],
          },
        };
      case 'group.enrollments':
        _unlocked();
        return {
          'op': 'groupEnrollments',
          'requests': [...enrollments],
        };
      case 'group.enroll.answer':
        _unlocked();
        final request = '${args['request']}';
        final group = '${args['group']}';
        final waiting = enrollments.where((r) => r['id'] == request);
        final device = waiting.isNotEmpty
            ? '${waiting.first['device']}'
            : request.trimLeft().startsWith('{')
            ? '${(jsonDecode(request) as Map)['device']}'
            : throw TomSecretsAdminException('not_found', 'no such request');
        enrollments.removeWhere((r) => r['id'] == request);
        if (args['decision'] == 'approve') {
          (serverGroups[group]!['members']! as Map<String, String>)[device] =
              'active';
        }
        return {'op': 'ok', 'version': 3};
      case 'pair.list':
        _unlocked();
        return {
          'op': 'pairedDevices',
          'devices': [
            // Without its primary's copy the service holds no records.
            if (primaryHeld)
              for (final d in pairedDevices)
                {...d.toJson(), 'profile': profiles[d.device] ?? 'production'},
          ],
        };
      case 'derive.test':
        // Derived credentials (protocol.md 5.2): the answer the fake's
        // [deriveTest] gives, or a refusal.
        _unlocked();
        final answer = deriveTest;
        if (answer == null) {
          throw TomSecretsAdminException(
            'unavailable',
            'STS refused: AccessDenied',
            details: {'reason': 'derive'},
          );
        }
        return {'op': 'ok', ...answer};
      case 'device.profile':
        _unlocked();
        if (args['profile'] != 'production') {
          throw TomSecretsAdminException(
            'denied',
            'the master password is needed',
            details: {'reason': 'password_needed'},
          );
        }
        profiles['${args['device']}'] = 'production';
        return {'op': 'ok', 'profile': 'production'};
      case 'compact':
        _unlocked();
        compactions.add(args);
        return {
          'op': 'compacted',
          'repository': args['repository'],
          'compacted': true,
          'oldHead': 'a' * 40,
          'newHead': 'b' * 40,
          'kept': 0,
        };
      case 'shutdown':
        shutdowns++;
        locked = true;
        return {'op': 'ok'};
      case 'reload':
        _unlocked();
        reloads++;
        // The refresh fetches the primary it did not hold yet.
        primaryHeld = true;
        if (failReloads case final refusal?) throw refusal;
        // The refresh takes the keys the primary lists for each further
        // vault (another member re-keyed a shared vault: its new keys).
        for (final x in stores.skip(1)) {
          final v = listed[x.name];
          if (v == null) continue;
          Future<bool> opens(String? pw, Uint8List? kf, String? outer) async {
            try {
              await tomSecretsDecodeStored(
                x.location,
                x.stored,
                tomSecretsVaultCredentials(password: pw, keyFile: kf),
                outerKey: outer,
              );
              return true;
            } on Object {
              return false;
            }
          }

          final kf = v.keyFile == null ? null : Uint8List.fromList(v.keyFile!);
          if (await opens(x.password, x.keyFile, x.outerKey) ||
              !await opens(v.password, kf, v.outerKey)) {
            continue;
          }
          x
            ..password = v.password
            ..keyFile = kf
            ..outerKey = v.outerKey;
        }
        // A vault the primary now lists at a place another person's files
        // are (joining a shared vault): served from then on.
        for (final v in listed.values) {
          final at = elsewhere[v.locator];
          if (at == null || stores.any((x) => x.name == v.name)) continue;
          stores.add(
            FakeStore(
              v.name,
              v.password,
              at,
              location: v.locator,
              keyFile: v.keyFile == null
                  ? null
                  : Uint8List.fromList(v.keyFile!),
              outerKey: v.outerKey,
            ),
          );
        }
        return {'op': 'ok'};
      case 'vault.recipients':
        _unlocked();
        final name = args['store'] as String?;
        final location = name == null
            ? args['location']! as String
            : [
                ...stores,
                ...unserved,
              ].where((x) => x.name == name).firstOrNull?.location;
        if (location == null) {
          throw TomSecretsAdminException('not_found', 'no store $name');
        }
        final file = recipientsFiles[location];
        if (file == null) {
          throw TomSecretsAdminException(
            'not_found',
            'no recipients file',
            details: {'reason': 'no_recipients'},
          );
        }
        recipientReads.add(args);
        return {
          'op': 'recipientsData',
          'store': ?name,
          'location': location,
          'revision': tomSecretsBlobId(file),
          'bytes': base64.encode(file),
        };
      case 'vault.recipients.set':
        _unlocked();
        final s = store(args['store']! as String);
        final now = recipientsFiles[s.location];
        if ((now == null ? null : tomSecretsBlobId(now)) !=
            args['baseRevision']) {
          throw TomSecretsAdminException(
            'denied',
            'stale',
            details: {'reason': 'stale_base'},
          );
        }
        final bytes = base64.decode(args['bytes']! as String);
        recipientsFiles[s.location] = bytes;
        return {'op': 'ok', 'revision': tomSecretsBlobId(bytes)};
      case 'relay.revision' ||
          'relay.list' ||
          'relay.read' ||
          'relay.create' ||
          'relay.deleteFolder' ||
          'relay.deleteFile':
        _unlocked();
        final name = args['store']! as String;
        if (!(store(name).location.startsWith('github:'))) {
          throw TomSecretsAdminException(
            'denied',
            'not in a GitHub repository',
            details: {'reason': 'not_github'},
          );
        }
        relayRequests.add('$op $name');
        Map<String, Uint8List> under(String folder) => {
          for (final e in relayFiles.entries)
            if (e.key.startsWith('$folder/'))
              e.key.substring(folder.length + 1): e.value,
        };
        switch (op) {
          case 'relay.revision':
            final files = under(args['folder']! as String);
            final keys = files.keys.toList()..sort();
            return {
              'op': 'relayRevision',
              'revision': files.isEmpty
                  ? null
                  : tomSecretsBlobId(
                      Uint8List.fromList(
                        utf8.encode(
                          [for (final k in keys) '$k ${files[k]!.length}']
                              .join(';'),
                        ),
                      ),
                    ),
            };
          case 'relay.list':
            return {
              'op': 'relayFiles',
              'files': {
                for (final e in under(args['folder']! as String).entries)
                  e.key: tomSecretsBlobId(e.value),
              },
            };
          case 'relay.read':
            final bytes = relayFiles[args['path']! as String];
            return {
              'op': 'relayFile',
              'bytes': bytes == null ? null : base64.encode(bytes),
            };
          case 'relay.create':
            final path = args['path']! as String;
            if (relayFiles.containsKey(path)) {
              throw TomSecretsAdminException(
                'denied',
                'the file is there already',
                details: {'reason': 'exists'},
              );
            }
            relayFiles[path] = base64.decode(args['bytes']! as String);
            return {'op': 'ok'};
          case 'relay.deleteFolder':
            final folder = args['folder']! as String;
            relayFiles.removeWhere((k, _) => k.startsWith('$folder/'));
            return {'op': 'ok'};
          default:
            relayFiles.remove(args['path']! as String);
            return {'op': 'ok'};
        }
      case 'inbox.list':
        _unlocked();
        final name = args['store']! as String;
        store(name);
        return {
          'op': 'inbox',
          'store': name,
          'files': [
            for (final MapEntry(:key, :value) in (inboxes[name] ?? {}).entries)
              {
                'member': key.split('/').first,
                'name': key.split('/').last,
                'revision': tomSecretsBlobId(value),
              },
          ],
        };
      case 'inbox.read':
        _unlocked();
        final name = args['store']! as String;
        final bytes =
            inboxes[name]?['${args['member']}/${args['name']}'] ??
            (throw TomSecretsAdminException(
              'not_found',
              'the package is gone',
              details: {'reason': 'inbox'},
            ));
        return {
          'op': 'inboxFile',
          'store': name,
          'member': args['member'],
          'name': args['name'],
          'revision': tomSecretsBlobId(bytes),
          'bytes': base64.encode(bytes),
        };
      case 'inbox.put':
        _unlocked();
        final name = args['store']! as String;
        store(name);
        final file = tomSecretsNewInboxName();
        for (final m in (args['members']! as List).cast<String>()) {
          (inboxes[name] ??= {})['$m/$file'] = base64.decode(
            args['bytes']! as String,
          );
        }
        return {'op': 'ok', 'name': file};
      case 'inbox.delete':
        _unlocked();
        final name = args['store']! as String;
        for (final f in (args['files']! as List).cast<Map>()) {
          inboxes[name]?.remove('${f['member']}/${f['name']}');
        }
        return {'op': 'ok'};
      case 'settings.get':
        _unlocked();
        return {
          'op': 'deviceSettings',
          'device': device,
          'cliApprovals': cliApprovals,
          'stores': [
            for (final s in stores) s.name,
            for (final s in unserved) s.name,
          ],
          'development': developmentStores,
        };
      // A paired host's settings over its approval link (protocol.md 6.3):
      // [hostSettings] by host; a served store it does not list refused.
      case 'link.settings.get':
        _unlocked();
        final host = args['host']! as String;
        final held = hostSettings[host];
        if (held == null) {
          throw TomSecretsAdminException(
            'unavailable',
            'no link to $host',
            details: {'host': host, 'reason': 'link'},
          );
        }
        return {
          'op': 'deviceSettings',
          'host': host,
          'device': held,
          'cliApprovals': false,
          'stores': hostStores,
        };
      case 'link.settings.set':
        _unlocked();
        final host = args['host']! as String;
        final next = (args['device']! as Map).cast<String, Object?>();
        final served = next['servedStores'];
        if (served is List && served.any((s) => !hostStores.contains(s))) {
          throw TomSecretsAdminException(
            'not_found',
            'the primary vault lists no store '
                '${served.where((s) => !hostStores.contains(s)).join(', ')}',
            details: {'host': host, 'reason': 'store'},
          );
        }
        hostSettings[host] = next;
        return {'op': 'ok', 'nextUnlock': <String>[]};
      case 'settings.set':
        _unlocked();
        if (refuseNextSettings) {
          refuseNextSettings = false;
          throw TomSecretsAdminException('denied', 'the settings were refused');
        }
        final old = device;
        device = (args['device']! as Map).cast<String, Object?>();
        return {
          'op': 'ok',
          'nextUnlock': [
            if ('${old['servedStores']}' != '${device['servedStores']}')
              'servedStores',
            if (old['servePrimary'] != device['servePrimary']) 'servePrimary',
            if (old['defaultEnvironment'] != device['defaultEnvironment'])
              'defaultEnvironment',
          ],
        };
      default:
        return {'op': 'ok'};
    }
  }

  /// The keys a save of [s] is written with (protocol.md 6.4): the keys
  /// held; the primary's [newKeys]; or, for a further vault, the keys the
  /// primary lists for it now (a re-keyed save). Else `malformed`. A saved
  /// primary's vault list is what the further vaults' re-keyed saves take.
  Future<void> _takeKeys(FakeStore s, Uint8List bytes, Map? newKeys) async {
    final primary = s == stores.first;
    if (newKeys != null && !primary) {
      throw TomSecretsAdminException(
        'malformed',
        'keys',
        details: {'reason': 'keys'},
      );
    }
    Future<KdbxFile?> open(String? pw, Uint8List? kf, String? outer) async {
      try {
        return await tomSecretsDecodeStored(
          s.location,
          bytes,
          tomSecretsVaultCredentials(password: pw, keyFile: kf),
          outerKey: outer,
          slots: _slotDirectory,
        );
      } on Object {
        return null;
      }
    }

    Never malformed() => throw TomSecretsAdminException(
      'malformed',
      'the file does not open with the store\'s keys',
      details: {'reason': 'bytes'},
    );
    KdbxFile? file;
    if (newKeys != null) {
      final kf = newKeys['keyFile'] as String?;
      final keyFile = kf == null ? null : base64.decode(kf);
      file = await open(
        newKeys['password'] as String?,
        keyFile,
        tomSecretsJoinOuterKeys([
          newKeys['outerKey'] as String?,
          newKeys['previousOuterKey'] as String?,
        ]),
      );
      if (file == null) malformed();
      s
        ..password = newKeys['password'] as String?
        ..keyFile = keyFile
        ..outerKey = newKeys['outerKey'] as String?
        ..previousOuterKey = newKeys['previousOuterKey'] as String?;
      rekeyedSaves.add(s.name);
    } else {
      file = await open(
        s.password,
        s.keyFile,
        tomSecretsJoinOuterKeys([s.outerKey, s.previousOuterKey]),
      );
      final entry = listed[s.name];
      if (file == null && entry != null) {
        final kf = entry.keyFile == null
            ? null
            : Uint8List.fromList(entry.keyFile!);
        file = await open(entry.password, kf, entry.writtenOuterKeys);
        if (file != null) {
          s
            ..password = entry.password
            ..keyFile = kf
            ..outerKey = entry.outerKey
            ..previousOuterKey = entry.previousOuterKey;
          rekeyedSaves.add(s.name);
        }
      }
      if (file == null) malformed();
    }
    if (primary) {
      listed = {
        for (final v in TomSecretsPrimaryVaults(file).list()) v.name: v,
      };
      // As the service's refresh: a vault whose listed keys changed and
      // still open its file is served with them (a guided rotation's
      // previous repository key added or dropped).
      for (final other in stores) {
        final entry = listed[other.name];
        if (entry == null ||
            (entry.outerKey == other.outerKey &&
                entry.previousOuterKey == other.previousOuterKey)) {
          continue;
        }
        final kf = entry.keyFile == null
            ? null
            : Uint8List.fromList(entry.keyFile!);
        try {
          await tomSecretsDecodeStored(
            other.location,
            other.stored,
            tomSecretsVaultCredentials(password: entry.password, keyFile: kf),
            outerKey: entry.writtenOuterKeys,
          );
          other
            ..outerKey = entry.outerKey
            ..previousOuterKey = entry.previousOuterKey;
        } on Object {
          // Kept until its re-keyed save.
        }
      }
    }
  }

  /// The vaults the saved primary lists, by name (empty until the primary
  /// is saved).
  Map<String, TomSecretsVaultKeys> listed = {};

  /// The stores whose save was re-keyed, in order.
  final List<String> rekeyedSaves = [];

  /// The next save of this store fails as offline (once).
  String? failNextSaveOf;

  /// The next `settings.set` is refused (once).
  bool refuseNextSettings = false;

  /// This connection carries no sealed field (a connection that claimed the
  /// service): the bundle, the PIN and the token are `unsupported`.
  bool sealedUnsupported = false;

  /// The `compact` requests.
  final List<Map<String, Object?>> compactions = [];

  /// The `vault.move` requests.
  final List<Map<String, Object?>> moves = [];

  /// The `vault.create` requests.
  final List<Map<String, Object?>> creations = [];

  /// **[D]** The `vault.relocate` requests, the copies a move left and
  /// those `vault.dropCopy` removed.
  final List<Map<String, Object?>> relocations = [];

  /// Rewrites the primary's entry of [name] with [change], as the service
  /// does, and tells the app the primary changed.
  Future<void> _putPrimaryEntry(
    String name,
    TomSecretsVaultKeys Function(TomSecretsVaultKeys old) change,
  ) async {
    final primary = stores.first;
    final file = await tomSecretsDecodeStored(
      primary.location,
      primary.stored,
      tomSecretsVaultCredentials(
        password: primary.password,
        keyFile: primary.keyFile,
      ),
      outerKey: primary.outerKey,
    );
    final list = TomSecretsPrimaryVaults(file);
    final old = list.byName(name);
    if (old != null) list.put(change(old));
    primary
      ..stored = await tomSecretsEncodeStored(
        primary.location,
        file,
        outerKey: primary.outerKey,
      )
      ..revision = tomSecretsBlobId(primary.stored);
    emit({
      'op': 'store_changed',
      'store': primary.name,
      'revision': primary.revision,
    });
  }

  /// The `vault.mirror` requests, in order.
  final List<Map<String, Object?>> mirrorRequests = [];

  /// The `vault.restoreFromMirror` requests, in order.
  final List<Map<String, Object?>> restoreRequests = [];

  final Set<String> movedCopies = {};
  final List<String> droppedCopies = [];

  /// `vault.remove` requests, in order.
  final List<Map<String, Object?>> removals = [];

  /// Vaults removed with their keys kept, by location.
  final Map<String, FakeStore> keptVaults = {};

  /// Vault files beside the listed vaults that no listed vault is at.
  final List<FakeStore> strayFiles = [];

  /// The locations whose files `vault.remove` deleted.
  final Set<String> deletedFiles = {};

  /// **[C]** The recipients files beside the vaults, by vault locator.
  final Map<String, Uint8List> recipientsFiles = {};

  /// **[C]** The inbox folders beside the shared vaults: by store, the
  /// packages by `<member>/<name>`.
  final Map<String, Map<String, Uint8List>> inboxes = {};

  /// The files below `relay/` of the GitHub repository `relay.*` reaches
  /// (one repository; path → bytes), and the requests that came.
  final Map<String, Uint8List> relayFiles = {};

  /// The `relay.*` requests that came, with their store.
  final List<String> relayRequests = [];

  /// **[C]** The vault files of other people's repositories, by locator: a
  /// vault the primary comes to list there is served at the next reload.
  final Map<String, Uint8List> elsewhere = {};

  /// **[C]** The `vault.recipients` requests.
  final List<Map<String, Object?>> recipientReads = [];

  /// The `keys.rotate` requests.
  final List<Map<String, Object?>> pairRotations = [];

  /// The `token.set` requests.
  final List<Map<String, Object?>> tokenRequests = [];

  /// This device's public keys (`pair.identity`), set by a pairing test.
  Map<String, Object?>? pairIdentity;

  /// The shares put on relay servers (`relay.put`).
  final List<
    ({String relay, List<String> members, String name, Uint8List bytes})
  >
  relayPuts = [];

  /// Called at each `relay.put` (a test's relay takes the items).
  Future<void> Function(
    String relay,
    List<String> members,
    String name,
    Uint8List bytes,
  )?
  onRelayPut;

  /// When set, `relay.put` is refused with this message (the relay's).
  String? relayPutRefusal;

  /// The relay servers' instance tokens kept (`relay.token.set`).
  final Map<String, String> relayTokens = {};

  /// The words of the service's identity key (`statusReport.identity`).
  String identityWords = 'harbor-violet-cedar-lantern-maple-orbit-pebble-quill';

  /// The approval links `status` reports (`statusReport.links`).
  List<Map<String, Object?>> links = [];

  /// **[C]** This fake device's slot key pair (tsm_d15), handed to the app
  /// with `vaultKeys`; null: none.
  TomSecretsSlotKeyPair? selfSlot;

  /// **[C]** The devices a format-2 write carries, as `vaultKeys` names
  /// them.
  List<TomSecretsSlotPublicKey> slotDevices = [];

  /// **[C]** The servers in server mode, each for the vaults it serves (by
  /// vault identity), as `vaultKeys` names them.
  Map<String, List<TomSecretsSlotPublicKey>> slotScoped = {};

  TomSecretsSlotDirectory get _slotDirectory =>
      TomSecretsSlotDirectory(devices: slotDevices, scoped: slotScoped)
        ..selfSecret = selfSlot?.secret;

  /// **[C]** This device's slot public key (base64) and its id, as
  /// `status` reports them; null: none yet.
  String? slotKey;
  String? slotKeyId;

  /// **[C]** The devices that approve a device change; none: the master
  /// password does.
  List<String> changeApprovers = [];

  /// **[C]** The `device.change` requests, and the answers to device
  /// changes another machine asked for (`devicechange.approve`).
  final List<Map<String, Object?>> deviceChanges = [];
  final List<Map<String, Object?>> deviceChangeAnswers = [];

  /// **[C]** Marks [device] revoked (a device change carried out).
  void revokeDevice(String device) {
    final at = pairedDevices.indexWhere((d) => d.device == device);
    if (at < 0) return;
    pairedDevices[at] = pairedDevices[at].copy(
      revoked: DateTime.utc(2026, 11, 16),
      revocation: {'approver': 'mbp', 'by': 'device'},
    );
  }

  /// The device settings of the paired hosts reached over their approval
  /// links (`link.settings.get` / `.set`), by host.
  final Map<String, Map<String, Object?>> hostSettings = {};

  /// The stores the paired hosts' primary lists.
  List<String> hostStores = const ['primary', 'team'];

  /// The `pair.record` requests.
  final List<Map<String, Object?>> pairRecords = [];

  /// The device records (`pair.list`); `pair.record` and `pair.revoke`
  /// change them.
  final List<TomSecretsDeviceRecord> pairedDevices = [];

  /// Whether the service holds its primary's copy: while not (an unlock
  /// still fetching it), `pair.list` answers no records; a `reload` fetches
  /// it.
  bool primaryHeld = true;

  /// The devices' security profiles as `device.profile` set them.
  final Map<String, String> profiles = {};

  /// The vaults each server in server mode is given (`host.keys.set`).
  final Map<String, List<String>> serverVaults = {};

  /// The servers' own tokens set or checked (`host.token.set`).
  final List<({String host, String token, bool check, bool allowWrite})>
  serverTokens = [];

  /// The `host.keys.set` requests, as sent.
  final List<Map<String, Object?>> hostKeysSets = [];

  /// Each server's read-only flag and relays (protocol.md 6.14).
  final Map<String, bool> serverReadOnly = {};
  final Map<String, List<String>> serverRelays = {};

  /// The `host.control.move` requests, as sent.
  final List<Map<String, Object?>> controlMoves = [];

  /// Each server's key file version.
  final Map<String, int> serverKeysVersions = {};

  /// The vaults of the primary's list a server may be given.
  List<String> serverVaultsAvailable = const ['team', 'ops'];

  /// Tokens `token.set` refuses, with the `denied` reason.
  final Map<String, String> refusedTokens = {};

  void _unlocked() {
    if (locked) throw TomSecretsAdminException('locked', 'locked');
  }

  @override
  Future<Map<String, Object?>> requestSealed(
    String op, {
    Map<String, Object?> fields = const {},
    Map<String, List<int>> sealed = const {},
    List<String> open = const [],
  }) async {
    if (sealedUnsupported) {
      throw TomSecretsAdminException(
        'unsupported',
        'a connection that claimed the service cannot send sealed fields',
      );
    }
    requests.add({
      'op': op,
      ...fields,
      for (final k in sealed.keys) k: '(sealed)',
    });
    // [D] A further realm's request goes to its service (protocol.md 6.15).
    if (_realmOf(op, fields) case final realm?) {
      return realm.requestSealed(
        op,
        fields: {...fields}..remove('realm'),
        sealed: sealed,
        open: open,
      );
    }
    // [D] The device's realm requests (protocol.md 6.15).
    switch (op) {
      // [D] A further realm on a tsm server, within the client's policy.
      case 'realm.create' when fields['server'] != null:
        final max = (serverPolicy['maxRealms'] as num?)?.toInt() ?? 0;
        if (serverRealms.length >= max) {
          throw TomSecretsAdminException(
            'denied',
            'at most $max realms',
            details: {'reason': 'policy'},
          );
        }
        final name = fields['name']! as String;
        serverRealms.add(fields['realm']! as String);
        addRealm(
          name,
          FakeService(
            await demoStores(),
            locked: false,
            masterPassword: utf8.decode(sealed['password']!),
          ),
          kind: 'tsm',
        );
        _realmsChanged();
        return {'op': 'ok', 'realm': name, 'uid': 's' * 26};
      case 'realm.create' || 'realm.add':
        final name = fields['name']! as String;
        addRealm(
          name,
          FakeService(
            await demoStores(),
            locked: false,
            masterPassword: utf8.decode(sealed['password']!),
          ),
        );
        _realmsChanged();
        return {'op': 'ok', 'uid': 'r' * 26};
      case 'realm.pair':
        final name = fields['name'] as String? ?? pairGiverRealm;
        addRealm(
          name,
          FakeService(await demoStores(), locked: false),
          kind: pairServerRealm == null ? 'file' : 'tsm',
        );
        _realmsChanged();
        return {
          'op': 'ok',
          'realm': name,
          'giver': 'mbp',
          'vaults': ['primary'],
          'serverRealm': ?pairServerRealm,
        };
      case 'realm.remove' || 'realm.leave':
        final name = fields['realm']! as String;
        if (realms[name]?.masterPassword != utf8.decode(sealed['password']!)) {
          throw TomSecretsAdminException(
            'denied',
            'wrong password',
            details: {'reason': 'bad_password'},
          );
        }
        realms.remove(name);
        realmKinds.remove(name);
        _realmsChanged();
        return {'op': 'ok'};
      case 'invite.server':
        // [D] The server's words, checked against the link (protocol.md
        // 6.19); nothing redeemed.
        return {
          'op': 'ok',
          'server': 'https://tsm.example.org',
          'words': inviteWords,
        };
      case 'invite.redeem':
        if (inviteEnded case final reason?) {
          throw TomSecretsAdminException(
            'denied',
            'the invitation is $reason',
            details: {'reason': reason},
          );
        }
        final code = inviteCode;
        if (code != null && utf8.decode(sealed['code']!) != code) {
          inviteTriesLeft--;
          if (inviteTriesLeft <= 0) inviteEnded = 'burnt';
          throw TomSecretsAdminException(
            'denied',
            'wrong code',
            details: {'reason': 'code', 'left': inviteTriesLeft},
          );
        }
        final name = fields['name']! as String;
        addRealm(
          name,
          FakeService(await demoStores(), locked: false),
          kind: 'tsm',
        );
        _realmsChanged();
        return {
          'op': 'ok',
          'realm': name,
          'client': 'acme',
          'server': 'https://tsm.example.org',
          'words': 'demo words of the server',
        };
    }
    TomSecretsAdminException denied(String reason, [int? left]) =>
        TomSecretsAdminException(
          'denied',
          reason,
          details: {'reason': reason, 'attemptsLeft': ?left},
        );
    switch (op) {
      // A server's own token (protocol.md 6.14): checked, kept unless only
      // checked.
      case 'host.token.set':
        _unlocked();
        final token = utf8.decode(sealed['token']!);
        serverTokens.add((
          host: '${fields['host']}',
          token: token,
          check: fields['check'] == true,
          allowWrite: fields['allowWrite'] == true,
        ));
        return {
          'op': 'ok',
          if (fields['check'] != true) 'version': 9,
          'repositories': fields['repositories'] ?? const ['demo/vaults'],
          'readOnly': true,
          'expires': '2027-12-16T00:00:00.000Z',
        };
      // [D] A group member's own token (protocol.md 6.28).
      case 'group.member.token.set':
        _unlocked();
        final token = utf8.decode(sealed['token']!);
        if (token.contains('elsewhere')) {
          throw TomSecretsAdminException(
            'malformed',
            'the token does not reach demo/vaults',
            details: {
              'reason': 'token',
              'problem': 'token_missing_repository',
              'repositories': ['demo/vaults'],
            },
          );
        }
        memberTokens['${fields['device']}'] = token;
        return {
          'op': 'ok',
          'version': 3,
          'repositories': const ['demo/vaults'],
          'readOnly': true,
          'expires': '2027-12-16T00:00:00.000Z',
        };
      case 'quickUnlock.set':
        _unlocked();
        final pin = utf8.decode(sealed['pin']!);
        if (pin.length < 6) {
          throw TomSecretsAdminException(
            'malformed',
            'a PIN has at least 6 characters',
            details: {'reason': 'pin'},
          );
        }
        quickPin = pin;
        quickPinOn = true;
        quickAttempts = 5;
        return {'op': 'ok'};
      case 'quickUnlock.token':
        _unlocked();
        quickToken = List<int>.generate(32, (i) => i + 1);
        return {'op': 'quickToken', 'token': Uint8List.fromList(quickToken!)};
      case 'device.profile':
        _unlocked();
        if (utf8.decode(sealed['password']!) != masterPassword) {
          throw denied('bad_password');
        }
        profiles['${fields['device']}'] = '${fields['profile']}';
        emit({
          'op': 'security_profile',
          'device': fields['device'],
          'profile': fields['profile'],
        });
        return {'op': 'ok', 'profile': fields['profile']};
      case 'group.profile':
        _unlocked();
        if (utf8.decode(sealed['password']!) != masterPassword) {
          throw denied('bad_password');
        }
        final g = serverGroups['${fields['group']}']!;
        g['profile'] = '${fields['profile']}';
        // A development profile serves development vaults only: the demo
        // vaults leave the group.
        final removed = [...g['vaults']! as List];
        g['vaults'] = <String>[];
        return {
          'op': 'ok',
          'profile': fields['profile'],
          'version': 7,
          if (removed.isNotEmpty) 'removed': removed,
        };
      case 'unlock' when sealed.containsKey('pin'):
        if (quickPin == null) throw denied('no_quick_unlock');
        if (utf8.decode(sealed['pin']!) != quickPin) {
          quickAttempts--;
          if (quickAttempts <= 0) {
            restartQuick();
            throw denied('pin_wiped', 0);
          }
          throw denied('bad_pin', quickAttempts);
        }
        quickAttempts = 5;
        locked = false;
        emit({'op': 'unlocked'});
        return {'op': 'ok'};
      case 'device.compromised':
        _unlocked();
        if (utf8.decode(sealed['password']!) != masterPassword) {
          throw denied('bad_password');
        }
        final device = fields['device']! as String;
        final at = pairedDevices.indexWhere((d) => d.device == device);
        final now = DateTime.utc(2026, 12, 6, 12);
        pairedDevices[at] = pairedDevices[at].copy(
          revoked: now,
          compromised: now,
          revocation: {'approver': 'mbp', 'by': 'masterPassword'},
        );
        final report = TomSecretsCompromiseReport(
          device: device,
          at: now,
          served: [
            TomSecretsServedSecret(
              ref: 'team/Api/Token',
              last: now,
              count: 3,
              programs: const ['/usr/bin/deploy'],
            ),
          ],
          reachable: const ['primary', 'team'],
          auditHeld: true,
          grantsRevoked: 2,
          rotations: fields['rotate'] == true
              ? const ['primary', 'team']
              : const [],
          marked: fields['mark'] == true ? const ['team/Token'] : const [],
        );
        return {
          'op': 'deviceCompromised',
          'report': report.toJson(),
          'markdown': report.toMarkdown(),
        };
      case 'device.change':
        _unlocked();
        if (utf8.decode(sealed['password']!) != masterPassword) {
          throw denied('bad_password');
        }
        final device = fields['device']! as String;
        if (fields['action'] == 'forget') {
          pairedDevices.removeWhere((d) => d.device == device);
        } else if (fields['action'] == 'slot') {
          final at = pairedDevices.indexWhere((d) => d.device == device);
          pairedDevices[at] = pairedDevices[at].copy(
            outerKey: fields['outerKey'],
          );
        } else {
          revokeDevice(device);
        }
        emit({
          'op': 'device_change',
          'changeId': 'dc-password',
          'action': fields['action'],
          'device': device,
          'state': 'done',
          'approver': 'mbp',
          'rewritten': <String>[],
        });
        return {
          'op': 'deviceChange',
          'changeId': 'dc-password',
          'state': 'done',
        };
      case 'unlock' when sealed.containsKey('quick'):
        final token = quickToken;
        if (token == null) throw denied('no_quick_unlock');
        final given = sealed['quick']!;
        if (given.length != token.length ||
            [for (var i = 0; i < token.length; i++) token[i] == given[i]]
                .contains(false)) {
          throw denied('bad_token');
        }
        locked = false;
        emit({'op': 'unlocked'});
        return {'op': 'ok'};
    }
    throw TomSecretsAdminException('unsupported', 'no sealed $op here');
  }

  @override
  Future<void> close() async => closed = true;
}

/// A host whose service is [service], attachable at once; with [setup],
/// a machine that is not set up until that first run wrote its bootstrap.
final class FakeHost implements TomSecretsServiceIdentityHost {
  FakeHost(this.service, {this.running = true, this.setup});

  final FakeService service;
  bool running;
  int starts = 0;

  /// The first run of this machine, or null (set up already).
  final TomSecretsFirstRun? setup;

  bool get _setUp => setup == null || File(setup!.bootstrapPath).existsSync();

  /// What the check of who answers found wrong (protocol.md 6.0), or
  /// null: an attach then answers it, a claim throws it.
  TomSecretsAdminException? untrusted;

  /// Whether only a claim attaches.
  bool claimNeeded = false;

  /// What a claim is refused with (a wrong password), or null.
  TomSecretsAdminException? claimRefused;

  /// The passwords claims were made with.
  final List<String> claims = [];

  /// The words [trustService] was called with.
  final List<String> trusted = [];

  /// How often the pin was forgotten.
  int forgotten = 0;

  /// The device lists handed to [pinDevices].
  final List<List<Object?>> pinnedDevices = [];

  TomSecretsAttach _refusal(TomSecretsAdminException e) =>
      e.kind == 'service_key_changed'
      ? TomSecretsServiceKeyChanged(
          e.message,
          pinned: e.details['pinned'] as String?,
          presented: e.details['presented'] as String?,
        )
      : TomSecretsServiceUntrusted(
          e.details['reason'] as String?,
          e.message,
          words: e.details['words'] as String?,
        );

  /// Pins what answers when it presents [words].
  @override
  Future<TomSecretsAttach> trustService(String words) async {
    trusted.add(words);
    if (untrusted?.details['words'] == words) untrusted = null;
    return attach();
  }

  /// A changed key becomes a key not pinned yet.
  @override
  Future<TomSecretsAttach> forgetServicePin() async {
    forgotten++;
    final was = untrusted;
    if (was != null && was.kind == 'service_key_changed') {
      untrusted = TomSecretsAdminException(
        'service_untrusted',
        'this service is not known here yet',
        details: {'reason': 'unpinned', 'words': was.details['presented']},
      );
    }
    return attach();
  }

  @override
  Future<void> pinDevices(List<Object?> devices) async =>
      pinnedDevices.add(devices);

  @override
  Future<TomSecretsAttach> attach() async => untrusted != null
      ? _refusal(untrusted!)
      : claimNeeded
      ? const TomSecretsClaimNeeded()
      : running
      ? TomSecretsAttached(service)
      : _setUp
      ? const TomSecretsNoService()
      : const TomSecretsNotSetUp();

  @override
  Future<TomSecretsAttach> start() async {
    if (!_setUp) return const TomSecretsNotSetUp();
    starts++;
    running = true;
    return TomSecretsAttached(service);
  }

  /// How often the connection reported the service stopped.
  int stoppedReports = 0;

  @override
  Future<void> serviceStopped() async => stoppedReports++;

  @override
  Future<TomSecretsFirstRun> firstRun() async =>
      setup ?? (throw StateError('set up already'));

  @override
  Future<TomSecretsAttach> claim(String password, {Uint8List? keyFile}) async {
    if (untrusted != null) throw untrusted!;
    if (claimRefused case final refused?) throw refused;
    claims.add(password);
    return TomSecretsAttached(service);
  }
}

/// The demo stores: `primary` with a login, an API token with a key, a
/// note, an overlay of the login and an entry in a group; `team` with a
/// tagged login.
Future<List<FakeStore>> demoStores() async {
  final primary = await demoVault('primary', demoPassword, (f) {
    addEntry(
      f,
      'Db/Main',
      password: 'demo-db-pw',
      fields: {'UserName': 'demo-user', 'URL': 'https://db.example'},
    );
    addEntry(f, '@host:bomber/Db/Main', password: 'demo-bomber-pw');
    addEntry(
      f,
      'Bot',
      password: 'demo-bot-token',
      fields: {'tsm.key': 'telegram.bot_token', 'tsm.type': 'api-token'},
    );
    addEntry(f, 'Recovery codes', fields: {'tsm.type': 'note'});
  });
  final team = await demoVault('team', 'team-demo-pw', (f) {
    addEntry(f, 'Api/Token', password: 'demo-api-token').tags.set('prod;api');
  });
  return [
    FakeStore('primary', demoPassword, primary),
    FakeStore('team', 'team-demo-pw', team),
  ];
}

/// The configuration of the system demo: host, platform, env (default
/// `dev`); the files `primary` (dev), `prod` and `staging` (not served).
const systemConfig = '''
dimensions:
  - name: host
  - name: platform
  - name: env
    default: dev
stores:
  dev:
    - name: primary
      path: /demo/primary.kdbx
  prod:
    - name: prod
      path: /demo/prod.kdbx
  staging:
    - name: staging
      path: /demo/staging.kdbx
''';

/// The demo grants' last use.
final demoLastUsed = DateTime.utc(2026, 11, 14, 9);

/// The system demo: `primary` (kind system, the configuration, grants) with
/// `Api/Stripe` (key `stripe.key`, an overlay for bomber), `Api/Twin` (two
/// overlays for bomber: ambiguous) and `Box` (a conflict on Password and
/// Notes, the older side in its history); `prod` (bound `env:prod`) with
/// `Stripe` (key `stripe.key`). The staging vault (bound `env:staging`) is
/// returned beside them: the primary lists it, this machine does not serve
/// it. Demo data only.
Future<({List<FakeStore> stores, FakeStore staging})> systemStores() async {
  final primary = await demoVault('primary', demoPassword, (f) {
    TomSecretsMetadata(
      store: 'primary',
      kind: TomSecretsVaultKind.system,
      configYaml: systemConfig,
    ).writeTo(f);
    addEntry(
      f,
      'Api/Stripe',
      password: 'demo-stripe-dev',
      fields: {'tsm.key': 'stripe.key', 'tsm.type': 'api-token'},
    );
    addEntry(f, '@host:bomber/Api/Stripe', password: 'demo-stripe-bomber');
    addEntry(f, 'Api/Twin', password: 'demo-twin');
    addEntry(f, '@host:bomber/Api/Twin', password: 'demo-twin-a');
    addEntry(f, '@host:bomber/Api/Twin', password: 'demo-twin-b');
    addEntry(f, 'Box', password: 'pw-older', fields: {'Notes': 'n-older'});
    final grants = TomSecretsGrantsGroup(f);
    grants.write('bomber', TomSecretsSignedKind.grant, {
      'id': 'g-stripe',
      'host': 'bomber',
      'subject': 'exe /usr/bin/demo-app',
      'secret': 'stripe.key',
      'decision': 'allow',
      'created': '2026-11-01T00:00:00Z',
      'lastUsed': demoLastUsed.toIso8601String(),
    });
    grants.write('bomber', TomSecretsSignedKind.grant, {
      'id': 'g-never',
      'host': 'bomber',
      'subject': 'exe /usr/bin/other',
      'secret': 'all',
      'decision': 'never',
      'created': '2026-11-01T00:00:00Z',
    });
    grants.write('ci', TomSecretsSignedKind.grant, {
      'id': 'g-revoked',
      'host': 'ci',
      'subject': 'exe /usr/bin/ci',
      'secret': 'all',
      'decision': 'allow',
      'created': '2026-11-01T00:00:00Z',
    });
    grants.write('ci', TomSecretsSignedKind.revocation, {
      'host': 'ci',
      'grantId': 'g-revoked',
      'revoked': '2026-11-02T00:00:00Z',
    });
  });
  final prod = await demoVault('prod', 'prod-demo-pw', (f) {
    TomSecretsMetadata(
      store: 'prod',
      kind: TomSecretsVaultKind.system,
      binding: const {'env': 'prod'},
    ).writeTo(f);
    addEntry(
      f,
      'Stripe',
      password: 'demo-stripe-prod',
      fields: {'tsm.key': 'stripe.key'},
    );
  });
  final staging = await demoVault('staging', 'staging-demo-pw', (f) {
    TomSecretsMetadata(
      store: 'staging',
      kind: TomSecretsVaultKind.system,
      binding: const {'env': 'staging'},
    ).writeTo(f);
    addEntry(
      f,
      'Stripe',
      password: 'demo-stripe-staging',
      fields: {'tsm.key': 'stripe.key'},
    );
  });
  return (
    stores: [
      FakeStore('primary', demoPassword, await _withConflict(primary)),
      FakeStore('prod', 'prod-demo-pw', prod),
    ],
    staging: FakeStore('staging', 'staging-demo-pw', staging),
  );
}

/// [stored] with `Box` changed (Password, Notes) and a conflict record
/// naming the older version, as a merge leaves it.
Future<Uint8List> _withConflict(Uint8List stored) async {
  final credentials = tomSecretsVaultCredentials(password: demoPassword);
  final edited = await KdbxFormat().read(stored, credentials);
  KdbxEntry box(KdbxFile f) =>
      f.body.rootGroup.getAllEntries().firstWhere((e) => e.label == 'Box');
  box(edited)
    ..setString(KdbxKeyCommon.PASSWORD, ProtectedValue.fromString('pw-newer'))
    ..setString(KdbxKeyCommon.NOTES, PlainValue('n-newer'));
  // Read back, so the record names the history version's stored time.
  final file = await KdbxFormat().read(await edited.save(), credentials);
  final entry = box(file);
  entry.customData[tomSecretsConflictKey] = jsonEncode([
    TomSecretsEntryConflict(
      entryUuid: entry.uuid.uuid,
      fields: const ['field:Notes', 'field:Password'],
      loserModified: entry.history.last.times.lastModificationTime.get()!,
      at: DateTime.utc(2026, 11, 13),
    ).toJson(),
  ]);
  return file.save();
}

/// mDNS on one in-memory network: what is advertised is browsed.
final class FakePairingDiscovery implements TomSecretsPairingDiscovery {
  /// The adverts on the network.
  final List<TomSecretsPairingAdvert> adverts = [];

  /// How often [browse] ran.
  int browsed = 0;

  @override
  Future<TomSecretsPairingAdvertising> advertise(
    TomSecretsPairingAdvert advert,
  ) async {
    adverts.add(advert);
    return _FakeAdvertising(() => adverts.remove(advert));
  }

  @override
  Future<List<TomSecretsPairingAdvert>> browse({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    browsed++;
    return List.of(adverts);
  }
}

final class _FakeAdvertising implements TomSecretsPairingAdvertising {
  _FakeAdvertising(this._stop);

  final void Function() _stop;

  @override
  Future<void> stop() async => _stop();
}
