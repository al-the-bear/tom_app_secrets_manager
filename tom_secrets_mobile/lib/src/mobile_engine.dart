// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mobile app's engine in place of the secrets service (part-mobile: "no
/// secrets service, so the app is its own writer"): the admin requests the
/// screens send, answered in the app's own process over the service's vault
/// set and GitHub opener without an offline cache, so every vault is fetched
/// from GitHub into memory at the unlock and nothing of it is written to the
/// device.
///
/// Answered: `subscribe`, `status`, `unlock` (the master password and the key
/// file; the key files and repository keys pairing delivered come from the
/// keychain), the OS unlock's bundle (the composite key), `unlockStore`,
/// `lock`, `vaultKeys`, `vaultFile`, `save` (written to GitHub at once,
/// merged with a branch another device moved; a system vault refused,
/// BP-40), `reload`, `settings.get` / `settings.set` (the app's refresh
/// interval). Everything a phone does not do (approvals, grants, pairing as
/// the giving side, imports, the ssh-agent) answers `unsupported`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart'
    show TomSecretStore, TomSecretStoreException;
import 'package:tom_core_storage/tom_core_storage.dart'
    show
        TomKeyRequiredException,
        TomTokenRejectedException,
        TomUnreachableException;
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart';

import 'mobile_documents.dart';
import 'mobile_kdf_guard.dart';
import 'mobile_scope.dart';

import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        TomSecretsAdminChannel,
        TomSecretsPasskeyVaultNeeded,
        TomSecretsPreferences,
        TomSecretsTextRef,
        tomSecretsPasskeyTarget,
        tomSecretsRef,
        tomSecretsText;

/// The device preference keys of the mobile app.
abstract final class TomSecretsMobileKeys {
  /// The primary vault's locator, set by the setup (pairing).
  static const primary = 'mobile.primary';

  /// This device's name (`host` dimension, commit messages).
  static const device = 'mobile.device';

  /// The refresh interval, minutes (default 15, at least 5; DP-55).
  static const refreshMinutes = 'mobile.refreshMinutes';

  /// The lock timeout in the background, seconds (default 30; 0 locks at
  /// once).
  static const lockSeconds = 'mobile.lockSeconds';

  /// The clipboard timeout, seconds (default 30).
  static const clipboardSeconds = 'mobile.clipboardSeconds';

  /// `off` when the user turned the biometric unlock off (default on).
  static const biometric = 'mobile.biometric';

  /// `on` while quick unlock with a PIN is on: the only thing kept about the
  /// PIN (the keys it seals live in the engine's memory only).
  static const quickUnlockPin = 'mobile.quickUnlockPin';

  /// The GitHub tokens' expiries the pairing delivered, JSON
  /// (`owner/repository` → ISO 8601).
  static const tokenExpires = 'mobile.tokenExpires';

  /// The highest version this phone has seen of each vault, JSON (locator
  /// → version, protocol.md 6.8): no older file is taken as current.
  static const vaultVersions = 'mobile.vaultVersions';

  /// **[D]** What this phone knows of the tsm server realms' head logs,
  /// JSON (protocol.md 6.21): the tree heads verified, the heads seen, the
  /// split views found. No secret.
  static const headBook = 'mobile.headBook';

  /// **[D]** The addresses the tsm servers of this realm are reached at
  /// instead of their public URLs (a VPN, protocol.md 6.22 R2), JSON
  /// (`{origin: address}`), named when an invitation was redeemed with one.
  static const serverReach = 'mobile.serverReach';
}

/// The mobile app's settings (device preferences, never synced).
final class TomSecretsMobileSettings {
  /// The settings of [preferences].
  TomSecretsMobileSettings(this.preferences);

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  /// The default refresh interval (DP-55).
  static const defaultRefreshMinutes = 15;

  /// The shortest refresh interval: three vaults every 5 minutes on three
  /// devices stay far below GitHub's shared rate limit (part-mobile).
  static const minRefreshMinutes = 5;

  int _int(String key, int fallback) =>
      int.tryParse(preferences.read(key) ?? '') ?? fallback;

  /// Minutes between refreshes while the app is open and unlocked.
  int get refreshMinutes {
    final v = _int(TomSecretsMobileKeys.refreshMinutes, defaultRefreshMinutes);
    return v < minRefreshMinutes ? minRefreshMinutes : v;
  }

  /// Seconds in the background before the app locks (0: at once).
  int get lockSeconds => _int(TomSecretsMobileKeys.lockSeconds, 30);

  /// Seconds a copied value stays on the clipboard.
  int get clipboardSeconds => _int(TomSecretsMobileKeys.clipboardSeconds, 30);

  /// Whether an unlock with the master password keeps the primary's
  /// composite key (never the password) under the biometric check (Face ID,
  /// Touch ID, the fingerprint), so the next unlocks need no password
  /// (part-mobile; default on).
  bool get biometric =>
      preferences.read(TomSecretsMobileKeys.biometric) != 'off';

  /// Turns the biometric unlock on or off.
  Future<void> setBiometric(bool on) =>
      preferences.write(TomSecretsMobileKeys.biometric, on ? null : 'off');

  /// Whether quick unlock with a PIN is on.
  bool get quickUnlockPin =>
      preferences.read(TomSecretsMobileKeys.quickUnlockPin) == 'on';

  /// Turns the PIN's switch on or off.
  Future<void> setQuickUnlockPin(bool on) =>
      preferences.write(TomSecretsMobileKeys.quickUnlockPin, on ? 'on' : null);

  /// The days before a GitHub token's expiry its reminders start (as the
  /// desktop's `keyExpiryWarningDays`).
  static const int tokenWarningDays = 14;

  /// The GitHub tokens' expiries the pairing delivered.
  Map<String, DateTime> get pairedTokenExpiries {
    try {
      final json = jsonDecode(
        preferences.read(TomSecretsMobileKeys.tokenExpires) ?? '{}',
      );
      return {
        for (final MapEntry(:key, :value) in (json as Map).entries)
          if (DateTime.tryParse('$value') case final at?) '$key': at.toUtc(),
      };
    } on Object {
      return const {};
    }
  }

  /// Records [expiries] (`owner/repository` → expiry).
  Future<void> setPairedTokenExpiries(Map<String, DateTime> expiries) =>
      preferences.write(
        TomSecretsMobileKeys.tokenExpires,
        jsonEncode({
          for (final MapEntry(:key, :value) in expiries.entries)
            key: value.toUtc().toIso8601String(),
        }),
      );

  /// Sets [key] to [value].
  Future<void> set(String key, int value) => preferences.write(key, '$value');
}

