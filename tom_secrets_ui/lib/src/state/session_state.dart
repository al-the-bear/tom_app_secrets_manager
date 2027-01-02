// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// `SessionState` of part-app's State: the vaults the app has open for
/// editing (the copies the service holds, protocol.md 6.4), the search index,
/// the selection and the view switches. Locking disposes all of it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import 'control_location.dart' show tomSecretsVaultRepositories;
import 'conflicts.dart';
import 'emergency_sheet.dart';
import 'import_model.dart';
import 'new_vault.dart';
import 'overlays.dart';
import 'passkey_vault.dart';
import 'proposals.dart';
import 'rotation.dart';
import 'demo_vault.dart';
import 'service_connection.dart';
import 'shares.dart';
import 'relay_failure_text.dart';
import 'text_ref.dart';

/// A save is shown with its progress from this many bytes on.
const int tomSecretsSaveProgressFrom = 1024 * 1024;

/// How far the save of [store] has been sent: [sent] of [total] bytes.
@immutable
final class TomSecretsSaveProgress {
  /// [sent] of [total] bytes of [store]'s save.
  const TomSecretsSaveProgress(this.store, this.sent, this.total);

  /// The store being saved.
  final String store;

  /// The bytes handed to the service so far.
  final int sent;

  /// The bytes of the whole save.
  final int total;

  /// Whether everything was sent: the service is writing it now.
  bool get isSent => sent >= total;
}

/// A vault open in the app's memory.
final class TomSecretsOpenVault {
  TomSecretsOpenVault._({
    required this.store,
    required this.location,
    required this.revision,
    required this.file,
    required this.outerKey,
    required this.cipher,
    this.previousOuterKey,
    this.recovery,
    this.readBytes,
  });

  /// The store's name.
  final String store;

  /// Its locator.
  final String location;

  /// The revision it was read at: a save names it as `baseRevision`.
  String revision;

  /// **[D]** The file as it was read or last written (encrypted, as
  /// stored): the base of the merge when a save finds the file moved on
  /// (`stale_base`), so the change made here is kept.
  Uint8List? readBytes;

  /// The opened file.
  KdbxFile file;

  /// The repository's outer key of a `.tsmx` file (base64), or null; a
  /// rotation sets the new one before the re-keyed save.
  String? outerKey;

  /// The outer cipher of a `.tsmx` file, kept by every save, or null; a
  /// rotation may set another.
  TomSecretsOuterCipher? cipher;

  /// **[C]** During a guided rotation's migration period the old repository
  /// key the `.tsmx` file keeps a slot for (base64): every save writes a
  /// slot for it after the new key's.
  String? previousOuterKey;

  /// **[C]** The recovery public key of a format-2 `.tsmx` file
  /// (base64), from its header, or null: a save keeps the file in format 2
  /// with it unless the keys move it ([outerKey] naming another recovery
  /// key, or going back to format 1).
  String? recovery;

  /// The keys a save writes slots for (an outer key text).
  String? get writtenOuterKeys {
    final text = tomSecretsJoinOuterKeys([outerKey, previousOuterKey]);
    final parsed = TomSecretsOuterKeyText.parse(text);
    final keep = recovery;
    if (keep == null || parsed.recovery != null || parsed.format1) return text;
    return tomSecretsJoinOuterKeys([
      text,
      TomSecretsOuterKeyText.recoveryItem(keep),
    ]);
  }
}

/// An entry by its store and UUID.
@immutable
final class TomSecretsEntryRef {
  /// The entry [uuid] of [store].
  const TomSecretsEntryRef(this.store, this.uuid);

  /// The store.
  final String store;

  /// The entry's UUID.
  final KdbxUuid uuid;

  @override
  bool operator ==(Object other) =>
      other is TomSecretsEntryRef && other.store == store && other.uuid == uuid;

  @override
  int get hashCode => Object.hash(store, uuid);

  @override
  String toString() => '$store/~$uuid';
}

/// An entry as the lists show it.
final class TomSecretsEntryView {
  TomSecretsEntryView._({
    required this.ref,
    required this.entry,
    required this.groups,
    required this.overlays,
    required this.inRecycleBin,
    required this.isProduct,
  });

  /// Which entry.
  final TomSecretsEntryRef ref;

  /// The entry.
  final KdbxEntry entry;

  /// The names of its groups below the root, outermost first.
  final List<String> groups;

  /// How many overlays (`@host:…/…` copies) it has.
  final int overlays;

  /// Whether it is in the recycle bin.
  final bool inRecycleBin;

  /// Whether it is the product's own data ([tomSecretsIsProductPath], or
  /// the vault's metadata entry): hidden unless the user asks for it, and
  /// then shown read-only.
  final bool isProduct;

  /// The title.
  String get title => entry.label ?? '';

  /// The user name.
  String get userName =>
      entry.getString(KdbxKeyCommon.USER_NAME)?.getText() ?? '';

  /// The URL.
  String get url => entry.getString(KdbxKeyCommon.URL)?.getText() ?? '';

  /// The `tsm.key`, or null.
  String? get key => entry.getString(TomSecretsEntryFields.key)?.getText();

  /// Its type (`tsm.type`).
  TomSecretsEntryType get type => TomSecretsEntryType.of(
    entry.getString(TomSecretsEntryFields.type)?.getText(),
  );

  /// Its tags.
  List<String> get tags => tomSecretsTagsOf(entry);

  /// When it was last modified.
  DateTime? get modified => entry.times.lastModificationTime.get();

  /// When it expires, or null.
  DateTime? get expires =>
      entry.times.expires.get() == true ? entry.times.expiryTime.get() : null;

  /// Whether it carries an unsettled conflict record (`tsm.conflict`).
  bool get hasConflict => tomSecretsConflictsOf(entry).isNotEmpty;

  /// The text the search matches: title, user name, URL, key, tags, notes
  /// and the group path; never a protected value.
  String get searchText => [
    title,
    userName,
    url,
    key ?? '',
    tags.join(' '),
    entry.getString(KdbxKeyCommon.NOTES)?.getText() ?? '',
    groups.join('/'),
  ].join('\n').toLowerCase();
}

/// Whether [name] is an overlay group (`@host:server1`, part-structure).
bool tomSecretsIsOverlayGroup(String name) => name.startsWith('@');

/// Whether the group at [groups] (its names below the root, outermost
/// first) is one of the product's own, or lies in one: `.tom-secrets` (the
/// further vaults' keys, the devices, the rotations) at any depth, the
/// grants `tsm.grants` and the sharing group `tsm.sharing` at the root. The
/// same groups references never resolve into (`TomSecretsStoreIndex`).
bool tomSecretsIsProductPath(List<String> groups) =>
    groups.contains(tomSecretsProductGroup) ||
    (groups.isNotEmpty &&
        (groups.first == tomSecretsGrantsGroup ||
            groups.first == tomSecretsSharingGroup));

/// What the browser says about an entry of the product's own: a text
/// reference to render with `tomSecretsText` where it is shown.
final TomSecretsTextRef tomSecretsProductReadOnly = tomSecretsRef(
  'session.readOnly.productEntryMessage',
);

/// A file the user picked that does not hold what was asked for: [text]
/// says so to the user, [message] (English) to a developer's log.
final class TomSecretsInputRefused extends FormatException {
  /// The refusal [text], with the developer [message].
  const TomSecretsInputRefused(this.text, String message) : super(message);

  /// What the user reads.
  final TomSecretsTextRef text;
}

/// A step the session refuses in the state it is in, the user's to change
/// (a vault that cannot be written now): [text] says why to the user, the
/// message (English) to a developer's log.
final class TomSecretsStateRefused extends StateError {
  /// The refusal [text], with the developer [message].
  TomSecretsStateRefused(this.text, super.message);

  /// What the user reads.
  final TomSecretsTextRef text;
}

/// A key rotation the session refuses because [rotation] of the same target
/// runs: [text] says why to the user, the message (English) to a
/// developer's log.
final class TomSecretsRotationRefused extends TomSecretsStateRefused {
  /// The refusal [text], with the developer message, for the running
  /// [rotation].
  TomSecretsRotationRefused(super.text, super.message, this.rotation);

  /// The rotation in the way.
  final TomSecretsRotation rotation;
}

/// An argument the session refuses, the user's to change (their own key to
/// remove, a rotation that leaves no key): [text] says why to the user, the
/// message (English) to a developer's log.
final class TomSecretsArgumentRefused extends ArgumentError {
  /// The refusal [text]; [value], [name] and [message] as
  /// [ArgumentError.value] takes them.
  TomSecretsArgumentRefused(
    this.text,
    Object? value,
    String name,
    String message,
  ) : super.value(value, name, message);

  /// What the user reads.
  final TomSecretsTextRef text;
}

/// What the user reads about the [StateError] [e] a step of the session
/// raised: the session's text ([TomSecretsStateRefused]), else the message
/// as it was written (a literal runtime text).
TomSecretsTextRef tomSecretsStateRefusal(StateError e) =>
    e is TomSecretsStateRefused ? e.text : tomSecretsLiteral(e.message);

/// What the user reads about the [ArgumentError] [e] a step of the session
/// raised: the session's text ([TomSecretsArgumentRefused],
/// [TomSecretsNewVaultRefused]), else its message (a literal runtime text).
TomSecretsTextRef tomSecretsArgumentRefusal(ArgumentError e) =>
    e is TomSecretsArgumentRefused ? e.text : tomSecretsNewVaultRefusal(e);

/// What the user reads about the [FormatException] [e] a file the user
/// picked raised: the session's text ([TomSecretsInputRefused]), else the
/// message another package wrote (a literal runtime text).
TomSecretsTextRef tomSecretsRefusedText(FormatException e) =>
    e is TomSecretsInputRefused ? e.text : tomSecretsLiteral(e.message);

/// The preference keys the session keeps per device.
abstract final class TomSecretsPreferenceKeys {
  /// `list` or `tree` (BP-24).
  static const view = 'view.layout';

  /// `aware` or `uniform` (BP-25).
  static const vaults = 'view.vaults';
}

/// A vault the primary lists that this machine does not serve, by its store
/// name and locator (`vaultKeySet.unserved`, protocol.md 6.4): opened for
/// editing on request, never served (part-app, Environments, BP-15).
typedef TomSecretsUnservedVault = ({String store, String location});

/// A vault that could not be opened for editing, with why.
final class TomSecretsVaultFailure {
  /// [store] failed with [message].
  const TomSecretsVaultFailure(this.store, this.message);

  /// The store.
  final String store;

  /// Why, for the user: a text reference to render with `tomSecretsText`.
  final TomSecretsTextRef message;
}

/// The open vaults, the index, the selection and the view switches.
class TomSecretsSession extends ChangeNotifier {
  /// A session over [connection], keeping its view switches in
  /// [preferences].
  TomSecretsSession(
    this.connection,
    this.preferences, {
    this.systemVaultsReadOnly = false,
    TomSecretsRelay Function(TomSecretsRelayId id)? mailboxRelayFor,
    DateTime Function()? clock,
    this.pinnedRealm,
  }) : _buildMailboxRelay = mailboxRelayFor ?? TomSecretsServerRelay.new,
       _clock = clock ?? DateTime.now {
    _listView = preferences.read(TomSecretsPreferenceKeys.view) == 'list';
    _vaultAware =
        preferences.read(TomSecretsPreferenceKeys.vaults) != 'uniform';
    _events = connection.events.listen(_onEvent);
    connection.addListener(_onConnection);
  }

  /// The admin connection.
  final TomSecretsServiceConnection connection;

  /// **[D]** The realm this session reads, whatever realm the app works in
  /// (the All realms view, protocol.md 6.15); null: the realm worked in.
  final String? pinnedRealm;

  /// **[D]** The realm this session's vaults are of.
  String get realm => pinnedRealm ?? connection.realmName;

  /// The realm the vaults were opened in ([load]).
  String? _loadedRealm;

  /// Sends [op] in this session's realm.
  Future<Map<String, Object?>> _request(
    String op, [
    Map<String, Object?> args = const {},
    void Function(int sent, int total)? onProgress,
  ]) => connection.request(
    op,
    pinnedRealm == null || args.containsKey('realm')
        ? args
        : {...args, 'realm': pinnedRealm},
    onProgress,
  );

  /// The time ([waitingSince], [written]); a test's clock in tests.
  final DateTime Function() _clock;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  /// Whether system vaults are read-only on this device (mobile, BP-40):
  /// shown with their keys and overlays, never edited.
  final bool systemVaultsReadOnly;

  /// **[C]** Builds the relay server a shared vault's mailbox is on, for
  /// reading this device's items with the member key (no instance token is
  /// needed to read; a put goes through the service, `relay.put`).
  final TomSecretsRelay Function(TomSecretsRelayId id) _buildMailboxRelay;
  final Map<TomSecretsRelayId, TomSecretsRelay> _mailboxRelays = {};

  /// The relay server [id], made once per session (its proofs are cached).
  TomSecretsRelay _mailboxRelayFor(TomSecretsRelayId id) =>
      _mailboxRelays.putIfAbsent(id, () => _buildMailboxRelay(id));

  late final StreamSubscription<Map<String, Object?>> _events;
  final Map<String, TomSecretsOpenVault> _vaults = {};
  final List<TomSecretsVaultFailure> _failures = [];
  List<TomSecretsEntryView> _index = const [];
  bool _loading = false;
  bool _listView = false;
  bool _vaultAware = true;
  bool _showProductGroups = false;
  bool _showOverlayGroups = false;
  TomSecretsResolutionModel? _resolution;
  final Map<String, TomSecretsOpenVault> _editOnly = {};
  List<TomSecretsUnservedVault> _unserved = const [];
  String _query = '';
  String? _filterTag;
  TomSecretsEntryType? _filterType;
  String? _filterStore;
  String? _selectedStore;
  KdbxUuid? _selectedGroup;
  TomSecretsEntryRef? _selectedEntry;
  final Set<TomSecretsEntryRef> _marked = {};
  TomSecretsEntryRef? _changedElsewhere;
  final Set<String> _ownSaves = {};

  /// **[D]** The save of each store that runs now: a save waits for it, so
  /// it names the revision that one answered.
  final Map<String, Completer<void>> _saveRunning = {};

  /// **[D]** The stores whose change made here is held but not saved: a
  /// save refused (after the merge with the file as it is now), the change
  /// kept to be saved again ([unsaved]).
  final Map<String, TomSecretsTextRef> _unsaved = {};

  /// The open vaults, the primary first.
  List<TomSecretsOpenVault> get vaults => _vaults.values.toList();

  /// The vault of [store], or null.
  TomSecretsOpenVault? vault(String store) => _vaults[store];

  /// The vaults that could not be opened.
  List<TomSecretsVaultFailure> get failures => List.unmodifiable(_failures);

  /// **[D]** The stores with a change held here that a save could not write,
  /// and why: the change stays in the open vault until a save writes it
  /// (Save again), and a change another device makes meanwhile is merged
  /// into it, never read over it. A lock loses it.
  Map<String, TomSecretsTextRef> get unsaved => Map.unmodifiable(_unsaved);

  /// Whether the vaults are being opened.
  bool get loading => _loading;

  /// Whether the list view (else the tree view) is shown (BP-24).
  bool get listView => _listView;
  set listView(bool value) {
    _listView = value;
    unawaited(
      preferences.write(TomSecretsPreferenceKeys.view, value ? 'list' : 'tree'),
    );
    notifyListeners();
  }

  /// Whether the vault-aware view (else the uniform one) is shown (BP-25):
  /// a system vault's entries show their key, overlays, bindings and
  /// readers; a personal or shared vault's their logins, URLs and TOTP.
  bool get vaultAware => _vaultAware;
  set vaultAware(bool value) {
    _vaultAware = value;
    unawaited(
      preferences.write(
        TomSecretsPreferenceKeys.vaults,
        value ? 'aware' : 'uniform',
      ),
    );
    notifyListeners();
  }

  /// The open vaults as the resolver sees them, built again after every
  /// change.
  TomSecretsResolutionModel get resolution =>
      _resolution ??= TomSecretsResolutionModel.build([
        for (final v in _vaults.values) (store: v.store, file: v.file),
      ]);

  /// **[D]** The requested entries of the open vaults with a field still
  /// empty (protocol.md 5.11): what programs asked the user to fill, the
  /// Proposals screen's requested entries.
  List<TomSecretsPendingEntry> get requestedEntries => [
    for (final store in resolution.stores) ...tomSecretsPendingEntries(store),
  ];

  /// The kind of [store]'s vault (its metadata's `tsm.kind`).
  TomSecretsVaultKind kindOf(String store) =>
      resolution.store(store)?.metadata.kind ?? TomSecretsVaultKind.personal;

  // The device's age settings (tsm_vuln28), read at every load.
  int? _secretMaxAgeDays;
  bool _developmentAgeReminders = false;
  int _ageRevision = 0;

  /// Counts the changes of the device's age settings ([secretAges]).
  int get ageRevision => _ageRevision;

  /// The system secrets' ages over the open vaults (tsm_vuln28): every
  /// entry of a system vault (a development vault's where the device opts
  /// in) against its maximum age, the device setting applied.
  List<TomSecretsSecretAge> get secretAges => [
    for (final v in _vaults.values)
      ...tomSecretsSecretAges(
        v.file,
        store: v.store,
        deviceMaxAgeDays: _secretMaxAgeDays,
        development: _developmentAgeReminders,
      ),
  ];

  /// The age of the entry [ref], or null when it gets no age reminders.
  TomSecretsSecretAge? secretAgeOf(TomSecretsEntryRef ref) {
    final entry = entryOf(ref);
    if (entry == null) return null;
    for (final age in secretAges) {
      if (age.store == ref.store && age.entry.uuid == entry.uuid) return age;
    }
    return null;
  }

  /// Reads the device's age settings (`secretMaxAgeDays`,
  /// `security.ageReminders`) again; the Settings screen calls it after a
  /// save. A service that cannot answer leaves the ages as they were.
  Future<void> refreshAgeSettings() async {
    try {
      final device = await _deviceSettings();
      final days = device.secretMaxAgeDays;
      final development = device.security['security.ageReminders'] == true;
      if (days == _secretMaxAgeDays &&
          development == _developmentAgeReminders) {
        return;
      }
      _secretMaxAgeDays = days;
      _developmentAgeReminders = development;
      _ageRevision++;
      notifyListeners();
    } on Object {
      // Locked meanwhile, or a service of another version: kept.
    }
  }

  /// The vault [store]'s maximum age of its secrets (`tsm.maxAgeDays` of
  /// its metadata entry), or null: the default, 365 days.
  int? maxAgeDaysOf(String store) {
    final vault = _vaults[store];
    if (vault == null) return null;
    return tomSecretsMaxAgeDaysOf(
      tomSecretsMetadataEntry(
        vault.file,
      )?.getString(tomSecretsMaxAgeField)?.getText(),
    );
  }

  /// Sets the vault [store]'s maximum age of its secrets ([days] null: the
  /// default) in its metadata entry and saves it, so every device reads it.
  Future<void> setVaultMaxAgeDays(String store, int? days) async {
    final vault = _vaults[store];
    if (vault == null) throw StateError('$store is not open');
    final meta = tomSecretsMetadataEntry(vault.file);
    if (meta == null) throw StateError('$store has no metadata entry');
    if (days == null || days < 1) {
      meta.removeString(tomSecretsMaxAgeField);
    } else {
      meta.setString(tomSecretsMaxAgeField, PlainValue('$days'));
    }
    await save(store);
  }

  /// The indexed form of [ref] (its path, bindings and key), or null.
  TomSecretsIndexedEntry? indexedOf(TomSecretsEntryRef ref) =>
      resolution.indexed(ref.store, ref.uuid);

  /// Every unsettled conflict of the open vaults, one row per attribute.
  List<TomSecretsConflictRow> get conflictRows => [
    for (final v in _vaults.values) ...tomSecretsConflictRows(v.store, v.file),
  ];

  /// Writes [resolution] of [row] into its entry, takes the attribute off
  /// the conflict record (the record goes with its last one) and saves.
  Future<void> settleConflict(
    TomSecretsConflictRow row,
    TomSecretsConflictValue? resolution,
  ) => updateEntry(row.ref, (entry) {
    if (row.attribute != 'group') {
      tomSecretsWriteAttribute(entry, row.attribute, resolution);
    }
    tomSecretsSettleAttribute(entry, row.attribute);
  });

  /// A new overlay of [base] bound to [dimension] = [value]: a copy of the
  /// shared entry at `@<dimension>:<value>/<groups>/<title>` (the root
  /// placement, part-structure), saved; answers it.
  Future<TomSecretsEntryRef> createOverlay(
    TomSecretsEntryRef base,
    String dimension,
    String value,
  ) async {
    final indexed = indexedOf(base);
    final shared = entryOf(base);
    if (indexed == null || shared == null) {
      throw StateError('$base is not open');
    }
    final file = _vaults[base.store]!.file;
    var group = file.body.rootGroup;
    for (final name in [
      '$tomSecretsOverlayPrefix$dimension:$value',
      ...indexed.path.sublist(0, indexed.path.length - 1),
    ]) {
      group =
          group.groups.where((g) => g.name.get() == name).firstOrNull ??
          file.createGroup(parent: group, name: name);
    }
    final overlay = KdbxEntry.create(file, group);
    for (final MapEntry(:key, :value) in shared.stringEntries) {
      overlay.setString(key, switch (value) {
        final ProtectedValue p => ProtectedValue.fromString(p.getText()),
        _ => value,
      });
    }
    for (final MapEntry(:key, :value) in shared.binaryEntries) {
      overlay.createBinary(
        isProtected: value.isProtected,
        name: key.key,
        bytes: value.value,
      );
    }
    overlay.tags.set(shared.tags.get());
    overlay.times.expires.set(shared.times.expires.get());
    if (shared.times.expiryTime.get() case final at?) {
      overlay.times.expiryTime.set(at);
    }
    group.addEntry(overlay);
    await save(base.store);
    return TomSecretsEntryRef(base.store, overlay.uuid);
  }

