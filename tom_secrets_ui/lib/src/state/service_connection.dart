// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// `ServiceConnection` of part-app's State: the admin connection to the
/// secrets service, its event stream and what the app knows of the service
/// (locked or not, the stores' states, waiting approvals, keys due).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        TomSecretsUnlockBundle,
        tomSecretsServiceKeyChanged,
        tomSecretsServiceUntrusted,
        tomSecretsRandomBytes;

import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        TomSecretsDevelopmentRelaxation,
        TomSecretsOfflineCache,
        TomSecretsSlotPublicKey;

import '../ports/service_host.dart';
import 'proposals.dart';
import 'text_ref.dart';

/// Where the connection stands.
enum TomSecretsConnectionPhase {
  /// Attaching.
  connecting,

  /// No service runs; the app offers to start it.
  noService,

  /// This machine is not set up; the app opens the First run wizard.
  notSetUp,

  /// Starting the service.
  starting,

  /// The service cannot be started (no bootstrap, no executable).
  cannotStart,

  /// Starting it failed.
  startFailed,

  /// A service runs that only a claim attaches to (DP-16).
  claimNeeded,

  /// What answers on the admin endpoint is not this user's service
  /// (protocol.md 6.0): nothing is sent to it.
  untrusted,

  /// The service presents another identity key than the one pinned
  /// (protocol.md 6.1): nothing is sent to it.
  keyChanged,

  /// Attached and subscribed.
  attached,

  /// The connection dropped: the service stopped or died.
  dropped,
}

/// One store as the service reports it (`statusReport.stores`,
/// `store_state`).
@immutable
final class TomSecretsStoreState {
  /// A store [name] in [state] read from [source].
  const TomSecretsStoreState({
    required this.name,
    required this.state,
    this.source,
    this.fetchedAt,
    this.notPushed = 0,
    this.rewrittenHead,
    this.fetchedBytes,
    this.keyChanged = false,
    this.reason,
    this.rollbackKnown,
    this.rollbackFound,
  });

  /// Read from a `statusReport` store or a `store_state` event.
  factory TomSecretsStoreState.fromWire(Map<String, Object?> m) {
    final fetched = m['fetchedAt'];
    return TomSecretsStoreState(
      name: m['name'] as String? ?? m['store'] as String? ?? '',
      state: m['state'] as String? ?? 'unavailable',
      source: m['source'] as String?,
      fetchedAt: fetched is String ? DateTime.tryParse(fetched) : null,
      notPushed: m['notPushed'] is int ? m['notPushed']! as int : 0,
      rewrittenHead: (m['rewritten'] as Map?)?['head'] as String?,
      fetchedBytes: m['fetchedBytes'] is int ? m['fetchedBytes']! as int : null,
      keyChanged: m['keyChanged'] == true,
      reason: m['reason'] as String?,
      rollbackKnown: (m['rollback'] as Map?)?['known'] as int?,
      rollbackFound: (m['rollback'] as Map?)?['found'] as int?,
    );
  }

  /// In `rolled_back` (protocol.md 6.8): the version this device has seen,
  /// and the older one found.
  final int? rollbackKnown;

  /// The version of the older file found.
  final int? rollbackFound;

  /// Whether its file is older than the version this device has seen:
  /// someone who can write its store put an earlier file back. The copy
  /// held is served read-only until the user answers
  /// ([TomSecretsServiceConnection.resolveRollback]).
  bool get rolledBack => state == 'rolled_back';

  /// Why an `unavailable` store waits for GitHub: `offline` (GitHub cannot
  /// be reached) or `token_expired`, while no copy of it is held (the
  /// offline cache off); null otherwise.
  final String? reason;

  /// **[C]** Whether it is served read-only from a copy under its old key:
  /// another device re-keyed it and its new key is not here yet
  /// (part-key-rotation, the migration period).
  final bool keyChanged;

  /// The store's name.
  final String name;

  /// `current`, `offline`, `token_expired`, `needs_unlock`, `unavailable`
  /// or `rolled_back`.
  final String state;

  /// `github`, `file` or `cache`.
  final String? source;

  /// When it was last fetched.
  final DateTime? fetchedAt;

  /// Its changes not yet written to GitHub.
  final int notPushed;

  /// The head of its branch on GitHub, rewritten without a compaction (a
  /// force push), while the service waits for the user's answer
  /// (`history.resolve`, protocol.md 6.4); null otherwise.
  final String? rewrittenHead;

  /// The size of the file as last fetched, in bytes, when the host reports
  /// it (the mobile app: every unlock fetches it again, on mobile data too).
  final int? fetchedBytes;

  /// Whether it is served from the copy held (GitHub cannot serve it now):
  /// in memory, or the offline cache.
  bool get isOffline =>
      state == 'offline' || state == 'token_expired' || source == 'cache';

  /// Whether it is served from an offline copy older than the stale age
  /// (`TomSecretsOfflineCache.defaultStaleAfter`, 7 days) at [now]: the
  /// app warns that the copy may be out of date (part-key-rotation).
  bool isStaleAt(DateTime now) {
    final at = fetchedAt;
    return isOffline &&
        at != null &&
        now.difference(at) > TomSecretsOfflineCache.defaultStaleAfter;
  }

  /// Why it is offline, for the user (a clause the showing text puts in
  /// its sentence), or null.
  TomSecretsTextRef? get offlineReason => switch (state) {
    _ when keyChanged => tomSecretsRef(
      'serviceConnection.offline.keyChangedMessage',
    ),
    'token_expired' => tomSecretsRef(
      'serviceConnection.offline.tokenExpiredMessage',
    ),
    'offline' => tomSecretsRef('serviceConnection.offline.unreachableMessage'),
    _ =>
      source == 'cache'
          ? tomSecretsRef('serviceConnection.offline.cacheMessage')
          : null,
  };
}

/// The admin connection and the service's state.
class TomSecretsServiceConnection extends ChangeNotifier {
  /// A connection through [host]; [connect] attaches.
  TomSecretsServiceConnection(this.host);

  /// The host that starts and attaches.
  final TomSecretsServiceHost host;

  TomSecretsConnectionPhase _phase = TomSecretsConnectionPhase.connecting;
  TomSecretsAdminChannel? _channel;
  StreamSubscription<Map<String, Object?>>? _subscription;
  final StreamController<Map<String, Object?>> _events =
      StreamController.broadcast();
  bool _locked = true;
  String? _message;
  String? _lockMode;
  final Map<String, TomSecretsStoreState> _stores = {};
  final Map<String, TomSecretsApprovalPrompt> _approvals = {};
  final Map<String, TomSecretsDeviceChangePrompt> _deviceChanges = {};
  final Map<String, Map<String, Object?>> _changeOutcomes = {};
  final Map<String, Map<String, Object?>> _compromised = {};
  final Map<String, Map<String, Object?>> _expiring = {};
  final Map<String, Map<String, Object?>> _splitViews = {};
  final List<TomSecretsProposal> _proposals = [];
  int _nextProposal = 1;
  Map<String, Object?> _report = const {};
  bool _unlockNeeded = false;
  bool _disposed = false;
  List<TomSecretsRealm> _realms = const [];
  String? _realm;
  bool _allRealms = false;

  /// **[D]** The device's realms (protocol.md 6.15, `realm.list` and the
  /// event `realms_changed`), the default realm first; empty before the
  /// first status, or from a service without realms.
  List<TomSecretsRealm> get realms => _realms;

