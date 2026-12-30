// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Keys screen (part-app, Screens › Keys; part-key-rotation): every key
/// with an expiry or a due date, soonest first — the GitHub tokens, the
/// vaults' key files and repository keys, the approver and approval-link key
/// pairs — with its use, its date, the time left and the reminders; an
/// expired, overdue or soon-due key is marked. A vault's keys get a due
/// date of their own (the entry's Expires in the primary). The rotation
/// ages and reminder starts (DP-85) are this machine's device settings. The
/// product only reminds: a rotation is always the user's click — every
/// vault's master password, key file and repository key are rotated here by
/// hand (part-key-rotation), and a rotation whose re-keyed save failed is
/// finished here. Certificates and PGP keys stored as typed entries are
/// listed by their expiry too (BP-33); their row opens the entry, where a
/// new one is generated or chosen.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show ScopeCapture;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/clients.dart';
import '../state/rotation.dart';
import '../state/scenario_catalogue.dart' show TomSecretsSetupScreen;
import '../state/setup_handoff.dart';
import '../state/server_token.dart';
import '../state/service_connection.dart';
import '../state/new_vault.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/emergency_sheet_offer.dart';
import '../widgets/style.dart';
import 'github_sign_in.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'renew_token_dialog.dart';
import 'server_token_dialog.dart';
import 'device_keys_dialog.dart';
import 'new_vault_dialog.dart' show TomSecretsServerFields;
import 'rotate_dialog.dart';
import 'vault_browser.dart' show tomSecretsGuarded;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart';

/// The Keys screen.
class TomSecretsKeysView extends TomStatefulWidget {
  /// The screen; [onOpen] shows an entry (a certificate's or PGP key's;
  /// default: selects it).
  TomSecretsKeysView({super.key, this.onOpen});

  /// Shows the entry of a certificate or PGP key row.
  final void Function(TomSecretsEntryRef ref)? onOpen;

  @override
  State<TomSecretsKeysView> createState() => _KeysState();
}

