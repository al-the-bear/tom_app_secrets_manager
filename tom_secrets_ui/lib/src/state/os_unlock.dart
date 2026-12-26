// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The OS unlock of part-os-unlock on the app's side: the unlock bundle of
/// the primary kept in the host's gated store (Touch ID, Windows Hello), and
/// the service unlocked with it.
///
/// - **After a lock (the quick unlock, protocol.md 6.4):** a *session*
///   item holds the token the service sealed the primary's keys under in
///   its memory (`quickUnlock.token`), never a key. Written at the first
///   unlock with the master password (in every lock mode, unless the user
///   turned it off: [TomSecretsOsUnlockKeys.quick]); the biometric releases
///   it and `unlock {quick}` undoes an idle or screen lock. It is dropped
///   when the service stops or has started again since (its start time is
///   in the item), at "Lock completely", and whenever the service no longer
///   holds the token (5 wrong PINs, the 7-day limit, a re-keyed vault).
/// - **After restarts ("Remember the master password", BP-37):** a *saved*
///   item holds the primary's composite key and its repository key (DP-72),
///   read from the service's `vaultKeys`, never the password text. Kept
///   until turned off, the vault is re-keyed or the enrolment changes; it
///   skips the one master-password unlock after a restart.
/// - **Fallback, always:** the master password. A bundle the service no
///   longer takes (the vault was re-keyed) and an item the OS no longer
///   releases (a new fingerprint) are forgotten, and the next unlock with
///   the password keeps a new one.
/// - **Another service (tsm_bug2):** a session item belongs to the service
///   start it was written under; after the app switched to another service
///   (the app's own, one running on its own) or the service started anew it
///   is dropped, and [note] says that the OS unlock works again after one
///   unlock with the master password. A connection that cannot carry sealed
///   fields (protocol.md 6.4) gets the same sentence, never an error.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsUnlockBundle;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show tomSecretsCompositeKey;

import '../ports/desktop_ports.dart';
import 'service_connection.dart';
import 'text_ref.dart';

/// The device preference keys of the OS unlock.
abstract final class TomSecretsOsUnlockKeys {
  /// The items kept: JSON `{store: {lifetime, start}}`.
  static const items = 'osUnlock.items';

  /// `off` when the user turned the biometric after a lock off (default
  /// on).
  static const quick = 'osUnlock.quick';
}

/// One kept item as the device's preferences record it.
@immutable
final class TomSecretsOsUnlockItem {
  /// An item of [store] with [lifetime], written while the service of
  /// [start] ran.
  const TomSecretsOsUnlockItem({
    required this.store,
    required this.lifetime,
    this.start,
  });

  /// The store (the primary).
  final String store;

  /// Session or saved.
  final TomGatedLifetime lifetime;

  /// The service start it was written under.
  final int? start;
}

/// The app's OS unlock.
class TomSecretsOsUnlock extends ChangeNotifier {
  /// The OS unlock of [host] (null: none on this platform) for
  /// [connection], recording its items in [preferences]. Constructed in
  /// the package's scope: the OS prompt's reasons are resolved there
  /// ([unlockReason], [keepReason]), when the prompt is shown.
  TomSecretsOsUnlock({
    required this.connection,
    required this.host,
    required this.preferences,
  });

  /// The connection.
  final TomSecretsServiceConnection connection;

  /// The host's gated store, or null.
  final TomSecretsOsUnlockHost? host;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  /// The texts of the OS prompt's reasons, under the scope this was
  /// constructed in.
  final TomTexts _texts = TomTexts();

  TomGatedAvailability _availability = TomGatedAvailability.none;
  TomSecretsTextRef? _message;
  TomSecretsTextRef? _note;
  bool _busy = false;

  /// The handle of [store]'s item in the gated store.
  static String handleOf(String store) => 'tom_secrets.os_unlock.$store';

  /// The reason the OS prompt shows.
  static final TomSecretsTextRef unlockReason = tomSecretsRef(
    'osUnlock.unlockReasonMessage',
    params: <String, Object?>{'product': 'Tom Secrets Manager'},
  );