  /// **[D]** Whether the device holds more than one realm: the realm is then
  /// named on every row, prompt and notice.
  bool get hasRealms => _realms.length > 1;

  /// **[D]** The realm the app works in: every request names it unless it
  /// names its own; null for the default realm.
  String? get realm => _realm;

  /// **[D]** The name of the realm the app works in (the default realm's
  /// own name when [realm] is null).
  String get realmName => _realm ?? defaultRealmName;

  /// **[D]** The default realm's name (`default` until the first status).
  String get defaultRealmName =>
      _realms.where((r) => r.isDefault).firstOrNull?.name ?? 'default';

  /// **[D]** The realm [name], or null.
  TomSecretsRealm? realmNamed(String name) =>
      _realms.where((r) => r.name == name).firstOrNull;

  /// **[D]** Whether the realm [name] is locked (true for an unknown one).
  bool realmLocked(String name) => realmNamed(name)?.locked ?? true;

  /// **[D]** Whether the app shows every realm at once (the All realms
  /// view): its lists name the realm on every row.
  bool get allRealms => _allRealms;

  set allRealms(bool value) {
    if (value == _allRealms) return;
    _allRealms = value;
    notifyListeners();
  }

  /// **[D]** Works in the realm [name] from now on (null or the default
  /// realm's name: the default realm); its status is read again, and the
  /// views follow.
  Future<void> selectRealm(String? name) async {
    final next = name == null || name == defaultRealmName ? null : name;
    _allRealms = false;
    if (next == _realm) {
      notifyListeners();
      return;
    }
    _realm = next;
    _stores.clear();
    notifyListeners();
    await refreshStatus();
  }

  /// The realm an event is of: an engine's names it, the default realm's
  /// names none.
  String _realmOfEvent(Map<String, Object?> event) =>
      event['realm'] as String? ?? defaultRealmName;

  /// Takes the realms of a `realm.list` answer or a `realms_changed` event;
  /// a realm worked in that is gone leaves the app in the default realm.
  void _takeRealms(Object? wire) {
    _realms = [
      for (final r in (wire as List? ?? const []))
        if (r is Map) TomSecretsRealm.fromWire(r.cast<String, Object?>()),
    ];
    if (_realm != null && realmNamed(_realm!) == null) {
      _realm = null;
      _stores.clear();
      unawaited(refreshStatus().catchError((Object _) {}));
    }
    if (_realms.length < 2) _allRealms = false;
  }

  /// Sets the lock state of the realm [name] as an event told it.
  void _realmLockedAs(String name, bool locked) {
    _realms = [
      for (final r in _realms) r.name == name ? r.withLocked(locked) : r,
    ];
  }

  /// Where the connection stands.
  TomSecretsConnectionPhase get phase => _phase;

  /// Whether the service is locked (true until it says otherwise).
  bool get locked => _locked;

  /// What the last failure was, for the user, or null.
  String? get message => _message;

  /// The service's lock mode (`a`, `b`, `c`), when known.
  String? get lockMode => _lockMode;

  /// The last `statusReport` (the Status view).
  Map<String, Object?> get report => _report;

  /// Whether a save GitHub cannot take waits in the service's memory
  /// (`statusReport.keepsUnwritten`: the offline cache off, the phone):
  /// an offline vault can then be edited.
  bool get keepsUnwritten => _report['keepsUnwritten'] == true;

  /// The stores, by name, as the service reports them.
  Map<String, TomSecretsStoreState> get stores => Map.unmodifiable(_stores);

  /// The approvals waiting for an answer (their ids), device changes to
  /// approve included.
  int get pendingApprovals => _approvals.length + _deviceChanges.length;

  /// **[C]** The device changes a paired host asks this device to approve
  /// (`devicechange_needed`), in the order they came.
  List<TomSecretsDeviceChangePrompt> get deviceChangePrompts =>
      _deviceChanges.values.toList();

  /// **[C]** The waiting device change [approvalId], or null.
  TomSecretsDeviceChangePrompt? deviceChangePrompt(String approvalId) =>
      _deviceChanges[approvalId];

  /// **[C]** Approves or refuses the device change [approvalId]
  /// (`devicechange.approve`): approved, this device's service signs it and
  /// sends it to the host, which carries it out. Throws
  /// `TomSecretsAdminException` (`not_found` when it ended meanwhile).
  Future<void> answerDeviceChange(
    String approvalId, {
    required bool approve,
  }) async {
    final realm = _deviceChanges[approvalId]?.realm;
    await request('devicechange.approve', {
      'approvalId': approvalId,
      'decision': approve ? 'approve' : 'never',
      // [D] Answered in the realm that asked (protocol.md 6.15).
      if ((realm ?? defaultRealmName) != realmName)
        'realm': realm ?? defaultRealmName,
    });
    _deviceChanges.remove(approvalId);
    notifyListeners();
  }

  /// **[C]** The last state of each device change this device prepared
  /// (`device_change` events: `pending`, `done`, `refused`, `failed`), by
  /// the device it is about.
  Map<String, Map<String, Object?>> get deviceChangeOutcomes =>
      Map.unmodifiable(_changeOutcomes);

  /// **[C]** The compromises declared here that were carried out once their
  /// revocation was approved (`device_compromised` events: `report`,
  /// `markdown`), by the device (protocol.md 6.13).
  Map<String, Map<String, Object?>> get compromiseOutcomes =>
      Map.unmodifiable(_compromised);

  /// The prompts waiting for this app's answer, in the order they came.
  List<TomSecretsApprovalPrompt> get prompts => _approvals.values.toList();

  /// The waiting prompt [approvalId], or null.
  TomSecretsApprovalPrompt? prompt(String approvalId) => _approvals[approvalId];

  /// Answers the prompt [approvalId] (`approve`, protocol.md 7.2): with
  /// [decision] (`once`, `always`, `folder`, `never`) for [secret] (`ref`,
  /// `store`, `all`), below [folder] for `folder`, pinned by [pin]. For an
  /// `always` of a prompt that asked for a client token the app makes the
  /// token (32 random bytes, protocol.md 7.4) and its service signs the
  /// grant. Throws `TomSecretsAdminException` (`not_found` when the prompt
  /// ended meanwhile).
  Future<void> approve(
    String approvalId, {
    required String decision,
    String secret = 'ref',
    String? folder,
    String? pin,
    bool sshHost = false,
    bool withParent = false,
    String? pick,
    bool unit = false,
    String? store,
    bool podImage = true,
    bool podProgram = false,
    bool podSigner = false,
  }) async {
    final waiting = _approvals[approvalId];
    final token = decision == 'always' && (waiting?.wantClientToken ?? false)
        ? base64Of(tomSecretsRandomBytes(32))
        : null;
    await request('approve', {
      // [D] Answered in the realm that asked (protocol.md 6.15).
      if ((waiting?.realm ?? defaultRealmName) != realmName)
        'realm': waiting?.realm ?? defaultRealmName,
      'approvalId': approvalId,
      'decision': decision,
      'secret': secret,
      'folder': ?folder,
      'pin': ?pin,
      'clientToken': ?token,
      if (sshHost) 'sshHost': true,
      if (withParent) 'withParent': true,
      'pick': ?pick,
      if (unit) 'unit': true,
      'store': ?store,
      // A pod's lasting grant: its image digest unless untick, its program
      // when asked (protocol.md 7.3).
      if (!podImage) 'image': false,
      if (podProgram) 'program': true,
      // [D] Any image the pod image's signer signs (protocol.md 6.31).
      if (podSigner) 'imageSigner': true,
    });
    _approvals.remove(approvalId);
    notifyListeners();
  }