class _KeysState extends TomState<TomSecretsKeysView> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// The texts of the notices, resolved when one is shown.
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  List<TomSecretsKeyInfo>? _keys;
  TomSecretsSettingsReport? _settings;
  Map<String, Object?> _draft = const {};

  /// Why the screen could not be read: the service's refusal, or a message
  /// of the session (a literal, § 9).
  TomSecretsTextRef? _error;

  /// Why the last guided rotation step failed, shown in its section: the
  /// service's refusal, or the session's or the core's message (a literal).
  TomSecretsTextRef? _guidedError;

  /// The rotation ages were saved (until the next change).
  bool _agesSaved = false;

  /// Why saving the rotation ages failed.
  TomSecretsTextRef? _agesError;
  List<TomSecretsPendingRotation> _pending = const [];

  /// The vaults the last Finish the rotation re-keyed.
  List<String>? _rekeyed;

  /// Why the last Finish the rotation failed.
  TomSecretsTextRef? _finishError;

  /// What rotating the key pairs answered: the service's description (a
  /// literal, § 9), or why it refused.
  TomSecretsTextRef? _pairsMessage;

  TomSecretsClientsApi get _api =>
      TomSecretsClientsApi(context.read<TomSecretsServiceConnection>());

  @override
  void initState() {
    super.initState();
    unawaited(_load().then((_) => _takeHandoff()));
  }

  /// The setup assistant's handoff to Keys, taken once: the emergency
  /// sheet offered at once, naming the setup's vault when it names one.
  Future<void> _takeHandoff() async {
    if (!mounted) return;
    final handoff = context.read<TomSecretsSetupHandoffs?>()?.take(
      TomSecretsSetupScreen.keys,
    );
    if (handoff == null) return;
    final session = context.read<TomSecretsSession>();
    final vault = handoff.first(const ['vault']);
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'keys.emergencySheet.sheetDialog',
          key: const Key('tsm-keys-setup-sheet'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(
                  tomId: 'keys.emergencySheet.vaultText',
                  key: const Key('tsm-keys-setup-sheet-vault'),
                  params: {'vault': vault ?? ''},
                ),
                SizedBox(height: TomSecretsSpacing.s),
                TomSecretsEmergencySheetOffer(sheet: session.emergencySheet),
              ],
            ),
          ),
          actions: [
            TomFilledButton(
              tomId: 'common.closeButton',
              key: const Key('tsm-keys-setup-sheet-close'),
              onPressed: actions.trigger(
                'common.closeButton',
                () => Navigator.pop(dialog),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _load() async {
    try {
      final session = context.read<TomSecretsSession>();
      final keys = await _api.keys();
      final settings = await _api.settings();
      final pending = await session.pendingRotations();
      if (!mounted) return;
      setState(() {
        // Every system secret has an age (tsm_vuln28): only those reminded
        // of (30 days before it) are rows here; Health lists the same.
        _keys = [
          for (final k in keys)
            if (k.kind != 'secret_age' || k.reminding) k,
        ];
        _settings = settings;
        _pending = pending;
        _draft = settings.device.toJson();
        _error = null;
      });
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _setDue(TomSecretsKeyInfo key) async {
    final store = key.vault;
    if (store == null) return;
    final now = DateTime.now();
    final picked = await TomDialogs.showDatePicker(
      context: context,
      initialDate: key.expiresAt.isBefore(now) ? now : key.expiresAt.toLocal(),
      firstDate: now,
      lastDate: DateTime(now.year + 10),
      helpText: TomCtr.text(
        TomCtr.resolvePath(
          'keys.dueDate.dueDatePickerDialog',
          widget.constructionScope,
        ),
        'help',
        {'store': store},
      ),
    );
    if (picked == null || !mounted) return;
    final session = context.read<TomSecretsSession>();
    final c = context.read<TomSecretsServiceConnection>();
    await tomSecretsGuarded(context, () async {
      await session.setVaultKeysDue(store, picked);
      // The service reads the primary's vault list again at a refresh.
      await c.reload();
      await c.refreshStatus();
    });
    await _load();
  }

  Future<void> _rotate(String store) async {
    final c = context.read<TomSecretsServiceConnection>();
    final session = context.read<TomSecretsSession>();
    if (session.kindOf(store) == TomSecretsVaultKind.shared) {
      // A shared vault's key travels in its recipients file: rotated there,
      // with its migration period (part-key-rotation).
      await _rotateShared(store);
      return;
    }
    // Read again whatever the outcome: a failed rotation leaves a pending
    // one to finish.
    await tomSecretsShowRotateDialog(context, store);
    await c.refreshStatus();
    await _load();
  }

  Future<void> _rotateShared(String store) async {
    final session = context.read<TomSecretsSession>();
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'keys.rotateShared.rotateSharedDialog',
          params: {'store': store},
          content: TomText(tomId: 'keys.rotateShared.explanationText'),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(dialog, false),
              ),
            ),
            TomFilledButton(
              tomId: 'keys.rotateShared.rotateButton',
              key: const Key('tsm-key-rotate-shared-go'),
              onPressed: actions.trigger(
                'keys.rotateShared.rotateButton',
                () => Navigator.pop(dialog, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await tomSecretsGuarded(
      context,
      () => session.rotateSharedVaultKeys(store),
    );
    await _load();
  }

  Future<void> _rotateMemberKey() async {
    final session = context.read<TomSecretsSession>();
    if (session.memberKeyRotation != null) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'member-key-rotating',
        message: _texts.text('keys.rotateMemberKey.rotatingMessage.text'),
      );
      return;
    }
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'keys.rotateMemberKey.rotateMemberKeyDialog',
          content: TomText(tomId: 'keys.rotateMemberKey.explanationText'),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(dialog, false),
              ),
            ),
            TomFilledButton(
              tomId: 'keys.rotateMemberKey.rotateButton',
              key: const Key('tsm-key-rotate-member-go'),
              onPressed: actions.trigger(
                'keys.rotateMemberKey.rotateButton',
                () => Navigator.pop(dialog, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    try {
      await session.startMemberKeyRotation();
    } on StateError catch (e) {
      if (mounted) setState(() => _error = tomSecretsStateRefusal(e));
    } on Object catch (e) {
      if (mounted) setState(() => _error = tomSecretsLiteral('$e'));
    }
    await _load();
  }

  Future<void> _renew(String key) async {
    final c = context.read<TomSecretsServiceConnection>();
    await tomSecretsShowRenewTokenDialog(
      context,
      key.substring('github-token:'.length),
    );
    await c.refreshStatus();
    await _load();
  }

  Future<void> _rotatePairs() async {
    final c = context.read<TomSecretsServiceConnection>();
    final api = _api;
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'keys.rotatePairs.rotatePairsDialog',
          key: const Key('tsm-pairs-rotate'),
          content: SizedBox(
            width: 520,
            child: TomText(tomId: 'keys.rotatePairs.explanationText'),
          ),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(dialog, false),
              ),
            ),
            TomFilledButton(
              tomId: 'keys.rotatePairs.rotateButton',
              key: const Key('tsm-pairs-rotate-go'),
              onPressed: actions.trigger(
                'keys.rotatePairs.rotateButton',
                () => Navigator.pop(dialog, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    // What the service did, or its refusal.
    TomSecretsTextRef message;
    try {
      message = (await api.rotateKeyPairs()).description;
    } on TomSecretsAdminException catch (e) {
      message = tomSecretsDescribeAdminError(e);
    }
    await c.refreshStatus();
    await _load();
    if (mounted) setState(() => _pairsMessage = message);
  }

  Future<void> _finish() async {
    final session = context.read<TomSecretsSession>();
    try {
      final done = await session.finishRotations();
      if (mounted) {
        setState(() {
          _rekeyed = done;
          _finishError = null;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _rekeyed = null;
          _finishError = tomSecretsDescribeAdminError(e);
        });
      }
    }
    await _load();
  }

  Future<void> _saveAges() async {
    final c = context.read<TomSecretsServiceConnection>();
    try {
      await _api.writeSettings(TomSecretsDeviceSettings.fromJson(_draft));
      await c.refreshStatus();
      if (mounted) {
        await context.read<TomSecretsSession>().refreshAgeSettings();
      }
      if (mounted) {
        setState(() {
          _agesSaved = true;
          _agesError = null;
        });
      }
      await _load();
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _agesSaved = false;
          _agesError = tomSecretsDescribeAdminError(e);
        });
      }
    }
  }

  /// The text [key] of the element [id] (a `Section`), read under the
  /// current scope (call it in `buildContent`).
  String _sectionText(String id, String key) =>
      TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key);

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final keys = _keys;
    if (_error != null) {
      return Center(child: TomSecretsErrorText(tomSecretsText(_error!)));
    }
    if (keys == null) return const Center(child: CircularProgressIndicator());
    return ListView(
      key: const Key('tsm-keys'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 820,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_pending.isNotEmpty ||
                    _rekeyed != null ||
                    _finishError != null)
                  _pendingBanner(context),
                if (_pairsMessage != null)
                  Card(
                    child: Padding(
                      padding: EdgeInsets.all(TomSecretsSpacing.m),
                      child: Text(
                        tomSecretsText(_pairsMessage!),
                        key: const Key('tsm-pairs-message'),
                      ),
                    ),
                  ),
                TomSecretsGitHubSignInSection(),
                TomSecretsSection(
                  title: _sectionText(
                    tomSecretsId('keys.list.keysSection'),
                    'title',
                  ),
                  copyable: true,
                  icon: Icons.key_rounded,
                  trailing: TomIconButton(
                    tomId: 'keys.list.reloadIconButton',
                    iconSize: 18,
                    icon: const Icon(Icons.refresh),
                    onPressed: _actions.trigger(
                      'keys.list.reloadIconButton',
                      _load,
                    ),
                  ),
                  children: [
                    TomText(
                      tomId: 'keys.list.remindOnlyText',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (keys.isEmpty)
                      Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: TomSecretsSpacing.m,
                        ),
                        child: TomText(tomId: 'keys.list.noneText'),
                      ),
                    for (final k in keys) _keyRow(context, k),
                  ],
                ),
                _vaults(context),
                _ages(context),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The entry of a certificate, PGP key or secret-age row
  /// (`certificate:<store>/<title>`, `pgp-key:<store>/<title>`,
  /// `secret-age:<store>/<title>`), or null when it is not open here.
  TomSecretsEntryRef? _typedEntry(TomSecretsKeyInfo k) {
    final subject = k.subject;
    final slash = subject.indexOf('/');
    if (slash < 0) return null;
    final store = subject.substring(0, slash);
    final title = subject.substring(slash + 1);
    final type = switch (k.kind) {
      'certificate' => TomSecretsEntryType.certificate,
      'pgp_key' => TomSecretsEntryType.pgpKey,
      _ => null, // a secret's age: any type
    };
    final vault = context.read<TomSecretsSession>().vault(store);
    if (vault == null) return null;
    for (final e in vault.file.body.rootGroup.getAllEntries()) {
      if (e.label == title &&
          (type == null ||
              TomSecretsEntryType.of(
                    e.getString(TomSecretsEntryFields.type)?.getText(),
                  ) ==
                  type)) {
        return TomSecretsEntryRef(store, e.uuid);
      }
    }
    return null;
  }

  /// Renews the own GitHub token of the server [host] (protocol.md 6.14):
  /// the guide, the check and the key file, as Pairing's "Renew its
  /// token…".
  Future<void> _renewServerToken(String host) async {
    final connection = context.read<TomSecretsServiceConnection>();
    final ({List<String> repositories, bool readOnly}) target;
    try {
      target = await tomSecretsServerTokenTarget(connection, host);
    } on TomSecretsAdminException {
      return;
    }
    if (!mounted) return;
    final chosen = await showTomSecretsServerTokenDialog(
      context,
      host: host,
      repositories: target.repositories,
      readOnly: target.readOnly,
      keep: (token, allowWrite) => tomSecretsKeepServerToken(
        connection,
        host,
        token,
        allowWrite: allowWrite,
      ),
    );
    if (chosen != null) await connection.refreshStatus();
  }

  Widget _keyRow(BuildContext context, TomSecretsKeyInfo k) {
    final theme = Theme.of(context);
    final colour = k.expired
        ? theme.colorScheme.error
        : k.reminding
        ? theme.colorScheme.tertiary
        : theme.colorScheme.primary;
    return ListTile(
      key: Key('tsm-key-${k.key}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(switch (k.kind) {
        'github_token' || 'server_token' => Icons.vpn_key_outlined,
        'vault_keys' => Icons.lock_outline,
        'member_key' => Icons.badge_outlined,
        'certificate' => Icons.verified_outlined,
        'pgp_key' => Icons.key_outlined,
        'secret_age' => Icons.hourglass_bottom_rounded,
        _ => Icons.devices_other_outlined,
      }, color: colour),
      title: Text(
        tomSecretsText(k.title),
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
      subtitle: TomText(
        tomId: 'keys.list.dueText',
        params: {
          'date': k.expiresAt.toLocal().toIso8601String().substring(0, 10),
          'expired': k.expired,
          'daysAgo': -k.daysLeft,
          'dueToday': k.daysLeft == 0,
          'daysLeft': k.daysLeft,
          'reminding': k.reminding && !k.expired,
        },
        style: TextStyle(color: k.expired || k.reminding ? colour : null),
      ),
      trailing: Wrap(
        spacing: TomSecretsSpacing.s,
        children: [
          if (k.kind == 'vault_keys')
            TomTextButton(
              tomId: 'keys.list.dueDateButton',
              key: Key('tsm-key-due-${k.key}'),
              onPressed: _actions.trigger(
                'keys.list.dueDateButton',
                () => _setDue(k),
              ),
            ),
          if (k.own && (k.kind == 'approver_key' || k.kind == 'link_key'))
            TomTextButton(
              tomId: 'keys.list.rotatePairsButton',
              key: Key('tsm-key-rotate-${k.key}'),
              onPressed: _actions.trigger(
                'keys.list.rotatePairsButton',
                _rotatePairs,
              ),
            )
          else if (k.kind == 'server_token')
            TomTextButton(
              tomId: 'keys.list.renewServerTokenButton',
              key: Key('tsm-key-renew-${k.key}'),
              onPressed: _actions.trigger(
                'keys.list.renewServerTokenButton',
                () => _renewServerToken(k.subject),
              ),
            )
          else if (k.kind == 'github_token')
            TomTextButton(
              tomId: 'keys.list.renewButton',
              key: Key('tsm-key-renew-${k.key}'),
              onPressed: _actions.trigger(
                'keys.list.renewButton',
                () => _renew(k.key),
              ),
            )
          else if (k.kind == 'member_key' && k.own)
            TomTextButton(
              tomId: 'keys.list.rotateMemberKeyButton',
              key: Key('tsm-key-rotate-${k.key}'),
              onPressed: _actions.trigger(
                'keys.list.rotateMemberKeyButton',
                _rotateMemberKey,
              ),
            )
          else if ((k.kind == 'certificate' ||
                  k.kind == 'pgp_key' ||
                  k.kind == 'secret_age') &&
              _typedEntry(k) != null)
            TomTextButton(
              tomId: 'keys.list.openEntryButton',
              key: Key('tsm-key-open-${k.key}'),
              onPressed: _actions.trigger('keys.list.openEntryButton', () {
                final ref = _typedEntry(k)!;
                (widget.onOpen ??
                    (r) => context.read<TomSecretsSession>().selectedEntry = r)(
                  ref,
                );
              }),
            )
          else if (k.kind == 'vault_keys' && k.vault != null)
            TomTextButton(
              tomId: 'keys.list.rotateVaultButton',
              key: Key('tsm-key-rotate-${k.key}'),
              onPressed: _actions.trigger(
                'keys.list.rotateVaultButton',
                () => _rotate(k.vault!),
              ),
            )
          else
            TomTooltip(
              tomId: 'keys.list.notAvailableTooltip',
              child: TomTextButton(
                tomId: switch (k.kind) {
                  'certificate' ||
                  'pgp_key' ||
                  'secret_age' => tomSecretsId('keys.list.openEntryButton'),
                  'approver_key' ||
                  'link_key' => tomSecretsId('keys.list.rotatePairsButton'),
                  'member_key' => tomSecretsId(
                    'keys.list.rotateMemberKeyButton',
                  ),
                  _ => tomSecretsId('keys.list.rotateVaultButton'),
                },
                onPressed: null,
              ),
            ),
        ],
      ),
    );
  }

  Widget _pendingBanner(BuildContext context) {
    final theme = Theme.of(context);
    final rekeyed = _rekeyed;
    return Card(
      key: const Key('tsm-rotate-pending'),
      color: theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Row(
          children: [
            const Icon(Icons.sync_problem_outlined),
            SizedBox(width: TomSecretsSpacing.m),
            Expanded(
              child: _pending.isNotEmpty
                  ? TomText(
                      tomId: 'keys.pending.notFinishedText',
                      params: {
                        'stores': [for (final p in _pending) p.store],
                      },
                    )
                  : rekeyed != null
                  ? TomText(
                      tomId: 'keys.pending.rekeyedText',
                      params: {'stores': rekeyed},
                    )
                  : Text(tomSecretsText(_finishError!)),
            ),
            if (_pending.isNotEmpty)
              TomFilledButton(
                tomId: 'keys.pending.finishButton',
                key: const Key('tsm-rotate-finish'),
                onPressed: _actions.trigger(
                  'keys.pending.finishButton',
                  _finish,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Every vault the primary lists, the primary first, with its Rotate….
  Widget _vaults(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final primary = session.vaults.firstOrNull;
    if (primary == null) return const SizedBox.shrink();
    final listed = TomSecretsPrimaryVaults(primary.file).list();
    return TomSecretsSection(
      title: _sectionText(tomSecretsId('keys.vaults.vaultsSection'), 'title'),
      icon: Icons.autorenew_rounded,
      children: [
        TomText(
          tomId: 'keys.vaults.explanationText',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final (store, location) in [
          (primary.store, primary.location),
          for (final v in listed) (v.name, v.locator),
        ])
          ListTile(
            key: Key('tsm-vault-keys-$store'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              location.endsWith(tomSecretsOuterSuffix)
                  ? Icons.enhanced_encryption_outlined
                  : Icons.lock_outline,
            ),
            title: Row(
              children: [
                Flexible(
                  child: store == primary.store
                      ? TomText(
                          tomId: 'keys.vaults.primaryText',
                          params: {'store': store},
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        )
                      // The vault's name (data).
                      : Text(
                          store,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                ),
                SizedBox(width: TomSecretsSpacing.s),
                // [D] Where it lives: file, GitHub or a tsm server.
                Flexible(
                  child: TomText(
                    tomId: 'keys.vaults.backendText',
                    key: Key('tsm-vault-backend-$store'),
                    params: {'backend': tomSecretsBackendOfLocation(location)},
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                if (session.mirrorOf(store) case final mirror?) ...[
                  SizedBox(width: TomSecretsSpacing.s),
                  Flexible(
                    child: TomText(
                      tomId: 'keys.vaults.mirrorText',
                      key: Key('tsm-vault-mirror-$store'),
                      params: {'mirror': mirror},
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ],
              ],
            ),
            subtitle: _guidedOf(context, session, store, location),
            trailing: session.guidedRotationOf(store) != null
                ? null
                : Wrap(
                    spacing: TomSecretsSpacing.s,
                    children: [
                      // [D] A server vault's mirror on GitHub (protocol.md
                      // 6.17).
                      if (tomSecretsBackendOfLocation(location) == 'tsm')
                        TomTextButton(
                          tomId: 'keys.vaults.mirrorButton',
                          key: Key('tsm-mirror-$store'),
                          onPressed: _actions.trigger(
                            'keys.vaults.mirrorButton',
                            () => _mirror(store),
                          ),
                        ),
                      if (tomSecretsBackendOfLocation(location) == 'tsm' &&
                          session.mirrorOf(store) != null)
                        TomTextButton(
                          tomId: 'keys.vaults.restoreButton',
                          key: Key('tsm-restore-$store'),
                          onPressed: _actions.trigger(
                            'keys.vaults.restoreButton',
                            () => _restore(store),
                          ),
                        ),
                      if (session.kindOf(store) != TomSecretsVaultKind.shared)
                        TomTextButton(
                          tomId: 'keys.vaults.guidedButton',
                          key: Key('tsm-guided-$store'),
                          onPressed: _actions.trigger(
                            'keys.vaults.guidedButton',
                            () => _prepareGuided(store),
                          ),
                        ),
                      TomTextButton(
                        tomId: 'keys.vaults.rotateButton',
                        key: Key('tsm-rotate-$store'),
                        onPressed: _actions.trigger(
                          'keys.vaults.rotateButton',
                          () => _rotate(store),
                        ),
                      ),
                      // [C] The outer formats.
                      if (session.outerFormatOf(store) == 1)
                        TomTextButton(
                          tomId: 'keys.vaults.perDeviceButton',
                          key: Key('tsm-device-keys-$store'),
                          onPressed: _actions.trigger(
                            'keys.vaults.perDeviceButton',
                            () => tomSecretsShowDeviceKeysDialog(
                              context,
                              store,
                              perDevice: true,
                            ),
                          ),
                        ),
                      if (session.outerFormatOf(store) == 2)
                        TomTextButton(
                          tomId: 'keys.vaults.sharedKeyButton',
                          key: Key('tsm-shared-key-$store'),
                          onPressed: _actions.trigger(
                            'keys.vaults.sharedKeyButton',
                            () => tomSecretsShowDeviceKeysDialog(
                              context,
                              store,
                              perDevice: false,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        if (_guidedError != null)
          Text(
            tomSecretsText(_guidedError!),
            key: const Key('tsm-guided-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  /// A vault row's subtitle: its location, and the guided rotation running
  /// for its keys with its steps (part-key-rotation).
  Widget _guidedOf(
    BuildContext context,
    TomSecretsSession session,
    String store,
    String location,
  ) {
    final r = session.guidedRotationOf(store);
    // The vault's location (data).
    if (r == null) return Text(location, overflow: TextOverflow.ellipsis);
    String day(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);
    final missing = session.guidedRotationMissing(r);
    final due = r.isDueAt(DateTime.now());
    final repositoryKey = r.kind == TomSecretsRotationKind.repositoryKey;
    return Column(
      key: Key('tsm-guided-running-$store'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(location, overflow: TextOverflow.ellipsis),
        if (r.switched case final switched?)
          TomText(
            tomId: 'keys.vaults.guidedSwitchedText',
            params: {
              'repositoryKey': repositoryKey,
              'switched': day(switched),
              'over': due,
              'ends': day(r.endsAt),
            },
          )
        else
          TomText(
            tomId: 'keys.vaults.guidedPreparedText',
            params: {
              'repositoryKey': repositoryKey,
              'started': day(r.started),
              'by': r.by,
            },
          ),
        if (missing.isEmpty)
          TomText(
            tomId: 'keys.vaults.allHoldText',
            key: Key('tsm-guided-missing-$store'),
          )
        else
          TomText(
            tomId: 'keys.vaults.stillMissingText',
            key: Key('tsm-guided-missing-$store'),
            params: {
              'devices': [for (final m in missing) m.device],
            },
          ),
        Wrap(
          spacing: 8,
          children: [
            if (r.switched == null) ...[
              TomFilledButton(
                tomId: 'keys.vaults.switchButton',
                key: Key('tsm-guided-switch-$store'),
                tonal: true,
                onPressed: _actions.trigger(
                  'keys.vaults.switchButton',
                  () => _switchGuided(store),
                ),
              ),
              TomTextButton(
                tomId: 'keys.vaults.cancelGuidedButton',
                key: Key('tsm-guided-cancel-$store'),
                onPressed: _actions.trigger(
                  'keys.vaults.cancelGuidedButton',
                  () => _cancelGuided(store),
                ),
              ),
            ] else ...[
              TomFilledButton(
                tomId: 'keys.vaults.finishButton',
                key: Key('tsm-guided-finish-$store'),
                tonal: true,
                onPressed: due
                    ? _actions.trigger(
                        'keys.vaults.finishButton',
                        () => _finishGuided(store, early: false),
                      )
                    : null,
              ),
              TomTextButton(
                tomId: 'keys.vaults.finishNowButton',
                key: Key('tsm-guided-finish-now-$store'),
                onPressed: due
                    ? null
                    : _actions.trigger(
                        'keys.vaults.finishNowButton',
                        () => _finishGuided(store, early: true),
                      ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Future<void> _guidedStep(Future<void> Function() step) async {
    setState(() => _guidedError = null);
    try {
      await step();
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() => _guidedError = tomSecretsDescribeAdminError(e));
      }
    } on TomSecretsRotationException catch (e) {
      if (mounted) setState(() => _guidedError = tomSecretsLiteral(e.message));
    } on StateError catch (e) {
      if (mounted) setState(() => _guidedError = tomSecretsStateRefusal(e));
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _guidedError = tomSecretsArgumentRefusal(e));
    }
    await _load();
  }

  Future<void> _prepareGuided(String store) async {
    final session = context.read<TomSecretsSession>();
    final location = store == session.vaults.first.store
        ? session.vaults.first.location
        : TomSecretsPrimaryVaults(
                session.vaults.first.file,
              ).byName(store)?.locator ??
              '';
    final outer = location.endsWith(tomSecretsOuterSuffix);
    var keyFile = true;
    var repositoryKey = false;
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (_) {
        // The StatefulBuilder builds later, outside the dialog's scope.
        final scope = ScopeCapture();
        return StatefulBuilder(
          builder: scope.wrap2((BuildContext context, StateSetter setDialog) {
            final actions = TomSecretsActions();
            return TomAlertDialog(
              tomId: 'keys.guided.guidedDialog',
              params: {'store': store},
              key: const Key('tsm-guided-dialog'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TomText(tomId: 'keys.guided.explanationText'),
                    TomCheckboxListTile(
                      tomId: 'keys.guided.keyFileCheckbox',
                      key: const Key('tsm-guided-key-file'),
                      value: keyFile,
                      onChanged: (v) => setDialog(() => keyFile = v ?? false),
                    ),
                    if (outer)
                      TomCheckboxListTile(
                        tomId: 'keys.guided.repositoryKeyCheckbox',
                        key: const Key('tsm-guided-repository-key'),
                        value: repositoryKey,
                        onChanged: (v) =>
                            setDialog(() => repositoryKey = v ?? false),
                      ),
                  ],
                ),
              ),
              actions: [
                TomTextButton(
                  tomId: 'common.cancelButton',
                  onPressed: actions.trigger(
                    'common.cancelButton',
                    () => Navigator.pop(context, false),
                  ),
                ),
                TomFilledButton(
                  tomId: 'keys.guided.prepareButton',
                  key: const Key('tsm-guided-go'),
                  onPressed: keyFile || repositoryKey
                      ? actions.trigger(
                          'keys.guided.prepareButton',
                          () => Navigator.pop(context, true),
                        )
                      : null,
                ),
              ],
            );
          }),
        );
      },
    );
    if (go != true || !mounted) return;
    await _guidedStep(
      () => session.prepareGuidedRotation(
        store,
        newKeyFile: keyFile,
        newRepositoryKey: repositoryKey,
      ),
    );
  }

  /// **[D]** "Mirror on GitHub…": the mirror of the server vault [store]
  /// set, changed or removed (protocol.md 6.17).
  Future<void> _mirror(String store) async {
    final session = context.read<TomSecretsSession>();
    final answer = await TomDialogs.showDialog<({String? mirror})>(
      context: context,
      builder: (_) =>
          _MirrorDialog(store: store, initial: session.mirrorOf(store) ?? ''),
    );
    if (answer == null || !mounted) return;
    String? state;
    var done = false;
    await tomSecretsGuarded(context, () async {
      state = await session.setMirror(store, answer.mirror);
      done = true;
    });
    if (!done || !mounted) return;
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'mirror-set',
      message: answer.mirror == null
          ? _texts.text(
              'keys.mirror.removedMessage.text',
              params: {'store': store},
            )
          : _texts.text(
              'keys.mirror.setMessage.text',
              params: {'store': store, 'pending': state == 'pending'},
            ),
    );
    await _load();
  }

  /// **[D]** "Restore the server from the mirror", once confirmed: the
  /// mirror's newest version written to the vault's server; the server's
  /// head log begins again from it, which the app says.
  Future<void> _restore(String store) async {
    final session = context.read<TomSecretsSession>();
    final location = _locationOf(session, store);
    if (location == null) return;
    final target = await TomDialogs.showDialog<_RestoreTarget>(
      context: context,
      builder: (_) => _RestoreDialog(
        store: store,
        mirror: session.mirrorOf(store) ?? '',
        location: location,
      ),
    );
    if (target == null || !mounted) return;
    ({int version, String? location})? restored;
    await tomSecretsGuarded(context, () async {
      restored = await session.restoreFromMirror(
        store,
        location: target.location,
        serverIdentity: target.serverIdentity,
      );
    });
    final done = restored;
    if (!mounted || done == null) return;
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'mirror-restored',
      message: done.location == null
          ? _texts.text(
              'keys.restore.doneMessage.text',
              params: {'store': store, 'version': done.version},
            )
          : _texts.text(
              'keys.restore.movedMessage.text',
              params: {
                'store': store,
                'version': done.version,
                'location': done.location,
              },
            ),
    );
    await _load();
  }

  /// The locator the primary lists for [store], or null.
  String? _locationOf(TomSecretsSession session, String store) {
    final primary = session.vaults.firstOrNull;
    if (primary == null) return null;
    return TomSecretsPrimaryVaults(primary.file).byName(store)?.locator;
  }

  Future<void> _switchGuided(String store) async {
    final session = context.read<TomSecretsSession>();
    final r = session.guidedRotationOf(store);
    final missing = r == null ? const [] : session.guidedRotationMissing(r);
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'keys.switchGuided.switchDialog',
          params: {'store': store},
          content: missing.isEmpty
              ? TomText(tomId: 'keys.switchGuided.allHoldText')
              : TomText(
                  tomId: 'keys.switchGuided.stillMissingText',
                  params: {
                    'devices': [for (final m in missing) m.device],
                  },
                ),
          actions: [
            TomTextButton(
              tomId: 'keys.switchGuided.notYetButton',
              onPressed: actions.trigger(
                'keys.switchGuided.notYetButton',
                () => Navigator.pop(dialog, false),
              ),
            ),
            TomFilledButton(
              tomId: 'keys.switchGuided.switchButton',
              key: const Key('tsm-guided-switch-go'),
              onPressed: actions.trigger(
                'keys.switchGuided.switchButton',
                () => Navigator.pop(dialog, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await _guidedStep(() => session.switchGuidedRotation(store));
  }

  Future<void> _cancelGuided(String store) => _guidedStep(
    () => context.read<TomSecretsSession>().cancelGuidedRotation(store),
  );

  Future<void> _finishGuided(String store, {required bool early}) async {
    final session = context.read<TomSecretsSession>();
    ({List<TomSecretsDeviceRecord> missing, Map<String, String> notCompacted})?
    result;
    await _guidedStep(() async {
      result = await session.finishGuidedRotation(store, early: early);
    });
    final done = result;
    if (done == null || !mounted) return;
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'keys.guidedFinished.finishedDialog',
          params: {'store': store},
          key: const Key('tsm-guided-finished'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (done.missing.isEmpty)
                  TomText(
                    tomId: 'keys.guidedFinished.allTookText',
                    key: const Key('tsm-guided-finished-missing'),
                  )
                else
                  TomText(
                    tomId: 'keys.guidedFinished.neverTookText',
                    key: const Key('tsm-guided-finished-missing'),
                    params: {
                      'devices': [for (final m in done.missing) m.device],
                    },
                  ),
                if (done.notCompacted.isNotEmpty)
                  TomText(
                    tomId: 'keys.guidedFinished.notCutText',
                    params: {'repositories': done.notCompacted.keys.toList()},
                  ),
                SizedBox(height: TomSecretsSpacing.s),
                TomText(tomId: 'keys.guidedFinished.replaceSheetText'),
                TomSecretsEmergencySheetOffer(sheet: session.emergencySheet),
              ],
            ),
          ),
          actions: [
            TomFilledButton(
              tomId: 'common.closeButton',
              key: const Key('tsm-guided-finished-close'),
              onPressed: actions.trigger(
                'common.closeButton',
                () => Navigator.pop(dialog),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _ages(BuildContext context) {
    if (_settings == null) return const SizedBox.shrink();
    int value(String key, int fallback) =>
        _draft[key] is int ? _draft[key]! as int : fallback;
    void set(String key, int v) => setState(() {
      _draft = {..._draft, key: v};
      _agesSaved = false;
      _agesError = null;
    });
    // [labelId]: the row's `Text` element.
    Widget number(String key, String labelId, int fallback, int min, int max) {
      final v = value(key, fallback);
      return Row(
        children: [
          Expanded(child: TomText(tomId: labelId)),
          TomIconButton(
            tomId: 'keys.ages.lessIconButton',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove),
            onPressed: v <= min
                ? null
                : _actions.trigger(
                    'keys.ages.lessIconButton',
                    () => set(key, v - 1),
                  ),
          ),
          SizedBox(
            width: 44,
            // The number (data).
            child: Text(
              '$v',
              key: Key('tsm-ages-$key'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          TomIconButton(
            tomId: 'keys.ages.moreIconButton',
            key: Key('tsm-ages-$key-more'),
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add),
            onPressed: v >= max
                ? null
                : _actions.trigger(
                    'keys.ages.moreIconButton',
                    () => set(key, v + 1),
                  ),
          ),
        ],
      );
    }

    return TomSecretsSection(
      title: _sectionText(tomSecretsId('keys.ages.agesSection'), 'title'),
      copyable: true,
      icon: Icons.schedule_rounded,
      children: [
        number(
          'keyExpiryWarningDays',
          tomSecretsId('keys.ages.tokenWarningText'),
          14,
          1,
          365,
        ),
        number(
          'otherKeyWarningDays',
          tomSecretsId('keys.ages.otherWarningText'),
          30,
          1,
          365,
        ),
        number(
          'keyPairAgeMonths',
          tomSecretsId('keys.ages.keyPairAgeText'),
          24,
          1,
          120,
        ),
        number(
          'memberKeyAgeMonths',
          tomSecretsId('keys.ages.memberKeyAgeText'),
          24,
          1,
          120,
        ),
        number(
          'primaryKeyAgeMonths',
          tomSecretsId('keys.ages.primaryKeyAgeText'),
          24,
          1,
          120,
        ),
        number(
          'vaultKeyAgeMonths',
          tomSecretsId('keys.ages.vaultKeyAgeText'),
          12,
          1,
          120,
        ),
        // The secrets programs use (tsm_vuln28): shortens every system
        // vault's maximum age on this machine, never lengthens one.
        Row(
          children: [
            Expanded(child: TomText(tomId: 'keys.ages.secretMaxAgeText')),
            SizedBox(
              width: 96,
              // A field without a label: the text beside it names it.
              child: tomSecretsGraded(
                'keys.ages.secretMaxAgeField',
                context,
                () => TextFormField(
                  key: const Key('tsm-keys-secret-max-age'),
                  initialValue: '${_draft['secretMaxAgeDays'] ?? ''}',
                  keyboardType: TextInputType.number,
                  onChanged: (text) => setState(() {
                    final days = tomSecretsMaxAgeDaysOf(text);
                    _draft = {..._draft}..remove('secretMaxAgeDays');
                    if (days != null) {
                      _draft['secretMaxAgeDays'] = days.clamp(1, 3650);
                    }
                  }),
                ),
              ),
            ),
          ],
        ),
        TomText(
          tomId: 'keys.ages.remindersText',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Row(
          children: [
            TomFilledButton(
              tomId: 'common.saveButton',
              key: const Key('tsm-ages-save'),
              onPressed: _actions.trigger('common.saveButton', _saveAges),
            ),
            SizedBox(width: TomSecretsSpacing.m),
            if (_agesSaved)
              TomText(
                tomId: 'keys.ages.savedText',
                key: const Key('tsm-ages-message'),
              )
            else if (_agesError != null)
              Text(
                tomSecretsText(_agesError!),
                key: const Key('tsm-ages-message'),
              ),
          ],
        ),
      ],
    );
  }
}

/// **[D]** "Mirror on GitHub…": the mirror's `github:` locator, saved or
/// removed. It owns its controller, so the field keeps it while the dialog
/// animates out.
/// Where "Restore the server from the mirror" writes: the vault's own
/// server ([location] null), or a realm of another server.
typedef _RestoreTarget = ({String? location, String? serverIdentity});

/// **[D]** "Restore the server from the mirror" (protocol.md 6.17): onto
/// the vault's own server (new or emptied, its keys put back), or onto a
/// realm of another server when the old one and its keys are lost (its
/// words compared as for a new server vault).
class _RestoreDialog extends TomStatefulWidget {
  _RestoreDialog({
    required this.store,
    required this.mirror,
    required this.location,
  });

  final String store;
  final String mirror;
  final String location;

  @override
  State<_RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends TomState<_RestoreDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _newServer = false;
  final _address = TextEditingController();
  final _client = TextEditingController();
  final _realm = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _confirmed = false;
  bool _reading = false;
  TomSecretsTextRef? _error;

  @override
  void dispose() {
    for (final c in [_address, _client, _realm, _serverKey]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The new realm's locator for the vault (its name and outer encryption
  /// kept), or why it cannot be named.
  ({String? location, TomSecretsTextRef? refusal}) get _target {
    try {
      return (
        location: tomSecretsNewVaultLocation(
          TomSecretsNewVaultSpec(
            name: widget.store,
            place: TomSecretsNewVaultPlace.tsmServer,
            outer: widget.location.endsWith(tomSecretsOuterSuffix),
            serverAddress: _address.text,
            client: _client.text,
            realm: _realm.text,
          ),
          widget.location,
        ),
        refusal: null,
      );
    } on ArgumentError catch (e) {
      return (location: null, refusal: tomSecretsNewVaultRefusal(e));
    }
  }

  bool get _ready {
    if (!_newServer) return true;
    final location = _target.location;
    return location != null &&
        location != widget.location &&
        _server != null &&
        _confirmed;
  }

  Future<void> _readServer() async {
    setState(() {
      _reading = true;
      _server = null;
      _confirmed = false;
      _error = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _address.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final refusal = _newServer && _address.text.isNotEmpty
        ? _target.refusal
        : null;
    final error = _error ?? refusal;
    return TomAlertDialog(
      tomId: 'keys.restore.restoreDialog',
      params: {'store': widget.store},
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomText(
                tomId: 'keys.restore.explanationText',
                params: {'mirror': widget.mirror},
              ),
              SizedBox(height: TomSecretsSpacing.s),
              RadioGroup<bool>(
                groupValue: _newServer,
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _newServer = v;
                      _error = null;
                    });
                  }
                },
                child: Column(
                  children: [
                    TomRadioListTile(
                      tomId: 'keys.restore.sameServerRadio',
                      key: const Key('tsm-restore-same'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: false,
                    ),
                    TomRadioListTile(
                      tomId: 'keys.restore.newServerRadio',
                      key: const Key('tsm-restore-new'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: true,
                    ),
                  ],
                ),
              ),
              if (_newServer) ...[
                TomText(
                  tomId: 'keys.restore.newServerText',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                SizedBox(height: TomSecretsSpacing.s),
                TomSecretsServerFields(
                  address: _address,
                  client: _client,
                  realm: _realm,
                  serverKey: _serverKey,
                  server: _server,
                  confirmed: _confirmed,
                  enabled: true,
                  reading: _reading,
                  onChanged: () => setState(() {
                    _server = null;
                    _confirmed = false;
                    _error = null;
                  }),
                  onNameChanged: () => setState(() => _error = null),
                  onRead: _readServer,
                  onConfirmed: (v) => setState(() => _confirmed = v),
                ),
              ],
              if (error != null) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomSecretsErrorText(
                  tomSecretsText(error),
                  textKey: const Key('tsm-restore-error'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.of(context).pop(),
          ),
        ),
        TomFilledButton(
          tomId: 'keys.restore.restoreButton',
          key: const Key('tsm-restore-go'),
          onPressed: !_ready
              ? null
              : _actions.trigger(
                  'keys.restore.restoreButton',
                  () => Navigator.of(context).pop<_RestoreTarget>(
                    _newServer
                        ? (
                            location: _target.location,
                            serverIdentity: _server!.identity,
                          )
                        : (location: null, serverIdentity: null),
                  ),
                ),
        ),
      ],
    );
  }
}

class _MirrorDialog extends TomStatefulWidget {
  _MirrorDialog({required this.store, required this.initial});

  final String store;
  final String initial;

  @override
  State<_MirrorDialog> createState() => _MirrorDialogState();
}

class _MirrorDialogState extends TomState<_MirrorDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final save = _actions.trigger(
      'keys.mirror.saveButton',
      () => Navigator.of(context).pop((mirror: _text.text.trim())),
    );
    return TomAlertDialog(
      tomId: 'keys.mirror.mirrorDialog',
      params: {'store': widget.store},
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(tomId: 'keys.mirror.explanationText'),
            SizedBox(height: TomSecretsSpacing.s),
            TomTextField(
              tomId: 'keys.mirror.locationField',
              key: const Key('tsm-mirror-location'),
              controller: _text,
              autofocus: true,
            ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.of(context).pop(),
          ),
        ),
        if (widget.initial.isNotEmpty)
          TomTextButton(
            tomId: 'keys.mirror.removeButton',
            key: const Key('tsm-mirror-remove'),
            onPressed: _actions.trigger(
              'keys.mirror.removeButton',
              () => Navigator.of(context).pop((mirror: null)),
            ),
          ),
        TomFilledButton(
          tomId: 'keys.mirror.saveButton',
          key: const Key('tsm-mirror-save'),
          onPressed: save,
        ),
      ],
    );
  }
}