/// The admin channel of the mobile app, answered in-process.
final class TomSecretsMobileEngine implements TomSecretsAdminChannel {
  /// The engine of the primary at [primaryLocator] for [device] on
  /// [platform] (`ios`, `android`), the keys and tokens in [keychain], its
  /// settings in [preferences]; GitHub at [githubBaseUrl] through
  /// [httpClient] (tests).
  TomSecretsMobileEngine({
    required this.primaryLocator,
    required this.device,
    required this.platform,
    required this.keychain,
    required TomSecretsPreferences preferences,
    http.Client? httpClient,
    String githubBaseUrl = 'https://api.github.com',
    DateTime Function()? clock,
    TomSecretsDocuments? documents,
    this.kdfMemoryLimit = defaultKdfMemoryLimit,
    this.unlockRetryEvery = const Duration(seconds: 15),
    this.unlockRetryFor = const Duration(minutes: 10),
    TomSecretsPinKdf quickUnlockKdf = const TomSecretsPinKdf(),
  }) : settings = TomSecretsMobileSettings(preferences),
       quickUnlock = TomSecretsQuickUnlock(
         kdf: quickUnlockKdf,
         now: clock ?? DateTime.now,
       ),
       documentRegistry = TomSecretsDocumentRegistry(preferences),
       _clock = clock ?? DateTime.now {
    _github = TomSecretsGitHubOpener(
      device: device,
      tokens: _token,
      // No offline cache: a phone keeps no copy of a vault (part-mobile).
      cacheDirectory: null,
      baseUrl: githubBaseUrl,
      httpClient: httpClient,
      clock: _clock,
      slots: _slots,
    );
    this.documents = documents;
    _vaults =
        TomSecretsVaultSet(
            opener: TomSecretsKdfGuardedOpener(
              TomSecretsLocatorOpener(
                // Without documents no locator is this phone's: every `file:`
                // vault is another device's.
                file: TomSecretsDocumentOpener(
                  documents: documents ?? const TomSecretsNoDocuments(),
                  registry: documentRegistry,
                  clock: _clock,
                ),
                github: _github,
                // **[D]** A vault on a tsm server opens like a github: one,
                // in memory only, with the realm key the primary keeps for
                // it. A phone keeps no approver key: a further realm is made
                // on a server only with a client-admin key it holds
                // (`clientAdmins`), never a vault of a listed realm.
                tsm: _tsm = TomSecretsTsmOpener(
                  access: _tsmAccess,
                  admin: _noTsmAdmin,
                  clientAdmins: _tsmClientAdmins,
                  reachFor: _tsmReach,
                  slots: _slots,
                  clock: _clock,
                  // **[D]** Split-view protection (protocol.md 6.21): the
                  // book in the preferences; a phone has no approval link,
                  // so its heads meet the others' in the server's log.
                  book: TomSecretsHeadBook.fromJson(
                    _jsonOrNull(
                      preferences.read(TomSecretsMobileKeys.headBook),
                    ),
                  ),
                  saveBook: (book) => preferences.write(
                    TomSecretsMobileKeys.headBook,
                    jsonEncode(book.toJson()),
                  ),
                  onSplitView: (split) =>
                      _emit({'op': 'split_view', ..._splitViewJson(split)}),
                ),
                // **[D]** A repository adopted by a tsm server and made
                // server-only is reached through the server (protocol.md
                // 6.20): the phone's own token for it is revoked.
                route: _route,
              ),
              limit: kdfMemoryLimit,
            ),
            clock: _clock,
            slots: _slots,
          )
          ..onPrimaryKeysChanged = _primaryKeysChanged
          // The phone keeps nothing on the disk: a save GitHub cannot take
          // waits in memory (part-mobile, Saving).
          ..keepUnwrittenSaves = true;
    // The versions this phone has seen (protocol.md 6.8), kept in its
    // preferences.
    _vaults.knownVersions.merge(
      TomSecretsKnownVersions.parse(
        preferences.read(TomSecretsMobileKeys.vaultVersions),
      ),
    );
    Future<void> keep() => preferences.write(
      TomSecretsMobileKeys.vaultVersions,
      jsonEncode(_vaults.knownVersions.toJson()),
    );
    _vaults
      ..onVersionsSeen = ((_) => unawaited(keep()))
      ..onVersionAccepted = ((_, _) => keep());
  }

  /// **[C]** This phone's slot secret and the devices a format-2 write
  /// carries, shared by the vault set and the GitHub opener: the
  /// secret from the keychain (kept at pairing), the devices from the
  /// primary's device records.
  final TomSecretsSlotDirectory _slots = TomSecretsSlotDirectory();

  /// The memory a vault's key derivation may take when the device's is not
  /// known: 256 MiB.
  static const int defaultKdfMemoryLimit = 256 << 20;

  /// The most memory a vault's Argon2 may take on this device (bytes); a
  /// vault asking more is refused at the unlock, not opened.
  final int kdfMemoryLimit;

  /// How often an unlock refused for no network is tried again by itself.
  final Duration unlockRetryEvery;

  /// How long it is tried again.
  final Duration unlockRetryFor;

  /// The phone's documents (`file:` vaults), or null.
  late final TomSecretsDocuments? documents;

  /// Which document each of this phone's `file:` vaults is.
  final TomSecretsDocumentRegistry documentRegistry;

  late final TomSecretsGitHubOpener _github;
  Timer? _retry;
  final Map<String, int> _sizes = {};

  /// The primary vault's locator.
  final String primaryLocator;

  /// This device's name.
  final String device;

  /// `ios` or `android`.
  final String platform;

  /// The keychain: key files, repository keys, GitHub tokens.
  final TomSecretStore keychain;

  /// The app's settings.
  final TomSecretsMobileSettings settings;

  final DateTime Function() _clock;
  late final TomSecretsVaultSet _vaults;

  /// **[D]** The `tsm:` opener.
  late final TomSecretsTsmOpener _tsm;