  /// The logins proposed while the app ran (the `proposal` event, protocol.md
  /// 5.5), oldest first; held in memory only and forgotten at the lock.
  List<TomSecretsProposal> get proposals => List.unmodifiable(_proposals);

  /// Forgets the proposal [id] (dropped, or saved).
  void dropProposal(int id) {
    _proposals.removeWhere((p) => p.id == id);
    notifyListeners();
  }

  /// The keys due a reminder, by key (`statusReport.expiring`, `key_expiry`).
  Map<String, Map<String, Object?>> get expiringKeys =>
      Map.unmodifiable(_expiring);

  /// **[D]** The open split views of tsm server vaults (protocol.md 6.21):
  /// `status.splitViews`, kept current by the `split_view` events.
  List<Map<String, Object?>> get splitViews =>
      List.unmodifiable(_splitViews.values);

  /// **[D]** The open split view that stops writes to [store] (its vault's,
  /// else its realm's), or null.
  Map<String, Object?>? splitViewOf(String store) =>
      _splitViews.values.where((s) => s['store'] == store).firstOrNull ??
      _splitViews.values
          .where((s) => (s['stores'] as List? ?? const []).contains(store))
          .firstOrNull;

  static String _splitKey(Map<String, Object?> s) =>
      '${s['server']}/${s['client']}/${s['serverRealm']}/${s['vault']}';

  /// **[D]** Ends the split view of [store] (`splitView.resolve`): the head
  /// with the blob [keep] is written over every other, or without it the
  /// copy this device verified last. Throws `TomSecretsAdminException`.
  Future<void> resolveSplitView(String store, {String? keep}) async {
    await request('splitView.resolve', {'store': store, 'keep': ?keep});
    await refreshStatus();
  }

  /// Whether a client waits for an unlock.
  bool get unlockNeeded => _unlockNeeded;

  /// Whether something needs the user: an unlock or approval waiting, a key
  /// due.
  bool get needsAttention =>
      _unlockNeeded ||
      _approvals.isNotEmpty ||
      _expiring.isNotEmpty ||
      _splitViews.isNotEmpty ||
      _stores.values.any((s) => s.rolledBack);

  /// The service's events, after the connection's own handling.
  Stream<Map<String, Object?>> get events => _events.stream;

  /// Attaches to the service.
  Future<void> connect() async {
    _set(TomSecretsConnectionPhase.connecting);
    await _take(await _guard(host.attach));
  }