  /// Sets [field] of [ref] to [text] (kept protected when it was, or when
  /// it is the password) and saves.
  Future<void> setField(TomSecretsEntryRef ref, String field, String text) =>
      updateEntry(ref, (entry) {
        final key = KdbxKey(field);
        final protected =
            entry.getString(key) is ProtectedValue ||
            key == KdbxKeyCommon.PASSWORD;
        entry.setString(
          key,
          protected ? ProtectedValue.fromString(text) : PlainValue(text),
        );
      });

  /// Imports [source] (part-password-manager, Import): each source vault
  /// into its [mappings] entry by vault id (default the first vault, group
  /// `<source>/<vault name>`), archived items only with [includeArchived].
  /// With [dryRun] nothing changes and the report is the preview; else the
  /// vaults written are saved through the service, and when a save is
  /// refused every vault is read again (the import is not half kept) and
  /// the admin error is thrown.
  Future<TomSecretsImportReport> importExport(
    TomSecretsImportSource source, {
    required Map<String, TomSecretsImportMapping> mappings,
    bool includeArchived = false,
    bool dryRun = false,
  }) async {
    final first = _vaults.values.firstOrNull;
    if (first == null) throw StateError('no vault is open');
    final targets = <String, TomSecretsImportTarget>{};
    final touched = <String>{};
    for (final v in source.vaults) {
      final m = mappings[v.id];
      final store = m?.store ?? first.store;
      final vault = _vaults[store];
      if (vault == null) throw StateError('$store is not open');
      targets[v.id] = TomSecretsImportTarget(
        vault.file,
        m?.group ?? [source.displayName, v.name],
      );
      touched.add(store);
    }
    final report = tomSecretsImport(
      source,
      file: first.file,
      targets: targets,
      includeArchived: includeArchived,
      dryRun: dryRun,
    );
    if (dryRun) return report;
    try {
      for (final store in touched) {
        await save(store);
      }
    } on TomSecretsAdminException {
      await load();
      rethrow;
    }
    return report;
  }

  /// Imports the KDBX file [source] into [store] as a new group [name]
  /// under the group path [parent] (part-password-manager, KeePass) and
  /// saves the vault; a refused save reads every vault again and throws.
  Future<TomSecretsKdbxImportResult> importKdbxAsGroup(
    KdbxFile source, {
    required String store,
    required String name,
    List<String> parent = const [],
  }) async {
    final vault = _vaults[store];
    if (vault == null) throw StateError('$store is not open');
    final result = tomSecretsImportKdbxAsGroup(
      vault.file,
      source,
      name: name,
      parent: parent,
    );
    await _saveImported(store);
    return result;
  }

  /// Merges the KDBX file [source], a copy of [store]'s vault edited
  /// elsewhere, into it entry by entry and saves the vault. Throws
  /// `TomMergeRefusedException` for a file of another vault (nothing
  /// changes).
  Future<TomSecretsMergeResult> importKdbxMerged(
    KdbxFile source, {
    required String store,
  }) async {
    final vault = _vaults[store];
    if (vault == null) throw StateError('$store is not open');
    final result = tomSecretsImportKdbxMerged(vault.file, source);
    await _saveImported(store);
    return result;
  }

  Future<void> _saveImported(String store) async {
    try {
      await save(store);
    } on TomSecretsAdminException {
      await load();
      rethrow;
    }
  }