  static Object? _jsonOrNull(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  /// **[D]** The `tsm:` locator a store's [locator] is read through (its
  /// own, or the server's for a routed repository), or null.
  String? _tsmLocatorOf(String locator) {
    final routed = _route(locator);
    if (routed != null) return routed;
    try {
      return TomSecretsVaultLocator.parse(locator) is TomSecretsTsmLocator
          ? locator
          : null;
    } on TomSecretsLocatorException {
      return null;
    }
  }

  /// **[D]** [split] as the `split_view` event and `status` name it.
  Map<String, Object?> _splitViewJson(TomSecretsSplitView split) {
    final stores = <String, String>{};
    for (final s in _vaults.status) {
      final tsm = s.locator == null ? null : _tsmLocatorOf(s.locator!);
      if (tsm == null) continue;
      final parsed = TomSecretsTsmLocator.parse(tsm);
      if (parsed.client == split.client && parsed.realm == split.serverRealm) {
        stores[parsed.path] = s.name;
      }
    }
    return split.toWire(
      stores: stores,
      held: (store) =>
          _vaults.status.where((s) => s.name == store).firstOrNull?.revision,
    );
  }

  final StreamController<Map<String, Object?>> _events =
      StreamController.broadcast();

  /// The engine's start, in place of the service's (the OS unlock keeps it
  /// with a session item).
  final int start = DateTime.now().millisecondsSinceEpoch;

  bool _closed = false;
  Future<void> _queue = Future<void>.value();

  /// [status] as the screens see it: a store with a save waiting in the
  /// vault set's memory (`keepUnwrittenSaves`) counts it in `notPushed`.
  Map<String, Object?> _stateOf(TomSecretsStoreStatus status) => {
    ...status.toJson(),
    'fetchedBytes': ?_sizes[status.name],
  };

  /// The size of every vault as held now: what the last fetch brought
  /// (part-mobile, Fetch: every unlock fetches them again, on mobile data
  /// too).
  Future<void> _recordSizes() async {
    _sizes.clear();
    for (final s in _vaults.status) {
      try {
        _sizes[s.name] = (await _vaults.vaultFile(s.name)).stored.length;
      } on Object {
        // Not open: no size.
      }
    }
  }

  /// Whether the vaults are closed.
  bool get isLocked => !_vaults.isUnlocked;

  /// The quick unlock (protocol.md 6.4): the primary's keys sealed in this
  /// process's memory under the PIN. The phone's biometric keeps the
  /// primary's composite key, surviving the app's end (part-mobile, the
  /// user's choice), with a warning on its switch.
  final TomSecretsQuickUnlock quickUnlock;

  /// After an unlock with the master password (or the kept one): the quick
  /// unlock's age limit counts from now.
  void _notePasswordUnlock() {
    final encoded = _vaults.encodedPrimaryKeys();
    if (encoded == null) return;
    quickUnlock.passwordUnlocked(encoded);
    encoded.fillRange(0, encoded.length, 0);
  }

  /// The open stores the Android Autofill service answers from (DP-175),
  /// or null while locked.
  Iterable<TomSecretsStore>? get autofillStores =>
      isLocked ? null : _vaults.resolver?.stores;

  /// A login the Android Autofill service saw submitted (`onSaveRequest`):
  /// raised as the `proposal` event, as the desktop's service passes the
  /// browser's and git's (protocol.md 5.5); the Proposals screen saves it
  /// into a personal or shared vault once the user confirms (BP-28).
  void propose({
    required String url,
    required String userName,
    required String password,
    String? title,
  }) => _emit({
    'op': 'proposal',
    'url': url,
    'title': ?title,
    'userName': userName,
    'password': password,
  });

  /// **[C]** Keeps a passkey Credential Manager registered (DP-120): in
  /// the personal or shared vault holding the site's login, else the one
  /// [choose] answers from the vaults that may take it, else the only one
  /// (`tomSecretsPasskeyTarget`, tsm_ux1); in the site's login entry or a
  /// new one (`tomSecretsKeepPasskey`), saved as every edit is (`save`:
  /// written to GitHub at once, else kept in memory as a change not
  /// written). Answers the vault. Refused while locked, without a personal
  /// or shared vault, and when the user chooses none (`cancelled`); throws
  /// [TomSecretsPasskeyVaultNeeded] when the user has to choose and there
  /// is no [choose].
  Future<String> keepPasskey(
    TomSecretsPasskey passkey, {
    Future<String?> Function(List<String> vaults)? choose,
  }) async {
    _unlocked();
    final served = _vaults.resolver?.stores ?? const <TomSecretsStore>[];
    final candidates = {
      for (final s in served)
        if (!_isSystem(s.name)) s.name: s.file,
    };
    if (candidates.isEmpty) {
      _refuse('denied', 'no personal or shared vault is open', {
        'reason': 'read_only',
      });
    }
    String store;
    try {
      store = tomSecretsPasskeyTarget(candidates, passkey);
    } on TomSecretsPasskeyVaultNeeded catch (e) {
      if (choose == null) rethrow;
      final chosen = await choose(e.vaults);
      if (chosen == null) {
        _refuse('cancelled', 'no vault was chosen for the passkey');
      }
      store = tomSecretsPasskeyTarget(candidates, passkey, store: chosen);
    }
    // Edited on a copy of the held file: the served one changes with the
    // save, as for an edit the screens send.
    final held = await _vaults.vaultFile(store);
    final (credentials, outerKey) = _keysOf(store);
    final file = await _vaults.opener.decode(
      held.location,
      held.stored,
      credentials,
      outerKey: outerKey,
    );
    tomSecretsKeepPasskey(file, passkey);
    final stored = await tomSecretsEncodeStored(
      held.location,
      file,
      outerKey: outerKey,
      like: held.stored,
    );
    await request('save', {
      'store': store,
      'bytes': base64.encode(stored),
      'baseRevision': held.revision,
    });
    return store;
  }

  Future<T> _serial<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _emit(Map<String, Object?> event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  /// The token for [vault]'s repository: the keychain's
  /// (`tsm.github-token.<owner>:<repository>`, delivered by pairing or
  /// entered), else the one the primary lists for it.
  Future<String?> _token(TomSecretsGitHubLocator vault) async {
    final kept = await keychain.read(
      tomSecretsGitHubTokenHandle(vault.owner, vault.repository),
    );
    if (kept != null && kept.isNotEmpty) return kept;
    for (final v in _vaults.listed) {
      final listed = v.githubToken;
      if (listed == null) continue;
      try {
        final l = TomSecretsVaultLocator.parse(v.locator);
        if (l is TomSecretsGitHubLocator &&
            l.repositorySlug == vault.repositorySlug) {
          return listed;
        }
      } on TomSecretsLocatorException {
        continue;
      }
    }
    return null;
  }

  /// **[D]** The server-only realms this phone reaches through their
  /// server: those kept in its keychain, read before the primary opens.
  final Map<String, TomSecretsServerRealm> _serverRealms = {};

  /// The server-only realms of the open primary and of the keychain.
  List<TomSecretsServerRealm> get _routedRealms => [
    ..._serverRealms.values,
    if (_vaults.primary case final primary?)
      for (final r in TomSecretsServerRealms(primary.file).list())
        if (r.serverOnly) r,
  ];

  /// The `tsm:` locator a `github:` vault of a server-only realm is served
  /// under, or null when it is reached directly.
  String? _route(String locator) {
    for (final r in _routedRealms) {
      if (r.tsmLocatorFor(locator) case final routed?) return routed;
    }
    return null;
  }

  Future<void> _loadServerRealms() async {
    _serverRealms.clear();
    try {
      final index = await keychain.read(_serverRealmsIndex);
      if (index == null || index.isEmpty) return;
      for (final repository in (jsonDecode(index) as List).cast<String>()) {
        final text = await keychain.read(
          tomSecretsServerRealmHandle(repository),
        );
        if (text == null || text.isEmpty) continue;
        _serverRealms[repository] = TomSecretsServerRealm.fromJson(
          (jsonDecode(text) as Map).cast<String, Object?>(),
        );
      }
    } on Object {
      // An unreadable record: the repository is reached directly.
    }
  }

  /// Keeps the open primary's server-only realms in the keychain, so the
  /// next unlock fetches the primary through the server when it is one of
  /// their vaults; a realm no longer server-only is dropped.
  Future<void> _keepServerOnlyRealms() async {
    final primary = _vaults.primary;
    if (primary == null) return;
    final only = {
      for (final r in TomSecretsServerRealms(primary.file).list())
        if (r.serverOnly) r.repository: r,
    };
    for (final gone in _serverRealms.keys.toSet().difference(
      only.keys.toSet(),
    )) {
      await keychain.delete(tomSecretsServerRealmHandle(gone));
    }
    _serverRealms
      ..clear()
      ..addAll(only);
    for (final r in only.values) {
      await keychain.write(
        tomSecretsServerRealmHandle(r.repository),
        jsonEncode(r.toJson()),
      );
    }
    await keychain.write(_serverRealmsIndex, jsonEncode(only.keys.toList()));
  }

  static const String _serverRealmsIndex = 'tsm.server-realms';

  /// **[D]** The address the server of public URL [origin] is reached at
  /// ([TomSecretsMobileKeys.serverReach]), or null.
  Uri? _tsmReach(Uri origin) {
    final reach = _jsonOrNull(
      settings.preferences.read(TomSecretsMobileKeys.serverReach),
    );
    final key = origin.toString().replaceFirst(RegExp(r'/$'), '');
    if (reach is! Map) return null;
    final address = reach[key];
    return address is String ? Uri.tryParse(address) : null;
  }


  /// **[D]** This phone's own records of server realms (its store keys,
  /// kept by a pairing into a server realm or a realm made here), by
  /// repository (`client/realm`).
  final Map<String, TomSecretsServerRealm> _ownServerRealms = {};

  Future<void> _loadOwnServerRealms() async {
    _ownServerRealms
      ..clear()
      ..addAll(await tomSecretsMobileOwnServerRealms(keychain));
  }

  /// **[D]** The records whose keys may be the client admin of the realm
  /// [vault] names (its server and client): the phone's own first, then the
  /// primary's (an adopted realm's realm key).
  Future<List<TomSecretsTsmAccess>> _tsmClientAdmins(
    TomSecretsTsmLocator vault,
  ) async {
    if (_ownServerRealms.isEmpty) await _loadOwnServerRealms();
    final prefix = 'tsm:${vault.serverAddress}/${vault.client}/';
    return [
      for (final r in [
        ..._ownServerRealms.values,
        if (_vaults.primary case final primary?)
          ...TomSecretsServerRealms(primary.file).list(),
      ])
        if (r.realmLocator.startsWith(prefix))
          ?TomSecretsTsmAccess.ofServerRealm(r),
    ];
  }

  /// **[D]** The pinned identity key (base64) of the server at [address]
  /// as a record of [client] this phone holds names it, or null.
  Future<String?> heldServerIdentity(String address, String client) async {
    final at = TomSecretsTsmLocator.parse(
      'tsm:${address.replaceFirst(RegExp(r'/$'), '')}/$client/realms/x',
    );
    for (final a in await _tsmClientAdmins(at)) {
      return base64.encode(a.identity);
    }
    return null;
  }

  /// **[D]** `serverRealm.list` (protocol.md 6.18): the realms and policy
  /// of [client] on [address], asked with a client-admin key this phone
  /// holds.
  Future<Map<String, Object?>> serverRealmListing(
    String address,
    String client,
  ) async {
    final identity = await heldServerIdentity(address, client);
    if (identity == null) {
      _refuse('denied', 'this phone holds no realm of $client there', {
        'reason': 'not_client',
      });
    }
    return _asStoreRequest(
      () => tomSecretsServerRealmListing(
        _tsm,
        address: address,
        client: client,
        identity: identity,
      ),
    );
  }

  /// **[D]** `realm.create` on a server (protocol.md 6.15): the realm
  /// [realm] of [client] made on [address] as the client's admin with a key
  /// this phone holds, its empty primary under [password]. Answers what
  /// opens it; the caller sets the phone's further realm up with it.
  Future<({String uid, String primary, TomSecretsServerRealm record})>
  makeServerRealm({
    required String address,
    required String client,
    required String realm,
    required String password,
    String storage = 'local',
    String? repository,
    String? token,
  }) async {
    final identity = await heldServerIdentity(address, client);
    if (identity == null) {
      _refuse('denied', 'this phone holds no realm of $client there', {
        'reason': 'not_client',
      });
    }
    return _asStoreRequest(
      () => tomSecretsMakeServerRealm(
        _tsm,
        address: address,
        client: client,
        identity: identity,
        realm: realm,
        password: password,
        storage: storage,
        repository: repository,
        token: token,
      ),
    );
  }

  /// [run] with the server's refusals as the app reads them: the policy's
  /// `denied` (reason `policy`), not a client admin, unreachable.
  Future<T> _asStoreRequest<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on TomTokenRejectedException catch (e) {
      _refuse('denied', e.message, {'reason': 'not_client_admin'});
    } on TomSecretsSaveException catch (e) {
      _refuse(e.kind, e.message, {'reason': e.reason ?? 'server'});
    } on TomUnreachableException catch (e) {
      _refuse('unavailable', e.message, {'reason': 'server'});
    } on TomSecretsStoreClientException catch (e) {
      _refuse(e.kind == 'denied' ? 'denied' : 'unavailable', e.message, {
        'reason': e.reason ?? 'server',
      });
    }
  }

  /// **[D]** The realm access the primary keeps for the `tsm:` vault
  /// [vault]: an adopted realm's record, its own entry, else another
  /// vault's of the same realm.
  Future<TomSecretsTsmAccess?> _tsmAccess(TomSecretsTsmLocator vault) async {
    for (final r in [
      ..._ownServerRealms.values,
      ..._routedRealms,
      if (_vaults.primary case final primary?)
        ...TomSecretsServerRealms(primary.file).list(),
    ]) {
      if (r.realmLocator == vault.repositoryIdentity) {
        final access = TomSecretsTsmAccess.ofServerRealm(r);
        if (access != null) return access;
      }
    }
    TomSecretsTsmAccess? ofRealm;
    for (final v in _vaults.listed) {
      final TomSecretsVaultLocator at;
      try {
        at = TomSecretsVaultLocator.parse(v.locator);
      } on TomSecretsLocatorException {
        continue;
      }
      if (at is! TomSecretsTsmLocator) continue;
      if (at.text == vault.text) {
        final own = TomSecretsTsmAccess.of(v);
        if (own != null) return own;
      }
      if (ofRealm == null &&
          at.repositoryIdentity == vault.repositoryIdentity) {
        ofRealm = TomSecretsTsmAccess.of(v);
      }
    }
    return ofRealm;
  }

  /// **[D]** A phone creates no vault on a tsm server: that is the
  /// desktop's, whose approver key is the realm's client admin.
  static Future<({String device, TomSecretsApproverKey key})>
  _noTsmAdmin() async => throw TomSecretsSaveException(
    'denied',
    'a vault on a tsm server is created from a desktop',
    reason: 'tsm_create',
  );

  static Never _refuse(
    String kind,
    String message, [
    Map<String, Object?> details = const {},
  ]) => throw TomSecretsAdminException(kind, message, details: details);

  /// [text] as the user reads it, for a refusal whose message the screens
  /// show as it came (it says what to do; i18n.md § 5): resolved in the
  /// phone's scope when the refusal is made.
  static String _said(TomSecretsTextRef text) =>
      tomSecretsMobileScope.runInScope(() => tomSecretsText(text));

  void _unlocked() {
    if (isLocked) _refuse('locked', 'unlock first');
  }

  @override
  Future<void> unlockWithBundle(
    String vault,
    TomSecretsUnlockBundle bundle, {
    // The phone's engine holds one realm (protocol.md 6.15).
    String? realm,
  }) => _serial(() async {
    if (!isLocked) return;
    await _unlockOrRetry(
      () => TomSecretsHeldKeys.ofBundle(bundle),
      bundle: true,
    );
    _notePasswordUnlock();
  });

  /// Unlocks with [keys]; refused for no network, tries again by itself
  /// every [unlockRetryEvery] for [unlockRetryFor] (part-mobile, Edge cases:
  /// the network returns), until it opens, the user locks or the time is up.
  Future<void> _unlockOrRetry(
    TomSecretsHeldKeys Function() keys, {
    bool bundle = false,
  }) async {
    try {
      await _unlock(keys(), bundle: bundle);
    } on TomSecretsAdminException catch (e) {
      if (e.kind == TomSecretsStoreState.offline.wireName) {
        _retryLater(keys, bundle: bundle);
      }
      rethrow;
    }
  }

  void _retryLater(TomSecretsHeldKeys Function() keys, {required bool bundle}) {
    _retry?.cancel();
    final until = _clock().add(unlockRetryFor);
    var trying = false;
    _retry = Timer.periodic(unlockRetryEvery, (timer) {
      if (_closed || !isLocked || _clock().isAfter(until)) {
        timer.cancel();
        return;
      }
      if (trying) return;
      trying = true;
      unawaited(
        _serial(() async {
          if (!isLocked || !timer.isActive) return;
          try {
            await _unlock(keys(), bundle: bundle);
            timer.cancel();
          } on Object {
            // Still no network (or refused for good: the user sees it at
            // the next attempt): tried again at the next tick.
          }
        }).whenComplete(() => trying = false),
      );
    });
  }

  /// The keys of [given] completed from the keychain for the primary: its
  /// key file (unless a composite key holds it) and a `.tsmx` primary's
  /// repository key.
  Future<TomSecretsHeldKeys> _withKeychainKeys(TomSecretsHeldKeys given) async {
    final locator = TomSecretsVaultLocator.parse(primaryLocator);
    final keyFile = given.keyFile == null && given.compositeKey == null
        ? await keychain.read(locator.keyFileHandle)
        : null;
    final outerKey =
        given.outerKey == null &&
            locator.fileName.endsWith(tomSecretsOuterSuffix)
        ? await keychain.read(locator.repositoryKeyHandle)
        : null;
    if (keyFile == null && outerKey == null) return given;
    return TomSecretsHeldKeys(
      password: given.password,
      keyFile: keyFile == null
          ? given.keyFile
          : TomProtectedValue.fromBytes(base64.decode(keyFile)),
      outerKey: outerKey == null
          ? given.outerKey
          : TomProtectedValue.of(outerKey),
      compositeKey: given.compositeKey,
    );
  }

  Future<void> _unlock(TomSecretsHeldKeys given, {bool bundle = false}) async {
    final keys = await _withKeychainKeys(given);
    // The server-only realms seen before: the primary may be one of their
    // vaults, fetched through the server (protocol.md 6.20).
    await _loadServerRealms();
    await _loadOwnServerRealms();
    _slots.selfSecret = await _keychainSlotSecret();
    if (_slots.selfSecret case final secret?) {
      _slotPublicKey = (await TomSecretsSlotKeyPair.fromSecret(secret))
          .publicKey;
    }
    try {
      await _openPrimary(keys);
      await _vaults.openStores(
        machine: TomSecretsMachine(host: device, platform: platform),
      );
    } on KdbxInvalidKeyException {
      _vaults.lock();
      _refuse(
        'denied',
        bundle
            ? 'the kept unlock no longer opens the vault'
            : 'the master password is wrong',
        {'reason': 'bad_password'},
      );
    } on TomKeyRequiredException {
      _vaults.lock();
      _refuse('denied', 'the repository key is missing', {
        'reason': 'bad_password',
      });
    } on TomSecretsAdminException {
      _vaults.lock();
      rethrow;
    } on TomSecretsVaultTooHeavyException catch (e) {
      _vaults.lock();
      _refuse('unavailable', _said(e.text), {
        'reason': 'kdf_memory',
        'locator': e.locator,
        'needed': e.needed,
        'limit': e.limit,
      });
    } on Object catch (e) {
      _vaults.lock();
      final failure = tomSecretsFetchFailureOf(e);
      if (failure != null) {
        final kind = TomSecretsStoreState.offlineFor(failure).wireName;
        _refuse(
          kind,
          _said(
            kind == 'token_expired'
                ? tomSecretsRef('engine.unlock.tokenExpiredMessage')
                : tomSecretsRef('engine.unlock.offlineMessage'),
          ),
          {
            'reason': 'no_copy',
            'stores': [primaryLocator],
          },
        );
      }
      rethrow;
    }
    _retry?.cancel();
    _retry = null;
    await _keepServerOnlyRealms();
    await _takeNextKeys();
    await _recordSizes();
    _emit({'op': 'unlocked'});
  }

  /// **[C]** This phone's slot secret as the keychain keeps it (the pairing
  /// put it there), or null.
  Future<Uint8List?> _keychainSlotSecret() async {
    try {
      final text = await keychain.read(tomSecretsSlotKeyHandle(device));
      if (text == null || text.isEmpty) return null;
      final bytes = base64.decode(text);
      return bytes.length == 32 ? bytes : null;
    } on Object {
      return null;
    }
  }

  /// Opens the primary with [keys]; when they no longer open it because
  /// another device switched a guided rotation of its keys
  /// (part-key-rotation), with the next keys this phone took into its
  /// keychain before (`<handle>.next`), which are its keys from then on.
  Future<void> _openPrimary(TomSecretsHeldKeys keys) async {
    try {
      await _vaults.openPrimary(primaryLocator, keys);
    } on Object catch (e) {
      if (e is! KdbxInvalidKeyException && e is! TomKeyRequiredException) {
        rethrow;
      }
      final next = await _withNextKeychainKeys(keys);
      if (next == null) rethrow;
      try {
        await _vaults.openPrimary(primaryLocator, next);
      } on Object {
        next.dispose();
        rethrow;
      }
      keys.dispose();
      await _keepPrimaryKeys(next);
    }
  }

  /// The phone taking the keys of the guided rotations running in the
  /// primary (part-key-rotation, step 1), at every unlock, refresh and save
  /// of the primary, as a desktop service does: the primary's own next keys
  /// into the keychain beside its keys (`<handle>.next`), where the unlock
  /// and the refresh find them after another device switched; the ids of
  /// the keys it holds into its device record, so the desktop's Keys screen
  /// stops listing it as missing. A finished rotation's next keys leave the
  /// keychain. A primary GitHub cannot take now is written at the next
  /// refresh.
  Future<void> _takeNextKeys() async {
    final primary = _vaults.primary;
    if (primary == null) return;
    // The devices a format-2 write carries; a server in server mode only
    // in the vaults it serves. A revocation counts only as signed in the
    // primary's realm (protocol.md 6.15): the phone keeps no trust
    // material, so the realm is the primary's own uid.
    final set = await tomSecretsSlotDeviceSet(
      TomSecretsDeviceRecords(primary.file).list(),
      realm: tomSecretsRealmUidOf(primary.file),
    );
    _slots
      ..devices = set.devices
      ..scoped = set.scoped;
    final next = TomSecretsPrimaryNextKeys.of(primary.file);
    _vaults.primaryNextKeys = next;
    final ids = <String>[];
    final locator = TomSecretsVaultLocator.parse(primaryLocator);
    try {
      if (next != null) {
        if (next.keyFile != null) {
          await keychain.write(
            '${locator.keyFileHandle}.next',
            base64.encode(next.keyFile!),
          );
        }
        if (next.outerKey != null) {
          await keychain.write(
            '${locator.repositoryKeyHandle}.next',
            next.outerKey!,
          );
        }
        // Recorded only once the keychain holds them.
        ids.addAll(
          tomSecretsVaultKeyIds(keyFile: next.keyFile, outerKey: next.outerKey),
        );
      } else {
        await keychain.delete('${locator.keyFileHandle}.next');
        await keychain.delete('${locator.repositoryKeyHandle}.next');
      }
    } on TomSecretStoreException {
      // Without the keychain the phone does not claim the primary's keys.
      ids.clear();
    }
    await _vaults.adoptPrimaryNext();
    if (tomSecretsTakeNextKeys(
      primary.file,
      device: device,
      now: _clock().toUtc(),
      primaryKeyIds: ids,
    )) {
      try {
        await _vaults.writePrimary();
      } on Object {
        // Out of reach: the edit waits in the held copy
        // (primaryWritePending) and the next refresh writes it.
      }
    }
  }

  /// **[C]** The primary's keys the vault set took up during a refresh in
  /// the background, kept in the keychain at the next refresh in the
  /// foreground (the background writes nothing to the device, DP-151).
  TomSecretsHeldKeys? _keysToKeep;

  /// Whether a refresh in the background runs.
  bool _inBackground = false;

  Future<void> _primaryKeysChanged(TomSecretsHeldKeys keys) async {
    if (_inBackground) {
      _keysToKeep = keys;
      return;
    }
    _keysToKeep = null;
    await _keepPrimaryKeys(keys);
  }

  /// Keeps the primary's [keys] in the keychain, where the unlock takes
  /// them: its key file and a `.tsmx` primary's newest repository key.
  Future<void> _keepPrimaryKeys(TomSecretsHeldKeys keys) async {
    final locator = TomSecretsVaultLocator.parse(primaryLocator);
    try {
      final keyFile = keys.keyFile;
      if (keyFile == null) {
        await keychain.delete(locator.keyFileHandle);
      } else {
        await keychain.write(
          locator.keyFileHandle,
          keyFile.withRevealed(base64.encode),
        );
      }
      final outer = keys.newestOuterKey;
      if (outer != null && locator.fileName.endsWith(tomSecretsOuterSuffix)) {
        await keychain.write(locator.repositoryKeyHandle, outer);
      }
    } on TomSecretStoreException {
      // Held until the lock; the next unlock asks again.
    }
  }

  /// The primary's keys [held] with the next keys this phone took into its
  /// keychain, or null when it holds none (or an OS unlock's composite key
  /// binds the old key file).
  Future<TomSecretsHeldKeys?> _withNextKeychainKeys(
    TomSecretsHeldKeys held,
  ) async {
    final locator = TomSecretsVaultLocator.parse(primaryLocator);
    final String? keyFile;
    final String? outerKey;
    try {
      keyFile = await keychain.read('${locator.keyFileHandle}.next');
      outerKey = await keychain.read('${locator.repositoryKeyHandle}.next');
    } on TomSecretStoreException {
      return null;
    }
    final hasKeyFile = keyFile != null && keyFile.isNotEmpty;
    final hasOuter = outerKey != null && outerKey.isNotEmpty;
    if (!hasKeyFile && !hasOuter) return null;
    if (hasKeyFile && held.compositeKey != null) return null;
    return TomSecretsHeldKeys(
      password: held.password == null
          ? null
          : TomProtectedValue.of(held.password!.reveal()),
      keyFile: hasKeyFile
          ? TomProtectedValue.fromBytes(base64.decode(keyFile))
          : (held.keyFile == null
                ? null
                : TomProtectedValue.fromBytes(
                    held.keyFile!.withRevealed(Uint8List.fromList),
                  )),
      outerKey: hasOuter
          ? TomProtectedValue.of(outerKey)
          : (held.outerKey == null
                ? null
                : TomProtectedValue.of(held.outerKey!.reveal())),
      compositeKey: held.compositeKey == null
          ? null
          : TomProtectedValue.fromBytes(
              held.compositeKey!.withRevealed(Uint8List.fromList),
            ),
    );
  }

  /// Closes every vault: nothing of them stays on the device.
  void lock({bool completely = false}) {
    // "Lock completely" ends the quick unlock; another lock keeps it unless
    // the keys sealed are no longer the primary's (re-keyed).
    if (completely) {
      quickUnlock.wipe();
    } else {
      final encoded = _vaults.encodedPrimaryKeys();
      if (encoded != null) {
        if (!quickUnlock.matches(encoded)) quickUnlock.wipe();
        encoded.fillRange(0, encoded.length, 0);
      }
    }
    // The vault set's lock drops the saves that wait.
    // Keys a background refresh took up are dropped; the next unlock takes
    // them from the keychain's next keys.
    _keysToKeep = null;
    _nextKeysDue = false;
    _retry?.cancel();
    _retry = null;
    _sizes.clear();
    if (isLocked) return;
    _vaults.lock();
    _slots.clear();
    _emit({'op': 'locked'});
  }

  /// Fetches every vault whose branch moved (one conditional request per
  /// vault) and tells the screens; [force] fetches all (pull to refresh).
  ///
  /// **[C]** [background]: the read-only refresh while the app's process
  /// lives in the background with the vaults in memory (DP-131, DP-151): it
  /// only brings the copies held in memory up to date. It writes nothing,
  /// neither to GitHub (the saves that wait, the primary's own edits: a
  /// refresh is skipped while the primary has one) nor to the device (the
  /// rotation keys go into the keychain at the next refresh in the
  /// foreground).
  Future<TomSecretsRefreshReport> refresh({
    bool force = false,
    bool background = false,
  }) => _serial(() async {
    if (isLocked) return const TomSecretsRefreshReport();
    if (background && _vaults.primaryWritePending) {
      return const TomSecretsRefreshReport();
    }
    _vaults.refreshInterval = Duration(minutes: settings.refreshMinutes);
    final waiting = {
      for (final s in _vaults.status)
        if (s.notPushed > 0) s.name,
    };
    final TomSecretsRefreshReport report;
    _inBackground = background;
    try {
      // In the background nothing is written: the saves that wait stay.
      report = await _vaults.refresh(force: force, writeUnwritten: !background);
    } finally {
      _inBackground = false;
    }
    if (report.reopened.contains(_vaults.primaryName) ||
        _vaults.primaryWritePending) {
      _nextKeysDue = true;
    }
    if (background) {
      final changed = report.reopened.toSet();
      if (changed.isNotEmpty) await _recordSizes();
      _report(report, waiting, changed);
      return report;
    }
    if (_keysToKeep case final keys?) {
      _keysToKeep = null;
      await _keepPrimaryKeys(keys);
    }
    if (_nextKeysDue) {
      _nextKeysDue = false;
      await _takeNextKeys();
    }
    final changed = report.reopened.toSet();
    if (changed.isNotEmpty) await _recordSizes();
    _report(report, waiting, changed);
    return report;
  });

  /// Whether the primary was fetched or written since its rotation keys
  /// were last taken ([_takeNextKeys], which the next refresh in the
  /// foreground does).
  bool _nextKeysDue = false;

  /// Tells the screens a refresh's states and the stores [changed].
  void _report(
    TomSecretsRefreshReport report,
    Set<String> waiting,
    Set<String> changed,
  ) {
    for (final s in report.states) {
      _emit({'op': 'store_state', ..._stateOf(s)});
    }
    for (final name in waiting.difference(
      report.states.map((s) => s.name).toSet(),
    )) {
      if (_vaults.statusOf(name) case final s?) {
        _emit({'op': 'store_state', ..._stateOf(s)});
      }
    }
    for (final name in changed) {
      _emit({
        'op': 'store_changed',
        'store': name,
        'revision': ?_vaults.statusOf(name)?.revision,
      });
    }
  }

  /// The credentials and outer key of [name] as the vault set holds them.
  (Credentials, String?) _keysOf(String name) {
    final keys =
        ((_plain(_vaults.vaultKeys(stores: [name])) as List).single
                as Map)['keys']!
            as Map;
    final keyFile = keys['keyFile'];
    final compositeKey = keys['compositeKey'];
    return (
      tomSecretsVaultCredentials(
        password: keys['password'] as String?,
        keyFile: keyFile is String ? base64.decode(keyFile) : null,
        compositeKey: compositeKey is String
            ? base64.decode(compositeKey)
            : null,
      ),
      keys['outerKey'] as String?,
    );
  }

  /// Adds the phone's [document] as the vault [name] opened with
  /// [password] (part-mobile, `file:` vaults): listed in the primary under
  /// a locator naming this device, so its keys are kept where every vault's
  /// are; then opened. Answers the vault's locator. Refused: a wrong
  /// password (`denied`, `bad_password`), a name already taken (`denied`,
  /// `exists`), a file too heavy for the device, the primary not writable
  /// now (no network: `offline`).
  Future<String> addDocumentVault({
    required String name,
    required TomSecretsPickedDocument document,
    required String password,
  }) async {
    final docs = documents;
    if (docs == null) _refuse('unsupported', 'this device has no files');
    _unlocked();
    final primary = _vaults.primaryName!;
    if (_vaults.status.any((s) => s.name == name) ||
        _vaults.listed.any((k) => k.name == name)) {
      _refuse('denied', 'a vault named $name is there already', {
        'reason': 'exists',
      });
    }
    final locator = documentRegistry.locatorFor(device, document.name);
    await documentRegistry.put(locator, document.id);
    try {
      final stored = await docs.read(document.id);
      try {
        await _vaults.opener.decode(
          locator,
          stored,
          tomSecretsVaultCredentials(password: password),
        );
      } on KdbxInvalidKeyException {
        _refuse('denied', 'the password does not open ${document.name}', {
          'reason': 'bad_password',
        });
      } on TomSecretsVaultTooHeavyException catch (e) {
        _refuse('unavailable', _said(e.text), {
          'reason': 'kdf_memory',
          'locator': e.locator,
          'needed': e.needed,
          'limit': e.limit,
        });
      }
      final held = await _vaults.vaultFile(primary);
      final (credentials, outerKey) = _keysOf(primary);
      final file = await _vaults.opener.decode(
        held.location,
        held.stored,
        credentials,
        outerKey: outerKey,
      );
      TomSecretsPrimaryVaults(file, primaryLocator: primaryLocator).put(
        TomSecretsVaultKeys(name: name, locator: locator, password: password),
      );
      await request('save', {
        'store': primary,
        'bytes': base64.encode(
          await tomSecretsEncodeStored(
            held.location,
            file,
            outerKey: outerKey,
            like: held.stored,
          ),
        ),
        'baseRevision': held.revision,
      });
      if (_vaults.hasUnwritten(primary)) {
        _vaults.dropUnwritten(primary);
        _refuse(
          'offline',
          _said(tomSecretsRef('engine.addVault.notWrittenMessage')),
          {'reason': 'no_copy'},
        );
      }
    } on Object {
      await documentRegistry.forget(locator);
      rethrow;
    }
    await refresh(force: true);
    return locator;
  }

  /// Every vault served, by name, with its locator (the settings' list).
  Map<String, String> get locators => {
    for (final s in _vaults.status) s.name: s.locator ?? '',
  };

  /// The GitHub tokens' expiries (`owner/repository` → UTC): the one GitHub
  /// reports on its answers, else the one the pairing delivered.
  Map<String, DateTime> get tokenExpiries => {
    ...settings.pairedTokenExpiries,
    ..._github.tokenExpiries,
  };

  /// The reminders due (`status.expiring`): this device's GitHub tokens,
  /// from two weeks before they expire (as the desktop's, DP-85).
  List<Map<String, Object?>> _expiring() {
    final now = _clock();
    return [
      for (final MapEntry(key: slug, value: at) in tokenExpiries.entries)
        ?TomSecretsKeyDate(
          kind: 'github_token',
          key: 'github-token:$slug',
          expiresAt: at,
          firstDays: TomSecretsMobileSettings.tokenWarningDays,
        ).dueAt(now)?.toJson(),
    ];
  }

  /// Whether [store] is a system vault (its metadata, as the vault set
  /// serves it): read-only on a phone (BP-40).
  bool _isSystem(String store) {
    final served = _vaults.resolver?.stores
        .where((s) => s.name == store)
        .firstOrNull;
    return served?.metadata.kind == TomSecretsVaultKind.system;
  }

  /// **[C]** This phone's slot public key, what another device sets for it
  /// by hand; null until it is known. Not secret.
  TomSecretsSlotPublicKey? _slotPublicKey;

  Map<String, Object?> _statusReport() => {
    'op': 'statusReport',
    'locked': isLocked,
    'lockMode': 'b',
    'protocol': 1,
    'service': {'version': 'mobile', 'start': start},
    'quickUnlock': quickUnlock.toStatus(
      pinOn: !isLocked && settings.quickUnlockPin,
    ),
    'stores': [for (final s in _vaults.status) _stateOf(s)],
    if (_slotPublicKey case final key?) ...{
      'slotKey': key.toBase64(),
      'slotKeyId': key.keyIdHex,
    },
    'expiring': _expiring(),
    if (!isLocked)
      if ([
            for (final s in _tsm.book.splitViews)
              if (!s.resolved) _splitViewJson(s),
          ]
          case final open when open.isNotEmpty)
        'splitViews': open,
    'admins': 1,
    'hardening': const <String, Object?>{},
    // A save GitHub cannot take waits in memory (part-mobile, Saving).
    if (!isLocked) 'keepsUnwritten': true,
  };

  static Object? _plain(Object? value) => switch (value) {
    TomSecretsSecretSlot slot => slot.read(
      (bytes) => slot.isBase64 ? base64.encode(bytes) : utf8.decode(bytes),
    ),
    Map m => {for (final e in m.entries) e.key as String: _plain(e.value)},
    List l => [for (final x in l) _plain(x)],
    _ => value,
  };

  @override
  Future<Map<String, Object?>> request(
    String op, [
    Map<String, Object?> args = const {},
    void Function(int sent, int total)? onProgress,
  ]) async {
    if (_closed) _refuse('closed', 'the engine is closed');
    switch (op) {
      case 'subscribe':
        return {'op': 'ok'};
      case 'status':
        return _statusReport();
      case 'unlock':
        final password = args['password'];
        final keyFile = args['keyFile'];
        if (password is! String) {
          _refuse('malformed', 'unlock needs a password', {
            'reason': 'password',
          });
        }
        TomSecretsHeldKeys keys() => TomSecretsHeldKeys.of(
          password: password,
          keyFile: keyFile is String ? base64.decode(keyFile) : null,
        );
        await _serial(() async {
          if (!isLocked) return;
          await _unlockOrRetry(keys);
          _notePasswordUnlock();
        });
        return {'op': 'ok'};
      case 'unlockStore':
        _unlocked();
        final store = args['store'];
        final password = args['password'];
        if (store is! String || password is! String) {
          _refuse('malformed', 'store and password', {'reason': 'store'});
        }
        final keyFile = args['keyFile'];
        try {
          await _serial(
            () => _vaults.unlockStore(
              store,
              TomSecretsHeldKeys.of(
                password: password,
                keyFile: keyFile is String ? base64.decode(keyFile) : null,
              ),
              machine: TomSecretsMachine(host: device, platform: platform),
            ),
          );
        } on KdbxInvalidKeyException {
          _refuse('denied', 'the password is wrong', {
            'reason': 'bad_password',
          });
        } on StateError {
          _refuse('not_found', 'no store $store');
        }
        return {'op': 'ok'};
      case 'lock':
        lock(completely: args['completely'] == true);
        return {'op': 'ok'};
      case 'quickUnlock.remove':
        if (args['pin'] == true) {
          quickUnlock.removePin();
          await settings.setQuickUnlockPin(false);
        }
        if (args['token'] == true) quickUnlock.removeToken();
        return {'op': 'ok'};
      case 'vaultKeys':
        _unlocked();
        final stores = (args['stores'] as List?)?.cast<String>();
        try {
          return {
            'op': 'vaultKeySet',
            'stores': _plain(_vaults.vaultKeys(stores: stores)),
            'unserved': [
              for (final v in _vaults.unserved)
                {'store': v.name, 'location': v.locator},
            ],
            // [C] What opens and writes a format-2 file.
            if (_slots.selfSecret case final secret?)
              'slots': {
                'self': base64.encode(secret),
                'devices': [for (final d in _slots.devices) d.toBase64()],
                if (_slots.scoped.isNotEmpty)
                  'scoped': {
                    for (final MapEntry(:key, :value) in _slots.scoped.entries)
                      key: [for (final d in value) d.toBase64()],
                  },
              },
          };
        } on StateError catch (e) {
          _refuse('not_found', 'no open store ${e.message}', {
            'store': e.message,
          });
        }
      case 'vaultFile':
        _unlocked();
        final store = args['store'];
        if (store is! String) {
          _refuse('malformed', 'vaultFile names a store', {'reason': 'store'});
        }
        try {
          // A save that waits is what the screens edit on: the vault set
          // answers it.
          final file = await _vaults.vaultFile(store);
          return {
            'op': 'vaultFileData',
            'store': store,
            'location': file.location,
            'revision': file.revision,
            if (!file.served) 'served': false,
            'bytes': base64.encode(file.stored),
          };
        } on StateError catch (e) {
          _refuse('not_found', 'no store ${e.message}');
        } on KdbxInvalidKeyException {
          _refuse('needs_unlock', 'the listed keys do not open $store', {
            'store': store,
          });
        }
      case 'save':
        _unlocked();
        final store = args['store'];
        final bytes = args['bytes'];
        final base = args['baseRevision'];
        if (store is! String || bytes is! String) {
          _refuse('malformed', 'save carries store and bytes', {
            'reason': 'save',
          });
        }
        if (args['keys'] != null) {
          _refuse('unsupported', 'keys are rotated in the desktop app');
        }
        if (_isSystem(store)) {
          _refuse('denied', 'a system vault is read-only on a phone', {
            'reason': 'read_only',
          });
        }
        final stored = base64.decode(bytes);
        try {
          // GitHub out of reach: the vault set keeps the change in memory
          // (a later save of the same vault replaces it; it carries the
          // first one's base) and answers it pending.
          final result = await _serial(() async {
            final saved = await _vaults.save(
              store,
              stored,
              baseRevision: base as String?,
            );
            if (!saved.pending && store == _vaults.primaryName) {
              await _takeNextKeys();
            }
            return saved;
          });
          _emit({
            'op': 'store_changed',
            'store': store,
            'revision': result.revision,
          });
          // As the service answers a save (protocol.md 6.4): the revision
          // now, and whether the file was merged.
          return {
            'op': 'ok',
            'revision': result.revision,
            if (result.merged) 'merged': true,
            if (result.pending) 'pending': true,
          };
        } on TomSecretsSaveException catch (e) {
          _refuse(e.kind, e.message, {'reason': ?e.reason});
        } finally {
          for (final s in _vaults.status) {
            if (s.name == store) _emit({'op': 'store_state', ..._stateOf(s)});
          }
        }
      case 'splitView.resolve':
        // **[D]** A split view ended (protocol.md 6.21): the head kept, or
        // this phone's copy, written over every other.
        _unlocked();
        final store = args['store'];
        final keep = args['keep'];
        if (store is! String || (keep != null && keep is! String)) {
          _refuse('malformed', 'splitView.resolve names a store', {
            'reason': store is! String ? 'store' : 'keep',
          });
        }
        if (_isSystem(store)) {
          _refuse('denied', 'a system vault is read-only on a phone', {
            'reason': 'read_only',
          });
        }
        final locator = _vaults.status
            .where((s) => s.name == store)
            .firstOrNull
            ?.locator;
        try {
          final done = await tomSecretsResolveSplitView(
            tsm: _tsm,
            vaults: _vaults,
            store: store,
            tsmLocator: locator == null ? null : _tsmLocatorOf(locator),
            keep: keep as String?,
            refresh: () => refresh(force: true),
            save: (kept, base) =>
                _serial(() => _vaults.save(store, kept, baseRevision: base)),
          );
          _emit({
            'op': 'split_view',
            ..._splitViewJson(done.split),
            'resolved': true,
          });
          _emit({
            'op': 'store_changed',
            'store': store,
            'revision': done.result.revision,
          });
          return {'op': 'ok', 'store': store, 'revision': done.result.revision};
        } on TomSecretsSaveException catch (e) {
          _refuse(e.kind, e.message, {'reason': ?e.reason});
        }
      case 'vault.recipients':
        // A shared vault's recipients file (part-sharing): read so the
        // session takes up the vault's new keys after another member
        // re-keyed it. Joining by a location, adding and removing members
        // are the desktop app's (BP-32).
        _unlocked();
        final store = args['store'];
        if (store is! String || args['location'] != null) {
          _refuse(
            'unsupported',
            'a phone reads the recipients file of a '
                'vault it lists only; join shared vaults in the desktop app',
          );
        }
        final location = _vaults.locatorOf(store);
        if (location == null) _refuse('not_found', 'no store $store');
        final ({Uint8List bytes, String revision})? read;
        try {
          read = await _vaults.recipientsAt(location);
        } on TomSecretsSaveException catch (e) {
          _refuse(e.kind, e.message, {'reason': ?e.reason});
        } on Object catch (e) {
          final failure = tomSecretsFetchFailureOf(e);
          if (failure == null) rethrow;
          _refuse(
            TomSecretsStoreState.offlineFor(failure).wireName,
            'the recipients file cannot be read now',
            {
              'stores': [store],
            },
          );
        }
        if (read == null) {
          _refuse('not_found', 'the vault has no recipients file', {
            'reason': 'no_recipients',
          });
        }
        return {
          'op': 'recipientsData',
          'store': store,
          'location': location,
          'revision': read.revision,
          'bytes': base64.encode(read.bytes),
        };
      case 'inbox.list' || 'inbox.read' || 'inbox.delete':
        // The inbox folders of shared vaults (part-sharing): a phone
        // receives shares (lists, reads and deletes its packages, and the
        // expired ones); sending them is the desktop app's (BP-32).
        _unlocked();
        return _inbox(op, args);
      case 'history.resolve':
        _unlocked();
        final store = args['store'];
        final take = args['take'];
        if (store is! String || (take != 'remote' && take != 'merge')) {
          _refuse(
            'malformed',
            'history.resolve names a store and take: remote or merge',
            {'reason': 'history'},
          );
        }
        // A rolled-back store (protocol.md 6.8): `remote` takes the older
        // file, `merge` writes this phone's copy back over it.
        final TomSecretsSaveResult result;
        try {
          result = await _vaults.resolveRollback(
            store,
            keepLocal: take == 'merge',
          );
        } on TomSecretsSaveException catch (e) {
          _refuse(e.kind, e.message, {'reason': ?e.reason});
        }
        _emit({
          'op': 'store_changed',
          'store': store,
          'revision': result.revision,
        });
        return {'op': 'ok', 'revision': result.revision};
      case 'reload':
        _unlocked();
        await refresh(force: true);
        final offline = [
          for (final s in _vaults.status)
            if (s.state == TomSecretsStoreState.offline ||
                s.state == TomSecretsStoreState.tokenExpired)
              s.name,
        ];
        if (offline.isNotEmpty) {
          _refuse('offline', 'GitHub could not be reached', {
            'stores': offline,
          });
        }
        return {'op': 'ok'};
      case 'settings.get':
        return {
          'op': 'deviceSettings',
          'device': {
            'refreshMinutes': settings.refreshMinutes,
            'serviceLock': {
              'mode': 'idle',
              'idleSeconds': settings.lockSeconds,
            },
          },
          'cliApprovals': false,
          'stores': [for (final s in _vaults.status) s.name],
        };
      case 'settings.set':
        final device = (args['device'] as Map?)?.cast<String, Object?>();
        final minutes = device?['refreshMinutes'];
        if (minutes is int) {
          await settings.set(
            TomSecretsMobileKeys.refreshMinutes,
            minutes < TomSecretsMobileSettings.minRefreshMinutes
                ? TomSecretsMobileSettings.minRefreshMinutes
                : minutes,
          );
        }
        // protocol.md 6.3: `ok {id, nextUnlock[]}`; nothing waits for an
        // unlock on a phone.
        return {'op': 'ok', 'nextUnlock': const <String>[]};
      default:
        _refuse('unsupported', '$op is not done on a phone');
    }
  }

  Future<Map<String, Object?>> _inbox(
    String op,
    Map<String, Object?> args,
  ) async {
    final store = args['store'];
    if (store is! String) {
      _refuse('malformed', '$op names a store', {'reason': 'inbox'});
    }
    try {
      switch (op) {
        case 'inbox.list':
          final files = await _vaults.inbox(store);
          return {
            'op': 'inbox',
            'store': store,
            'files': [
              for (final f in files)
                {'member': f.member, 'name': f.name, 'revision': f.revision},
            ],
          };
        case 'inbox.read':
          final member = args['member'];
          final name = args['name'];
          if (member is! String || name is! String) {
            _refuse('malformed', 'inbox.read names a member and a name', {
              'reason': 'inbox',
            });
          }
          final file = await _vaults.inboxFile(store, member, name);
          if (file == null) {
            _refuse('not_found', 'the package is gone', {'reason': 'inbox'});
          }
          return {
            'op': 'inboxFile',
            'store': store,
            'member': member,
            'name': name,
            'revision': file.revision,
            'bytes': base64.encode(file.bytes),
          };
        default:
          final files = args['files'];
          if (files is! List ||
              files.any(
                (f) =>
                    f is! Map || f['member'] is! String || f['name'] is! String,
              )) {
            _refuse('malformed', 'inbox.delete carries files (member, name)', {
              'reason': 'inbox',
            });
          }
          await _vaults.inboxDelete(store, [
            for (final f in files.cast<Map<Object?, Object?>>())
              (member: f['member']! as String, name: f['name']! as String),
          ]);
          return {'op': 'ok'};
      }
    } on TomSecretsSaveException catch (e) {
      _refuse(e.kind, e.message, {'reason': ?e.reason});
    }
  }

  /// The quick unlock's messages (protocol.md 6.4), in this process: the
  /// PIN and the token cross no socket, so nothing is sealed.
  @override
  Future<Map<String, Object?>> requestSealed(
    String op, {
    Map<String, Object?> fields = const {},
    Map<String, List<int>> sealed = const {},
    List<String> open = const [],
  }) async {
    if (_closed) _refuse('closed', 'the engine is closed');
    switch (op) {
      case 'quickUnlock.set':
        _unlocked();
        final pin = utf8.decode(sealed['pin'] ?? const []);
        final encoded = _vaults.encodedPrimaryKeys()!;
        try {
          await quickUnlock.setPin(pin, encoded);
        } on ArgumentError catch (e) {
          _refuse('malformed', '${e.message}', {'reason': 'pin'});
        } on StateError catch (e) {
          _refuse('denied', e.message, {'reason': 'password_first'});
        } finally {
          encoded.fillRange(0, encoded.length, 0);
        }
        await settings.setQuickUnlockPin(true);
        return {'op': 'ok'};
      case 'quickUnlock.token':
        _unlocked();
        final encoded = _vaults.encodedPrimaryKeys()!;
        try {
          return {
            'op': 'quickToken',
            'token': await quickUnlock.newToken(encoded),
          };
        } on StateError catch (e) {
          _refuse('denied', e.message, {'reason': 'password_first'});
        } finally {
          encoded.fillRange(0, encoded.length, 0);
        }
      case 'unlock'
          when sealed.containsKey('pin') || sealed.containsKey('quick'):
        final pin = sealed.containsKey('pin');
        final Uint8List keys;
        try {
          keys = pin
              ? await quickUnlock.openWithPin(utf8.decode(sealed['pin']!))
              : await quickUnlock.openWithToken(sealed['quick']!);
        } on TomSecretsQuickUnlockException catch (e) {
          _refuse(
            'denied',
            switch (e.refusal) {
              TomSecretsQuickRefusal.badPin => 'the PIN is wrong',
              TomSecretsQuickRefusal.wiped =>
                'too many wrong PINs: unlock with the master password',
              TomSecretsQuickRefusal.expired =>
                'the quick unlock ended: unlock with the master password',
              TomSecretsQuickRefusal.badToken => 'the token does not open',
              TomSecretsQuickRefusal.none =>
                'no quick unlock: unlock with the master password',
            },
            {'reason': e.refusal.reason, 'attemptsLeft': ?e.attemptsLeft},
          );
        }
        try {
          await _serial(() async {
            if (!isLocked) return;
            await _unlockOrRetry(() => TomSecretsHeldKeys.decode(keys));
          });
        } on TomSecretsAdminException catch (e) {
          if (e.details['reason'] == 'bad_password') {
            quickUnlock.wipe();
            _refuse(
              'denied',
              'the vault was re-keyed: unlock with the master password',
              {'reason': 'rekeyed'},
            );
          }
          rethrow;
        } finally {
          // A retry for the network keeps them until it opens or gives up.
          if (_retry == null) keys.fillRange(0, keys.length, 0);
        }
        return {'op': 'ok'};
    }
    _refuse('unsupported', 'no sealed $op here');
  }

  @override
  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    lock();
    await _events.close();
  }