  /// Ends the connection to the service in use, before another is chosen
  /// (the app's own service ends with it, protocol.md 6.7).
  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;
    final channel = _channel;
    _channel = null;
    _report = const {};
    _stores.clear();
    _approvals.clear();
    _deviceChanges.clear();
    _proposals.clear();
    _setLocked(true, notify: false);
    await channel?.close();
    _set(TomSecretsConnectionPhase.connecting);
  }

  bool _firstRunOpen = false;

  /// Whether the First run wizard is shown: from the moment the machine was
  /// found not set up until the wizard ends ([endFirstRun]), the service
  /// started and attached in between included.
  bool get firstRunOpen => _firstRunOpen;

  /// Ends the First run wizard: the app goes on to the screen of the phase.
  void endFirstRun() {
    _firstRunOpen = false;
    notifyListeners();
  }

  /// Starts the service and attaches.
  Future<void> startService() async {
    _set(TomSecretsConnectionPhase.starting);
    await _take(await _guard(host.start));
  }

  /// Why the endpoint is not trusted (the admin library's
  /// `details.reason`), in the phase
  /// [TomSecretsConnectionPhase.untrusted].
  String? get untrustedReason => _untrustedReason;
  String? _untrustedReason;

  /// With the reason `unpinned`: the words of the identity key the service
  /// presents, which the user compares before [trustService].
  String? get untrustedWords => _untrustedWords;
  String? _untrustedWords;

  /// In the phase [TomSecretsConnectionPhase.keyChanged]: the words of the
  /// key pinned and of the key the service presents.
  ({String? pinned, String? presented}) get changedKey => _changedKey;
  ({String? pinned, String? presented}) _changedKey = (
    pinned: null,
    presented: null,
  );

  /// Whether the host keeps pins the user can set here (the desktop).
  bool get canTrustService => host is TomSecretsServiceIdentityHost;

  /// The user compared [untrustedWords] with what another device shows for
  /// this machine: the service is pinned and attached to.
  Future<void> trustService() async {
    final identity = host;
    final words = _untrustedWords;
    if (identity is! TomSecretsServiceIdentityHost || words == null) return;
    _set(TomSecretsConnectionPhase.connecting);
    await _take(await _guard(() => identity.trustService(words)));
  }

  /// The user set this machine's service up anew: the old pin is
  /// forgotten, and the new key's words are compared
  /// ([TomSecretsConnectionPhase.untrusted], `unpinned`).
  Future<void> forgetServicePin() async {
    final identity = host;
    if (identity is! TomSecretsServiceIdentityHost) return;
    _set(TomSecretsConnectionPhase.connecting);
    await _take(await _guard(identity.forgetServicePin));
  }

  /// The words of the attached service's identity key
  /// (`statusReport.identity`), or null.
  String? get identityWords =>
      (_report['identity'] as Map?)?['words'] as String?;

  /// **[C]** This device's slot public key in base64 (`statusReport.slotKey`,
  /// protocol.md 6.6), what another device sets for it by hand; null until
  /// the service has one.
  String? get deviceKey => _report['slotKey'] as String?;

  /// **[C]** The short id of [deviceKey] (`statusReport.slotKeyId`, 16 hex
  /// digits), or null.
  String? get deviceKeyId => _report['slotKeyId'] as String?;

  /// Gives the service a new identity key (`keys.rotate {identity}`): the
  /// old key signs the new one, so this app and `tsm` follow at their next
  /// connection. Answers the new words.
  Future<String?> rotateIdentityKey() async {
    final answer = await request('keys.rotate', {
      'approver': false,
      'link': false,
      'identity': true,
    });
    await refreshStatus();
    return (answer['identity'] as Map?)?['words'] as String?;
  }

  /// A refusal of the admin library as what attaching came to, or null.
  static TomSecretsAttach? _refusal(TomSecretsAdminException e) =>
      switch (e.kind) {
        tomSecretsServiceUntrusted => TomSecretsServiceUntrusted(
          e.details['reason'] as String?,
          e.message,
          words: e.details['words'] as String?,
        ),
        tomSecretsServiceKeyChanged => TomSecretsServiceKeyChanged(
          e.message,
          pinned: e.details['pinned'] as String?,
          presented: e.details['presented'] as String?,
        ),
        _ => null,
      };

  /// Claims the running service with the master [password] (and
  /// [keyFile]). Throws `TomSecretsAdminException` for a wrong password.
  /// An endpoint that is not this user's service gets nothing: the phase
  /// becomes [TomSecretsConnectionPhase.untrusted].
  Future<void> claim(String password, {Uint8List? keyFile}) async {
    try {
      await _take(await host.claim(password, keyFile: keyFile));
    } on TomSecretsAdminException catch (e) {
      final refusal = _refusal(e);
      if (refusal == null) rethrow;
      await _take(refusal);
    }
  }

  /// Unlocks with the master [password] (and [keyFile]); [repositoryKey]
  /// is the emergency sheet's repository key (or recovery key) where this
  /// device lost it. Throws `TomSecretsAdminException` (`denied`, reason
  /// `bad_password`, or `needs_key` naming the key missing).
  Future<void> unlock(
    String password, {
    Uint8List? keyFile,
    String? repositoryKey,
  }) async {
    await request('unlock', {
      'password': password,
      if (keyFile != null) 'keyFile': base64Of(keyFile),
      'outerKey': ?repositoryKey,
    });
    _locked = false;
    _unlockNeeded = false;
    notifyListeners();
    await refreshStatus();
  }

  /// Unlocks [vault] (the primary) with the OS unlock's key [bundle]
  /// (protocol.md 6.4). Throws `TomSecretsAdminException` (`denied`, reason
  /// `bad_password` when the vault was re-keyed, `bad_bundle`).
  Future<void> unlockWithBundle(
    String vault,
    TomSecretsUnlockBundle bundle,
  ) async {
    final channel = _channel;
    if (channel == null || _phase != TomSecretsConnectionPhase.attached) {
      throw TomSecretsAdminException(
        'not_running',
        'not attached to the service',
      );
    }
    await channel.unlockWithBundle(vault, bundle, realm: _realm);
    _locked = false;
    _unlockNeeded = false;
    notifyListeners();
    await refreshStatus();
  }

  /// The service's start (`statusReport.service.start`, milliseconds since
  /// the epoch), or null before the first status.
  int? get serviceStart {
    final start = (_report['service'] as Map?)?['start'];
    return start is int ? start : null;
  }

  /// Opens [store], a file with a password of its own (BP-8).
  Future<void> unlockStore(
    String store,
    String password, {
    Uint8List? keyFile,
  }) async {
    await request('unlockStore', {
      'store': store,
      'password': password,
      if (keyFile != null) 'keyFile': base64Of(keyFile),
    });
    await refreshStatus();
  }

  /// Locks the service: every secret leaves its memory. With [completely]
  /// the quick unlock ends too (protocol.md 6.4): only the master password
  /// unlocks then.
  Future<void> lock({bool completely = false}) async {
    await request('lock', {if (completely) 'completely': true});
    _setLocked(true);
  }

  TomSecretsPinStep? _pinStep;

  /// The PIN step the gate shows after an unlock with the master password,
  /// before the vaults ("Your PIN, to unlock with it again", or a new PIN
  /// when the user chose "Use a PIN next time"), or null.
  TomSecretsPinStep? get pinStep => _pinStep;

  /// Shows [step] after the unlock (null: none).
  void askPin(TomSecretsPinStep? step) {
    if (_pinStep == step) return;
    _pinStep = step;
    notifyListeners();
  }

  /// The quick unlock as the service reports it (protocol.md 6.4).
  TomSecretsQuickUnlockState get quickUnlock =>
      TomSecretsQuickUnlockState.fromWire(_report['quickUnlock']);

  /// Sends [op] with [sealed] secrets over the attached connection
  /// ([TomSecretsAdminChannel.requestSealed]).
  Future<Map<String, Object?>> requestSealed(
    String op, {
    Map<String, Object?> fields = const {},
    Map<String, List<int>> sealed = const {},
    List<String> open = const [],
  }) {
    final channel = _channel;
    if (channel == null || _phase != TomSecretsConnectionPhase.attached) {
      return Future.error(
        TomSecretsAdminException('not_running', 'not attached to the service'),
      );
    }
    final inRealm = _realm;
    return channel.requestSealed(
      op,
      // [D] In the realm worked in, as [request].
      fields: inRealm == null || fields.containsKey('realm')
          ? fields
          : {...fields, 'realm': inRealm},
      sealed: sealed,
      open: open,
    );
  }

  /// Unlocks with the quick-unlock [pin] (`unlock {pin}`). Throws
  /// `TomSecretsAdminException` (`denied`: `bad_pin` with `attemptsLeft`,
  /// `pin_wiped`, `quick_expired`, `no_quick_unlock`, `rekeyed`).
  Future<void> unlockWithPin(String pin) async {
    await requestSealed('unlock', sealed: {'pin': utf8.encode(pin)});
    _locked = false;
    _unlockNeeded = false;
    notifyListeners();
    await refreshStatus();
  }

  /// Unlocks with the biometric's [token] (`unlock {quick}`).
  Future<void> unlockWithQuickToken(List<int> token) async {
    await requestSealed('unlock', sealed: {'quick': token});
    _locked = false;
    _unlockNeeded = false;
    notifyListeners();
    await refreshStatus();
  }

  /// Sets (or changes) the quick-unlock [pin] (`quickUnlock.set`).
  Future<void> setQuickPin(String pin) async {
    await requestSealed('quickUnlock.set', sealed: {'pin': utf8.encode(pin)});
    await refreshStatus();
  }

  /// Removes the PIN; the switch goes off.
  Future<void> removeQuickPin() async {
    await request('quickUnlock.remove', {'pin': true});
    await refreshStatus();
  }

  /// A new token for the biometric (`quickUnlock.token`; the caller wipes
  /// it).
  Future<Uint8List> newQuickToken() async {
    final answer = await requestSealed('quickUnlock.token', open: ['token']);
    await refreshStatus();
    return answer['token']! as Uint8List;
  }

  /// Forgets the biometric's token in the service.
  Future<void> removeQuickToken() async {
    await request('quickUnlock.remove', {'token': true});
    await refreshStatus();
  }

  /// Stops the service (locks first); a separate command from quitting the
  /// app (BP-14).
  Future<void> stopService() async {
    await request('shutdown');
    await host.serviceStopped();
  }

  /// Fetches every store now.
  Future<void> reload() => request('reload');

  /// Answers the rewritten branch of [store] (`history.resolve`): with
  /// [takeRemote] the file on GitHub is taken as it is and the refused
  /// change dropped, otherwise this copy is merged over it and committed on
  /// top. Answers how many conflict records the merge wrote. Throws
  /// `TomSecretsAdminException`.
  Future<int> resolveRewritten(String store, {required bool takeRemote}) async {
    final answer = await request('history.resolve', {
      'store': store,
      'take': takeRemote ? 'remote' : 'merge',
    });
    await refreshStatus();
    return answer['conflicts'] is int ? answer['conflicts']! as int : 0;
  }

  /// Answers a rolled-back [store] (`history.resolve`, protocol.md 6.8):
  /// [keepLocal] writes the copy this machine holds back over the older
  /// file; otherwise the older file is taken and its version becomes the
  /// one known. Throws `TomSecretsAdminException` (`denied`, reason
  /// `rolled_back`, when this machine holds no newer copy to keep).
  Future<void> resolveRollback(String store, {required bool keepLocal}) async {
    await request('history.resolve', {
      'store': store,
      'take': keepLocal ? 'merge' : 'remote',
    });
    await refreshStatus();
  }

  /// Reads `status` again.
  Future<void> refreshStatus() async {
    final report = await request('status');
    _report = report;
    // [D] The device's realms (protocol.md 6.15): the default realm's
    // status lists them; a further realm's does not, so they are asked.
    if (report['realms'] case final List realms) {
      _takeRealms(realms);
    } else {
      try {
        _takeRealms((await request('realm.list'))['realms']);
      } on TomSecretsAdminException {
        // A service without realms: the app works in its one realm.
      }
    }
    _locked = report['locked'] == true;
    _lockMode = report['lockMode'] as String?;
    _stores
      ..clear()
      ..addEntries([
        for (final s in (report['stores'] as List? ?? const []).cast<Map>())
          MapEntry(
            s['name'] as String,
            TomSecretsStoreState.fromWire(s.cast<String, Object?>()),
          ),
      ]);
    _expiring
      ..clear()
      ..addEntries([
        for (final k in (report['expiring'] as List? ?? const []).cast<Map>())
          MapEntry(k['key'] as String, k.cast<String, Object?>()),
      ]);
    _splitViews
      ..clear()
      ..addEntries([
        for (final s in (report['splitViews'] as List? ?? const []).cast<Map>())
          MapEntry(_splitKey(s.cast()), s.cast<String, Object?>()),
      ]);
    notifyListeners();
    if (_locked) {
      _devicesPinned = false;
    } else {
      unawaited(_pinDevices());
    }
  }

  bool _devicesPinned = false;

  /// Once per unlock: the keys of the other devices' services, which the
  /// primary's device records name, are pinned for their hosts.
  Future<void> _pinDevices() async {
    final identity = host;
    if (_devicesPinned || identity is! TomSecretsServiceIdentityHost) return;
    _devicesPinned = true;
    try {
      final devices = (await request('pair.list'))['devices'];
      if (devices is List) await identity.pinDevices(devices);
    } on Object {
      // A convenience: the next unlock tries again.
      _devicesPinned = false;
    }
  }

  /// Sends [op] over the attached connection. Throws
  /// `TomSecretsAdminException`, kind `not_running` while not attached.
  Future<Map<String, Object?>> request(
    String op, [
    Map<String, Object?> args = const {},
    void Function(int sent, int total)? onProgress,
  ]) {
    final channel = _channel;
    if (channel == null || _phase != TomSecretsConnectionPhase.attached) {
      return Future.error(
        TomSecretsAdminException('not_running', 'not attached to the service'),
      );
    }
    // [D] The realm worked in, unless the request names its own (protocol.md
    // 6.15); the device-wide requests are answered by the default realm's
    // service whatever realm they name.
    final inRealm = _realm;
    return channel.request(
      op,
      inRealm == null || args.containsKey('realm')
          ? args
          : {...args, 'realm': inRealm},
      onProgress,
    );
  }

  Future<TomSecretsAttach> _guard(Future<TomSecretsAttach> Function() f) async {
    try {
      return await f();
    } on TomSecretsAdminException catch (e) {
      return e.kind == 'not_running'
          ? const TomSecretsNoService()
          : _refusal(e) ?? TomSecretsServiceStartFailed(e.message);
    }
  }

  Future<void> _take(TomSecretsAttach result) async {
    switch (result) {
      case TomSecretsAttached(:final channel):
        await _attach(channel);
      case TomSecretsNoService():
        _set(TomSecretsConnectionPhase.noService);
      case TomSecretsNotSetUp():
        _firstRunOpen = true;
        _set(TomSecretsConnectionPhase.notSetUp);
      case TomSecretsClaimNeeded():
        _set(TomSecretsConnectionPhase.claimNeeded);
      case TomSecretsServiceUntrusted(
        :final reason,
        :final message,
        :final words,
      ):
        _message = message;
        _untrustedReason = reason;
        _untrustedWords = words;
        _set(TomSecretsConnectionPhase.untrusted);
      case TomSecretsServiceKeyChanged(
        :final message,
        :final pinned,
        :final presented,
      ):
        _message = message;
        _changedKey = (pinned: pinned, presented: presented);
        _set(TomSecretsConnectionPhase.keyChanged);
      case TomSecretsCannotStart(:final message):
        _message = message;
        _set(TomSecretsConnectionPhase.cannotStart);
      case TomSecretsServiceStartFailed(:final message):
        _message = message;
        _set(TomSecretsConnectionPhase.startFailed);
    }
  }

  Future<void> _attach(TomSecretsAdminChannel channel) async {
    await _subscription?.cancel();
    // The app's own service answers attaching again with its one channel,
    // whose end would end the service.
    if (!identical(_channel, channel)) await _channel?.close();
    _channel = channel;
    _message = null;
    _devicesPinned = false;
    _phase = TomSecretsConnectionPhase.attached;
    _subscription = channel.events.listen(
      _onEvent,
      onDone: _onDropped,
      onError: (Object _) {},
    );
    try {
      await channel.request('subscribe');
      await refreshStatus();
    } on TomSecretsAdminException catch (e) {
      _message = e.message;
    }
    notifyListeners();
  }

  void _onEvent(Map<String, Object?> event) {
    final ofRealm = _realmOfEvent(event);
    final here = ofRealm == realmName;
    switch (event['op']) {
      case 'locked':
        _realmLockedAs(ofRealm, true);
        // [D] A lock locks every realm: the default realm's tells it.
        if (ofRealm == defaultRealmName) {
          _realms = [for (final r in _realms) r.withLocked(true)];
        }
        if (here || ofRealm == defaultRealmName) {
          _setLocked(true);
        } else {
          notifyListeners();
        }
      case 'unlocked':
        _realmLockedAs(ofRealm, false);
        if (here) {
          _setLocked(false);
          unawaited(refreshStatus().catchError((Object _) {}));
        } else {
          notifyListeners();
        }
      case 'realms_changed':
        _takeRealms(event['realms']);
        notifyListeners();
      case 'unlock_needed':
        _unlockNeeded = true;
        notifyListeners();
      case 'approval_needed':
        final prompt = TomSecretsApprovalPrompt.fromEvent(event);
        if (prompt != null) _approvals[prompt.approvalId] = prompt;
        notifyListeners();
      case 'approval_closed':
        _approvals.remove(event['approvalId']);
        notifyListeners();
      case 'devicechange_needed':
        final prompt = TomSecretsDeviceChangePrompt.fromEvent(event);
        if (prompt != null) _deviceChanges[prompt.approvalId] = prompt;
        notifyListeners();
      case 'devicechange_closed':
        _deviceChanges.remove(event['approvalId']);
        notifyListeners();
      case 'device_change':
        final device = event['device'];
        if (device is String) _changeOutcomes[device] = event;
        notifyListeners();
      case 'device_compromised':
        final device = event['device'];
        if (device is String) _compromised[device] = event;
        notifyListeners();
      case 'store_state':
        // [D] The stores shown are the realm's worked in.
        if (!here) break;
        final state = TomSecretsStoreState.fromWire(event);
        _stores[state.name] = state;
        notifyListeners();
      case 'split_view':
        final key = _splitKey(event);
        if (event['resolved'] == true) {
          _splitViews.remove(key);
          // Resolving a vault's split view ends its realm's too.
          _splitViews.removeWhere(
            (_, s) =>
                s['vault'] == '*' &&
                s['server'] == event['server'] &&
                s['client'] == event['client'] &&
                s['serverRealm'] == event['serverRealm'],
          );
        } else {
          _splitViews[key] = {...event}..remove('op');
        }
        notifyListeners();
      case 'key_expiry':
        final key = event['key'];
        if (key is String) _expiring[key] = event;
        notifyListeners();
      case 'proposal':
        final proposal = TomSecretsProposal.fromEvent(event, _nextProposal++);
        if (proposal != null) {
          // A login proposed again (the same page and user, or the same
          // file) replaces the earlier one: the newest password is the one
          // that worked.
          _proposals
            ..removeWhere((p) => p.replaces == proposal.replaces)
            ..add(proposal);
        }
        notifyListeners();
    }
    if (!_events.isClosed) _events.add(event);
  }

  void _onDropped() {
    if (_disposed) return;
    _channel = null;
    _approvals.clear();
    _deviceChanges.clear();
    _proposals.clear();
    _setLocked(true, notify: false);
    _set(TomSecretsConnectionPhase.dropped);
  }

  void _setLocked(bool locked, {bool notify = true}) {
    _locked = locked;
    if (locked) {
      _unlockNeeded = false;
      // A proposal holds a password: it does not outlive the unlock.
      _proposals.clear();
    }
    if (notify) notifyListeners();
  }

  void _set(TomSecretsConnectionPhase phase) {
    _phase = phase;
    notifyListeners();
  }

  /// [bytes] as base64.
  static String base64Of(Uint8List bytes) => _base64.encode(bytes);

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    unawaited(_channel?.close());
    unawaited(_events.close());
    super.dispose();
  }
}