  /// The reason of a write that prompts (Windows Hello).
  static final TomSecretsTextRef keepReason = tomSecretsRef(
    'osUnlock.keepReasonMessage',
    params: <String, Object?>{'product': 'Tom Secrets Manager'},
  );

  /// What gates an item here now.
  TomGatedAvailability get availability => _availability;

  /// Whether the OS unlock can be used on this device now.
  bool get offered =>
      host != null && _availability != TomGatedAvailability.none;

  /// Whether it is the gate-only form (macOS without the paid program,
  /// DP-181): the weaker form, named as such.
  bool get gateOnly => _availability == TomGatedAvailability.gateOnly;

  /// The check's name as the host names it ("Touch ID", "Windows Hello":
  /// a name, data), or null without one.
  String? get name => host?.label;

  /// The check's name for the user: [name], else the OS unlock in words.
  TomSecretsTextRef get label =>
      tomSecretsRef('osUnlock.labelMessage', params: {'label': name});

  /// What the last attempt said, for the user, or null.
  TomSecretsTextRef? get message => _message;

  /// Why the OS unlock is not offered now although it was kept (another
  /// service, a service started anew), for the user; not an error. Null
  /// once a new item is kept.
  TomSecretsTextRef? get note => _note;

  /// The sentence of [note].
  TomSecretsTextRef get worksAgainNote =>
      tomSecretsRef('osUnlock.worksAgainMessage', params: {'label': label});

  /// Whether an OS unlock or a write runs.
  bool get busy => _busy;

  /// Reads the availability again (the settings, the unlock screen).
  Future<void> refresh() async {
    final store = host?.store;
    var next = TomGatedAvailability.none;
    if (store != null) {
      try {
        next = await store.availability();
      } on Object {
        next = TomGatedAvailability.none;
      }
    }
    if (next != _availability) {
      _availability = next;
      notifyListeners();
    }
  }

  /// **[D]** The prefix of the realm worked in on the items' keys
  /// (protocol.md 6.15): each realm's primary has an item of its own;
  /// none for the default realm.
  String get _prefix =>
      connection.realm == null ? '' : '${connection.realm}/';

  /// The handle of [store]'s item of the realm worked in.
  String _handle(String store) => handleOf('$_prefix$store');