  /// Sets when the key file and repository key of [store] are due for
  /// rotation (DP-85): the primary's `tsm.keys-due`, else the Expires of the
  /// vault's entry in the primary; saves the primary. The service reminds
  /// of the new date after its next refresh.
  Future<void> setVaultKeysDue(String store, DateTime due) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final at = due.toUtc();
    if (store == primary.store) {
      final m = TomSecretsMetadata.read(primary.file);
      TomSecretsMetadata(
        format: m.format,
        store: m.store,
        kind: m.kind,
        purpose: m.purpose,
        binding: m.binding,
        configYaml: m.configYaml,
        keysDue: at,
        sshConfirm: m.sshConfirm,
        githubAppClientId: m.githubAppClientId,
      ).writeTo(primary.file);
    } else {
      final list = TomSecretsPrimaryVaults(primary.file);
      final keys = list.byName(store);
      if (keys == null) throw StateError('the primary lists no $store');
      // copyWith keeps a guided rotation's next and previous keys.
      list.put(keys.copyWith(expires: at));
    }
    await save(primary.store);
  }

  /// Rotates the keys of [store] by hand (part-key-rotation) as [rotation]
  /// says, through the service (DP-13):
  ///
  /// 1. makes the new keys: a master password given, a new key file, a new
  ///    repository key (for a `.tsmx` vault: every vault of the same
  ///    repository under the same key, and the primary when it is one of
  ///    them, is re-encrypted with a single slot for the new key);
  /// 2. writes them into the primary: each affected vault's entry with
  ///    Expires = now + `vaultKeyAgeMonths`, for the primary its metadata's
  ///    `tsm.keys-due` = now + `primaryKeyAgeMonths`; saves the primary
  ///    (re-keyed, carrying its new keys, when its own keys change);
  /// 3. saves every affected vault re-keyed (the service takes the keys from
  ///    the primary);
  /// 4. cuts the history of every `github:` repository written (retention
  ///    0), so no commit keeps a file under the old keys.
  ///
  /// Answers the new key material for the user's recovery copies. Throws
  /// [ArgumentError] for a rotation that changes nothing or leaves a vault
  /// with neither a password nor a key file, or a new repository key for a
  /// vault without outer encryption; `TomSecretsAdminException` when a save
  /// is refused. A failure after the primary was saved leaves the vaults
  /// not yet re-keyed served with their old keys: [pendingRotations] names
  /// them and [finishRotations] makes their re-keyed saves.
  Future<TomSecretsRotated> rotateKeys(
    String store,
    TomSecretsKeyChanges rotation, {
    DateTime? now,
  }) async {
    if (rotation.isEmpty) {
      throw ArgumentError.value(rotation, 'rotation', 'changes nothing');
    }
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final guided = guidedRotationOf(store);
    if (guided != null) {
      // Its keys are the guided rotation's until it finishes or is
      // cancelled (part-key-rotation).
      throw TomSecretsRotationRefused(
        tomSecretsRef(
          'rotate.refusals.guidedRunsMessage',
          params: {'target': guided.target},
        ),
        'a guided rotation of ${guided.target} runs: finish or cancel it '
        'first',
        guided,
      );
    }
    final at = (now ?? DateTime.now()).toUtc();
    final list = TomSecretsPrimaryVaults(primary.file);
    final isPrimary = store == primary.store;
    final listed = isPrimary ? null : list.byName(store);
    if (!isPrimary && listed == null) {
      throw StateError('the primary lists no $store');
    }
    final held = await _heldKeys([primary.store, if (!isPrimary) store]);
    final old = held[store]!;
    final location = isPrimary ? primary.location : listed!.locator;

    // 1. The new keys. After an OS unlock the service holds the primary's
    // composite key, not its password: a rotation that keeps the password
    // keeps the composite key, unless the key file changes, which needs the
    // password itself.
    final password = rotation.password ?? old['password'] as String?;
    final keptComposite =
        isPrimary && rotation.password == null && old['compositeKey'] is String;
    if (keptComposite && rotation.keyFile != TomSecretsKeyFileChange.keep) {
      throw TomSecretsStateRefused(
        tomSecretsRef('rotate.refusals.keyFileKeepsPasswordMessage'),
        'changing the key file keeps the master password, which the OS '
        'unlock does not hold',
      );
    }
    final oldKeyFile = old['keyFile'] is String
        ? base64.decode(old['keyFile']! as String)
        : null;
    final newKeyFile = rotation.keyFile == TomSecretsKeyFileChange.renew
        ? TomSecretsKeyFile.generate().toBytes()
        : null;
    final keyFile = switch (rotation.keyFile) {
      TomSecretsKeyFileChange.keep => oldKeyFile,
      TomSecretsKeyFileChange.renew => newKeyFile,
      TomSecretsKeyFileChange.remove => null,
    };
    if (!keptComposite &&
        (password == null || password.isEmpty) &&
        keyFile == null) {
      throw TomSecretsArgumentRefused(
        tomSecretsRef('rotate.refusals.noPasswordOrKeyFileMessage'),
        rotation,
        'rotation',
        'a vault needs a master password or a key file',
      );
    }
    final oldOuter = old['outerKey'] as String?;
    final outer = location.endsWith(tomSecretsOuterSuffix);
    if ((rotation.newRepositoryKey || rotation.cipher != null) &&
        (!outer || oldOuter == null)) {
      throw TomSecretsArgumentRefused(
        tomSecretsRef(
          'session.refusals.notOuterMessage',
          params: {'store': store},
        ),
        rotation,
        'rotation',
        '$store is not outer encrypted',
      );
    }
    final newOuter = rotation.newRepositoryKey
        ? TomSecretsRepositoryKey.generate().toBase64()
        : null;

    // The vaults a new repository key re-encrypts: every one of the same
    // repository under the same key.
    final repository = tomSecretsRepositoryOf(location);
    final others = <String>[
      if (rotation.newRepositoryKey)
        for (final v in list.list())
          if (v.name != store &&
              v.outerKey == oldOuter &&
              tomSecretsRepositoryOf(v.locator) == repository)
            v.name,
    ];
    final primaryAffected =
        isPrimary ||
        (rotation.newRepositoryKey &&
            held[primary.store]!['outerKey'] == oldOuter &&
            tomSecretsRepositoryOf(primary.location) == repository);
    final further = [if (!isPrimary) store, ...others];
    final opened = <String>[];
    for (final name in further) {
      if (_vaultOf(name) == null) {
        await openUnserved(name);
        opened.add(name);
      }
    }

    // 2. Into the primary.
    final device = await _deviceSettings();
    for (final name in further) {
      final entry = list.byName(name)!;
      final target = name == store;
      list.put(
        TomSecretsVaultKeys(
          name: entry.name,
          locator: entry.locator,
          password: target ? password : entry.password,
          keyFile: target ? keyFile : entry.keyFile,
          outerKey: newOuter ?? entry.outerKey,
          githubToken: entry.githubToken,
          githubTokenExpires: entry.githubTokenExpires,
          expires: tomSecretsAddMonths(at, device.vaultKeyAgeMonths),
        ),
      );
    }
    Map<String, Object?>? primaryKeys;
    if (primaryAffected) {
      final m = TomSecretsMetadata.read(primary.file);
      TomSecretsMetadata(
        format: m.format,
        store: m.store,
        kind: m.kind,
        purpose: m.purpose,
        binding: m.binding,
        configYaml: m.configYaml,
        keysDue: tomSecretsAddMonths(at, device.primaryKeyAgeMonths),
        sshConfirm: m.sshConfirm,
        githubAppClientId: m.githubAppClientId,
      ).writeTo(primary.file);
      final keys = held[primary.store]!;
      // The primary's own keys unchanged (another vault rotated, or only its
      // repository key): its held keys, a composite key included.
      final unchanged = !isPrimary || keptComposite;
      if (unchanged) {
        primary.file.credentials = _credentialsOf(keys);
      } else {
        primary.file.credentials = tomSecretsVaultCredentials(
          password: password,
          keyFile: keyFile,
        );
      }
      if (newOuter != null) primary.outerKey = newOuter;
      if (rotation.cipher != null) primary.cipher = rotation.cipher;
      primaryKeys = {
        ...(unchanged
            ? _heldKeysWire(keys)
            : {
                'password': password ?? '',
                if (keyFile != null) 'keyFile': base64.encode(keyFile),
              }),
        'outerKey': ?primary.outerKey,
      };
    }
    await save(primary.store, keys: primaryKeys);

    // 3. The vaults, re-keyed.
    final rekeyed = [if (primaryAffected) primary.store];
    for (final name in further) {
      final vault = _vaultOf(name)!;
      final keys = list.byName(name)!;
      vault.file.credentials = tomSecretsVaultCredentials(
        password: keys.password,
        keyFile: keys.keyFile == null
            ? null
            : Uint8List.fromList(keys.keyFile!),
      );
      if (newOuter != null) vault.outerKey = newOuter;
      if (rotation.cipher != null) vault.cipher = rotation.cipher;
      await save(name);
      rekeyed.add(name);
    }
    for (final name in opened) {
      closeEditOnly(name);
    }

    // 4. The history of the repositories written.
    final compacted = <String>[];
    final failures = <String, String>{};
    final repositories = {
      for (final name in rekeyed)
        ?tomSecretsGitHubRepositoryOf(
          name == primary.store ? primary.location : list.byName(name)!.locator,
        ),
    };
    for (final slug in repositories) {
      try {
        await _request('compact', {
          'repository': slug,
          'retentionDays': 0,
        });
        compacted.add(slug);
      } on TomSecretsAdminException catch (e) {
        failures[slug] = e.message;
      }
    }
    return TomSecretsRotated(
      store: store,
      primary: primary.store,
      rekeyed: rekeyed,
      keyFile: newKeyFile,
      repositoryKey: newOuter,
      compacted: compacted,
      compactFailures: failures,
    );
  }

  /// The emergency sheet of the primary (BP-37) as the keys are now: the
  /// primary's key file and repository key as the service holds them, every
  /// further vault the primary lists with its key file and repository key,
  /// and the outer cipher of each file open here. No password is read into
  /// it.
  Future<TomSecretsEmergencySheet> emergencySheet({
    Map<String, TomSecretsSlotKeyPair> recoveryKeys = const {},
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final keys = (await _heldKeys([primary.store]))[primary.store]!;
    final keyFile = keys['keyFile'];
    final listed = TomSecretsPrimaryVaults(primary.file).list();
    return TomSecretsEmergencySheet.of(
      primaryName: primary.store,
      primaryLocator: primary.location,
      primaryKeyFile: keyFile is String ? base64.decode(keyFile) : null,
      primaryOuterKey: keys['outerKey'] as String?,
      primaryCipher: primary.cipher,
      listed: listed,
      ciphers: {for (final v in listed) v.name: _vaultOf(v.name)?.cipher},
      recoveryKeys: recoveryKeys,
    );
  }

  /// **[C]** The outer format of the `.tsmx` vault [store] as this app
  /// holds it (1 or 2), or null for a plain `.kdbx` or a vault not
  /// open here.
  int? outerFormatOf(String store) {
    final vault = _vaultOf(store);
    if (vault == null || !vault.location.endsWith(tomSecretsOuterSuffix)) {
      return null;
    }
    return vault.recovery == null ? 1 : 2;
  }

  /// **[C]** "Use per-device keys": writes the `.tsmx` vault
  /// [store] in format 2, a slot for every device whose record names a slot
  /// key and for a new recovery key, re-keyed through the service. The
  /// repository key stays in the vault's keys (the move back takes it). The
  /// primary's entry (or, for the primary, the keys the service keeps) names
  /// the recovery key. Answers the recovery key pair: its secret is on the
  /// emergency sheet only, and nowhere else. Throws [ArgumentError] for a
  /// vault without outer encryption or one in format 2 already.
  Future<TomSecretsSlotKeyPair> useDeviceKeys(String store) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final vault = _vaultOf(store);
    if (vault == null) throw StateError('$store is not open');
    if (outerFormatOf(store) != 1) {
      throw ArgumentError.value(store, 'store', 'not a format-1 .tsmx vault');
    }
    await _vaultKeys(); // the devices of the moment
    final recovery = await TomSecretsSlotKeyPair.generate();
    final item = TomSecretsOuterKeyText.recoveryItem(
      recovery.publicKey.toBase64(),
    );
    await _rekeyOuter(store, (outer) => tomSecretsJoinOuterKeys([outer, item]));
    return recovery;
  }

  /// **[C]** "Back to the shared key": writes the format-2 vault
  /// [store] in format 1 again, one slot for its repository key alone (the
  /// one it had, which every device holds), re-keyed through the service,
  /// and cuts the history of its GitHub repository (retention 0). Answers
  /// the repositories cut. Throws [ArgumentError] for a vault not in format
  /// 2 or without a repository key.
  Future<List<String>> useSharedKey(String store) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    if (outerFormatOf(store) != 2) {
      throw ArgumentError.value(store, 'store', 'not a format-2 vault');
    }
    final shared = await _rekeyOuter(store, (outer) {
      final key = tomSecretsOuterKeyList(outer).firstOrNull;
      if (key == null) {
        throw ArgumentError.value(store, 'store', 'no repository key held');
      }
      return key;
    }, format1: true);
    final slug = tomSecretsGitHubRepositoryOf(shared);
    if (slug == null) return const [];
    await _request('compact', {
      'repository': slug,
      'retentionDays': 0,
    });
    return [slug];
  }

  /// Writes [store] again under the outer key text [change] makes of the
  /// one it has ([format1]: a write back to format 1), its new text kept
  /// in the primary's entry (or, for the primary, carried by its save's
  /// `keys`). Answers the vault's locator.
  Future<String> _rekeyOuter(
    String store,
    String? Function(String? outer) change, {
    bool format1 = false,
  }) async {
    final primary = _vaults.values.firstOrNull!;
    final vault = _vaultOf(store)!;
    final isPrimary = store == primary.store;
    final held = await _heldKeys([primary.store, if (!isPrimary) store]);
    final list = TomSecretsPrimaryVaults(primary.file);
    final listed = isPrimary ? null : list.byName(store);
    final current = isPrimary
        ? held[store]!['outerKey'] as String?
        : listed!.outerKey;
    final next = change(current);
    vault.outerKey = format1
        ? tomSecretsJoinOuterKeys([TomSecretsOuterKeyText.format1Item, next])
        : next;
    vault.recovery = null;
    if (isPrimary) {
      await save(
        store,
        keys: {..._heldKeysWire(held[store]!), 'outerKey': next},
      );
    } else {
      list.put(listed!.copyWith(outerKey: next));
      await save(primary.store);
      await save(store);
    }
    // The vault as written: its format and recovery key read back.
    vault.outerKey = next;
    await _reopen(store);
    return isPrimary ? primary.location : listed!.locator;
  }

  /// The repository keys the vaults in [store]'s repository already use
  /// (the primary's included), each with the vaults under it: what adding
  /// the outer encryption to [store] may take instead of a new key.
  Future<List<TomSecretsKnownRepositoryKey>> repositoryKeysFor(
    String store,
  ) async {
    final vault = _vaultOf(store);
    if (vault == null) return const [];
    return repositoryKeysAt(vault.location, except: store);
  }

  /// The repository keys the vaults in [location]'s repository already use
  /// (the primary's included, [except] left out), each with the vaults
  /// under it: what a vault outer encrypted there may take instead of a new
  /// key.
  Future<List<TomSecretsKnownRepositoryKey>> repositoryKeysAt(
    String location, {
    String? except,
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return const [];
    final store = except;
    final repository = tomSecretsRepositoryOf(location);
    final byKey = <String, List<String>>{};
    void take(String name, String locator, String? key) {
      if (key == null || name == store) return;
      if (tomSecretsRepositoryOf(locator) != repository) return;
      (byKey[key] ??= []).add(name);
    }

    final held = (await _heldKeys([primary.store]))[primary.store]!;
    take(primary.store, primary.location, held['outerKey'] as String?);
    for (final v in TomSecretsPrimaryVaults(primary.file).list()) {
      take(v.name, v.locator, v.outerKey);
    }
    return [
      for (final MapEntry(:key, :value) in byKey.entries)
        (
          keyId: TomSecretsRepositoryKey.fromBase64(key).keyIdHex,
          key: key,
          vaults: value,
        ),
    ];
  }

  /// Adds ([add]) or removes the outer encryption of [store] through the
  /// service (`vault.move`, protocol.md 6.4): the vault moves to its locator
  /// with `.kdbx.tsmx` added or removed, encrypted under [outerKey] (a key
  /// another vault of the repository uses, [repositoryKeysFor]) or a new
  /// repository key, with [cipher]; its other keys stay. Then the vaults are
  /// read again and the `github:` repository's history is cut (retention
  /// 0), so no commit keeps the file without the outer layer. Throws
  /// [StateError] for a vault not served here and [ArgumentError] when it
  /// already is as asked; `TomSecretsAdminException` when the service
  /// refuses.
  Future<TomSecretsOuterMoved> moveOuter(
    String store, {
    required bool add,
    String? outerKey,
    TomSecretsOuterCipher cipher = TomSecretsOuterCipher.xchacha20Poly1305,
  }) async {
    final vault = _vaults[store];
    if (vault == null) {
      throw StateError('$store is not served on this machine');
    }
    final from = vault.location;
    if (add == from.endsWith(tomSecretsOuterSuffix)) {
      throw TomSecretsArgumentRefused(
        tomSecretsRef(
          add
              ? tomSecretsId('rotate.refusals.outerAlreadyMessage')
              : tomSecretsId('rotate.refusals.noOuterMessage'),
          params: {'store': store},
        ),
        add,
        'add',
        add
            ? '$store is outer encrypted already'
            : '$store has no outer '
                  'encryption',
      );
    }
    final to = add
        ? '$from$tomSecretsOuterSuffix'
        : from.substring(0, from.length - tomSecretsOuterSuffix.length);
    final key = add
        ? (outerKey ?? TomSecretsRepositoryKey.generate().toBase64())
        : null;
    final held = (await _heldKeys([store]))[store]!;
    final bytes = await tomSecretsEncodeStored(
      to,
      vault.file,
      outerKey: key,
      cipher: cipher,
      slots: _slots,
    );
    _ownSaves.add(store);
    try {
      await _request('vault.move', {
        'store': store,
        'location': to,
        'bytes': base64.encode(bytes),
        'baseRevision': vault.revision,
        'keys': {..._heldKeysWire(held), 'outerKey': ?key},
      });
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      _ownSaves.remove(store);
    }
    await load();
    final compacted = <String>[];
    final failures = <String, String>{};
    final slug = tomSecretsGitHubRepositoryOf(to);
    if (slug != null) {
      try {
        await _request('compact', {
          'repository': slug,
          'retentionDays': 0,
        });
        compacted.add(slug);
      } on TomSecretsAdminException catch (e) {
        failures[slug] = e.message;
      }
    }
    return TomSecretsOuterMoved(
      store: store,
      from: from,
      to: to,
      repositoryKey: add && outerKey == null ? key : null,
      reusedKeyId: outerKey == null
          ? null
          : TomSecretsRepositoryKey.fromBase64(outerKey).keyIdHex,
      compacted: compacted,
      compactFailures: failures,
    );
  }

  /// Makes the new, empty vault file of [createVault]: `tomSecretsNewVault`
  /// with its default Argon2id; a test passes a lighter one.
  @visibleForTesting
  KdbxFile Function(String password, Uint8List? keyFile, String name)
  newVaultFile = (password, keyFile, name) => tomSecretsNewVault(
    tomSecretsVaultCredentials(password: password, keyFile: keyFile),
    name,
  );

  /// Creates the further vault [spec] names beside the primary through the
  /// service (`vault.create`, protocol.md 6.4): a new, empty vault (KDBX
  /// 4.1, Argon2id, through [newVaultFile]) with its metadata (the store name, its
  /// kind, a system vault's environment binding, the purpose), under its
  /// master password (given, or generated) and key file (none, the
  /// primary's, or a new one), and for an outer-encrypted vault under the
  /// repository key chosen or a new one. The service writes it where it
  /// lives and lists it in the primary with its keys, due for rotation after
  /// `vaultKeyAgeMonths`; then the vaults are read again. Answers the new key
  /// material for the user's recovery copies. Throws [ArgumentError] for a
  /// name in use or a place that cannot be named, [StateError] when no
  /// primary is open, `TomSecretsAdminException` when the service refuses.
  Future<TomSecretsVaultCreated> createVault(
    TomSecretsNewVaultSpec spec, {
    DateTime? now,
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final name = spec.name;
    final taken = {
      ..._vaults.keys,
      for (final u in _unserved) u.store,
      for (final v in TomSecretsPrimaryVaults(primary.file).list()) v.name,
    };
    if (taken.contains(name)) {
      throw TomSecretsNewVaultRefused(
        tomSecretsRef(
          'newVault.create.nameTakenMessage',
          params: {'name': name},
        ),
        name,
        'name',
        'a vault $name exists already',
      );
    }
    final location = tomSecretsNewVaultLocation(spec, primary.location);
    final held = (await _heldKeys([primary.store]))[primary.store]!;
    final primaryKeyFile = held['keyFile'] as String?;
    if (spec.keyFile == TomSecretsNewKeyFile.primary &&
        primaryKeyFile == null) {
      throw TomSecretsNewVaultRefused(
        tomSecretsRef('newVault.create.noPrimaryKeyFileMessage'),
        spec.keyFile,
        'keyFile',
        'the primary has no key file',
      );
    }
    final generated = spec.password == null || spec.password!.isEmpty;
    final password = generated
        ? TomSecretsPasswordGenerator().generate(
            TomSecretsPasswordPolicy(length: 32),
          )
        : spec.password!;
    final newKeyFile = spec.keyFile == TomSecretsNewKeyFile.generate
        ? TomSecretsKeyFile.generate().toBytes()
        : null;
    final keyFile = switch (spec.keyFile) {
      TomSecretsNewKeyFile.none => null,
      TomSecretsNewKeyFile.primary => base64.decode(primaryKeyFile!),
      TomSecretsNewKeyFile.generate => newKeyFile,
    };
    final newOuter = spec.outer && spec.repositoryKey == null
        ? TomSecretsRepositoryKey.generate().toBase64()
        : null;
    final outerKey = spec.outer ? (spec.repositoryKey ?? newOuter) : null;
    final file = newVaultFile(password, keyFile, name);
    final purpose = spec.purpose?.trim();
    TomSecretsMetadata(
      store: name,
      kind: spec.kind,
      purpose: purpose == null || purpose.isEmpty ? null : purpose,
      binding: spec.binding,
      development: spec.kind == TomSecretsVaultKind.development
          ? spec.development
          : null,
    ).writeTo(file);
    final bytes = await tomSecretsEncodeStored(
      location,
      file,
      outerKey: outerKey,
      cipher: spec.cipher,
      slots: _slots,
    );
    final device = await _deviceSettings();
    final at = (now ?? DateTime.now()).toUtc();
    final token = spec.githubToken?.trim();
    try {
      await _request('vault.create', {
        'store': name,
        'location': location,
        'bytes': base64.encode(bytes),
        'keys': {
          'password': password,
          if (keyFile != null) 'keyFile': base64.encode(keyFile),
          'outerKey': ?outerKey,
        },
        if (token != null && token.isNotEmpty) 'githubToken': token,
        if (spec.place == TomSecretsNewVaultPlace.tsmServer)
          'serverIdentity': spec.serverIdentity,
        'keysDue': tomSecretsAddMonths(
          at,
          device.vaultKeyAgeMonths,
        ).toIso8601String(),
      });
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
    await load();
    return TomSecretsVaultCreated(
      store: name,
      location: location,
      keyFile: newKeyFile,
      repositoryKey: newOuter,
      passwordGenerated: generated,
    );
  }

  /// **[D]** Moves the further vault [store] to [location] on another
  /// backend (`vault.relocate`, protocol.md 6.4): the service writes the
  /// file it holds there, then the primary's entry names the new place; the
  /// old copy stays until [dropVaultCopy]. [githubToken] is a `github:`
  /// target's token the keychain does not hold, [serverIdentity] a `tsm:`
  /// target's server key whose words the user compared. Answers the old
  /// place, or null when the service named none. Throws
  /// `TomSecretsAdminException` when the service refuses.
  Future<String?> relocateVault(
    String store,
    String location, {
    String? githubToken,
    String? serverIdentity,
  }) async {
    final token = githubToken?.trim();
    // **[D]** A shared vault takes its recipients file along, written for
    // the new place: on a tsm server with a key of its own there, off one
    // without it.
    Map<String, Object?> shared = const {};
    if (kindOf(store) == TomSecretsVaultKind.shared) {
      final read = await readSharedVault(store: store);
      final toServer = location.startsWith('tsm:');
      final server = toServer && serverIdentity != null
          ? tomSecretsNewSharedVaultServer(serverIdentity)
          : null;
      final next = read.keys.withServer(server);
      try {
        shared = {
          'recipients': base64.encode(
            await tomSecretsWriteRecipientsFile(next),
          ),
          if (server != null)
            'sharedKey': {'device': server.device, 'seeds': server.seeds},
        };
      } finally {
        read.keys.dispose();
        next.dispose();
      }
    }
    final answer = await _request('vault.relocate', {
      'store': store,
      'location': location,
      'keepSource': true,
      if (token != null && token.isNotEmpty) 'githubToken': token,
      'serverIdentity': ?serverIdentity,
      ...shared,
    });
    await load();
    return answer['previous'] as String?;
  }

  /// **[D]** The mirror on GitHub the primary lists for the `tsm:` vault
  /// [store] (`tsm.mirror`, protocol.md 6.17), or null.
  String? mirrorOf(String store) {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return null;
    return TomSecretsPrimaryVaults(primary.file).byName(store)?.mirror;
  }

  /// **[D]** Sets the mirror of [store] to the `github:` locator [mirror],
  /// or removes it (null) (`vault.mirror`); answers the mirror's state after
  /// its first push (`current`, `pending`, ...), null when removed.
  Future<String?> setMirror(String store, String? mirror) async {
    final answer = await _request('vault.mirror', {
      'store': store,
      'mirror': mirror,
    });
    await load();
    return (answer['mirror'] as Map?)?['state'] as String?;
  }

  /// **[D]** "Restore the server from the mirror"
  /// (`vault.restoreFromMirror`): onto the vault's own server, or with
  /// [location] and [serverIdentity] onto a realm of another server (the
  /// old one and its keys lost). Answers the version restored and the new
  /// location when it moved.
  Future<({int version, String? location})> restoreFromMirror(
    String store, {
    String? location,
    String? serverIdentity,
  }) async {
    final answer = await _request('vault.restoreFromMirror', {
      'store': store,
      'location': ?location,
      'serverIdentity': ?serverIdentity,
    });
    await load();
    return (
      version: answer['version']! as int,
      location: answer['location'] as String?,
    );
  }

  /// **[D]** Removes the copy a [relocateVault] left at [location]
  /// (`vault.dropCopy`), once the user confirmed.
  Future<void> dropVaultCopy(String location) =>
      _request('vault.dropCopy', {'location': location});

  /// **[D]** The backend of [store] (`file`, `github`, `tsm`): from where
  /// the open vault lives, else from the location the primary lists for
  /// it; null when it is neither open nor listed.
  String? backendOf(String store) {
    if (_vaults[store] case final open?) {
      return tomSecretsBackendOfLocation(open.location);
    }
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return null;
    final listed = TomSecretsPrimaryVaults(primary.file).byName(store);
    return listed == null ? null : tomSecretsBackendOfLocation(listed.locator);
  }

  /// The vaults the primary lists with other keys than the service holds:
  /// a rotation whose re-keyed save failed (or was made elsewhere and not
  /// finished). [finishRotations] completes them.
  Future<List<TomSecretsPendingRotation>> pendingRotations() async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return const [];
    final listed = TomSecretsPrimaryVaults(primary.file).list();
    if (listed.isEmpty) return const [];
    final held = await _heldKeys([for (final v in listed) v.name]);
    return [
      for (final v in listed)
        if (held[v.name] != null && !_sameKeys(v, held[v.name]!))
          (store: v.name, location: v.locator),
    ];
  }

  /// Saves every vault of [pendingRotations] re-keyed with the keys the
  /// primary lists for it; answers the vaults written.
  Future<List<String>> finishRotations() async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return const [];
    final list = TomSecretsPrimaryVaults(primary.file);
    final done = <String>[];
    for (final pending in await pendingRotations()) {
      final name = pending.store;
      final opened = _vaultOf(name) == null;
      final vault = _vaultOf(name) ?? await openUnserved(name);
      final keys = list.byName(name)!;
      vault.file.credentials = tomSecretsVaultCredentials(
        password: keys.password,
        keyFile: keys.keyFile == null
            ? null
            : Uint8List.fromList(keys.keyFile!),
      );
      vault.outerKey = keys.outerKey;
      await save(name);
      if (opened) closeEditOnly(name);
      done.add(name);
    }
    return done;
  }

  static bool _sameKeys(TomSecretsVaultKeys listed, Map<String, Object?> held) {
    final keyFile = held['keyFile'];
    final listedKeyFile = listed.keyFile == null
        ? null
        : base64.encode(listed.keyFile!);
    final composite = held['compositeKey'];
    if (composite is String) {
      // Opened with an OS unlock's composite key: the same key when the
      // listed password and key file make it.
      final listedComposite = tomSecretsCompositeKey(
        password: listed.password,
        keyFile: listed.keyFile == null
            ? null
            : Uint8List.fromList(listed.keyFile!),
      );
      return base64.encode(listedComposite) == composite &&
          listed.outerKey == held['outerKey'];
    }
    return listed.password == held['password'] &&
        listed.outerKey == held['outerKey'] &&
        listedKeyFile == keyFile;
  }

  /// The credentials of the keys the service holds (`vaultKeys`): an OS
  /// unlock's `compositeKey` (protocol.md 6.4), else the password and key
  /// file.
  static Credentials _credentialsOf(Map<String, Object?> keys) {
    final composite = keys['compositeKey'];
    final keyFile = keys['keyFile'];
    return tomSecretsVaultCredentials(
      password: keys['password'] as String?,
      keyFile: keyFile is String ? base64.decode(keyFile) : null,
      compositeKey: composite is String ? base64.decode(composite) : null,
    );
  }

  /// The primary's `keys` for `save` and `vault.move` as the service holds
  /// them: after an OS unlock the composite key in place of the password
  /// (protocol.md 6.4), the key file beside it for the keychain.
  static Map<String, Object?> _heldKeysWire(Map<String, Object?> held) =>
      held['compositeKey'] is String
      ? {'compositeKey': held['compositeKey'], 'keyFile': ?held['keyFile']}
      : {
          'password': held['password'] as String? ?? '',
          'keyFile': ?held['keyFile'],
        };

  /// **[C]** This device's slot secret and the devices a format-2 write
  /// carries, as the last `vaultKeySet` named them: every decode
  /// and encode of a `.tsmx` file takes them.
  final TomSecretsSlotDirectory _slots = TomSecretsSlotDirectory();

  /// `vaultKeys` with [args]; its `slots` go into [_slots].
  Future<Map<String, Object?>> _vaultKeys([
    Map<String, Object?> args = const {},
  ]) async {
    final set = await _request('vaultKeys', args);
    final slots = (set['slots'] as Map?)?.cast<String, Object?>();
    if (slots != null) {
      final self = slots['self'];
      if (self is String) _slots.selfSecret = base64.decode(self);
      _slots.devices = [
        for (final d in (slots['devices'] as List? ?? const []))
          TomSecretsSlotPublicKey.fromBase64('$d'),
      ];
      // The servers in server mode, each for the vaults it serves.
      _slots.scoped = {
        for (final MapEntry(:key, :value)
            in ((slots['scoped'] as Map?) ?? const {}).entries)
          '$key': [
            for (final d in value as List)
              TomSecretsSlotPublicKey.fromBase64('$d'),
          ],
      };
    }
    return set;
  }

  /// The keys the service holds for [stores] (`vaultKeys`), by store.
  Future<Map<String, Map<String, Object?>>> _heldKeys(
    List<String> stores,
  ) async {
    final set = await _vaultKeys({'stores': stores});
    return {
      for (final s in (set['stores'] as List).cast<Map>())
        s['store'] as String: (s['keys'] as Map? ?? const {})
            .cast<String, Object?>(),
    };
  }

  Future<TomSecretsDeviceSettings> _deviceSettings() async {
    final answer = await _request('settings.get');
    return TomSecretsDeviceSettings.fromJson(
      (answer['device'] as Map? ?? const {}).cast<String, Object?>(),
    );
  }

  /// The shared configuration's YAML (`tsm.config` in the primary's
  /// metadata entry, BP-43), or null when the primary has none.
  String? get sharedConfigYaml {
    final primary = _vaults.values.firstOrNull;
    return primary == null
        ? null
        : TomSecretsMetadata.read(primary.file).configYaml;
  }

  /// Writes [yaml] as the shared configuration into the primary and saves
  /// it (every device reads it from there). Throws
  /// `TomSecretsConfigException` when it does not read, before anything is
  /// written; an empty text removes it (the built-in dimensions apply).
  Future<void> saveSharedConfig(String yaml) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final text = yaml.trim();
    if (text.isNotEmpty) TomSecretsConfig.parse(text);
    final m = TomSecretsMetadata.read(primary.file);
    TomSecretsMetadata(
      format: m.format,
      store: m.store,
      kind: m.kind,
      purpose: m.purpose,
      binding: m.binding,
      configYaml: text.isEmpty ? null : '$text\n',
      keysDue: m.keysDue,
      sshConfirm: m.sshConfirm,
      githubAppClientId: m.githubAppClientId,
    ).writeTo(primary.file);
    await save(primary.store);
  }

  /// The vaults the primary lists that this machine does not serve.
  List<TomSecretsUnservedVault> get unserved => _unserved;

  /// The vaults not served that are open for editing (Environments), in the
  /// order they were opened. They take no part in the index or resolution.
  List<TomSecretsOpenVault> get editOnly => _editOnly.values.toList();

  /// Whether [store] is a vault not served, open for editing.
  bool isEditOnly(String store) => _editOnly.containsKey(store);

  /// Opens the vault not served [store] for editing through the service:
  /// its keys (`vaultKeys` naming it) and the copy the service reads from its
  /// location (`vaultFile`); its saves go through the service like every
  /// other (`save`). Throws `TomSecretsAdminException` (`needs_unlock`,
  /// `offline`, `token_expired`, `unavailable`, `not_found`).
  Future<TomSecretsOpenVault> openUnserved(String store) async {
    final set = await _vaultKeys({
      'stores': [store],
    });
    final s = (set['stores'] as List).cast<Map>().single;
    final vault = await _open(
      store,
      (s['keys'] as Map? ?? const {}).cast<String, Object?>(),
    );
    _editOnly[store] = vault;
    _resolution = null;
    notifyListeners();
    return vault;
  }

  /// Closes the vault not served [store] (its saves are written already).
  void closeEditOnly(String store) {
    _editOnly.remove(store);
    notifyListeners();
  }

  /// The search over every open vault.
  String get query => _query;
  set query(String value) {
    _query = value;
    notifyListeners();
  }

  /// The list view's tag filter.
  String? get filterTag => _filterTag;
  set filterTag(String? value) {
    _filterTag = value;
    notifyListeners();
  }

  /// The list view's type filter.
  TomSecretsEntryType? get filterType => _filterType;
  set filterType(TomSecretsEntryType? value) {
    _filterType = value;
    notifyListeners();
  }

  /// The list view's vault filter.
  String? get filterStore => _filterStore;
  set filterStore(String? value) {
    _filterStore = value;
    notifyListeners();
  }

  /// The tree view's selected vault and group.
  String? get selectedStore => _selectedStore;

  /// The selected group (null: the vault's root).
  KdbxUuid? get selectedGroup => _selectedGroup;

  /// Selects [group] of [store] in the tree view.
  void selectGroup(String store, KdbxUuid? group) {
    _selectedStore = store;
    _selectedGroup = group;
    _marked.clear();
    notifyListeners();
  }

  /// The entry open in the details pane.
  TomSecretsEntryRef? get selectedEntry => _selectedEntry;
  set selectedEntry(TomSecretsEntryRef? value) {
    _selectedEntry = value;
    _changedElsewhere = null;
    notifyListeners();
  }

  /// The entries marked for a multi-select action.
  Set<TomSecretsEntryRef> get marked => Set.unmodifiable(_marked);

  /// Marks or unmarks [ref]; the product's own entries are never marked
  /// (no action on marked entries applies to them).
  void toggleMarked(TomSecretsEntryRef ref) {
    if (isProductEntry(ref)) return;
    if (!_marked.remove(ref)) _marked.add(ref);
    notifyListeners();
  }

  /// Clears the marks.
  void clearMarked() {
    _marked.clear();
    notifyListeners();
  }

  /// The entry open in the editor changed elsewhere (`store_changed`) and
  /// was reloaded: the editor shows a banner.
  TomSecretsEntryRef? get changedElsewhere => _changedElsewhere;

  /// Counts the index's rebuilds: it changes whenever the open vaults or
  /// their entries do (a load, a save, a change elsewhere, the lock).
  int get indexRevision => _indexRevision;
  int _indexRevision = 0;

  /// Every entry of the open vaults outside the overlay groups, the
  /// recycle bin and the product's own groups.
  List<TomSecretsEntryView> get index =>
      _index.where((e) => !e.inRecycleBin && !e.isProduct).toList();

  /// Whether the browser shows the product's own groups and entries
  /// ([tomSecretsIsProductPath], each vault's metadata entry), read-only.
  /// Off at every start and after a lock; turning it off leaves a
  /// selection inside them.
  bool get showProductGroups => _showProductGroups;
  set showProductGroups(bool value) {
    if (value == _showProductGroups) return;
    _showProductGroups = value;
    if (!value) {
      if (_selectedEntry case final ref? when isProductEntry(ref)) {
        _selectedEntry = null;
      }
      final store = _selectedStore;
      final group = _selectedGroup;
      if (store != null && group != null && isProductGroup(store, group)) {
        _selectedGroup = null;
      }
    }
    notifyListeners();
  }

  /// Whether the browser's tree shows the overlay groups
  /// ([tomSecretsIsOverlayGroup], `@host:…`), whose entries are edited in an
  /// entry's overlay editor: shown so they can be found, renamed and
  /// deleted. Off at every start and after a lock; turning it off leaves a
  /// selection inside them.
  bool get showOverlayGroups => _showOverlayGroups;
  set showOverlayGroups(bool value) {
    if (value == _showOverlayGroups) return;
    _showOverlayGroups = value;
    final store = _selectedStore;
    final group = _selectedGroup;
    if (!value && store != null && group != null) {
      if (isOverlayGroup(store, group)) _selectedGroup = null;
    }
    notifyListeners();
  }

  /// Whether [group] of [store] is an overlay group, or lies in one.
  bool isOverlayGroup(String store, KdbxUuid group) {
    final path = _groupPath(store, group);
    return path != null && path.any(tomSecretsIsOverlayGroup);
  }

  List<String>? _groupPath(String store, KdbxUuid group) {
    final file = _vaultOf(store)?.file;
    if (file == null) return null;
    List<String>? find(KdbxGroup at, List<String> path) {
      for (final child in at.groups) {
        final here = [...path, child.name.get() ?? ''];
        if (child.uuid == group) return here;
        if (find(child, here) case final found?) return found;
      }
      return null;
    }

    return find(file.body.rootGroup, const []);
  }

  /// Whether [ref] is the product's own entry.
  bool isProductEntry(TomSecretsEntryRef ref) => view(ref)?.isProduct ?? false;

  /// Whether [group] of [store] is one of the product's own groups, or lies
  /// in one.
  bool isProductGroup(String store, KdbxUuid group) {
    final path = _groupPath(store, group);
    return path != null && tomSecretsIsProductPath(path);
  }

  /// Why the entry [ref] cannot be changed in the browser now, or null: it
  /// is the product's own ([tomSecretsProductReadOnly]), or its vault is
  /// read-only ([readOnlyReason]). A text reference whose `reason` may be
  /// a text reference itself (the connection's offline reason): render it
  /// with `tomSecretsText`.
  TomSecretsTextRef? entryReadOnlyReason(TomSecretsEntryRef ref) {
    if (isProductEntry(ref)) return tomSecretsProductReadOnly;
    return switch (_readOnly(ref.store)) {
      null => null,
      (system: true, offline: _) => tomSecretsRef(
        'session.readOnly.systemVaultEntryMessage',
      ),
      (system: false, :final offline) => tomSecretsRef(
        'session.readOnly.offlineEntryMessage',
        params: {'reason': offline},
      ),
    };
  }

  /// What the browser lists and searches: [index], with the product's own
  /// entries while [showProductGroups] is on.
  List<TomSecretsEntryView> get browsable => _index
      .where((e) => !e.inRecycleBin && (_showProductGroups || !e.isProduct))
      .toList();

  /// Every tag of the open vaults, sorted.
  List<String> get allTags =>
      ({for (final e in index) ...e.tags}.toList()..sort());

  /// The view of [ref], or null.
  TomSecretsEntryView? view(TomSecretsEntryRef ref) =>
      _index.where((e) => e.ref == ref).firstOrNull;

  /// Whether [store] cannot be saved now (served from its offline copy, so
  /// a save is refused until the store is reachable), with why. A service
  /// that keeps a save GitHub cannot take in memory
  /// ([TomSecretsServiceConnection.keepsUnwritten]) takes edits of an
  /// offline store. A text reference whose `reason` may be a text
  /// reference itself (the connection's offline reason): render it with
  /// `tomSecretsText`.
  TomSecretsTextRef? readOnlyReason(String store) => switch (_readOnly(store)) {
    null => null,
    (system: true, offline: _) => tomSecretsRef(
      'session.readOnly.systemVaultMessage',
    ),
    (system: false, :final offline) => tomSecretsRef(
      'session.readOnly.offlineMessage',
      params: {'reason': offline},
    ),
  };

  /// Why [store] cannot be saved now ([readOnlyReason]): a system vault,
  /// else the connection's reason for its being offline; null when it can.
  ({bool system, TomSecretsTextRef? offline})? _readOnly(String store) {
    if (systemVaultsReadOnly) {
      final file = _vaultOf(store)?.file;
      if (file != null && _isSystem(file)) {
        return (system: true, offline: null);
      }
    }
    final state = connection.stores[store];
    // A file under a newer repository key than this device holds (a guided
    // rotation's two slots) is read, never written, also while current.
    if (state == null || !(state.isOffline || state.keyChanged)) return null;
    if (!state.keyChanged && connection.keepsUnwritten) return null;
    return (system: false, offline: state.offlineReason);
  }

  static bool _isSystem(KdbxFile file) {
    try {
      return TomSecretsMetadata.read(file).kind == TomSecretsVaultKind.system;
    } on Object {
      return false;
    }
  }

  /// The entries the list view shows: the search, then its filters.
  List<TomSecretsEntryView> get listResults => _search(browsable).where((e) {
    if (_filterStore != null && e.ref.store != _filterStore) return false;
    if (_filterType != null && e.type != _filterType) return false;
    if (_filterTag != null && !e.tags.contains(_filterTag)) return false;
    return true;
  }).toList();

  /// The entries the tree view's middle pane shows: the selected group's own
  /// entries, or, while a search is typed, the matches in every vault.
  List<TomSecretsEntryView> get groupResults {
    if (_query.trim().isNotEmpty) return _search(browsable);
    final store = _selectedStore;
    if (store == null) return const [];
    final file = _vaults[store]?.file;
    if (file == null) return const [];
    final group = _selectedGroup == null
        ? file.body.rootGroup
        : _groupOf(file, _selectedGroup!);
    if (group == null) return const [];
    final uuids = {for (final e in group.entries) e.uuid};
    return _index
        .where(
          (e) =>
              e.ref.store == store &&
              uuids.contains(e.ref.uuid) &&
              (_showProductGroups || !e.isProduct),
        )
        .toList();
  }

  List<TomSecretsEntryView> _search(List<TomSecretsEntryView> from) {
    final words = _query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return from;
    return from.where((e) {
      final text = e.searchText;
      return words.every(text.contains);
    }).toList();
  }

  /// Opens every vault the service has open: `vaultKeys`, then `vaultFile`
  /// per store, each opened with its keys in the app's memory.
  Future<void> load() async {
    _loading = true;
    _loadedRealm = realm;
    notifyListeners();
    try {
      final set = await _vaultKeys();
      _vaults.clear();
      _editOnly.clear();
      _failures.clear();
      _unserved = [
        for (final u in (set['unserved'] as List? ?? const []).cast<Map>())
          (store: u['store'] as String, location: u['location'] as String),
      ];
      for (final s in (set['stores'] as List? ?? const []).cast<Map>()) {
        final store = s['store'] as String;
        try {
          _vaults[store] = await _open(
            store,
            (s['keys'] as Map? ?? const {}).cast<String, Object?>(),
          );
        } on Object catch (e) {
          _failures.add(TomSecretsVaultFailure(store, _describe(e)));
        }
      }
      _selectedStore ??= _vaults.keys.firstOrNull;
      _reindex();
    } finally {
      _loading = false;
      notifyListeners();
    }
    // [D] The realm changed while the vaults were read: those of the realm
    // worked in now are opened.
    if (_loadedRealm != realm) return _onConnection();
    await refreshAgeSettings();
    await _migrateSshKeys();
    if (!_refreshingSharedKeys) {
      _refreshingSharedKeys = true;
      try {
        sharedKeysTakenUp.addAll(await refreshSharedVaultKeys());
      } on Object {
        // Tried again at the next load; the vault stays as it is.
      } finally {
        _refreshingSharedKeys = false;
      }
    }
    await checkInbox();
  }

  bool _refreshingSharedKeys = false;

  /// The shared vaults whose new keys the session took up from their
  /// recipients file since it started (another member re-keyed them).
  final Set<String> sharedKeysTakenUp = {};

  /// The SSH keys retyped since the session started, by store (the
  /// migration of [load]).
  final Map<String, int> migratedSshKeys = {};

  /// Retypes phase A's SSH keys in every vault that can be written
  /// (part-structure, DP-5): a `note` (or a KeePassXC entry) holding a
  /// private key becomes an `ssh-key` entry with `KeeAgent.settings`, its
  /// old state in the history (`tomSecretsMigrateSshKeys`), and the vault is
  /// saved. Runs at every load and finds nothing once a vault is migrated;
  /// a vault the service refuses to save is left for the next load.
  Future<void> _migrateSshKeys() async {
    for (final vault in _vaults.values.toList()) {
      if (readOnlyReason(vault.store) != null) continue;
      if (tomSecretsSshKeyCandidates(vault.file).isEmpty) continue;
      final migrated = tomSecretsMigrateSshKeys(vault.file);
      try {
        await save(vault.store);
        migratedSshKeys.update(
          vault.store,
          (n) => n + migrated.length,
          ifAbsent: () => migrated.length,
        );
      } on TomSecretsAdminException {
        // Not written: the vault was read again and keeps its notes.
      }
    }
  }

  /// Generates an SSH key (DP-179: [algorithm] Ed25519, or RSA 4096 for a
  /// tool that needs RSA) into the entry [ref], commented with its title, as
  /// the attachment `id_ed25519` or `id_rsa`, and saves it. Answers the
  /// key's type, public key and fingerprint.
  Future<TomSecretsSshKeyInfo> generateSshKey(
    TomSecretsEntryRef ref, {
    TomSecretsSshKeyAlgorithm algorithm = TomSecretsSshKeyAlgorithm.ed25519,
    int rsaBits = 4096,
  }) async {
    final entry = entryOf(ref);
    if (entry == null) throw StateError('$ref is not open');
    final key = await tomSecretsGenerateSshKey(
      algorithm: algorithm,
      comment: entry.label ?? '',
      rsaBits: rsaBits,
    );
    await updateEntry(
      ref,
      (e) => tomSecretsWriteSshKey(
        e,
        attachmentName: algorithm == TomSecretsSshKeyAlgorithm.rsa
            ? 'id_rsa'
            : 'id_ed25519',
        privateKey: key.privateKey,
      ),
    );
    key.privateKey.fillRange(0, key.privateKey.length, 0);
    return key.info;
  }

  /// **[C]** Generates a certificate into the entry [ref] (DP-179): a key on
  /// ECDSA P-384, or RSA 4096 with [algorithm] `rsa`, a self-signed
  /// certificate for [commonName] (and [subjectAlternativeNames]) valid for
  /// [days], typed `certificate` with Expires its notAfter, and saves; a
  /// certificate there before goes to the entry's history. Generated in
  /// another isolate (RSA takes seconds). Answers it, with its CSR.
  Future<TomSecretsGeneratedCertificate> generateCertificate(
    TomSecretsEntryRef ref, {
    required String commonName,
    List<String> subjectAlternativeNames = const [],
    int days = 365,
    TomSecretsCertificateAlgorithm algorithm =
        TomSecretsCertificateAlgorithm.ecdsaP384,
    int rsaBits = 4096,
  }) async {
    if (entryOf(ref) == null) throw StateError('$ref is not open');
    final generated = await Isolate.run(
      () => tomSecretsGenerateCertificate(
        commonName: commonName,
        subjectAlternativeNames: subjectAlternativeNames,
        days: days,
        algorithm: algorithm,
        rsaBits: rsaBits,
      ),
    );
    await updateEntry(
      ref,
      (e) => tomSecretsWriteCertificate(
        e,
        certificatePem: generated.certificatePem,
        privateKeyPem: generated.privateKeyPem,
      ),
    );
    return generated;
  }

  /// **[C]** Takes a certificate file into the entry [ref]: a PEM holding
  /// the certificate (with its chain) and, when there, its private key, or
  /// a PKCS#12 bundle with its [passphrase]; typed `certificate`, Expires
  /// its notAfter (a bundle's is set by hand), and saves. Throws
  /// `TomSecretsCertificateException` for a file that holds no certificate.
  Future<TomSecretsCertificateInfo?> setCertificateFile(
    TomSecretsEntryRef ref,
    Uint8List bytes, {
    String? passphrase,
  }) async {
    if (entryOf(ref) == null) throw StateError('$ref is not open');
    if (tomSecretsIsPkcs12(bytes)) {
      TomSecretsCertificateInfo? info;
      await updateEntry(
        ref,
        (e) => info = tomSecretsWriteCertificate(
          e,
          pkcs12: bytes,
          passphrase: passphrase,
        ),
      );
      return info;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    final key = RegExp(
      '-----BEGIN (?:ENCRYPTED |EC |RSA )?PRIVATE KEY-----[\\s\\S]*?'
      '-----END (?:ENCRYPTED |EC |RSA )?PRIVATE KEY-----',
    ).firstMatch(text)?.group(0);
    final certificates = [
      for (final m in RegExp(
        '-----BEGIN CERTIFICATE-----[\\s\\S]*?-----END CERTIFICATE-----',
      ).allMatches(text))
        m.group(0)!,
    ].join('\n');
    // Read before anything is written: a file without a certificate is
    // refused and the entry stays as it was.
    TomSecretsCertificateInfo.parse(certificates);
    TomSecretsCertificateInfo? info;
    await updateEntry(
      ref,
      (e) => info = tomSecretsWriteCertificate(
        e,
        certificatePem: certificates,
        privateKeyPem: key,
        passphrase: passphrase,
      ),
    );
    return info;
  }

  /// **[C]** Generates an OpenPGP key into the entry [ref] (DP-179): ECDSA
  /// P-384 with an ECDH subkey, or RSA 4096 with [algorithm] `rsa`, for
  /// [userId], expiring after [expiresAfter] (null: never); its secret key
  /// locked with a generated passphrase kept in `Password`; typed
  /// `pgp-key`, and saves. Generated in another isolate.
  Future<TomSecretsPgpKeyInfo> generatePgpKey(
    TomSecretsEntryRef ref, {
    required String userId,
    TomSecretsPgpKeyAlgorithm algorithm = TomSecretsPgpKeyAlgorithm.ecdsaP384,
    Duration? expiresAfter,
  }) async {
    if (entryOf(ref) == null) throw StateError('$ref is not open');
    final generated = await Isolate.run(
      () => tomSecretsGeneratePgpKey(
        userId: userId,
        algorithm: algorithm,
        expiresAfter: expiresAfter,
      ),
    );
    await updateEntry(
      ref,
      (e) => tomSecretsWritePgpKey(
        e,
        privateArmored: generated.privateArmored,
        publicArmored: generated.publicArmored,
        passphrase: generated.passphrase,
      ),
    );
    return generated.info;
  }

  /// **[C]** Takes an armoured OpenPGP key into the entry [ref]: a secret
  /// key block (its passphrase in [passphrase]) or someone's public key;
  /// typed `pgp-key`, Expires the key's expiry, and saves. A key the
  /// library does not read is kept without its information. Throws
  /// [FormatException] for text that is no OpenPGP key block.
  Future<TomSecretsPgpKeyInfo?> setPgpKeyFile(
    TomSecretsEntryRef ref,
    Uint8List bytes, {
    String? passphrase,
  }) async {
    if (entryOf(ref) == null) throw StateError('$ref is not open');
    final text = utf8.decode(bytes, allowMalformed: true);
    final isPrivate = text.contains('BEGIN PGP PRIVATE KEY BLOCK');
    if (!isPrivate && !text.contains('BEGIN PGP PUBLIC KEY BLOCK')) {
      throw TomSecretsInputRefused(
        tomSecretsRef('typedKeys.pgpKey.noKeyMessage'),
        'the file holds no armoured OpenPGP key',
      );
    }
    TomSecretsPgpKeyInfo? info;
    await updateEntry(
      ref,
      (e) => info = tomSecretsWritePgpKey(
        e,
        privateArmored: isPrivate ? text : null,
        publicArmored: isPrivate ? null : text,
        passphrase: passphrase,
      ),
    );
    return info;
  }

  /// Sets whether the ssh-agent confirms every signature with the key of
  /// [ref] (KeeAgent's "require confirmation",
  /// `UseConfirmConstraintWhenAdding`, which KeePassXC reads too), and saves.
  Future<void> setSshKeyConfirm(TomSecretsEntryRef ref, bool confirm) =>
      updateEntry(ref, (e) {
        final settings =
            tomSecretsKeeAgentSettingsOf(e) ??
            TomSecretsKeeAgentSettings(
              attachmentName: tomSecretsSshKeyOf(e)?.name,
            );
        tomSecretsWriteKeeAgentSettings(
          e,
          settings.copyWith(useConfirmConstraintWhenAdding: confirm),
        );
      });

  /// Whether the ssh-agent confirms every signature with a key of [store]
  /// (the vault's `tsm.ssh-confirm`).
  bool sshConfirmOf(String store) {
    final vault = _vaults[store];
    return vault != null && TomSecretsMetadata.read(vault.file).sshConfirm;
  }

  /// Sets the vault setting `tsm.ssh-confirm` of [store] (every ssh-agent
  /// signature with a key of the vault is confirmed) and saves the vault.
  Future<void> setVaultSshConfirm(String store, bool confirm) async {
    final vault = _vaults[store];
    if (vault == null) throw StateError('$store is not open');
    TomSecretsMetadata.read(
      vault.file,
    ).copyWith(sshConfirm: confirm).writeTo(vault.file);
    await save(store);
  }

  /// **[C]** The relay whose mailbox the shared vault [store]'s members
  /// use (`tsm.mailbox-relay`, part-relay), or null: the vault's own
  /// repository's inbox folders.
  TomSecretsRelayId? mailboxRelayOf(String store) {
    final vault = _vaults[store];
    if (vault == null) return null;
    try {
      return TomSecretsMetadata.read(vault.file).mailboxRelay;
    } on TomSecretsMetadataException {
      return null;
    }
  }

  /// **[C]** Sets the shared vault [store]'s mailbox relay (null: its own
  /// repository's inbox folders) in its metadata and saves it, so every
  /// member's app reads the same one.
  /// The checks the vault [store] relaxes for its secrets (a development
  /// vault's, none for another kind).
  Set<TomSecretsDevelopmentRelaxation> relaxationsOf(String store) =>
      resolution.store(store)?.metadata.relaxations ?? const {};

  /// Writes the checks the development vault [store] relaxes and saves it.
  Future<void> setDevelopmentRelaxations(
    String store,
    Set<TomSecretsDevelopmentRelaxation> relaxations,
  ) async {
    final vault = _vaults[store];
    if (vault == null) throw StateError('$store is not open');
    final metadata = TomSecretsMetadata.read(vault.file);
    if (metadata.kind != TomSecretsVaultKind.development) {
      throw StateError('$store is not a development vault');
    }
    metadata.copyWith(development: relaxations).writeTo(vault.file);
    await save(store);
  }

  Future<void> setVaultMailboxRelay(
    String store,
    TomSecretsRelayId? relay,
  ) async {
    final vault = _vaults[store];
    if (vault == null) throw StateError('$store is not open');
    TomSecretsMetadata.read(vault.file)
        .copyWith(mailboxRelay: relay, clearMailboxRelay: relay == null)
        .writeTo(vault.file);
    await save(store);
  }

  /// Takes the private key file [bytes] named [name] into the entry [ref]
  /// as its SSH key and saves it. Throws [FormatException] when the file
  /// holds no private key.
  Future<TomSecretsSshKeyInfo> setSshKeyFile(
    TomSecretsEntryRef ref,
    String name,
    Uint8List bytes,
  ) async {
    final info = TomSecretsSshKeyInfo.parse(bytes);
    if (info == null) {
      throw TomSecretsInputRefused(
        tomSecretsRef('entry.sshKey.noPrivateKeyMessage'),
        'the file holds no SSH private key',
      );
    }
    await updateEntry(
      ref,
      (e) => tomSecretsWriteSshKey(e, attachmentName: name, privateKey: bytes),
    );
    return info;
  }

  /// Takes the GitHub App private key file [bytes] into the entry [ref] as
  /// its `github-app.pem` (protocol.md 5.2) and saves it. Throws
  /// [FormatException] when the file holds no RSA private key.
  Future<void> setGitHubAppKey(TomSecretsEntryRef ref, Uint8List bytes) async {
    final TomSecretsSshPrivateKey key;
    try {
      key = await TomSecretsSshPrivateKey.decode(bytes);
    } on TomSecretsSshKeyException {
      throw TomSecretsInputRefused(
        tomSecretsRef('entry.derive.noPrivateKeyMessage'),
        'the file holds no private key',
      );
    }
    final rsa = key.keyType == 'ssh-rsa';
    key.dispose();
    if (!rsa) {
      throw TomSecretsInputRefused(
        tomSecretsRef('entry.derive.notRsaMessage'),
        'a GitHub App key is an RSA key',
      );
    }
    await updateEntry(ref, (e) {
      e.removeBinary(const KdbxKey(TomSecretsDeriveFields.githubPem));
      e.createBinary(
        isProtected: true,
        name: TomSecretsDeriveFields.githubPem,
        bytes: bytes,
      );
    });
  }

  /// Tests the derivation source [ref] through the service (`derive.test`,
  /// protocol.md 6.3): a credential made now; its kind and expiry, never
  /// the credential. Throws [TomSecretsAdminException].
  Future<({String kind, DateTime expires})> testDerivation(
    TomSecretsEntryRef ref,
  ) async {
    final answer = await _request('derive.test', {
      'store': ref.store,
      'uuid': tomSecretsUuidHex(ref.uuid),
    });
    return (
      kind: answer['kind']! as String,
      expires: DateTime.parse(answer['expires']! as String),
    );
  }

  Future<TomSecretsOpenVault> _open(
    String store,
    Map<String, Object?> keys,
  ) async {
    final answer = await _request('vaultFile', {'store': store});
    final location = answer['location'] as String;
    final stored = base64.decode(answer['bytes'] as String);
    final outerKey = keys['outerKey'] as String?;
    final previousOuterKey = keys['previousOuterKey'] as String?;
    final file = await tomSecretsDecodeStored(
      location,
      stored,
      _credentialsOf(keys),
      outerKey: tomSecretsJoinOuterKeys([outerKey, previousOuterKey]),
      slots: _slots,
    );
    final outer = location.endsWith(tomSecretsOuterSuffix);
    final cipher = outer ? tomSecretsOuterCipherOf(stored) : null;
    final recovery = outer ? tomSecretsOuterRecoveryOf(stored) : null;
    return TomSecretsOpenVault._(
      store: store,
      location: location,
      revision: answer['revision'] as String,
      file: file,
      outerKey: outerKey,
      cipher: cipher,
      previousOuterKey: previousOuterKey,
      recovery: recovery?.toBase64(),
      // Encrypted as stored: the base of a later merge.
      readBytes: stored,
    );
  }

  Future<void> _reopen(String store) async {
    final set = await _vaultKeys({
      'stores': [store],
    });
    final s = (set['stores'] as List).cast<Map>().single;
    final vault = await _open(
      store,
      (s['keys'] as Map? ?? const {}).cast<String, Object?>(),
    );
    if (_editOnly.containsKey(store)) {
      _editOnly[store] = vault;
    } else {
      _vaults[store] = vault;
    }
  }

  /// The open vault [store], served or open for editing only, or null.
  TomSecretsOpenVault? _vaultOf(String store) =>
      _vaults[store] ?? _editOnly[store];

  /// The save being sent, while it is over 1 MiB
  /// ([tomSecretsSaveProgressFrom]) and on its way to the service; null
  /// otherwise.
  TomSecretsSaveProgress? get saveProgress => _saveProgress;
  TomSecretsSaveProgress? _saveProgress;

  /// The stores whose save is on its way to the service (a GitHub commit
  /// takes seconds): the shells show "Saving…" while it is not empty.
  Set<String> get saving => Set.unmodifiable(_saving);
  final Set<String> _saving = {};

  /// Saves [store]'s file through the service (protocol.md 6.4) against the
  /// revision it was read at, or that its last save answered: the saves of
  /// one store go one after the other. Throws `TomSecretsAdminException`.
  /// On `stale_base` (the file moved on meanwhile) the change made here is
  /// merged into the file as it is now and saved once more; refused again,
  /// or refused for another reason, the change stays held ([unsaved]) to be
  /// saved again, never read over. A re-keyed save ([keys], [recipients])
  /// is read again on `stale_base` and made again by its caller.
  ///
  /// The change made in the held copy is listed at once, before the save
  /// goes out: the save (the encoding, then the service's commit to GitHub)
  /// takes seconds, and [saving] names the store meanwhile.
  ///
  /// [keys] are the primary's new keys when its file is re-keyed (`save`'s
  /// `keys`, protocol.md 6.4).
  ///
  /// Answers whether the change waits for GitHub
  /// ([TomSecretsSaveOutcome.waiting]: the service keeps it in memory and
  /// writes it at the next refresh that reaches GitHub, [waitingSince]).
  Future<TomSecretsSaveOutcome> save(
    String store, {
    Map<String, Object?>? keys,
    Uint8List? recipients,
  }) async {
    // One after the other: a second save sent while the first is on its way
    // would name the revision the first is about to replace. A save waits
    // only while another of the store runs; else it starts at once.
    for (var running = _saveRunning[store];
        running != null;
        running = _saveRunning[store]) {
      await running.future;
    }
    final mine = _saveRunning[store] = Completer<void>();
    try {
      return await _saveNow(store, keys: keys, recipients: recipients);
    } finally {
      _saveRunning.remove(store);
      mine.complete();
    }
  }

  Future<TomSecretsSaveOutcome> _saveNow(
    String store, {
    Map<String, Object?>? keys,
    Uint8List? recipients,
    bool mergedOnce = false,
  }) async {
    final vault = _vaultOf(store);
    if (vault == null) throw StateError('$store is not open');
    _saving.add(store);
    _ownSaves.add(store);
    _reindex();
    notifyListeners();
    Uint8List? bytes;
    var again = false;
    try {
      final encoded = bytes = await tomSecretsEncodeStored(
        vault.location,
        vault.file,
        outerKey: vault.writtenOuterKeys,
        cipher: vault.cipher ?? TomSecretsOuterCipher.xchacha20Poly1305,
        slots: _slots,
      );
      final answer = await _request(
        'save',
        {
          'store': store,
          'bytes': base64.encode(encoded),
          'baseRevision': vault.revision,
          'keys': ?keys,
          if (recipients != null) 'recipients': base64.encode(recipients),
        },
        (sent, total) {
          // Shown for a save that takes time to send: over 1 MiB.
          if (total <= tomSecretsSaveProgressFrom) return;
          _saveProgress = TomSecretsSaveProgress(store, sent, total);
          notifyListeners();
        },
      );
      final revision = answer['revision'];
      if (answer['pending'] == true) {
        // GitHub cannot take it now: the service keeps the change in memory
        // and writes it (merged when another device wrote meanwhile) at the
        // next refresh that reaches GitHub. The copy held here is the
        // change; its revision stays the one it was made on.
        await _markWaiting(store);
        return TomSecretsSaveOutcome.waiting;
      }
      if (revision is String &&
          answer['merged'] != true &&
          keys == null &&
          recipients == null) {
        // The service wrote the file as it was sent: the copy held here is
        // that file, and nothing is read back (with large attachments the
        // read-back cost as much as the save).
        vault.revision = revision;
        vault.readBytes = Uint8List.fromList(encoded);
      } else {
        // Merged with what another device wrote, re-keyed, or a service
        // that does not say: read what is there now.
        await _reopen(store);
      }
      _unsaved.remove(store);
      return answer['merged'] == true || mergedOnce
          ? TomSecretsSaveOutcome.merged
          : TomSecretsSaveOutcome.written;
    } on TomSecretsAdminException catch (e) {
      final stale = e.details['reason'] == 'stale_base';
      if (stale && (keys != null || recipients != null)) {
        // A re-keyed save is made again from the start by its caller.
        await _reopen(store);
        rethrow;
      }
      if (stale && !mergedOnce) {
        // [D] The file moved on (another device, or a save of this app
        // the service took first): this change is merged into it and
        // saved once more, never thrown away.
        try {
          await _mergeKeptChange(store);
          again = true;
        } on Object {
          _unsaved[store] = _describe(e);
          // The refusal is what the user is told, not the failed merge.
          throw e;
        }
      } else {
        // Whatever refused it, the change stays held to be saved again;
        // a rewritten or rolled-back branch excepted: the service holds
        // that change itself and the app asks how to go on (6.4, 6.8).
        final reason = e.details['reason'];
        if (reason != 'history_rewritten' && reason != 'rolled_back') {
          _unsaved[store] = _describe(e);
        }
        rethrow;
      }
    } finally {
      bytes?.fillRange(0, bytes.length, 0);
      _saveProgress = null;
      _saving.remove(store);
      _ownSaves.remove(store);
      _reindex();
      notifyListeners();
    }
    // again: the merged copy, against the revision it was merged with.
    assert(again);
    return _saveNow(store, mergedOnce: true);
  }

  /// **[D]** Merges the change held in [store]'s open vault into the file
  /// as it is now (read through the service), against the file as it was
  /// read or last written ([TomSecretsOpenVault.readBytes]): the open vault
  /// is then the merged copy at the current revision. Throws when the file
  /// cannot be read or merged; the change stays held then.
  Future<void> _mergeKeptChange(String store) async {
    final vault = _vaultOf(store);
    if (vault == null) throw StateError('$store is not open');
    final set = await _vaultKeys({
      'stores': [store],
    });
    final s = (set['stores'] as List).cast<Map>().single;
    final current = await _open(
      store,
      (s['keys'] as Map? ?? const {}).cast<String, Object?>(),
    );
    KdbxFile? base;
    final read = vault.readBytes;
    if (read != null) {
      try {
        base = await tomSecretsDecodeStored(
          vault.location,
          read,
          vault.file.credentials,
          outerKey: tomSecretsJoinOuterKeys([
            vault.outerKey,
            vault.previousOuterKey,
          ]),
          slots: _slots,
        );
      } on Object {
        // Keys that changed meanwhile: merged without a base (everything
        // present counts as added; nothing of either side is lost).
        base = null;
      }
    }
    tomSecretsMergeVaults(
      base: base,
      ours: vault.file,
      theirs: current.file,
      location: '$store (save)',
    );
    vault
      ..revision = current.revision
      ..readBytes = current.readBytes;
  }

  /// The entry [ref] in its open vault, or null.
  KdbxEntry? entryOf(TomSecretsEntryRef ref) => _vaultOf(ref.store)
      ?.file
      .body
      .rootGroup
      .getAllEntries()
      .where((e) => e.uuid == ref.uuid)
      .firstOrNull;

  /// Changes the entry [ref] with [change] and saves its vault; answers
  /// how the save went ([save]).
  Future<TomSecretsSaveOutcome> updateEntry(
    TomSecretsEntryRef ref,
    void Function(KdbxEntry entry) change,
  ) async {
    final entry = entryOf(ref);
    if (entry == null) throw StateError('$ref is not open');
    change(entry);
    return save(ref.store);
  }

  /// The stores with a change saved on this device that waits for GitHub,
  /// and since when (the first such save). Cleared once the service wrote
  /// it ([written] tells), and at the lock, which loses it.
  Map<String, DateTime> get waitingSince => Map.unmodifiable({
    for (final MapEntry(:key, :value) in _waiting.entries) key: value.since,
  });
  final Map<String, _Waiting> _waiting = {};

  /// The stores whose waiting change the service wrote to GitHub, as it
  /// happens (store and time).
  /// ([since]: when the first waiting save was made).
  Stream<({String store, DateTime since, DateTime at})> get written =>
      _written.stream;
  final StreamController<({String store, DateTime since, DateTime at})>
  _written = StreamController.broadcast();

  /// [store] has a change waiting for GitHub: Status and the sync indicator
  /// read its count from the service's status, read again now.
  Future<void> _markWaiting(String store) async {
    _waiting.putIfAbsent(store, () => _Waiting(_clock()));
    notifyListeners();
    try {
      await connection.refreshStatus();
    } on Object {
      // The next status event tells.
    }
    // Written meanwhile (GitHub answered again): the status counts none.
    final waiting = _waiting[store];
    if (waiting == null) return;
    if ((connection.stores[store]?.notPushed ?? 0) > 0) {
      waiting.seen = true;
    } else {
      _wasWritten(store);
    }
  }

  /// Follows the service's store states: a waiting change it counted is
  /// written once it counts none.
  void _followWaiting() {
    for (final store in _waiting.keys.toList()) {
      final waiting = _waiting[store]!;
      final count = connection.stores[store]?.notPushed;
      if (count == null) continue;
      if (count > 0) {
        waiting.seen = true;
      } else if (waiting.seen) {
        _wasWritten(store);
      }
    }
  }

  void _wasWritten(String store) {
    final waiting = _waiting.remove(store);
    if (waiting == null) return;
    _written.add((store: store, since: waiting.since, at: _clock()));
    notifyListeners();
  }

  /// A new entry of [type] titled [title] in [group] of [store] (its root
  /// when null), saved, and opened in the editor unless [select] is false
  /// (an entry of a vault open for editing only has no editor pane);
  /// answers it.
  Future<TomSecretsEntryRef> createEntry(
    String store, {
    KdbxUuid? group,
    required String title,
    TomSecretsEntryType type = TomSecretsEntryType.login,
    bool select = true,
  }) async {
    final file = _vaultOf(store)!.file;
    final parent = group == null
        ? file.body.rootGroup
        : _groupOf(file, group) ?? file.body.rootGroup;
    final entry = KdbxEntry.create(file, parent)..label = title;
    if (type != TomSecretsEntryType.login) {
      entry.setString(TomSecretsEntryFields.type, PlainValue(type.wireName));
    }
    parent.addEntry(entry);
    final ref = TomSecretsEntryRef(store, entry.uuid);
    // Opened at once, while the save goes out; a save refused (the vault
    // read again) leaves no such entry to show.
    if (select) _selectedEntry = ref;
    try {
      await save(store);
    } on Object {
      if (_selectedEntry == ref && entryOf(ref) == null) _selectedEntry = null;
      rethrow;
    }
    notifyListeners();
    return ref;
  }

  /// The logins [proposal] would update: same user name, URL matching the
  /// page (5.7), in the vaults this device may write.
  List<TomSecretsProposalMatch> proposalMatches(TomSecretsProposal proposal) =>
      tomSecretsProposalMatches(proposal, [
        for (final s in resolution.stores)
          if (readOnlyReason(s.name) == null) ...s.entries,
      ]);

  /// The vaults a proposal may be saved into as a new login: the open,
  /// writable personal and shared vaults (a system vault holds no logins
  /// for the browser).
  List<String> get proposalVaults => [
    for (final v in _vaults.values)
      if (readOnlyReason(v.store) == null &&
          kindOf(v.store) != TomSecretsVaultKind.system)
        v.store,
  ];

  /// **[C]** Keeps a passkey an OS provider registered (the macOS AutoFill
  /// provider) and saves it: in the vault of [proposalVaults] that holds the
  /// site's login (or that passkey already), else in [store], else in the
  /// only one of them (`tomSecretsPasskeyTarget`); in the login entry of its
  /// site and user, else a new login entry (`tomSecretsKeepPasskey`).
  /// Answers the entry. Throws [TomSecretsPasskeyVaultNeeded] when the user
  /// has to choose the vault, [StateError] when no vault may take it.
  Future<TomSecretsEntryRef> keepPasskey(
    TomSecretsPasskey passkey, {
    String? store,
  }) async {
    final target = tomSecretsPasskeyTarget(
      {for (final v in proposalVaults) v: _vaultOf(v)!.file},
      passkey,
      store: store,
    );
    final entry = tomSecretsKeepPasskey(_vaultOf(target)!.file, passkey);
    final ref = TomSecretsEntryRef(target, entry.uuid);
    await save(target);
    notifyListeners();
    return ref;
  }

  /// Saves [proposal] as a new login titled [title] in [store] and forgets
  /// it; answers the new entry (opened in the editor).
  Future<TomSecretsEntryRef> saveProposalAsNew(
    TomSecretsProposal proposal,
    String store, {
    String? title,
  }) async {
    final file = _vaultOf(store)?.file;
    if (file == null) throw StateError('$store is not open');
    final root = file.body.rootGroup;
    final entry = KdbxEntry.create(file, root);
    tomSecretsFillFromProposal(entry, proposal, title: title);
    root.addEntry(entry);
    final ref = TomSecretsEntryRef(store, entry.uuid);
    await save(store);
    connection.dropProposal(proposal.id);
    _selectedEntry = ref;
    notifyListeners();
    return ref;
  }

  /// Updates the login [ref] with [proposal]'s password (the old one stays
  /// in its history) and forgets the proposal.
  Future<void> applyProposal(
    TomSecretsProposal proposal,
    TomSecretsEntryRef ref,
  ) async {
    await updateEntry(ref, (e) => tomSecretsApplyProposal(e, proposal));
    connection.dropProposal(proposal.id);
  }

  /// Moves [refs] to the recycle bin of their vaults and saves them.
  Future<void> deleteEntries(Iterable<TomSecretsEntryRef> refs) =>
      _onEntries(refs, (file, entry) => file.deleteEntry(entry));

  /// Moves [refs] into [group] of [store] (entries of other vaults stay).
  Future<void> moveEntries(
    Iterable<TomSecretsEntryRef> refs,
    String store,
    KdbxUuid? group,
  ) => _onEntries(refs.where((r) => r.store == store), (file, entry) {
    final target = group == null
        ? file.body.rootGroup
        : _groupOf(file, group) ?? file.body.rootGroup;
    file.move(entry, target);
  });

  /// Adds [tag] to [refs].
  Future<void> tagEntries(Iterable<TomSecretsEntryRef> refs, String tag) =>
      _onEntries(refs, (file, entry) {
        final tags = tomSecretsTagsOf(entry);
        if (!tags.contains(tag)) entry.tags.set([...tags, tag].join(';'));
      });

  Future<void> _onEntries(
    Iterable<TomSecretsEntryRef> refs,
    void Function(KdbxFile file, KdbxEntry entry) change,
  ) async {
    final stores = <String>{};
    for (final ref in refs.toList()) {
      final entry = entryOf(ref);
      if (entry == null) continue;
      change(_vaultOf(ref.store)!.file, entry);
      stores.add(ref.store);
    }
    _marked.clear();
    for (final store in stores) {
      await save(store);
    }
  }

  /// A new group [name] under [parent] of [store] (its root when null).
  Future<void> createGroup(String store, KdbxUuid? parent, String name) async {
    final file = _vaultOf(store)!.file;
    file.createGroup(
      parent: parent == null
          ? file.body.rootGroup
          : _groupOf(file, parent) ?? file.body.rootGroup,
      name: name,
    );
    await save(store);
  }

  /// Renames [group] of [store].
  Future<void> renameGroup(String store, KdbxUuid group, String name) async {
    _groupOf(_vaultOf(store)!.file, group)?.name.set(name);
    await save(store);
  }

  /// Moves [group] of [store] under [parent] (the root when null).
  Future<void> moveGroup(String store, KdbxUuid group, KdbxUuid? parent) async {
    final file = _vaultOf(store)!.file;
    final moving = _groupOf(file, group);
    if (moving == null) return;
    file.moveGroup(
      moving,
      parent == null
          ? file.body.rootGroup
          : _groupOf(file, parent) ?? file.body.rootGroup,
    );
    await save(store);
  }

  /// What [group] of [store] holds, at any depth: its entries and groups.
  ({int entries, int groups}) groupContents(String store, KdbxUuid group) {
    final g = groupOf(store, group);
    if (g == null) return (entries: 0, groups: 0);
    return (
      entries: g.getAllEntries().length,
      groups: g.getAllGroups().where((x) => x.uuid != g.uuid).length,
    );
  }

  /// Whether [group] of [store] lies in its recycle bin.
  bool inRecycleBin(String store, KdbxUuid group) {
    final file = _vaultOf(store)?.file;
    final bin = file?.recycleBin;
    if (file == null || bin == null) return false;
    return bin.getAllGroups().any((g) => g.uuid == group);
  }

  /// Deletes [group] of [store] with everything in it, and saves: its
  /// entries go to the recycle bin (restorable from there) and the groups
  /// are removed; a group already in the recycle bin is deleted for good.
  Future<void> deleteGroup(String store, KdbxUuid group) async {
    final file = _vaultOf(store)!.file;
    final target = _groupOf(file, group);
    if (target == null || identical(target, file.body.rootGroup)) return;
    if (!inRecycleBin(store, group)) {
      for (final entry in target.getAllEntries().toList()) {
        file.deleteEntry(entry);
      }
    }
    file.deleteGroupPermanently(target);
    if (_selectedStore == store && _selectedGroup == group) {
      _selectedGroup = null;
    }
    _marked.clear();
    await save(store);
  }

  /// Empties the recycle bin of [store] for good, and saves.
  Future<void> emptyRecycleBin(String store) async {
    final file = _vaultOf(store)!.file;
    final bin = file.recycleBin;
    if (bin == null) return;
    for (final g in bin.groups.toList()) {
      file.deleteGroupPermanently(g);
    }
    for (final e in bin.entries.toList()) {
      file.deletePermanently(e);
    }
    _marked.clear();
    await save(store);
  }

  /// "Reset the demo vault" (store publishing, D8): the demo vault [store]
  /// gets its demo entries back ([tomSecretsResetDemoVault]) and is saved.
  /// Refused ([StateError]) for a vault that is not one of the demo
  /// repository's.
  Future<void> resetDemoVault(String store) async {
    final vault = _vaultOf(store);
    if (vault == null || !tomSecretsIsDemoVault(vault.location)) {
      throw StateError('$store is not a demo vault');
    }
    await tomSecretsResetDemoVault(vault.file);
    _marked.clear();
    _selectedEntry = null;
    await save(store);
  }

  /// Removes the further vault [store] (`vault.remove`, protocol.md 6.4):
  /// with [deleteFile] its file is deleted, with [cutHistory] the history of
  /// its repository is cut, with [keepKeys] its keys stay in the primary for
  /// adding it again. The vaults are read again. Throws
  /// `TomSecretsAdminException` when the service refuses.
  Future<({bool historyCut, String? historyError})> removeVault(
    String store, {
    required bool keepKeys,
    required bool deleteFile,
    required bool cutHistory,
  }) async {
    final answer = await _request('vault.remove', {
      'store': store,
      'keepKeys': keepKeys,
      'deleteFile': deleteFile,
      'cutHistory': cutHistory,
    });
    if (_selectedStore == store) {
      _selectedStore = null;
      _selectedGroup = null;
    }
    _selectedEntry = _selectedEntry?.store == store ? null : _selectedEntry;
    await load();
    return (
      historyCut: answer['historyCut'] == true,
      historyError: answer['historyError'] as String?,
    );
  }

  /// The vaults that could be added (`vault.candidates`): those removed
  /// with their keys kept first, then the vault files found beside the
  /// listed vaults.
  Future<({List<TomSecretsVaultCandidate> vaults, List<String> unreachable})>
  vaultCandidates() async {
    final answer = await _request('vault.candidates');
    return (
      vaults: [
        for (final v in (answer['vaults'] as List? ?? const []).cast<Map>())
          TomSecretsVaultCandidate(
            location: v['location'] as String,
            name: v['name'] as String,
            keysKept: v['keysKept'] == true,
          ),
      ],
      unreachable: [
        for (final r in answer['unreachable'] as List? ?? const []) '$r',
      ],
    );
  }

  /// Adds the existing vault file at [location] as [store] (`vault.add`):
  /// with its [password], [keyFile] and [outerKey], or with the keys kept
  /// when it was removed (none given). The vaults are read again. Throws
  /// `TomSecretsAdminException` (`denied` `bad_password`, `not_found`, ...).
  Future<void> addExistingVault(
    String store,
    String location, {
    String? password,
    Uint8List? keyFile,
    String? outerKey,
    String? githubToken,
  }) async {
    final keys = password == null && keyFile == null && outerKey == null
        ? null
        : {
            'password': ?password,
            if (keyFile != null) 'keyFile': base64.encode(keyFile),
            'outerKey': ?outerKey,
          };
    final token = githubToken?.trim();
    await _request('vault.add', {
      'store': store,
      'location': location,
      'keys': ?keys,
      if (token != null && token.isNotEmpty) 'githubToken': token,
    });
    await load();
  }

  /// The group [uuid] of [file], or null.
  static KdbxGroup? _groupOf(KdbxFile file, KdbxUuid uuid) => file
      .body
      .rootGroup
      .getAllGroups()
      .where((g) => g.uuid == uuid)
      .firstOrNull;

  /// The group [uuid] of [store], or null.
  KdbxGroup? groupOf(String store, KdbxUuid uuid) {
    final file = _vaults[store]?.file;
    return file == null ? null : _groupOf(file, uuid);
  }

  // Member keys (part-sharing, phase C), in the primary vault's
  // `tsm.sharing` group.

  KdbxFile? get _primaryFile => _vaults.values.firstOrNull?.file;

  /// The names of the vaults the primary lists (its own excluded), or none
  /// while it is not open: what a server may be given.
  List<String> get listedVaultNames => [
    if (_primaryFile case final primary?)
      for (final k in TomSecretsPrimaryVaults(primary).list()) k.name,
  ];

  /// **[D]** The locators of the vaults the primary lists, each with its
  /// tsm server's identity key (base64; null for a vault on no tsm server):
  /// the clients whose tenant keys this device may manage (protocol.md
  /// 6.33).
  List<({String locator, String? serverIdentity})> get listedVaultServers => [
    if (_primaryFile case final primary?)
      for (final k in TomSecretsPrimaryVaults(primary).list())
        (locator: k.locator, serverIdentity: k.serverIdentity),
  ];

  /// The `github:` repositories (`owner/name`) of the vaults the primary
  /// lists, its own excluded: where a server's control location may go
  /// (protocol.md 6.14).
  List<String> get listedVaultRepositories => tomSecretsVaultRepositories([
    if (_primaryFile case final primary?)
      for (final k in TomSecretsPrimaryVaults(primary).list()) k.locator,
  ]);

  /// The GitHub repository (`owner/name`) of the primary vault, or null
  /// while it is not open or not on GitHub.
  String? get primaryRepository => switch (_vaults.values.firstOrNull) {
    final primary? => tomSecretsGitHubRepositoryOf(primary.location),
    null => null,
  };

  /// The primary's store name, or null while it is not open.
  String? get primaryStore => _vaults.keys.firstOrNull;

  /// Why the primary cannot take a member key or a member now (read-only,
  /// not open), or null. A text reference, rendered with
  /// `tomSecretsText` ([readOnlyReason]).
  TomSecretsTextRef? get sharingReadOnlyReason {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) {
      return tomSecretsRef('session.readOnly.primaryClosedMessage');
    }
    return readOnlyReason(primary.store);
  }

  /// The `member-key` entry in use (the newest), or null before the user
  /// has one.
  TomSecretsEntryRef? get memberKeyEntry {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return null;
    final entries = tomSecretsMemberKeyEntries(primary.file);
    // Why: during a rotation the current key is the one the record does not
    // name, whatever the creation times say (two keys made in one second).
    final rotating = TomSecretsRotations(primary.file)
        .list()
        .where((r) => r.kind == TomSecretsRotationKind.memberKey)
        .firstOrNull;
    final entry = rotating == null
        ? entries.firstOrNull
        : entries
                  .where(
                    (e) =>
                        tomSecretsMemberKeyRecipientOf(e)?.fingerprint !=
                        rotating.target,
                  )
                  .firstOrNull ??
              entries.firstOrNull;
    return entry == null ? null : TomSecretsEntryRef(primary.store, entry.uuid);
  }

  /// The user's member key's public key, read without its identity.
  TomSecretsAgeRecipient? get memberKeyRecipient {
    final ref = memberKeyEntry;
    final entry = ref == null ? null : entryOf(ref);
    return entry == null ? null : tomSecretsMemberKeyRecipientOf(entry);
  }

  /// When the member key was made.
  DateTime? get memberKeyCreated {
    final ref = memberKeyEntry;
    return ref == null ? null : entryOf(ref)?.times.creationTime.get();
  }

  /// The name the user gives with their member key (the entry's
  /// `UserName`), shown in the published key file.
  String get memberName {
    final ref = memberKeyEntry;
    final entry = ref == null ? null : entryOf(ref);
    return entry?.getString(KdbxKeyCommon.USER_NAME)?.getText() ?? '';
  }

  /// The id of the signing key of the member key in use, as its entry
  /// records it, or null until [ensureMemberSigningKey] has recorded it.
  String? get memberSigningKeyId {
    final ref = memberKeyEntry;
    final entry = ref == null ? null : entryOf(ref);
    return entry == null
        ? null
        : tomSecretsOwnSigningKeyOf(entry) ?? _derivedSigningKeyIds[ref!.uuid];
  }

  /// Signing key ids derived for member keys whose entry cannot take them
  /// (the primary read-only), by entry.
  final Map<KdbxUuid, String> _derivedSigningKeyIds = {};

  /// Records the signing key id of the member key in use on its entry when
  /// it has none (a key made before signed shares), and saves the primary;
  /// where the primary is read-only it is only kept in memory. Answers it.
  Future<String?> ensureMemberSigningKey() async {
    final known = memberSigningKeyId;
    if (known != null) return known;
    final ref = memberKeyEntry;
    final entry = ref == null ? null : entryOf(ref);
    if (ref == null || entry == null) return null;
    final key = await tomSecretsMemberKeyOf(entry);
    try {
      if (sharingReadOnlyReason != null) {
        final id = tomSecretsSigningKeyId(
          (await tomSecretsMemberSigningKey(key)).publicKey,
        );
        _derivedSigningKeyIds[ref.uuid] = id;
        notifyListeners();
        return id;
      }
      final id = await tomSecretsRecordOwnSigningKey(entry, key);
      await save(ref.store);
      return id;
    } finally {
      key.dispose();
    }
  }

  /// The published key file of the user's member key (`age`'s recipients
  /// format, naming its owner and signing key), or null before the signing
  /// key is known ([ensureMemberSigningKey]).
  String? get memberCard {
    final key = memberKeyRecipient;
    final id = memberSigningKeyId;
    if (key == null || id == null) return null;
    return tomSecretsMemberCard(
      key,
      name: memberName,
      signingKeyId: id,
      created: memberKeyCreated,
    );
  }

  /// The fingerprint people compare for the user's member key: of the
  /// published key with its signing key, short; null before the signing key
  /// is known.
  String? get memberCardFingerprint {
    final key = memberKeyRecipient;
    final id = memberSigningKeyId;
    if (key == null || id == null) return null;
    return tomSecretsShortFingerprint(tomSecretsMemberCardFingerprint(key, id));
  }

  /// Makes the user's member key (a hybrid `age` key, DP-177) into the
  /// primary vault and saves it; the identity never leaves the vault.
  /// Refused when the user has one already.
  Future<TomSecretsAgeRecipient> createMemberKey({String name = ''}) async {
    final file = _primaryFile;
    if (file == null) throw StateError('no primary is open');
    final why = sharingReadOnlyReason;
    if (why != null) {
      throw TomSecretsStateRefused(why, 'the primary cannot be written now');
    }
    if (tomSecretsMemberKeyEntries(file).isNotEmpty) {
      throw TomSecretsStateRefused(
        tomSecretsRef('sharing.refusals.memberKeyExistsMessage'),
        'a member key exists already',
      );
    }
    final key = await TomSecretsMemberKey.generate();
    try {
      final entry = tomSecretsAddMemberKey(file, key);
      if (name.trim().isNotEmpty) {
        entry.setString(KdbxKeyCommon.USER_NAME, PlainValue(name.trim()));
      }
      await tomSecretsRecordOwnSigningKey(entry, key);
      await save(_vaults.values.first.store);
      return key.recipient;
    } finally {
      key.dispose();
    }
  }

  /// Sets the name given with the member key, and saves.
  Future<void> setMemberName(String name) async {
    final ref = memberKeyEntry;
    if (ref == null) throw StateError('no member key');
    await updateEntry(
      ref,
      (e) => e.modify(
        () => e.setString(KdbxKeyCommon.USER_NAME, PlainValue(name.trim())),
      ),
    );
  }

  /// The directory of members (the public keys received), by name.
  List<TomSecretsMember> get members {
    final file = _primaryFile;
    return file == null ? const [] : tomSecretsMembers(file);
  }

  /// Adds a received public key to the directory as [name] with the id of
  /// its owner's [signingKey] (from their published key file; a member held
  /// without one takes it) ([checked]: the day the user compared its
  /// fingerprint with its owner) and saves the primary. Throws [TomSecretsMemberKeyException] for a key the directory
  /// holds, the user's own, or an invalid one.
  Future<void> addMember(
    String name,
    TomSecretsAgeRecipient recipient, {
    String? signingKey,
    DateTime? checked,
  }) async {
    final file = _primaryFile;
    if (file == null) throw StateError('no primary is open');
    final why = sharingReadOnlyReason;
    if (why != null) {
      throw TomSecretsStateRefused(why, 'the primary cannot be written now');
    }
    await tomSecretsAddMember(
      file,
      name: name,
      recipient: recipient,
      signingKey: signingKey,
      checked: checked,
    );
    await save(_vaults.values.first.store);
  }

  /// Records that the user compared [member]'s fingerprint today, and saves.
  Future<void> markMemberChecked(TomSecretsMember member) => updateEntry(
    TomSecretsEntryRef(_vaults.values.first.store, member.entry.uuid),
    (e) => tomSecretsMarkMemberChecked(e, DateTime.now()),
  );

  /// Removes [member] from the directory (to the recycle bin), and saves.
  Future<void> removeMember(TomSecretsMember member) => deleteEntries([
    TomSecretsEntryRef(_vaults.values.first.store, member.entry.uuid),
  ]);

  // Shared vaults (part-sharing, phase C): the recipients file beside each
  // is read and written through the service, opened with the member key.

  /// The user as a member of a shared vault: their name and member key.
  TomSecretsSharedVaultMember _self(TomSecretsAgeRecipient own) => (
    name: memberName.trim().isEmpty ? 'Me' : memberName.trim(),
    recipient: own,
  );

  /// The open shared vaults (kind `shared`), the primary never among them.
  List<String> get sharedVaults => [
    for (final v in _vaults.values.skip(1))
      if (kindOf(v.store) == TomSecretsVaultKind.shared) v.store,
  ];

  /// The keys and members of a shared vault, from its recipients file
  /// opened with the member key: of the store [store], or of the vault at
  /// [location] not listed yet, read with [githubToken]. Throws
  /// [TomSecretsSharedVaultException] (`notAMember`) when the vault is not
  /// shared with the user's key, `TomSecretsAdminException` (`not_found`,
  /// reason `no_recipients`) when it has no recipients file.
  Future<TomSecretsSharedVaultRead> readSharedVault({
    String? store,
    String? location,
    String? githubToken,
    String? serverIdentity,
  }) async {
    final answer = await _request('vault.recipients', {
      'store': ?store,
      'location': ?location,
      'githubToken': ?githubToken,
      'serverIdentity': ?serverIdentity,
    });
    final bytes = base64.decode(answer['bytes']! as String);
    final primary = _primaryFile;
    final entries = primary == null
        ? const <KdbxEntry>[]
        : tomSecretsMemberKeyEntries(primary);
    if (entries.isEmpty) {
      throw TomSecretsStateRefused(
        tomSecretsRef('session.refusals.memberKeyFirstMessage'),
        'no member key: make it first',
      );
    }
    // During a member key's rotation the file may be for the old or the
    // new key (part-key-rotation): each is tried, the newest first.
    TomSecretsSharedVaultException? notMember;
    for (final entry in entries) {
      final key = await tomSecretsMemberKeyOf(entry);
      try {
        final keys = await tomSecretsReadRecipientsFile(bytes, key);
        return TomSecretsSharedVaultRead(
          keys: keys,
          location: answer['location']! as String,
          revision: answer['revision']! as String,
        );
      } on TomSecretsSharedVaultException catch (e) {
        if (e.reason != TomSecretsSharedVaultFailure.notAMember) rethrow;
        notMember = e;
      } finally {
        key.dispose();
      }
    }
    throw notMember!;
  }

  /// Creates the shared vault [spec] names (its name, place, outer
  /// encryption; its kind is `shared`) for the user and [members] (hybrid
  /// keys only): a key file alone opens it, and its recipients file goes
  /// beside it. The vault is listed in the primary with its keys and
  /// served; the members need write access to its repository, which the
  /// user grants on GitHub.
  Future<String> createSharedVault(
    TomSecretsNewVaultSpec spec,
    List<TomSecretsMember> members, {
    DateTime? now,
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final own = memberKeyRecipient;
    if (own == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef('session.refusals.memberKeyFirstMessage'),
        'no member key: make it first',
      );
    }
    final name = spec.name;
    if ({
      ..._vaults.keys,
      for (final v in TomSecretsPrimaryVaults(primary.file).list()) v.name,
    }.contains(name)) {
      throw ArgumentError.value(name, 'name', 'a vault $name exists already');
    }
    final location = tomSecretsNewVaultLocation(spec, primary.location);
    // **[D]** On a tsm server the vault gets a key of its own there, which
    // its recipients file carries to the members (devices of the server's
    // client, protocol.md 6.17).
    final onServer = spec.place == TomSecretsNewVaultPlace.tsmServer;
    final keys = TomSecretsSharedVaultKeys.generate(
      name,
      members: [
        _self(own),
        for (final m in members) (name: m.name, recipient: m.recipient),
      ],
      outer: spec.outer,
      server: onServer
          ? tomSecretsNewSharedVaultServer(spec.serverIdentity!)
          : null,
    );
    final purpose = spec.purpose?.trim();
    final file = tomSecretsNewSharedVault(
      name,
      keys,
      purpose: purpose == null || purpose.isEmpty ? null : purpose,
    );
    final bytes = await tomSecretsEncodeStored(
      location,
      file,
      outerKey: keys.repositoryKey,
      cipher: spec.cipher,
      slots: _slots,
    );
    final device = await _deviceSettings();
    final at = (now ?? DateTime.now()).toUtc();
    final token = spec.githubToken?.trim();
    try {
      await _request('vault.create', {
        'store': name,
        'location': location,
        'bytes': base64.encode(bytes),
        'keys': {
          'keyFile': base64.encode(keys.keyFile),
          'outerKey': ?keys.repositoryKey,
        },
        'recipients': base64.encode(await tomSecretsWriteRecipientsFile(keys)),
        if (token != null && token.isNotEmpty) 'githubToken': token,
        if (keys.server case final server?) ...{
          'serverIdentity': server.identity,
          'sharedKey': {'device': server.device, 'seeds': server.seeds},
        },
        'keysDue': tomSecretsAddMonths(
          at,
          device.vaultKeyAgeMonths,
        ).toIso8601String(),
      });
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      keys.dispose();
    }
    await load();
    return location;
  }

  /// Adds [member] (a hybrid key) to the shared vault [store]: its
  /// recipients file written again for one member more, over the file as
  /// read (a member who changed it meanwhile makes it `stale_base`: read
  /// again). The vault and its keys stay.
  Future<void> addSharedVaultMember(
    String store,
    TomSecretsMember member,
  ) async {
    final read = await readSharedVault(store: store);
    final next = read.keys.withMember((
      name: member.name,
      recipient: member.recipient,
    ));
    try {
      await _request('vault.recipients.set', {
        'store': store,
        'bytes': base64.encode(await tomSecretsWriteRecipientsFile(next)),
        'baseRevision': read.revision,
      });
    } finally {
      read.keys.dispose();
      next.dispose();
    }
  }

  /// Removes the member [recipient] from the shared vault [store] (not the
  /// user's own key): new keys (a key file, and a repository key when outer
  /// encrypted) listed in the primary, then the vault re-keyed and its
  /// recipients file for the members left written with it in one commit.
  /// The removed member keeps what they saw, and older versions in the
  /// history stay readable to them. Answers the vault's entries, for the
  /// offer to rotate the important ones.
  Future<List<TomSecretsEntryRef>> removeSharedVaultMember(
    String store,
    TomSecretsAgeRecipient recipient, {
    DateTime? now,
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    if (recipient == memberKeyRecipient) {
      throw TomSecretsArgumentRefused(
        tomSecretsRef('sharedVaults.refusals.ownKeyMessage'),
        recipient,
        'recipient',
        'the own member key cannot be removed',
      );
    }
    final read = await readSharedVault(store: store);
    final next = read.keys.withoutMember(recipient);
    try {
      return await _rekeyShared(store, next, now: now);
    } finally {
      read.keys.dispose();
      next.dispose();
    }
  }

  /// Re-keys the shared vault [store] to [next] (a member removed, its key
  /// rotated): the new keys listed in the primary first, then the vault
  /// saved under them with its recipients file in one commit. [inVault]
  /// changes the vault's file first (a rotation record, whose lock refuses
  /// before anything is written). Answers the vault's entries.
  Future<List<TomSecretsEntryRef>> _rekeyShared(
    String store,
    TomSecretsSharedVaultKeys next, {
    DateTime? now,
    void Function(KdbxFile file)? inVault,
  }) async {
    final primary = _vaults.values.first;
    final list = TomSecretsPrimaryVaults(primary.file);
    final listed = list.byName(store);
    if (listed == null) throw StateError('the primary lists no $store');
    var opened = false;
    if (_vaultOf(store) == null) {
      await openUnserved(store);
      opened = true;
    }
    final vault = _vaultOf(store)!;
    inVault?.call(vault.file);
    final device = await _deviceSettings();
    final at = (now ?? DateTime.now()).toUtc();
    list.put(
      TomSecretsVaultKeys(
        name: listed.name,
        locator: listed.locator,
        keyFile: Uint8List.fromList(next.keyFile),
        outerKey: next.repositoryKey,
        githubToken: listed.githubToken,
        githubTokenExpires: listed.githubTokenExpires,
        expires: tomSecretsAddMonths(at, device.vaultKeyAgeMonths),
        // A vault on a tsm server: its new key there, which replaces the old
        // one in the vault's device list as it is saved.
        serverIdentity: next.server?.identity ?? listed.serverIdentity,
        realmDevice: next.server?.device ?? listed.realmDevice,
        realmKey: next.server?.seeds ?? listed.realmKey,
      ),
    );
    await save(primary.store);
    vault.file.credentials = next.credentials;
    if (next.repositoryKey != null) vault.outerKey = next.repositoryKey;
    await save(store, recipients: await tomSecretsWriteRecipientsFile(next));
    final reopened = _vaultOf(store)!;
    final refs = [
      for (final e in reopened.file.body.rootGroup.getAllEntries())
        if (e.label != tomSecretsMetadataTitle)
          TomSecretsEntryRef(store, e.uuid),
    ];
    if (opened) closeEditOnly(store);
    return refs;
  }

  // The guided rotation with a migration period (part-key-rotation, phase
  // C): the member key and the shared vaults' keys.

  /// The running rotation of the user's member key, or null.
  TomSecretsRotation? get memberKeyRotation {
    final file = _primaryFile;
    if (file == null) return null;
    return TomSecretsRotations(file)
        .list()
        .where((r) => r.kind == TomSecretsRotationKind.memberKey)
        .firstOrNull;
  }

  /// The running rotation of the shared vault [store]'s keys, or null.
  TomSecretsRotation? sharedVaultRotation(String store) {
    final file = _vaultOf(store)?.file;
    return file == null
        ? null
        : TomSecretsRotations(
            file,
          ).of(TomSecretsRotationKind.sharedVault, store);
  }

  /// Writes the recipients file of the shared vault [store] as [change]
  /// makes it from the file as read (null: nothing to change).
  Future<void> _changeRecipients(
    String store,
    TomSecretsSharedVaultKeys? Function(TomSecretsSharedVaultKeys keys) change,
  ) async {
    final read = await readSharedVault(store: store);
    try {
      final next = change(read.keys);
      if (next == null) return;
      try {
        await _request('vault.recipients.set', {
          'store': store,
          'bytes': base64.encode(await tomSecretsWriteRecipientsFile(next)),
          'baseRevision': read.revision,
        });
      } finally {
        if (!identical(next, read.keys)) next.dispose();
      }
    } finally {
      read.keys.dispose();
    }
  }

  /// Rotates the user's member key (part-key-rotation): a new key beside the
  /// old one in the primary, the rotation record started (its migration
  /// period, default 14 days), and every shared vault the user is a member
  /// of written for the old and the new key. The new public key is to be
  /// passed to the members (Sharing). The old key stays until the finish.
  /// Answers the new public key. Refused while a rotation runs; a vault
  /// that cannot be written now stays pending in the record.
  Future<TomSecretsAgeRecipient> startMemberKeyRotation({DateTime? now}) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final why = sharingReadOnlyReason;
    if (why != null) {
      throw TomSecretsStateRefused(why, 'the primary cannot be written now');
    }
    final old = memberKeyRecipient;
    if (old == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef('session.refusals.noMemberKeyMessage'),
        'no member key yet',
      );
    }
    final running = memberKeyRotation;
    if (running != null) {
      throw TomSecretsRotationRefused(
        tomSecretsRef('session.refusals.memberKeyRotatingMessage'),
        'the member key is rotating already',
        running,
      );
    }
    final at = (now ?? DateTime.now()).toUtc();
    final name = memberName.trim();
    final pending = <String>[];
    for (final store in sharedVaults) {
      try {
        final read = await readSharedVault(store: store);
        if (read.keys.hasMember(old)) pending.add(store);
        read.keys.dispose();
      } on Object {
        // A vault it cannot read now is not on this key.
      }
    }
    final key = await TomSecretsMemberKey.generate();
    final TomSecretsAgeRecipient fresh = key.recipient;
    try {
      final entry = tomSecretsAddMemberKey(primary.file, key);
      if (name.isNotEmpty) {
        entry.setString(KdbxKeyCommon.USER_NAME, PlainValue(name));
      }
      await tomSecretsRecordOwnSigningKey(entry, key);
    } finally {
      key.dispose();
    }
    final record = TomSecretsRotation(
      kind: TomSecretsRotationKind.memberKey,
      target: old.fingerprint,
      oldKeyId: old.fingerprint.substring(0, 16),
      newKeyId: fresh.fingerprint.substring(0, 16),
      started: at,
      switched: at,
      endsAt: at.add(tomSecretsRotationPeriod),
      by: name.isEmpty ? 'me' : name,
      pending: pending,
    );
    TomSecretsRotations(primary.file).start(record);
    await save(primary.store);
    final left = <String>[];
    for (final store in pending) {
      try {
        await _changeRecipients(
          store,
          (keys) => keys.hasMember(fresh)
              ? null
              : keys.withMember((name: _self(fresh).name, recipient: fresh)),
        );
      } on Object {
        left.add(store);
      }
    }
    TomSecretsRotations(
      _vaults.values.first.file,
    ).update(record.copyWith(pending: left));
    await save(_vaults.values.first.store);
    return fresh;
  }

  /// Finishes the member key's rotation: the old key dropped from every
  /// shared vault's recipients file (the new one added where it is
  /// missing), then the old key and the record removed from the primary.
  /// Before the migration period is over only with [early] ("finish now").
  /// Answers the vaults that could not be written; the rotation then stays,
  /// naming them, and the old key is kept.
  Future<List<String>> finishMemberKeyRotation({
    bool early = false,
    DateTime? now,
  }) async {
    final record = memberKeyRotation;
    if (record == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef('session.refusals.noMemberKeyRotationMessage'),
        'no rotation of the member key runs',
      );
    }
    final at = (now ?? DateTime.now()).toUtc();
    if (!early && !record.isDueAt(at)) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'session.refusals.migrationPeriodMessage',
          // The day it ends (data).
          params: {'day': record.endsAt.toIso8601String().substring(0, 10)},
        ),
        'the migration period ends on '
        '${record.endsAt.toIso8601String().substring(0, 10)}',
      );
    }
    final fresh = memberKeyRecipient!;
    TomSecretsAgeRecipient? old;
    for (final e in tomSecretsMemberKeyEntries(_vaults.values.first.file)) {
      final r = tomSecretsMemberKeyRecipientOf(e);
      if (r?.fingerprint == record.target) old = r;
    }
    final failed = <String>[];
    if (old != null && old != fresh) {
      final gone = old;
      for (final store in sharedVaults) {
        try {
          await _changeRecipients(store, (keys) {
            if (!keys.hasMember(gone)) return null;
            final withNew = keys.hasMember(fresh)
                ? keys
                : keys.withMember((name: _self(fresh).name, recipient: fresh));
            final next = withNew.withoutRecipient(gone);
            if (!identical(withNew, keys)) withNew.dispose();
            return next;
          });
        } on Object {
          failed.add(store);
        }
      }
    }
    final file = _vaults.values.first.file;
    final records = TomSecretsRotations(file);
    if (failed.isNotEmpty) {
      records.update(record.copyWith(pending: failed));
      await save(_vaults.values.first.store);
      return failed;
    }
    final entries = tomSecretsMemberKeyEntries(file);
    final stale = entries
        .where(
          (e) =>
              tomSecretsMemberKeyRecipientOf(e)?.fingerprint == record.target,
        )
        .firstOrNull;
    if (stale != null && entries.length > 1) {
      // The old private key leaves the vault for good (no recycle bin).
      file.deletePermanently(stale);
    }
    records.end(TomSecretsRotationKind.memberKey, record.target);
    await save(_vaults.values.first.store);
    return const [];
  }

  /// Rotates the shared vault [store]'s keys without removing anyone
  /// (part-key-rotation): new keys for the same members, the rotation record
  /// written into the vault (its lock and migration period), the new keys
  /// listed in the primary and the vault re-keyed with its recipients file
  /// in one commit. The members take up the new key at their next load; a
  /// device that has not yet reads its copy under the old key, read-only.
  Future<void> rotateSharedVaultKeys(String store, {DateTime? now}) async {
    final read = await readSharedVault(store: store);
    final next = read.keys.rotated();
    final at = (now ?? DateTime.now()).toUtc();
    final own = memberKeyRecipient;
    try {
      await _rekeyShared(
        store,
        next,
        now: now,
        inVault: (file) => TomSecretsRotations(file).start(
          TomSecretsRotation(
            kind: TomSecretsRotationKind.sharedVault,
            target: store,
            oldKeyId: read.keys.keyId,
            newKeyId: next.keyId,
            started: at,
            switched: at,
            endsAt: at.add(tomSecretsRotationPeriod),
            by: memberName.trim().isEmpty ? 'me' : memberName.trim(),
            pending: [
              for (final m in read.keys.members)
                if (m.recipient != own) m.name,
            ],
          ),
        ),
      );
    } finally {
      read.keys.dispose();
      next.dispose();
    }
  }

  /// Finishes the rotation of the shared vault [store]'s keys: the record
  /// removed, and the history of its GitHub repository compacted, so no
  /// commit keeps the vault under the old key. Before the migration period
  /// is over only with [early]. Answers why the compaction failed, or null.
  Future<String?> finishSharedVaultRotation(
    String store, {
    bool early = false,
    DateTime? now,
  }) async {
    final record = sharedVaultRotation(store);
    if (record == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'sharedVaults.refusals.noRotationMessage',
          params: {'store': store},
        ),
        'no rotation of $store runs',
      );
    }
    final at = (now ?? DateTime.now()).toUtc();
    if (!early && !record.isDueAt(at)) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'session.refusals.migrationPeriodMessage',
          // The day it ends (data).
          params: {'day': record.endsAt.toIso8601String().substring(0, 10)},
        ),
        'the migration period ends on '
        '${record.endsAt.toIso8601String().substring(0, 10)}',
      );
    }
    TomSecretsRotations(
      _vaultOf(store)!.file,
    ).end(TomSecretsRotationKind.sharedVault, store);
    await save(store);
    final listed = TomSecretsPrimaryVaults(
      _vaults.values.first.file,
    ).byName(store);
    final slug = listed == null
        ? null
        : tomSecretsGitHubRepositoryOf(listed.locator);
    if (slug == null) return null;
    try {
      await _request('compact', {
        'repository': slug,
        'retentionDays': 0,
      });
      return null;
    } on TomSecretsAdminException catch (e) {
      return e.message;
    }
  }

  /// Joins the shared vault at [location] (`github:` or `file:`): its
  /// recipients file read with [githubToken] (that repository's token, kept
  /// in the vault's entry), opened with the member key, and the vault
  /// listed in the primary as [name] (default the name the file gives) with
  /// its keys, then served.
  Future<String> joinSharedVault({
    required String location,
    String? name,
    String? githubToken,
    String? serverIdentity,
    DateTime? now,
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final token = githubToken?.trim();
    final read = await readSharedVault(
      location: location.trim(),
      githubToken: token == null || token.isEmpty ? null : token,
      serverIdentity: serverIdentity,
    );
    try {
      final store = (name ?? '').trim().isEmpty
          ? read.keys.vault
          : name!.trim();
      if (!tomSecretsStoreNamePattern.hasMatch(store)) {
        throw ArgumentError.value(store, 'name', 'not a store name');
      }
      final list = TomSecretsPrimaryVaults(primary.file);
      if (store == primary.store ||
          _vaults.containsKey(store) ||
          list.byName(store) != null) {
        throw ArgumentError.value(
          store,
          'name',
          'a vault $store exists already',
        );
      }
      final device = await _deviceSettings();
      final at = (now ?? DateTime.now()).toUtc();
      list.put(
        TomSecretsVaultKeys(
          name: store,
          locator: read.location,
          keyFile: Uint8List.fromList(read.keys.keyFile),
          outerKey: read.keys.repositoryKey,
          githubToken: token == null || token.isEmpty ? null : token,
          expires: tomSecretsAddMonths(at, device.vaultKeyAgeMonths),
          // **[D]** On a tsm server: the vault's own key there.
          serverIdentity: read.keys.server?.identity,
          realmDevice: read.keys.server?.device,
          realmKey: read.keys.server?.seeds,
        ),
      );
      await save(primary.store);
      await _request('reload');
      await load();
      return store;
    } finally {
      read.keys.dispose();
    }
  }

  /// The shared vaults the primary lists whose keys no longer open them
  /// (another member removed someone and re-keyed): their recipients files
  /// read again, and the new keys listed in the primary, then served.
  /// Answers the vaults taken up; a vault not shared with the user's key
  /// any more, or without a recipients file, is left as it is.
  Future<List<String>> refreshSharedVaultKeys() async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null || memberKeyEntry == null) return const [];
    if (readOnlyReason(primary.store) != null) return const [];
    final list = TomSecretsPrimaryVaults(primary.file);
    final stuck = [
      for (final v in list.list())
        if (connection.stores[v.name]?.state == 'needs_unlock' ||
            // A shared vault on a tsm server whose key there another member
            // replaced: the server refuses the old one.
            (v.realmDevice?.startsWith(tomSecretsSharedRealmDevicePrefix) ==
                    true &&
                connection.stores[v.name]?.state == 'token_expired') ||
            _failures.any((f) => f.store == v.name))
          v,
    ];
    final updated = <String>[];
    for (final listed in stuck) {
      final TomSecretsSharedVaultRead read;
      try {
        read = await readSharedVault(store: listed.name);
      } on Object {
        continue;
      }
      try {
        final same =
            listed.keyFile != null &&
            listEquals(listed.keyFile, read.keys.keyFile) &&
            listed.outerKey == read.keys.repositoryKey &&
            (read.keys.server == null ||
                read.keys.server!.device == listed.realmDevice);
        if (same) continue;
        list.put(
          TomSecretsVaultKeys(
            name: listed.name,
            locator: listed.locator,
            keyFile: Uint8List.fromList(read.keys.keyFile),
            outerKey: read.keys.repositoryKey,
            githubToken: listed.githubToken,
            githubTokenExpires: listed.githubTokenExpires,
            expires: listed.expires,
            serverIdentity: read.keys.server?.identity ?? listed.serverIdentity,
            realmDevice: read.keys.server?.device ?? listed.realmDevice,
            realmKey: read.keys.server?.seeds ?? listed.realmKey,
          ),
        );
        updated.add(listed.name);
      } finally {
        read.keys.dispose();
      }
    }
    if (updated.isEmpty) return updated;
    await save(primary.store);
    await _request('reload');
    await load();
    return updated;
  }

  // Single-entry exports and the inbox folders (part-sharing, phase C,
  // BP-34): a share written in the desktop app, read wherever the member key
  // is, carried as text, QR code, file or through a shared vault's inbox.

  /// Runs [use] with every member key of the primary opened as an `age`
  /// identity (the old one too during its rotation), disposed after.
  Future<T> _withMemberKeys<T>(
    Future<T> Function(List<TomSecretsAgeIdentity> identities) use,
  ) async {
    final file = _primaryFile;
    final keys = <TomSecretsMemberKey>[
      if (file != null)
        for (final e in tomSecretsMemberKeyEntries(file))
          await tomSecretsMemberKeyOf(e),
    ];
    try {
      return await use([for (final k in keys) TomSecretsAgeHybridIdentity(k)]);
    } finally {
      for (final k in keys) {
        k.dispose();
      }
    }
  }

  /// The share of [refs] as an `age` file: to [recipients] (members' hybrid
  /// keys, or classical keys alone) or under [passphrase]; it names the
  /// user (their member name and key's fingerprint) as its sender and is
  /// signed with their member key's signing key ([signed] false: not
  /// signed, for a QR code, which a signature does not fit).
  Future<Uint8List> writeShare(
    List<TomSecretsEntryRef> refs, {
    List<TomSecretsAgeRecipient>? recipients,
    String? passphrase,
    int workFactor = tomSecretsAgeDefaultWorkFactor,
    DateTime? now,
    bool signed = true,
  }) async {
    final entries = [
      for (final r in refs)
        entryOf(r) ?? (throw StateError('no entry ${r.uuid} in ${r.store}')),
    ];
    final own = memberKeyRecipient;
    final name = memberName.trim();
    final ref = memberKeyEntry;
    final ownEntry = ref == null ? null : entryOf(ref);
    final key = ownEntry == null || !signed
        ? null
        : await tomSecretsMemberKeyOf(ownEntry);
    try {
      return await _writeShare(
        entries,
        own,
        name,
        key == null ? null : await tomSecretsMemberSigningKey(key),
        recipients: recipients,
        passphrase: passphrase,
        workFactor: workFactor,
        now: now,
      );
    } finally {
      key?.dispose();
    }
  }

  Future<Uint8List> _writeShare(
    List<KdbxEntry> entries,
    TomSecretsAgeRecipient? own,
    String name,
    TomSecretsApproverKey? signer, {
    List<TomSecretsAgeRecipient>? recipients,
    String? passphrase,
    required int workFactor,
    DateTime? now,
  }) {
    return tomSecretsWriteShare(
      tomSecretsShareOf(
        entries,
        from: own == null
            ? null
            : (
                name: name.isEmpty ? 'Unnamed' : name,
                fingerprint: own.fingerprint,
              ),
        now: now,
      ),
      recipients: recipients,
      passphrase: passphrase,
      workFactor: workFactor,
      signer: signer,
    );
  }

  /// How far [share] can be trusted to come from the member it names,
  /// against the members of the primary and the user's own member keys,
  /// with that member.
  ({TomSecretsShareTrust trust, TomSecretsMember? member}) shareTrust(
    TomSecretsShare share,
  ) {
    final file = _primaryFile;
    return tomSecretsShareTrust(
      share,
      members: members,
      ownIds: {
        if (file != null)
          for (final e in tomSecretsMemberKeyEntries(file))
            ?tomSecretsMemberKeyRecipientOf(e)?.fingerprint,
      },
    );
  }

  /// The share in [bytes] (a `.tsmshare` file, a pasted or scanned armoured
  /// text), opened with the user's member keys or [passphrase]. Throws
  /// `TomSecretsAgeException` (`noMatch` when neither opens it) and
  /// `TomSecretsShareException`.
  Future<TomSecretsShare> readShare(List<int> bytes, {String? passphrase}) =>
      _withMemberKeys(
        (ids) => tomSecretsReadShare(bytes, [
          ...ids,
          if (passphrase != null) TomSecretsAgePassphraseIdentity(passphrase),
        ]),
      );

  /// Imports [share] into [group] of [store] (its root when null) as new
  /// entries and saves the vault. Answers them.
  Future<List<TomSecretsEntryRef>> importShare(
    TomSecretsShare share,
    String store,
    KdbxUuid? group,
  ) async {
    if (tomSecretsShareRefused(shareTrust(share).trust)) {
      throw TomSecretsStateRefused(
        tomSecretsRef('shareDialogs.refusals.forgedMessage'),
        'the share is not signed by the member it names',
      );
    }
    final file = _vaultOf(store)?.file;
    if (file == null) throw StateError('$store is not open');
    if (readOnlyReason(store) case final why?) {
      throw TomSecretsStateRefused(why, '$store cannot be written now');
    }
    final target = group == null
        ? file.body.rootGroup
        : _groupOf(file, group) ?? file.body.rootGroup;
    final added = tomSecretsImportShare(file, target, share);
    await _saveImported(store);
    return [for (final e in added) TomSecretsEntryRef(store, e.uuid)];
  }

  /// The shared vaults whose members include every one of [recipients]:
  /// where a share for them can go through the inbox.
  Future<List<String>> inboxVaultsFor(
    List<TomSecretsAgeRecipient> recipients,
  ) async {
    final out = <String>[];
    for (final store in sharedVaults) {
      if (readOnlyReason(store) != null) continue;
      try {
        final read = await readSharedVault(store: store);
        try {
          if (recipients.every(read.keys.hasMember)) out.add(store);
        } finally {
          read.keys.dispose();
        }
      } on Object {
        // A vault it cannot read now offers no inbox.
      }
    }
    return out;
  }

  /// Puts the share [bytes] into the inbox folder of each of [recipients]
  /// beside the shared vault [store] — **[C]** or, when the vault's mailbox
  /// relay is a relay server, into their mailboxes there through the
  /// service (`relay.put`, with the instance token it keeps; a refusal is
  /// thrown as the service's `unavailable` with the relay's reason). Answers
  /// the package's name.
  Future<String> putIntoInbox(
    String store,
    List<TomSecretsAgeRecipient> recipients,
    Uint8List bytes,
  ) async {
    final relay = mailboxRelayOf(store);
    if (relay != null && relay.kind == TomSecretsRelayKind.server) {
      final answer = await _request('relay.put', {
        'relay': relay.text,
        'members': [for (final r in recipients) r.fingerprint],
        'bytes': base64.encode(bytes),
      });
      return answer['name']! as String;
    }
    final answer = await _request('inbox.put', {
      'store': store,
      'members': [for (final r in recipients) r.fingerprint],
      'bytes': base64.encode(bytes),
    });
    return answer['name']! as String;
  }

  List<TomSecretsInboxPackage> _inbox = const [];

  /// The packages in the user's inbox folders, the newest first.
  List<TomSecretsInboxPackage> get inbox => _inbox;

  bool _checkingInbox = false;

  /// Reads the inbox folders beside every shared vault (at each load, the
  /// sync): the packages in the user's own folders (each member key's
  /// fingerprint) opened with the member key, and every package of any
  /// folder more than 30 days old deleted. A vault it cannot reach now,
  /// or a service that has no inbox (a phone), is left for the next load.
  Future<void> checkInbox({DateTime? now}) async {
    final file = _primaryFile;
    if (_checkingInbox || file == null) return;
    _checkingInbox = true;
    try {
      final at = (now ?? DateTime.now()).toUtc();
      final own = {
        for (final e in tomSecretsMemberKeyEntries(file))
          ?tomSecretsMemberKeyRecipientOf(e)?.fingerprint,
      };
      final known = {
        for (final p in _inbox) '${p.relay ?? p.store}/${p.member}/${p.name}',
      };
      final found = <TomSecretsInboxPackage>[];
      // [C] The vaults whose mailbox is a relay server: read there, once
      // per relay, with the member keys (part-relay).
      final relays = <String, String>{};
      for (final store in sharedVaults) {
        final relay = mailboxRelayOf(store);
        if (relay != null && relay.kind == TomSecretsRelayKind.server) {
          relays.putIfAbsent(relay.text, () => store);
        }
      }
      for (final MapEntry(key: relay, value: store) in relays.entries) {
        found.addAll(await _checkRelayMailbox(relay, store, known));
      }
      for (final store in sharedVaults) {
        final mailbox = mailboxRelayOf(store);
        if (mailbox != null && mailbox.kind == TomSecretsRelayKind.server) {
          continue;
        }
        final List<Map<Object?, Object?>> files;
        try {
          final answer = await _request('inbox.list', {
            'store': store,
          });
          files = (answer['files'] as List? ?? const []).cast();
        } on Object {
          continue;
        }
        final expired = [
          for (final f in files)
            if (tomSecretsInboxExpired(f['name']! as String, at))
              {'member': f['member'], 'name': f['name']},
        ];
        if (expired.isNotEmpty && readOnlyReason(store) == null) {
          try {
            await _request('inbox.delete', {
              'store': store,
              'files': expired,
            });
          } on Object {
            // Deleted by the next member's sync.
          }
        }
        for (final f in files) {
          final member = f['member']! as String;
          final name = f['name']! as String;
          if (!own.contains(member) ||
              !tomSecretsIsInboxName(name) ||
              tomSecretsInboxExpired(name, at)) {
            continue;
          }
          final key = '$store/$member/$name';
          if (known.contains(key)) {
            found.add(
              _inbox.firstWhere(
                (p) =>
                    p.relay == null &&
                    '${p.store}/${p.member}/${p.name}' == key,
              ),
            );
            continue;
          }
          found.add(await _readInboxPackage(store, member, name));
        }
      }
      found.sort((a, b) => b.name.compareTo(a.name));
      _inbox = found;
      notifyListeners();
    } finally {
      _checkingInbox = false;
    }
  }

  /// The member keys of the primary, disposed after [use].
  Future<T> _withMemberKeyPairs<T>(
    Future<T> Function(List<TomSecretsMemberKey> keys) use,
  ) async {
    final file = _primaryFile;
    final keys = <TomSecretsMemberKey>[
      if (file != null)
        for (final e in tomSecretsMemberKeyEntries(file))
          await tomSecretsMemberKeyOf(e),
    ];
    try {
      return await use(keys);
    } finally {
      for (final k in keys) {
        k.dispose();
      }
    }
  }

  /// **[C]** The items waiting for this device's member keys on the relay
  /// server [relay] (the mailbox of [store] and of every shared vault on
  /// it), read with each key's proof; [known] are kept as read before. A
  /// relay it cannot reach now is left for the next load.
  Future<List<TomSecretsInboxPackage>> _checkRelayMailbox(
    String relay,
    String store,
    Set<String> known,
  ) async {
    final TomSecretsRelay r;
    try {
      r = _mailboxRelayFor(TomSecretsRelayId.parse(relay));
    } on Object {
      return const [];
    }
    return _withMemberKeyPairs((keys) async {
      final out = <TomSecretsInboxPackage>[];
      for (final key in keys) {
        final member = key.recipient.fingerprint;
        final List<TomSecretsMailboxEntry> entries;
        try {
          entries = await r.list(key);
        } on Object {
          continue;
        }
        for (final e in entries) {
          final id = '$relay/$member/${e.itemId}';
          if (known.contains(id)) {
            out.add(
              _inbox.firstWhere(
                (p) => '${p.relay ?? p.store}/${p.member}/${p.name}' == id,
              ),
            );
            continue;
          }
          out.add(
            await _readInboxPackage(
              store,
              member,
              e.itemId,
              relay: relay,
              read: () => r.fetch(key, e.itemId),
            ),
          );
        }
      }
      return out;
    });
  }

  Future<TomSecretsInboxPackage> _readInboxPackage(
    String store,
    String member,
    String name, {
    String? relay,
    Future<Uint8List> Function()? read,
  }) async {
    final Uint8List bytes;
    try {
      if (read != null) {
        bytes = await read();
      } else {
        final answer = await _request('inbox.read', {
          'store': store,
          'member': member,
          'name': name,
        });
        bytes = base64.decode(answer['bytes']! as String);
      }
    } on Object catch (e) {
      return TomSecretsInboxPackage(
        store: store,
        member: member,
        name: name,
        bytes: Uint8List(0),
        problem: tomSecretsRef(
          'shareDialogs.problems.unreadableMessage',
          // What failed: a text of ours, or what the failing package wrote
          // (data).
          params: {'reason': _describe(e)},
        ),
        relay: relay,
      );
    }
    if (tomSecretsAgeIsPassphrase(bytes)) {
      return TomSecretsInboxPackage(
        store: store,
        member: member,
        name: name,
        bytes: bytes,
        passphrase: true,
        relay: relay,
      );
    }
    try {
      final share = await readShare(bytes);
      return TomSecretsInboxPackage(
        store: store,
        member: member,
        name: name,
        bytes: bytes,
        share: share,
        trust: shareTrust(share).trust,
        relay: relay,
      );
    } on TomSecretsAgeException catch (e) {
      return TomSecretsInboxPackage(
        store: store,
        member: member,
        name: name,
        bytes: bytes,
        problem: tomSecretsLiteral(e.message),
        relay: relay,
      );
    } on TomSecretsShareException catch (e) {
      return TomSecretsInboxPackage(
        store: store,
        member: member,
        name: name,
        bytes: bytes,
        problem: tomSecretsLiteral(e.message),
        relay: relay,
      );
    }
  }

  /// Imports the inbox [package] into [group] of [store] ([passphrase] for
  /// one written under a passphrase), then deletes it from the folder.
  /// Answers the entries imported.
  Future<List<TomSecretsEntryRef>> acceptInboxPackage(
    TomSecretsInboxPackage package,
    String store,
    KdbxUuid? group, {
    String? passphrase,
  }) async {
    final share =
        package.share ?? await readShare(package.bytes, passphrase: passphrase);
    final refs = await importShare(share, store, group);
    await declineInboxPackage(package);
    return refs;
  }

  /// Deletes the inbox [package] from its folder — **[C]** or from its
  /// mailbox on the relay server, with the member key's proof — without
  /// importing it.
  Future<void> declineInboxPackage(TomSecretsInboxPackage package) async {
    final relay = package.relay;
    if (relay != null) {
      final r = _mailboxRelayFor(TomSecretsRelayId.parse(relay));
      await _withMemberKeyPairs((keys) async {
        for (final key in keys) {
          if (key.recipient.fingerprint == package.member) {
            await r.delete(key, package.name);
          }
        }
      });
    } else {
      await _request('inbox.delete', {
        'store': package.store,
        'files': [
          {'member': package.member, 'name': package.name},
        ],
      });
    }
    _inbox = [
      for (final p in _inbox)
        if (!identical(p, package)) p,
    ];
    notifyListeners();
  }

  // The guided rotation of the own vaults with a migration period
  // (part-key-rotation, phase C): prepare (the next keys beside the old ones
  // in the primary, which every device takes), switch (the vaults re-keyed;
  // a repository key rotated alone keeps the old key's slot), finish (the
  // old key gone, the history cut), or cancel before the switch.

  /// The guided rotation running for [store]'s keys, or null: of its key
  /// file (`vaultKeys`, target the store) or of its repository key alone
  /// (`repositoryKey`, target its repository).
  TomSecretsRotation? guidedRotationOf(String store) {
    final file = _primaryFile;
    if (file == null) return null;
    final location = _locationOf(store);
    if (location == null) return null;
    final rotations = TomSecretsRotations(file);
    return rotations.of(TomSecretsRotationKind.vaultKeys, store) ??
        rotations.of(
          TomSecretsRotationKind.repositoryKey,
          tomSecretsRepositoryOf(location),
        );
  }

  /// The devices that do not hold the new key of [rotation] yet (their
  /// device record lacks its id): the ones it still waits for.
  List<TomSecretsDeviceRecord> guidedRotationMissing(
    TomSecretsRotation rotation,
  ) {
    final file = _primaryFile;
    return file == null
        ? const []
        : TomSecretsDeviceRecords(file).missingKey(rotation.newKeyId);
  }

  String? _locationOf(String store) {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) return null;
    if (store == primary.store) return primary.location;
    return TomSecretsPrimaryVaults(primary.file).byName(store)?.locator;
  }

  /// This device's name (`pair.identity`), who a rotation names as started
  /// by.
  Future<String> _deviceName() async {
    try {
      final answer = await _request('pair.identity');
      final device = answer['device'];
      if (device is String && device.isNotEmpty) return device;
    } on Object {
      // Named by the user's member name below.
    }
    return memberName.trim().isEmpty ? 'this device' : memberName.trim();
  }

  /// Prepares a guided rotation of [store]'s keys (step 1): a new key file
  /// ([newKeyFile]) and/or, for a `.tsmx` vault, a new repository key
  /// ([newRepositoryKey]) written beside the old ones into the primary
  /// (each affected vault's entry, the primary's own `next-keys` entry),
  /// nothing re-encrypted, and the rotation record started with its 14-day
  /// migration period and the paired devices as pending. Every device's
  /// service takes the next keys at its next sync. Refused while a guided
  /// rotation of the same target runs, and for a shared vault (its keys
  /// rotate on the Sharing screen).
  Future<TomSecretsRotation> prepareGuidedRotation(
    String store, {
    bool newKeyFile = false,
    bool newRepositoryKey = false,
    DateTime? now,
  }) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    if (!newKeyFile && !newRepositoryKey) {
      throw TomSecretsArgumentRefused(
        tomSecretsRef('keys.refusals.nothingToRotateMessage'),
        newKeyFile,
        'newKeyFile',
        'a new key file or a new repository key',
      );
    }
    if (kindOf(store) == TomSecretsVaultKind.shared) {
      throw TomSecretsStateRefused(
        tomSecretsRef('keys.refusals.sharedOnSharingMessage'),
        'a shared vault\'s key rotates on the Sharing screen',
      );
    }
    final why = readOnlyReason(primary.store);
    if (why != null) {
      throw TomSecretsStateRefused(why, 'the primary cannot be written now');
    }
    final location = _locationOf(store);
    if (location == null) throw StateError('the primary lists no $store');
    final outer = location.endsWith(tomSecretsOuterSuffix);
    if (newRepositoryKey && !outer) {
      throw TomSecretsArgumentRefused(
        tomSecretsRef(
          'session.refusals.notOuterMessage',
          params: {'store': store},
        ),
        newRepositoryKey,
        'newRepositoryKey',
        '$store is not outer encrypted',
      );
    }
    final isPrimary = store == primary.store;
    final held = await _heldKeys([store]);
    final old = held[store]!;
    if (isPrimary && newKeyFile && old['compositeKey'] is String) {
      throw TomSecretsStateRefused(
        tomSecretsRef('keys.refusals.keyFileNeedsPasswordMessage'),
        'changing the key file needs the master password, which the OS '
        'unlock does not hold',
      );
    }
    final record = tomSecretsPrepareGuidedRotation(
      primary.file,
      primaryStore: primary.store,
      primaryLocation: primary.location,
      primaryOuterKey: primary.outerKey,
      store: store,
      newKeyFile: newKeyFile,
      newRepositoryKey: newRepositoryKey,
      oldKeyFile: old['keyFile'] is String
          ? base64.decode(old['keyFile']! as String)
          : null,
      oldOuterKey: old['outerKey'] as String?,
      by: await _deviceName(),
      now: now ?? DateTime.now(),
    );
    await save(primary.store);
    return record;
  }

  /// Switches the guided rotation of [store] (step 2): the next keys become
  /// the keys, written into the primary first (a repository key rotated
  /// alone keeps the old one as the key whose slot the file keeps), then
  /// every affected vault re-keyed: the primary with its new keys, a
  /// repository key rotated alone with two slots. A device holding only the
  /// old key keeps reading a two-slot file but writes nothing; after a key
  /// file change it reads its copy under the old key until it has the new
  /// one. The record names the switch. Works on the primary as it is now
  /// (it is read again first: other devices wrote their device records).
  Future<void> switchGuidedRotation(String store, {DateTime? now}) async {
    await _request('reload');
    await load();
    final primary = _vaults.values.first;
    final record = guidedRotationOf(store);
    if (record == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'keys.refusals.noGuidedMessage',
          params: {'store': store},
        ),
        'no guided rotation of $store runs',
      );
    }
    if (record.switched != null) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'keys.refusals.switchedAlreadyMessage',
          params: {'target': record.target},
        ),
        'the rotation of ${record.target} switched already',
      );
    }
    final at = (now ?? DateTime.now()).toUtc();
    final repositoryOnly = record.kind == TomSecretsRotationKind.repositoryKey;
    final list = TomSecretsPrimaryVaults(primary.file);
    final further = [
      for (final v in list.list())
        if (v.hasNext) v.name,
    ];
    final next = TomSecretsPrimaryNextKeys.of(primary.file);
    final device = await _deviceSettings();
    final opened = <String>[];
    for (final name in further) {
      if (_vaultOf(name) == null) {
        await openUnserved(name);
        opened.add(name);
      }
    }
    for (final name in further) {
      final v = list.byName(name)!;
      list.put(
        v.copyWith(
          keyFile: v.nextKeyFile,
          outerKey: v.nextOuterKey,
          previousOuterKey: repositoryOnly ? v.outerKey : null,
          clearPrevious: !repositoryOnly,
          clearNext: true,
          expires: tomSecretsAddMonths(at, device.vaultKeyAgeMonths),
        ),
      );
    }
    Map<String, Object?>? primaryKeys;
    if (next != null) {
      final held = (await _heldKeys([primary.store]))[primary.store]!;
      final oldOuter = primary.outerKey;
      if (repositoryOnly) {
        TomSecretsPrimaryNextKeys(
          outerKey: next.outerKey,
          previousOuterKey: oldOuter,
        ).writeTo(primary.file);
      }
      final keyFile = next.keyFile != null
          ? base64.encode(next.keyFile!)
          : held['keyFile'] as String?;
      if (next.keyFile != null) {
        primary.file.credentials = tomSecretsVaultCredentials(
          password: held['password'] as String?,
          keyFile: next.keyFile,
        );
      }
      if (next.outerKey != null) {
        primary.outerKey = next.outerKey;
        primary.previousOuterKey = repositoryOnly ? oldOuter : null;
      }
      primaryKeys = {
        ...(next.keyFile == null
            ? _heldKeysWire(held)
            : {'password': held['password'] as String? ?? ''}),
        'keyFile': ?keyFile,
        'outerKey': ?primary.outerKey,
        'previousOuterKey': ?primary.previousOuterKey,
      };
    }
    final rotations = TomSecretsRotations(primary.file);
    rotations.update(record.copyWith(switched: at));
    await save(primary.store, keys: primaryKeys);
    for (final name in further) {
      final vault = _vaultOf(name)!;
      final keys = list.byName(name)!;
      vault.file.credentials = tomSecretsVaultCredentials(
        password: keys.password,
        keyFile: keys.keyFile == null
            ? null
            : Uint8List.fromList(keys.keyFile!),
      );
      vault.outerKey = keys.outerKey;
      vault.previousOuterKey = keys.previousOuterKey;
      await save(name);
    }
    for (final name in opened) {
      closeEditOnly(name);
    }
  }

  /// Finishes the guided rotation of [store] (step 3), after the migration
  /// period or, with [early], at once: the old repository key leaves the
  /// primary (the vaults' entries, the primary's `next-keys` entry), every
  /// two-slot file is written again with the new key's slot only, the
  /// record ends, and the history of every `github:` repository written is
  /// cut (retention 0). Answers the devices that never took the new key and
  /// the repositories whose history could not be cut, with why.
  Future<
    ({List<TomSecretsDeviceRecord> missing, Map<String, String> notCompacted})
  >
  finishGuidedRotation(
    String store, {
    bool early = false,
    DateTime? now,
  }) async {
    await _request('reload');
    await load();
    final primary = _vaults.values.first;
    final record = guidedRotationOf(store);
    if (record == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'keys.refusals.noGuidedMessage',
          params: {'store': store},
        ),
        'no guided rotation of $store runs',
      );
    }
    if (record.switched == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef('keys.refusals.notSwitchedMessage'),
        'the rotation of $store did not switch yet',
      );
    }
    final at = (now ?? DateTime.now()).toUtc();
    if (!early && !record.isDueAt(at)) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'session.refusals.migrationPeriodMessage',
          // The day it ends (data).
          params: {'day': record.endsAt.toIso8601String().substring(0, 10)},
        ),
        'the migration period ends on '
        '${record.endsAt.toIso8601String().substring(0, 10)}',
      );
    }
    final missing = guidedRotationMissing(record);
    final list = TomSecretsPrimaryVaults(primary.file);
    final rewritten = [
      for (final v in list.list())
        if (v.previousOuterKey != null) v.name,
    ];
    final targets = record.kind == TomSecretsRotationKind.vaultKeys
        ? [record.target]
        : rewritten;
    final opened = <String>[];
    for (final name in rewritten) {
      if (_vaultOf(name) == null) {
        await openUnserved(name);
        opened.add(name);
      }
      list.put(list.byName(name)!.copyWith(clearPrevious: true));
    }
    final primaryRewritten = TomSecretsPrimaryNextKeys.clear(primary.file);
    primary.previousOuterKey = null;
    TomSecretsRotations(primary.file).end(record.kind, record.target);
    await save(primary.store);
    for (final name in rewritten) {
      _vaultOf(name)!.previousOuterKey = null;
      await save(name);
    }
    for (final name in opened) {
      closeEditOnly(name);
    }
    final repositories = {
      for (final name in {
        ...targets,
        ...rewritten,
        if (primaryRewritten) primary.store,
      })
        ?tomSecretsGitHubRepositoryOf(_locationOf(name) ?? ''),
    };
    final notCompacted = <String, String>{};
    for (final slug in repositories) {
      try {
        await _request('compact', {
          'repository': slug,
          'retentionDays': 0,
        });
      } on TomSecretsAdminException catch (e) {
        notCompacted[slug] = e.message;
      }
    }
    return (missing: missing, notCompacted: notCompacted);
  }

  /// Cancels the guided rotation of [store] before its switch: the next
  /// keys leave the primary (and with it every device's keychain at its
  /// next sync) and the record ends. After the switch a rotation only goes
  /// forward.
  Future<void> cancelGuidedRotation(String store) async {
    final primary = _vaults.values.firstOrNull;
    if (primary == null) throw StateError('no primary is open');
    final record = guidedRotationOf(store);
    if (record == null) {
      throw TomSecretsStateRefused(
        tomSecretsRef(
          'keys.refusals.noGuidedMessage',
          params: {'store': store},
        ),
        'no guided rotation of $store runs',
      );
    }
    if (record.switched != null) {
      throw TomSecretsStateRefused(
        tomSecretsRef('keys.refusals.onlyForwardMessage'),
        'the rotation of $store switched already: it only goes forward',
      );
    }
    final list = TomSecretsPrimaryVaults(primary.file);
    for (final v in list.list()) {
      if (v.hasNext) list.put(v.copyWith(clearNext: true));
    }
    TomSecretsPrimaryNextKeys.clear(primary.file);
    TomSecretsRotations(primary.file).end(record.kind, record.target);
    await save(primary.store);
  }

  /// Marks [refs] for rotation after a member was removed: each gets the
  /// tag `rotate` and expires today, so the Health screen lists it until
  /// its secret is changed (at its service too).
  Future<void> markForRotation(Iterable<TomSecretsEntryRef> refs) {
    final today = DateTime.now().toUtc();
    return _onEntries(
      refs,
      (file, entry) => tomSecretsMarkForRotation(entry, today),
    );
  }

  void _reindex() {
    _indexRevision++;
    _resolution = null;
    final views = <TomSecretsEntryView>[];
    for (final vault in _vaults.values) {
      final root = vault.file.body.rootGroup;
      final bin = vault.file.recycleBin;
      final overlays = <String, int>{};
      final plain = <(KdbxEntry, List<String>, bool)>[];
      void walk(KdbxGroup group, List<String> path, bool inBin) {
        for (final entry in group.entries) {
          if (path.any(tomSecretsIsOverlayGroup)) {
            final base = [
              ...path.where((p) => !tomSecretsIsOverlayGroup(p)),
              entry.label ?? '',
            ].join('/');
            overlays[base] = (overlays[base] ?? 0) + 1;
          } else {
            plain.add((entry, path, inBin));
          }
        }
        for (final child in group.groups) {
          walk(child, [
            ...path,
            child.name.get() ?? '',
          ], inBin || (bin != null && child.uuid == bin.uuid));
        }
      }

      walk(root, const [], false);
      for (final (entry, path, inBin) in plain) {
        views.add(
          TomSecretsEntryView._(
            ref: TomSecretsEntryRef(vault.store, entry.uuid),
            entry: entry,
            groups: path,
            overlays: overlays[[...path, entry.label ?? ''].join('/')] ?? 0,
            inRecycleBin: inBin,
            isProduct:
                tomSecretsIsProductPath(path) ||
                (path.isEmpty && entry.label == tomSecretsMetadataTitle),
          ),
        );
      }
    }
    _index = views;
  }

  /// Drops every vault, the index, the selection and the marks: on `locked`
  /// and when the connection drops.
  void clear() {
    _vaults.clear();
    _failures.clear();
    _unsaved.clear();
    _editOnly.clear();
    _unserved = const [];
    _resolution = null;
    _index = const [];
    _indexRevision++;
    _selectedEntry = null;
    _selectedGroup = null;
    _selectedStore = null;
    _marked.clear();
    _changedElsewhere = null;
    _query = '';
    _showProductGroups = false;
    _showOverlayGroups = false;
    notifyListeners();
  }

  void _onConnection() {
    final c = connection;
    // [D] Another realm worked in: its vaults are opened in place of these.
    if (_loadedRealm != null && _loadedRealm != realm) {
      _waiting.clear();
      _loadedRealm = null;
      _selectedStore = null;
      clear();
    }
    final locked = pinnedRealm == null
        ? c.locked
        : c.realmLocked(pinnedRealm!);
    if (locked || c.phase != TomSecretsConnectionPhase.attached) {
      // A lock or a stop of the service loses a change not written.
      _waiting.clear();
      if (_vaults.isNotEmpty || _index.isNotEmpty) clear();
      return;
    }
    if (_waiting.isNotEmpty) _followWaiting();
    if (_vaults.isEmpty && !_loading && _failures.isEmpty) {
      unawaited(load().catchError((Object _) {}));
    }
  }

  void _onEvent(Map<String, Object?> event) {
    if (event['op'] != 'store_changed') return;
    // [D] Only this session's realm's stores.
    if ((event['realm'] as String? ?? connection.defaultRealmName) != realm) {
      return;
    }
    final store = event['store'];
    if (store is! String || _ownSaves.contains(store)) return;
    final vault = _vaultOf(store);
    if (vault == null || event['revision'] == vault.revision) return;
    unawaited(_changed(store));
  }

  Future<void> _changed(String store) async {
    try {
      if (_unsaved.containsKey(store)) {
        // [D] A change held here, not saved yet: merged into the new file,
        // not read over.
        await _mergeKeptChange(store);
      } else {
        await _reopen(store);
      }
    } on Object catch (e) {
      _failures.add(TomSecretsVaultFailure(store, _describe(e)));
    }
    if (_selectedEntry?.store == store) _changedElsewhere = _selectedEntry;
    _reindex();
    notifyListeners();
  }

  /// Why a vault could not be opened, for the user ([failures]).
  static TomSecretsTextRef _describe(Object e) => switch (e) {
    TomSecretsAdminException(:final kind, :final message, :final details) =>
      details['reason'] == 'too_large'
          ? tomSecretsRef(
              'session.failures.tooLargeMessage',
              params: {'message': message},
            )
          : tomSecretsLiteral('$kind: $message'),
    KdbxInvalidKeyException() => tomSecretsRef(
      'session.failures.keysDoNotOpenMessage',
    ),
    // A relay mailbox's failure, worded from the texts (tsm_i18n14).
    TomSecretsRelayException() => tomSecretsRelayFailureText(e),
    _ => tomSecretsLiteral('$e'),
  };

  /// Test support: the bytes [store] would save now.
  @visibleForTesting
  Future<Uint8List> encodedForTest(String store) {
    final vault = _vaults[store]!;
    return tomSecretsEncodeStored(
      vault.location,
      vault.file,
      outerKey: vault.outerKey,
      cipher: vault.cipher ?? TomSecretsOuterCipher.xchacha20Poly1305,
      slots: _slots,
    );
  }

  @override
  void dispose() {
    unawaited(_events.cancel());
    connection.removeListener(_onConnection);
    unawaited(_written.close());
    clear();
    super.dispose();
  }
}