const _base64 = Base64Codec();

/// What an ssh-agent prompt is about (`approval_needed.ssh`, protocol.md
/// 7.6).
final class TomSecretsSshPromptInfo {
  const TomSecretsSshPromptInfo._({
    required this.keyFingerprint,
    required this.keyType,
    required this.title,
    required this.hostKeyFingerprint,
    required this.hostNames,
    required this.forwarded,
    required this.purpose,
    required this.namespace,
  });

  /// The `ssh` member [json], or null when there is none.
  static TomSecretsSshPromptInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    return TomSecretsSshPromptInfo._(
      keyFingerprint: json['key'] as String? ?? '',
      keyType: json['keyType'] as String? ?? '',
      title: json['title'] as String?,
      hostKeyFingerprint: json['host'] as String?,
      hostNames: (json['hostNames'] as List? ?? const []).cast<String>(),
      forwarded: json['forwarded'] == true,
      purpose: json['purpose'] as String? ?? 'other',
      namespace: json['namespace'] as String?,
    );
  }

  /// The key's fingerprint (`SHA256:…`).
  final String keyFingerprint;

  /// The key's type (`ssh-ed25519`, …).
  final String keyType;

  /// The key entry's title.
  final String? title;

  /// The destination's host key fingerprint, or null when the connection
  /// is not bound to one.
  final String? hostKeyFingerprint;

  /// The destination's names in `known_hosts`.
  final List<String> hostNames;

  /// Whether the request came over a forwarded agent connection.
  final bool forwarded;

  /// `userauth`, `sshsig` or `other`.
  final String purpose;

  /// An `SSHSIG` signature's namespace (`git`, `file`, …).
  final String? namespace;
}