  /// Every item kept, of every realm, by its key (`<realm>/<store>`, the
  /// default realm's by its store alone).
  Map<String, TomSecretsOsUnlockItem> get _allItems {
    final text = preferences.read(TomSecretsOsUnlockKeys.items);
    if (text == null) return const {};
    try {
      final json = (jsonDecode(text) as Map).cast<String, Object?>();
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is Map)
            key: TomSecretsOsUnlockItem(
              store: key,
              lifetime: value['lifetime'] == 'saved'
                  ? TomGatedLifetime.saved
                  : TomGatedLifetime.session,
              start: value['start'] as int?,
            ),
      };
    } on Object {
      return const {};
    }
  }

  /// Whether the key [key] of [_allItems] is the realm worked in's.
  bool _ofThisRealm(String key) => _prefix.isEmpty
      ? !key.contains('/')
      : key.startsWith(_prefix);

  /// The items kept for the realm worked in, by store.
  Map<String, TomSecretsOsUnlockItem> get items => {
    for (final MapEntry(:key, :value) in _allItems.entries)
      if (_ofThisRealm(key))
        key.substring(_prefix.length): TomSecretsOsUnlockItem(
          store: key.substring(_prefix.length),
          lifetime: value.lifetime,
          start: value.start,
        ),
  };

  /// Records [items] as the realm worked in's, the other realms' kept.
  Future<void> _record(Map<String, TomSecretsOsUnlockItem> items) async {
    final all = {
      for (final MapEntry(:key, :value) in _allItems.entries)
        if (!_ofThisRealm(key)) key: value,
      for (final i in items.values) '$_prefix${i.store}': i,
    };
    await _recordAll(all);
  }

  Future<void> _recordAll(Map<String, TomSecretsOsUnlockItem> all) async {
    await preferences.write(
      TomSecretsOsUnlockKeys.items,
      all.isEmpty
          ? null
          : jsonEncode({
              for (final MapEntry(:key, value: i) in all.entries)
                key: {'lifetime': i.lifetime.name, 'start': ?i.start},
            }),
    );
    notifyListeners();
  }

  /// The primary as the service names it (first in `status`), or the store
  /// of the item kept while locked.
  String? get primary =>
      connection.stores.keys.firstOrNull ?? items.keys.firstOrNull;

  /// The item kept for the primary that may be used now: a saved one, or a
  /// session one of this service start.
  TomSecretsOsUnlockItem? get usable {
    final store = primary;
    final item = store == null ? null : items[store];
    if (item == null) return null;
    if (item.lifetime == TomGatedLifetime.session &&
        (item.start != connection.serviceStart ||
            !connection.quickUnlock.tokenArmed)) {
      return null;
    }
    return item;
  }

  /// Whether the primary's master password is saved (BP-37).
  bool get saved => items[primary]?.lifetime == TomGatedLifetime.saved;

  /// Whether the biometric undoes a lock after the first unlock with the
  /// master password (the quick unlock's token kept behind it).
  bool get quickOn =>
      offersQuick && preferences.read(TomSecretsOsUnlockKeys.quick) != 'off';

  /// Whether the biometric after a lock is offered here: the desktop. A host
  /// that keeps the primary's composite key behind the biometric itself
  /// (the phone, [TomSecretsOsUnlockHost.keepSaved]) unlocks with that.
  bool get offersQuick => host != null && host!.keepSaved == null;

  /// Records the choice of the biometric after a lock (the Unlock screen,
  /// the First run): kept at the next unlock with the master password.
  Future<void> chooseQuick(bool on) async {
    await preferences.write(TomSecretsOsUnlockKeys.quick, on ? null : 'off');
    notifyListeners();
  }

  /// Turns the biometric after a lock on (keeps a token now, while
  /// unlocked) or off (forgets it here and in the service).
  Future<void> setQuickOn(bool on) async {
    await preferences.write(TomSecretsOsUnlockKeys.quick, on ? null : 'off');
    if (on) {
      await keep();
      return;
    }
    await forgetSession();
    try {
      await connection.removeQuickToken();
    } on Object {
      // Locked or gone: the service's token ends with it anyway.
    }
    notifyListeners();
  }

  /// Whether a session item is kept.
  bool get hasSession =>
      items.values.any((i) => i.lifetime == TomGatedLifetime.session);

  /// After the service was unlocked with the master password: keeps what
  /// is to be kept and is not kept yet. [remember] or saved before: a saved
  /// item (the bundle); else, with [quickOn], a session item (the quick
  /// unlock's token). A failure leaves the password as the unlock, with
  /// [message] saying why.
  Future<void> keep({bool remember = false}) async {
    await refresh();
    final store = connection.stores.keys.firstOrNull;
    if (!offered || store == null || connection.locked) return;
    // Unlocked: whatever kept unlock comes next, the note has done its work.
    _note = null;
    await dropStale();
    final current = items[store];
    final lifetime =
        remember ||
            (host?.keepSaved?.call() ?? false) ||
            current?.lifetime == TomGatedLifetime.saved
        ? TomGatedLifetime.saved
        : quickOn
        ? TomGatedLifetime.session
        : null;
    if (lifetime == null) return;
    if (current != null && current.lifetime == TomGatedLifetime.saved) return;
    if (current != null &&
        current.lifetime == lifetime &&
        current.start == connection.serviceStart &&
        connection.quickUnlock.tokenArmed) {
      return;
    }
    await _write(store, lifetime);
  }

  Future<void> _write(String store, TomGatedLifetime lifetime) async {
    final gated = host!.store;
    _busy = true;
    notifyListeners();
    TomSecretsUnlockBundle? bundle;
    Uint8List? plain;
    try {
      if (lifetime == TomGatedLifetime.session) {
        // The quick unlock: a token the service sealed the keys under in its
        // memory; no key leaves the service.
        plain = await connection.newQuickToken();
        final start = connection.serviceStart;
        await gated.write(
          _handle(store),
          jsonEncode({
            'v': 2,
            'store': store,
            'lifetime': lifetime.name,
            'start': ?start,
            'token': base64.encode(plain),
          }),
          lifetime: lifetime,
          reason: tomSecretsText(keepReason, _texts),
        );
        await _record({
          ...items,
          store: TomSecretsOsUnlockItem(
            store: store,
            lifetime: lifetime,
            start: start,
          ),
        });
        _message = null;
        _note = null;
        return;
      }
      final set = await connection.request('vaultKeys', {
        'stores': [store],
      });
      final keys = (((set['stores'] as List).single as Map)['keys'] as Map)
          .cast<String, Object?>();
      final composite = keys['compositeKey'] is String
          ? base64.decode(keys['compositeKey']! as String)
          : tomSecretsCompositeKey(
              password: keys['password'] as String?,
              keyFile: keys['keyFile'] is String
                  ? base64.decode(keys['keyFile']! as String)
                  : null,
            );
      bundle = TomSecretsUnlockBundle(
        compositeKey: composite,
        outerKey: keys['outerKey'] as String?,
      );
      composite.fillRange(0, composite.length, 0);
      plain = bundle.encode();
      final start = connection.serviceStart;
      await gated.write(
        _handle(store),
        jsonEncode({
          'v': 1,
          'store': store,
          'lifetime': lifetime.name,
          'start': ?start,
          'bundle': base64.encode(plain),
        }),
        lifetime: lifetime,
        reason: tomSecretsText(keepReason, _texts),
      );
      await _record({
        ...items,
        store: TomSecretsOsUnlockItem(
          store: store,
          lifetime: lifetime,
          start: start,
        ),
      });
      _message = null;
      _note = null;
    } on TomGatedSecretStoreException catch (e) {
      _message = e.kind == TomGatedSecretErrorKind.cancelled
          ? null
          : tomSecretsRef(
              'osUnlock.notKeptMessage',
              params: {'label': label, 'kind': e.kind.name},
            );
    } on TomSecretsAdminException catch (e) {
      // A connection that cannot carry sealed fields keeps nothing now; the
      // next one does (tsm_bug2).
      _message = e.kind == 'unsupported'
          ? null
          : tomSecretsRef(
              'osUnlock.keepFailedMessage',
              params: {'message': e.message},
            );
    } finally {
      bundle?.dispose();
      plain?.fillRange(0, plain.length, 0);
      _busy = false;
      notifyListeners();
    }
  }

  /// Unlocks the service with the primary's kept item: the OS prompt, then
  /// `unlock {vault, bundle}`. Answers whether the service is unlocked; when
  /// not, [message] says why (null when the user cancelled the prompt).
  Future<bool> unlock() async {
    await refresh();
    final item = usable;
    if (!offered || item == null || _busy) return false;
    _busy = true;
    _message = null;
    notifyListeners();
    TomSecretsUnlockBundle? bundle;
    try {
      final String? text;
      try {
        text = await host!.store.read(
          _handle(item.store),
          reason: tomSecretsText(unlockReason, _texts),
        );
      } on TomGatedSecretStoreException catch (e) {
        switch (e.kind) {
          case TomGatedSecretErrorKind.cancelled:
            return false;
          case TomGatedSecretErrorKind.invalidated:
            await forget(item.store);
            _message = tomSecretsRef(
              'osUnlock.invalidatedMessage',
              params: {'label': label},
            );
          case TomGatedSecretErrorKind.lockedOut:
            _message = tomSecretsRef(
              'osUnlock.lockedOutMessage',
              params: {'label': label},
            );
          case TomGatedSecretErrorKind.unavailable:
            _message = tomSecretsRef(
              'osUnlock.unavailableMessage',
              params: {'label': label},
            );
          case TomGatedSecretErrorKind.failed:
            _message = tomSecretsRef(
              'osUnlock.failedMessage',
              params: {'label': label},
            );
        }
        return false;
      }
      if (text == null) {
        await forget(item.store);
        return false;
      }
      final json = (jsonDecode(text) as Map).cast<String, Object?>();
      if (json['token'] is String) {
        final token = base64.decode(json['token']! as String);
        try {
          await connection.unlockWithQuickToken(token);
        } finally {
          token.fillRange(0, token.length, 0);
        }
        return true;
      }
      final plain = base64.decode(json['bundle']! as String);
      try {
        bundle = TomSecretsUnlockBundle.decode(plain);
      } finally {
        plain.fillRange(0, plain.length, 0);
      }
      await connection.unlockWithBundle(item.store, bundle);
      return true;
    } on TomSecretsAdminException catch (e) {
      final reason = e.details['reason'];
      if (e.kind == 'unsupported') {
        // This connection cannot carry the sealed bundle or token (it took
        // the service over): the item stays for the next one (tsm_bug2).
        _note = worksAgainNote;
        return false;
      }
      if (e.kind == 'denied' &&
          (reason == 'no_quick_unlock' ||
              reason == 'quick_expired' ||
              reason == 'bad_token')) {
        // The service no longer holds the token (5 wrong PINs, the 7-day
        // limit, "Lock completely"): the master password, then it is kept
        // again.
        await forget(item.store);
        _message = tomSecretsRef(
          'osUnlock.quickEndedMessage',
          params: {'label': label},
        );
        return false;
      }
      if (e.kind == 'denied' || e.kind == 'not_found') {
        // Re-keyed (perhaps on another machine): the composite key no longer
        // opens the vault.
        await forget(item.store);
        _message = tomSecretsRef(
          'osUnlock.rekeyedMessage',
          params: {'store': item.store},
        );
      } else {
        _message = tomSecretsRef(
          'osUnlock.unlockFailedMessage',
          params: {'message': e.message},
        );
      }
      return false;
    } on Object {
      await forget(item.store);
      _message = tomSecretsRef('osUnlock.unreadableMessage');
      return false;
    } finally {
      bundle?.dispose();
      _busy = false;
      notifyListeners();
    }
  }

  /// Turns the saved master password of the primary on (writes a saved item
  /// now; the service must be unlocked) or off (forgets it; lock mode (c)
  /// keeps a session item instead).
  Future<void> setSaved(bool on) async {
    final store = connection.stores.keys.firstOrNull;
    if (store == null) return;
    if (on) {
      await _write(store, TomGatedLifetime.saved);
      return;
    }
    await forget(store);
    await keep();
  }

  /// Forgets [store]'s item.
  Future<void> forget(String store) async {
    try {
      await host?.store.delete(_handle(store));
    } on Object {
      // Gone already, or the store refuses: the record goes anyway.
    }
    await _record({...items}..remove(store));
  }

  /// Forgets every session item: the service stopped, or "Lock completely".
  Future<void> forgetSession() async {
    // Every realm's: the service stopped, or every realm locked completely.
    await _forgetAll((i) => i.lifetime == TomGatedLifetime.session);
  }

  /// Forgets the items of every realm that [drop] picks; answers whether
  /// one was.
  Future<bool> _forgetAll(bool Function(TomSecretsOsUnlockItem) drop) async {
    final all = {..._allItems};
    var dropped = false;
    for (final MapEntry(:key, :value) in all.entries.toList()) {
      if (!drop(value)) continue;
      try {
        await host?.store.delete(handleOf(key));
      } on Object {
        // Gone already, or the store refuses: the record goes anyway.
      }
      all.remove(key);
      dropped = true;
    }
    if (dropped) await _recordAll(all);
    return dropped;
  }

  /// Forgets the session items of an older service start (a crash, a
  /// restart): each carries the start it was written under.
  Future<void> dropStale() async {
    final start = connection.serviceStart;
    if (start == null) return;
    // Every realm's: one service start for all of them.
    final dropped = await _forgetAll(
      (i) => i.lifetime == TomGatedLifetime.session && i.start != start,
    );
    // Another service, or this one started anew: said on the Unlock screen
    // while the service is locked (tsm_bug2).
    if (dropped && connection.locked) {
      _note = worksAgainNote;
      notifyListeners();
    }
  }

  /// Forgets the session items and locks the service completely (the
  /// quick unlock ends too): nothing but the master password (or a saved
  /// item) unlocks it then.
  Future<void> lockCompletely() async {
    await forgetSession();
    await connection.lock(completely: true);
  }
}