/// How a save went ([TomSecretsSession.save]).
enum TomSecretsSaveOutcome {
  /// Written as sent.
  written,

  /// Written, merged with what another device wrote meanwhile.
  merged,

  /// Saved on this device only: GitHub cannot be reached (or refused the
  /// token) and the service writes it at the next refresh that reaches
  /// GitHub ([TomSecretsSession.waitingSince]).
  waiting,
}

/// A store's change waiting for GitHub: since when, and whether the
/// service's status counted it yet.
final class _Waiting {
  _Waiting(this.since);

  final DateTime since;
  bool seen = false;
}

/// **[C]** A shared vault's recipients file as read
/// ([TomSecretsSession.readSharedVault]).
final class TomSecretsSharedVaultRead {
  /// What the file holds, read from [location] at [revision].
  const TomSecretsSharedVaultRead({
    required this.keys,
    required this.location,
    required this.revision,
  });

  /// The vault's keys and members; the reader disposes them.
  final TomSecretsSharedVaultKeys keys;

  /// The vault's locator.
  final String location;

  /// The file's revision, which a write names as its base.
  final String revision;
}

/// A vault that could be added (`vault.candidates`, protocol.md 6.4).
@immutable
final class TomSecretsVaultCandidate {
  /// A candidate at [location], named [name] (kept, or a suggestion).
  const TomSecretsVaultCandidate({
    required this.location,
    required this.name,
    required this.keysKept,
  });

  /// Its locator.
  final String location;

  /// Its name: the one it had when it was removed, else a suggestion.
  final String name;

  /// Whether the primary kept its keys (nothing to type).
  final bool keysKept;
}