/// A request waiting for an approval (`approval_needed`, protocol.md 6.5,
/// 7.2): who asks, on which host, for which secrets.
@immutable
final class TomSecretsApprovalPrompt {
  const TomSecretsApprovalPrompt._({
    this.realm,
    required this.approvalId,
    required this.host,
    required this.identity,
    required this.refs,
    required this.resolved,
    required this.approvalCode,
    required this.wantClientToken,
    required this.remote,
    required this.ssh,
    required this.confirmOnly,
    required this.helper,
    required this.pick,
    required this.url,
    required this.browser,
    required this.passkey,
    required this.passkeyCreate,
    this.generate,
    this.development = const {},
    this.profile = 'production',
    this.signer,
    this.podSigner,
    this.purpose,
    this.fingerprint,
  });

  /// The prompt of [event], or null when it names no approval.
  static TomSecretsApprovalPrompt? fromEvent(Map<String, Object?> event) {
    final id = event['approvalId'];
    if (id is! String) return null;
    return TomSecretsApprovalPrompt._(
      realm: event['realm'] as String?,
      approvalId: id,
      host: event['host'] as String? ?? '',
      identity: (event['identity'] as Map? ?? const {}).cast<String, Object?>(),
      refs: (event['refs'] as List? ?? const []).cast<String>(),
      resolved: [
        for (final r in (event['resolved'] as List? ?? const []).cast<Map>())
          (
            store: r['store'] as String? ?? '',
            path: r['path'] as String? ?? '',
            kind: r['kind'] as String? ?? '',
          ),
      ],
      approvalCode: event['approvalCode'] as String?,
      wantClientToken: event['wantClientToken'] == true,
      remote: event['hostHint'] == 'remote',
      ssh: TomSecretsSshPromptInfo.fromJson(event['ssh']),
      confirmOnly: event['confirmOnly'] == true,
      helper: event['helper'] == true,
      pick: event['pick'] is List
          ? [
              for (final p in (event['pick'] as List).cast<Map>())
                (
                  entryId: p['entryId'] as String? ?? '',
                  title: p['title'] as String? ?? '',
                  userName: p['userName'] as String? ?? '',
                  matchedUrl: p['matchedUrl'] as String? ?? '',
                ),
            ]
          : null,
      url: event['url'] as String?,
      browser: event['browser'] == true,
      passkey: event['passkey'] == true,
      passkeyCreate: switch (event['passkeyCreate']) {
        final Map c => (
          rpId: c['rpId'] as String? ?? '',
          userName: c['userName'] as String? ?? '',
          url: c['url'] as String? ?? '',
          vaults: [
            for (final v in (c['vaults'] as List?) ?? const [])
              if (v is String) v,
          ],
          home: c['home'] as String?,
        ),
        _ => null,
      },
      generate: switch (event['generate']) {
        final Map g => (
          ref: g['ref'] as String? ?? '',
          store: g['store'] as String? ?? '',
          path: g['path'] as String? ?? '',
          kind: g['kind'] as String? ?? '',
          purpose: g['purpose'] as String? ?? '',
          replace: g['replace'] == true,
          dimensions: {
            for (final MapEntry(:key, :value)
                in ((g['dimensions'] as Map?) ?? const {}).entries)
              if (key is String && value is String) key: value,
          },
        ),
        _ => null,
      },
      development: {
        for (final id in (event['development'] as List? ?? const []))
          if (id is String) ?TomSecretsDevelopmentRelaxation.of(id),
      },
      profile: event['profile'] as String? ?? 'production',
      podSigner: event['podSigner'] as String?,
      fingerprint: switch (event['fingerprint']) {
        {'context': final String context} && final Map f => (
          context: context,
          compare: f['compare'] == true,
        ),
        _ => null,
      },
      purpose: switch (event['purpose']) {
        final String p when p.trim().isNotEmpty => p,
        _ => null,
      },
      signer: switch (event['signer']) {
        final Map s
            when s['kind'] is String &&
                s['value'] is String &&
                s['label'] is String =>
          s.cast<String, Object?>(),
        _ => null,
      },
    );
  }

  /// The security profile of the device that asks (protocol.md 6.12):
  /// `production`, `dev-server` or `dev-workstation`.
  final String profile;