  /// Test support: the bytes held for [store].
  Future<Uint8List> heldBytesForTest(String store) async =>
      (await _vaults.vaultFile(store)).stored;
}

/// **[D]** The keychain index of the phone's own server realm records.
const String tomSecretsMobileOwnServerRealmsIndex = 'tsm.own-server-realms';

String _ownServerRealmHandle(String repository) =>
    'tsm.own-server-realm.$repository';

/// **[D]** Keeps [record], this phone's own keys for a server realm, in
/// [keychain] (`tsm.own-server-realm.<client>/<realm>`, listed in
/// [tomSecretsMobileOwnServerRealmsIndex]).
Future<void> tomSecretsMobileKeepOwnServerRealm(
  TomSecretStore keychain,
  TomSecretsServerRealm record,
) async {
  final held = await tomSecretsMobileOwnServerRealms(keychain);
  await keychain.write(
    _ownServerRealmHandle(record.repository),
    jsonEncode(record.toJson()),
  );
  await keychain.write(
    tomSecretsMobileOwnServerRealmsIndex,
    jsonEncode({...held.keys, record.repository}.toList()),
  );
}

/// **[D]** The phone's own server realm records in [keychain], by
/// repository; an unreadable one is left out.
Future<Map<String, TomSecretsServerRealm>> tomSecretsMobileOwnServerRealms(
  TomSecretStore keychain,
) async {
  final out = <String, TomSecretsServerRealm>{};
  try {
    final index = await keychain.read(tomSecretsMobileOwnServerRealmsIndex);
    if (index == null || index.isEmpty) return out;
    for (final repository in (jsonDecode(index) as List).cast<String>()) {
      final text = await keychain.read(_ownServerRealmHandle(repository));
      if (text == null || text.isEmpty) continue;
      out[repository] = TomSecretsServerRealm.fromJson(
        (jsonDecode(text) as Map).cast<String, Object?>(),
      );
    }
  } on Object {
    // An unreadable index: none held.
  }
  return out;
}