  /// **[D]** The further realm the prompt is of (protocol.md 6.15), or null
  /// for the default realm's: answered in it.
  final String? realm;

  /// The approval's id.
  final String approvalId;

  /// Whether the request waits on another machine and reaches this app
  /// over the approval link: its id is qualified `<host>/<id>` (a host's
  /// own ids contain no `/`, protocol.md 7.2).
  bool get linked => approvalId.contains('/');

  /// The host the request waits on.
  final String host;

  /// Who asks, as that host's service measured it (protocol.md 7.1).
  final Map<String, Object?> identity;

  /// The references asked for, canonical.
  final List<String> refs;

  /// The entries they resolve to.
  final List<({String store, String path, String kind})> resolved;

  /// The approval code the host shows, or null.
  final String? approvalCode;

  /// Whether the client asked for a client token (protocol.md 7.4).
  final bool wantClientToken;

  /// Whether the client connected from another machine (`hostHint`).
  final bool remote;

  /// For an ssh-agent signature: the key, the destination and the purpose
  /// (protocol.md 7.6); null for a value request.
  final TomSecretsSshPromptInfo? ssh;

  /// A confirmation of one use a grant allows (an ssh-agent signature, or a
  /// value of a grant that confirms each use): answered once or never,
  /// nothing written.
  final bool confirmOnly;

  /// Whether a developer tool's helper asks (`git-credential-tsm`, `tsm
  /// aws-credentials`, ...): its lasting grant names the tool and who
  /// started it (`exe-from-chain`).
  final bool helper;

  /// A helper's pick prompt (git asks one credential, protocol.md 5.5): the
  /// logins of the host to pick from; null for any other prompt.
  final List<
    ({String entryId, String title, String userName, String matchedUrl})
  >?
  pick;

  /// The page or host a pick or browser prompt's logins match.
  final String? url;

  /// A browser prompt (protocol.md 5.5, DP-44): the browser extension asks
  /// for the logins of the page [url] ([resolved]); a lasting answer holds
  /// for the browser that started its host ([parentExe]).
  final bool browser;

  /// **[C]** A browser prompt of passkeys (protocol.md 5.8): [resolved] are
  /// the entries of the page's passkeys.
  final bool passkey;

  /// **[C]** A new passkey for `userName` at `rpId` that the page `url`
  /// creates (protocol.md 5.8): answered once (saved) or never, nothing
  /// written as a grant; null for any other prompt. `vaults` are the vaults
  /// that may take it, `home` the one holding the site, if any; without it,
  /// among several vaults, the answer names the vault
  /// ([TomSecretsServiceConnection.approve]'s `store`).
  final ({
    String rpId,
    String userName,
    String url,
    List<String> vaults,
    String? home,
  })?
  passkeyCreate;

  /// **[D]** An entry a program has the service generate (protocol.md
  /// 5.10): where it goes, what kind of value, why, whether it replaces the
  /// entry's value; answered once (made) or never, nothing written as a
  /// grant; null for any other prompt.
  final ({
    String ref,
    String store,
    String path,
    String kind,
    String purpose,
    bool replace,
    Map<String, String> dimensions,
  })?
  generate;

  /// **[C]** Whether this prompt's answer `once` names the vault: a new
  /// passkey whose site no vault holds, with more than one vault to choose.
  bool get passkeyNeedsVault {
    final create = passkeyCreate;
    return create != null && create.home == null && create.vaults.length > 1;
  }

  /// The checks relaxed because every secret asked is in a development
  /// vault relaxing them (protocol.md 7.1); empty for any other request.
  final Set<TomSecretsDevelopmentRelaxation> development;

  /// The site of [url] (its host), or the address as written.
  String get site {
    final host = Uri.tryParse(url ?? '')?.host ?? '';
    return host.isEmpty ? url ?? '' : host;
  }

  /// The client's executable.
  String get exe => identity['exe'] as String? ?? '';

  /// **[C]** Whether the client is the Windows passkey plugin
  /// (`tsm-passkey-plugin`, part-os-integration, DP-120): Windows' own
  /// passkey dialog asks through it, in any browser or app.
  bool get windowsPasskeyPlugin {
    final name = exe.split(RegExp(r'[/\\]')).last.toLowerCase();
    return name == 'tsm-passkey-plugin.exe' || name == 'tsm-passkey-plugin';
  }

  /// Its script, for an interpreted client, or null.
  String? get script => identity['script'] as String?;

  /// Its interpreter, for an interpreted client, or null.
  String? get interpreter => identity['interpreter'] as String?;

  /// Its working directory, or null.
  String? get cwd => identity['cwd'] as String?;

  /// Its arguments.
  List<String> get args =>
      (identity['args'] as List? ?? const []).map((a) => '$a').toList();

  /// Its parent process's executable, or null.
  String? get parentExe => (identity['parent'] as Map?)?['exe'] as String?;

  /// The systemd system unit it runs in (Linux, protocol.md 7.1), or null;
  /// a lasting answer may hold only inside it (`unit`, protocol.md 7.3).
  String? get unit => identity['unit'] as String?;

  /// **[D]** The program's signer, when it is validly signed (protocol.md
  /// 7.3): `{kind, value, label}`; a lasting answer with `pin` `signer`
  /// holds for any build it signs.
  final Map<String, Object?>? signer;

  /// **[D]** For a client in a pod: the verified Sigstore signer of its image
  /// (`<identity>|<issuer>`), or null.
  final String? podSigner;

  /// **[D]** Why the program says it reads (protocol.md 5.2), or null: shown
  /// with the request, never a reason to answer it.
  final String? purpose;

  /// **[D]** A fingerprint request (protocol.md 5.12): its context and
  /// whether it compares a copy; it answers no value. Null for a value
  /// request.
  final ({String context, bool compare})? fingerprint;

  /// **[D]** The pod it runs in, as a node service's kubelet names it
  /// (`{cluster, namespace, serviceAccount, pod, container, image,
  /// imageDigest}`, protocol.md 6.29), or null.
  Map<String, Object?>? get pod =>
      (identity['pod'] as Map?)?.cast<String, Object?>();

  /// **[D]** The Docker container it runs in, as a Docker host's Engine
  /// names it (`{host, project, service, containerId, name, image,
  /// imageDigest}`, protocol.md 6.34), or null.
  Map<String, Object?>? get container =>
      (identity['container'] as Map?)?.cast<String, Object?>();

  /// **[D]** The pod or Docker container it runs in: its paths are its
  /// container's, and a lasting grant names the pod's service account or
  /// the container's Compose service, its image pinned unless untick.
  Map<String, Object?>? get workload => pod ?? container;

  /// Who started [parentExe] (a helper's tool: the terminal that ran git),
  /// or null; a helper's lasting grant names it too (tsm_vuln6).
  String? get launcherExe =>
      ((identity['parent'] as Map?)?['parent'] as Map?)?['exe'] as String?;

  /// The browser extension a browser prompt comes from (`<family>:<id>`,
  /// protocol.md 5.5), or null.
  String? get browserExtension => identity['browserExtension'] as String?;

  /// The script the parent runs (an interpreter running a file), or null.
  String? get parentScript =>
      (identity['parent'] as Map?)?['script'] as String?;

  /// Whether the client is the service's own `tsm`, which hands the values
  /// on: a lasting grant names who receives them (protocol.md 7.3).
  bool get productTsm => identity['tsm'] == true;

  /// The program `tsm run` starts with the values (its real path), or null.
  String? get command => identity['command'] as String?;

  /// **[D]** The environment profile `tsm env` runs [command] with
  /// (protocol.md 5.9): its reference and dimensions as the service checked
  /// them, or null. Its variables are the references asked for.
  ({String ref, Map<String, String> dims})? get envProfile =>
      switch (identity['profile']) {
        {'ref': final String ref} && final Map p => (
          ref: ref,
          dims: {
            for (final MapEntry(:key, :value)
                in ((p['dims'] as Map?) ?? const {}).entries)
              '$key': '$value',
          },
        ),
        _ => null,
      };

  /// Who asks, in one line: the script with its interpreter, or the
  /// executable (paths, shown as they are), or an unknown program.
  TomSecretsTextRef get who => script != null
      ? tomSecretsLiteral('${interpreter ?? exe} $script')
      : exe.isEmpty
      ? tomSecretsRef('serviceConnection.approval.unknownProgramMessage')
      : tomSecretsLiteral(exe);

  /// The folder a `folder` decision suggests: the script's, else the
  /// executable's.
  String get suggestedFolder {
    final path = script ?? exe;
    final cut = path.lastIndexOf(RegExp(r'[/\\]'));
    return cut > 0 ? path.substring(0, cut) : (cwd ?? path);
  }
}

/// The quick unlock as `status` reports it (protocol.md 6.4): never a key
/// or a PIN.
@immutable
final class TomSecretsQuickUnlockState {
  /// A state.
  const TomSecretsQuickUnlockState({
    this.pinOn = false,
    this.pinArmed = false,
    this.tokenArmed = false,
    this.attemptsLeft = 5,
    this.until,
  });

  /// From `statusReport.quickUnlock` (none: everything off).
  factory TomSecretsQuickUnlockState.fromWire(Object? wire) {
    if (wire is! Map) return const TomSecretsQuickUnlockState();
    return TomSecretsQuickUnlockState(
      pinOn: wire['pin'] == true,
      pinArmed: wire['pinArmed'] == true,
      tokenArmed: wire['token'] == true,
      attemptsLeft: wire['attemptsLeft'] is int
          ? wire['attemptsLeft']! as int
          : 5,
      until: wire['until'] is String
          ? DateTime.tryParse(wire['until']! as String)
          : null,
    );
  }

  /// Whether quick unlock with a PIN is on (the device settings' switch).
  final bool pinOn;

  /// Whether a PIN unlocks now (keys sealed under it in the service).
  final bool pinArmed;

  /// Whether the biometric's token unlocks now.
  final bool tokenArmed;

  /// The wrong PINs still allowed.
  final int attemptsLeft;

  /// When the quick unlock ends (7 days after the last master-password
  /// unlock), or null.
  final DateTime? until;

  /// The PIN is on but needs to be typed once more since the last restart
  /// or "Lock completely" ("Your PIN, to unlock with it again").
  bool get pinToRearm => pinOn && !pinArmed;
}

/// What the PIN step after an unlock asks for.
enum TomSecretsPinStep {
  /// A new PIN ("Use a PIN next time").
  choose,

  /// The PIN again after a restart or "Lock completely": no PIN is kept
  /// anywhere, so the service needs it once to seal the keys under it.
  rearm,
}

/// **[C]** A device change a paired host asks this device to approve
/// (`devicechange_needed`): what it does, to which device, and
/// which machine asks.
@immutable
final class TomSecretsDeviceChangePrompt {
  /// A prompt.
  const TomSecretsDeviceChangePrompt({
    required this.approvalId,
    required this.host,
    required this.action,
    required this.device,
    required this.preparedBy,
    this.outerKey,
    this.realm,
  });

  /// The prompt of [event], or null when it cannot be read.
  static TomSecretsDeviceChangePrompt? fromEvent(Map<String, Object?> event) {
    final id = event['approvalId'];
    final host = event['host'];
    final change = event['change'];
    if (id is! String || host is! String || change is! Map) return null;
    final action = change['action'];
    final device = change['device'];
    if (action is! String || device is! String) return null;
    return TomSecretsDeviceChangePrompt(
      approvalId: id,
      host: host,
      action: action,
      device: device,
      preparedBy: change['preparedBy'] as String? ?? host,
      outerKey: change['outerKey'] as String?,
      realm: event['realm'] as String?,
    );
  }

  /// The prompt's id (the host qualifies it).
  final String approvalId;

  /// The machine that asks.
  final String host;

  /// `revoke`, `slot` or `forget`.
  final String action;

  /// The device it changes.
  final String device;

  /// The device it was prepared on.
  final String preparedBy;

  /// **[D]** The further realm the change is of (protocol.md 6.15), or null
  /// for the default realm's: answered in it.
  final String? realm;

  /// The device key a `slot` change sets (its slot public key, base64), or
  /// null.
  final String? outerKey;

  /// The id of the device key a `slot` change sets, as the device's Status
  /// (Device key) and `tsm status` show it; null for another change or a
  /// key that cannot be read.
  String? get deviceKeyId => tomSecretsDeviceKeyIdOf(outerKey);
}

/// **[C]** The id of the device key [base64] (a slot public key), as a
/// device's Status (Device key) and `tsm status` show it: 16 hex digits.
/// Null for null or a key that cannot be read.
String? tomSecretsDeviceKeyIdOf(String? base64) {
  if (base64 == null) return null;
  try {
    return TomSecretsSlotPublicKey.fromBase64(base64).keyIdHex;
  } on Object {
    return null;
  }
}

/// **[D]** One realm of the device (protocol.md 6.15, `realm.list`): a
/// primary with its local name.
@immutable
final class TomSecretsRealm {
  /// A realm.
  const TomSecretsRealm({
    required this.name,
    required this.kind,
    required this.locator,
    required this.isDefault,
    required this.locked,
    this.uid,
    this.serverMode = false,
  });

  /// The realm of a `realm.list` entry.
  factory TomSecretsRealm.fromWire(Map<String, Object?> m) => TomSecretsRealm(
    name: m['name'] as String? ?? '',
    kind: m['kind'] as String? ?? 'file',
    locator: m['locator'] as String? ?? '',
    isDefault: m['default'] == true,
    locked: m['locked'] != false,
    uid: m['uid'] as String?,
    serverMode: m['serverMode'] == true,
  );

  /// Its local name.
  final String name;

  /// Its uid, or null for a legacy realm.
  final String? uid;

  /// Where its primary lives: `file`, `github` or `tsm`.
  final String kind;

  /// Its primary's locator (a server's key file in server mode).
  final String locator;

  /// Whether it is the device's default realm.
  final bool isDefault;

  /// Whether it is locked.
  final bool locked;

  /// Whether it is in server mode (a key file, no primary).
  final bool serverMode;

  /// The same realm, [locked] as given.
  TomSecretsRealm withLocked(bool locked) => TomSecretsRealm(
    name: name,
    kind: kind,
    locator: locator,
    isDefault: isDefault,
    locked: locked,
    uid: uid,
    serverMode: serverMode,
  );

  /// The realm's colour index (0..7), the same for its name on every
  /// device: its avatar in the switcher, its chip on every row.
  int get colourIndex {
    var h = 0;
    for (final c in name.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h % 8;
  }
}
