// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The Servers screen: the owner of tsm servers (protocol.md 6.18,
/// 6.26). This device's owner key (made or imported, its public key copied
/// for the server's operator); the servers owned, each pinned once its
/// words were compared; per server the proposals waiting for the owners
/// (what each does, who proposed and signed it, until when; Sign and
/// Decline), the clients (a new client, suspend, resume, remove: applied,
/// or proposed while the threshold needs other owners), the realms and the
/// invitations. Below them the tenant key service of the clients this
/// device is an admin of (protocol.md 6.33).
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/owner_console.dart';
import '../state/scenario_catalogue.dart' show TomSecretsSetupScreen;
import '../state/session_state.dart';
import '../state/setup_handoff.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'owner_dialogs.dart';
import 'tenant_keys_section.dart';

/// The Servers screen over the [TomSecretsOwnerConsole] provided above it.
class TomSecretsOwnerView extends TomStatefulWidget {
  /// The screen; [tenantKeys] shows the tenant key service's sections
  /// (they need the service connection and the session above it).
  TomSecretsOwnerView({super.key, this.tenantKeys = true});

  /// Whether the tenant key service's sections are shown.
  final bool tenantKeys;

  @override
  State<TomSecretsOwnerView> createState() => _OwnerViewState();
}

class _OwnerViewState extends TomState<TomSecretsOwnerView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final _address = TextEditingController();
  String? _selected;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  TomSecretsOwnerConsole get _console => context.read<TomSecretsOwnerConsole>();

  /// Runs [step], showing what failed under the section it came from.
  Future<void> _run(Future<void> Function() step) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await step();
    } on TomSecretsStoreClientException catch (e) {
      // The server's own message (data, i18n.md § 9).
      if (mounted) setState(() => _error = '$e');
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importKey() async {
    final files = context.read<TomSecretsHost>().files;
    final text = await TomDialogs.showDialog<String>(
      context: context,
      builder: (_) => _ImportKeyDialog(files: files),
    );
    if (text == null || text.trim().isEmpty) return;
    await _run(() => _console.importKey(text.trim()));
  }

  /// The marker field of the vault entry that keeps the owner key file
  /// (its Password), naming the key's fingerprint.
  static const String _ownerKeyField = 'tsm.ownerKey';

  /// The session, where the screen has one (a test may show it alone).
  TomSecretsSession? get _session {
    try {
      return context.read<TomSecretsSession>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// The entries of the open vaults that keep an owner key file.
  List<TomSecretsEntryView> _ownerKeyEntries(TomSecretsSession session) => [
    for (final v in session.index)
      if ((v.entry.getString(KdbxKey(_ownerKeyField))?.getText() ?? '')
          .isNotEmpty)
        v,
  ];

  /// "Keep it in a vault…": the owner key file kept as an entry of a
  /// personal vault (its Password), so the owner keeps it with the other
  /// keys, never in the server's storage.
  Future<void> _keepInVault(TomSecretsOwnerSigningKey key) async {
    final session = _session;
    if (session == null) return;
    final stores = [
      for (final s in session.proposalVaults)
        if (session.kindOf(s) == TomSecretsVaultKind.personal) s,
    ];
    if (stores.isEmpty) {
      setState(
        () => _error = _texts.text('owner.key.noPersonalVaultMessage.text'),
      );
      return;
    }
    final store = stores.length == 1
        ? stores.single
        : await TomDialogs.showDialog<String>(
            context: context,
            builder: (dialog) => TomSimpleDialog(
              tomId: 'owner.key.vaultDialog',
              key: const Key('tsm-owner-key-vault'),
              children: [
                for (final s in stores)
                  SimpleDialogOption(
                    key: Key('tsm-owner-key-vault-$s'),
                    onPressed: () => Navigator.pop(dialog, s),
                    // The vault's name (data).
                    child: Text(s),
                  ),
              ],
            ),
          );
    if (store == null || !mounted) return;
    final title = _texts.text('owner.key.entryTitleMessage.text');
    final messenger = ScaffoldMessenger.maybeOf(context);
    await _run(() async {
      final ref = await session.createEntry(
        store,
        title: title,
        type: TomSecretsEntryType.note,
        select: false,
      );
      await session.updateEntry(ref, (entry) {
        entry
          ..setString(
            KdbxKeyCommon.PASSWORD,
            ProtectedValue.fromString(key.toKeyFile()),
          )
          ..setString(KdbxKey(_ownerKeyField), PlainValue(key.fingerprint));
      });
      tomShowNotice(
        messenger,
        kind: 'owner-key-kept',
        message: _texts.text(
          'owner.key.keptMessage.text',
          params: {'store': store, 'title': title},
        ),
      );
    });
  }

  /// "From a vault": the owner key read from the entry a vault keeps it in.
  Future<void> _importFromVault() async {
    final session = _session;
    if (session == null) return;
    final entries = _ownerKeyEntries(session);
    if (entries.isEmpty) {
      setState(
        () => _error = _texts.text('owner.key.noVaultEntryMessage.text'),
      );
      return;
    }
    final text =
        entries.first.entry.getString(KdbxKeyCommon.PASSWORD)?.getText() ?? '';
    await _run(() => _console.importKey(text.trim()));
  }

  Future<void> _forgetKey() async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'owner.key.forgetDialog',
        content: TomText(tomId: 'owner.key.forgetText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: () => Navigator.pop(context, false),
          ),
          TomFilledButton(
            tomId: 'owner.key.forgetButton',
            key: const Key('tsm-owner-key-forget-confirm'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure == true) await _run(_console.forgetKey);
  }

  Future<void> _copyKey(TomSecretsOwnerSigningKey key) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: base64.encode(key.publicKey)));
    tomShowNotice(
      messenger,
      kind: 'copied',
      message: _texts.text('owner.key.copiedMessage.text'),
    );
  }

  Future<void> _lookUp() async {
    final text = _address.text.trim();
    final address = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (address == null || address.host.isEmpty) {
      setState(
        () => _error = _texts.text(
          'owner.servers.addressMessage.text',
          params: {'address': text},
        ),
      );
      return;
    }
    await _run(() async {
      final info = await _console.lookUp(address.replace(path: ''));
      if (!mounted) return;
      final label = await TomDialogs.showDialog<String>(
        context: context,
        builder: (_) => _PinDialog(info: info),
      );
      if (label == null) return;
      final owned = await _console.pin(info, label);
      _address.clear();
      if (mounted) setState(() => _selected = owned.id);
    });
  }

  /// Sends [request] to [server] and says whether it was applied or waits.
  Future<void> _change(String server, Map<String, Object?> request) =>
      _run(() async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        _say(messenger, await _console.propose(server, request));
      });

  void _say(ScaffoldMessengerState? messenger, TomSecretsOwnerResult result) {
    final proposal = result.proposal;
    tomShowNotice(
      messenger,
      kind: 'owner-result',
      message: proposal == null
          ? _texts.text('owner.result.appliedMessage.text')
          : _texts.count(
              'owner.result.proposedMessage',
              proposal.needed,
              params: {'expires': _time(proposal.expires)},
            ),
    );
  }

  Future<void> _sign(String server, TomSecretsWaitingOwnerRequest p) =>
      _run(() async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        _say(messenger, await _console.sign(server, p));
      });

  /// Whether the setup assistant's handoff is being taken.
  bool _takingHandoff = false;

  /// The setup assistant's handoff to Servers, taken once an owner key and
  /// a pinned server are there: "New invitation…" for the setup's client
  /// when the server has it, else "New client…" with its id filled in.
  Future<void> _takeHandoff(TomSecretsOwnedServer server) async {
    final handoffs = context.read<TomSecretsSetupHandoffs?>();
    final handoff = handoffs?.take(TomSecretsSetupScreen.servers);
    if (handoff == null) return;
    _takingHandoff = true;
    try {
      if (_console.view(server.id) == null) await _console.refresh(server.id);
      if (!mounted) return;
      final client = handoff.first(const ['client']);
      final clients = _console.view(server.id)?.clients ?? const [];
      if (client != null && clients.any((c) => c['client'] == client)) {
        await _newInvitation(server.id, clients, client);
      } else {
        await _newClient(server.id, id: client);
      }
    } finally {
      _takingHandoff = false;
    }
  }

  /// [id], when given, is filled in as the new client's id.
  Future<void> _newClient(String server, {String? id}) async {
    final request = await TomDialogs.showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => TomSecretsOwnerPolicyDialog(id: id),
    );
    if (request != null) await _change(server, request);
  }

  /// "Policy…": [client]'s policy changed (`owner.client.update`).
  Future<void> _policy(String server, Map<String, Object?> client) async {
    final request = await TomDialogs.showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => TomSecretsOwnerPolicyDialog(
        client: '${client['client']}',
        policy: (client['policy'] as Map?)?.cast<String, Object?>(),
      ),
    );
    if (request != null) await _change(server, request);
  }

  /// "New invitation…": created, then handed over in two steps (the link,
  /// then the code); while other owners must sign, it waits as a proposal.
  Future<void> _newInvitation(
    String server,
    List<Map<String, Object?>> clients, [
    String? client,
  ]) async {
    final request = await TomDialogs.showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => TomSecretsNewInvitationDialog(
        clients: [
          for (final c in clients)
            if (c['state'] != 'suspended') c,
        ],
        client: client,
      ),
    );
    if (request == null) return;
    await _run(() async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final result = await _console.propose(server, request);
      if (!result.applied || result.answer['link'] == null) {
        _say(messenger, result);
        return;
      }
      if (!mounted) return;
      await TomDialogs.showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => TomSecretsInvitationHandOverDialog(
          invitation: result.answer,
          client: '${request['client']}',
        ),
      );
    });
  }

  Future<void> _removeClient(String server, String client) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'owner.clients.removeDialog',
        params: {'client': client},
        content: TomText(tomId: 'owner.clients.removeText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: () => Navigator.pop(context, false),
          ),
          TomFilledButton(
            tomId: 'owner.clients.removeButton',
            key: const Key('tsm-owner-client-remove-confirm'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure == true) {
      await _change(server, {'op': 'owner.client.remove', 'client': client});
    }
  }

  static String _time(DateTime? t) {
    if (t == null) return '';
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} '
        '${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget buildContent(BuildContext context) {
    final console = context.watch<TomSecretsOwnerConsole>();
    final theme = Theme.of(context);
    final servers = console.servers;
    final selected =
        servers.where((s) => s.id == _selected).firstOrNull ??
        servers.firstOrNull;
    final key = console.key;
    if (key != null &&
        selected != null &&
        !_takingHandoff &&
        (context.read<TomSecretsSetupHandoffs?>()?.waitsFor(
              TomSecretsSetupScreen.servers,
            ) ??
            false)) {
      _takingHandoff = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _takingHandoff = false;
        if (mounted) unawaited(_takeHandoff(selected));
      });
    }
    return ListView(
      key: const Key('tsm-owner-list'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        TomSecretsSection(
          title: TomCtr.text(
            TomCtr.resolvePath('owner.key.keySection', TomScope.current),
            'title',
          ),
          icon: Icons.vpn_key_rounded,
          children: [
            TomText(
              tomId: 'owner.key.introText',
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: TomSecretsSpacing.s),
            if (!console.loaded)
              const LinearProgressIndicator()
            else if (key == null) ...[
              TomText(tomId: 'owner.key.noneText'),
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: TomSecretsSpacing.s,
                children: [
                  TomFilledButton(
                    tomId: 'owner.key.makeButton',
                    key: const Key('tsm-owner-key-make'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'owner.key.makeButton',
                            () => _run(console.makeKey),
                          ),
                  ),
                  TomFilledButton(
                    tomId: 'owner.key.importButton',
                    tonal: true,
                    key: const Key('tsm-owner-key-import'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'owner.key.importButton',
                            _importKey,
                          ),
                  ),
                  if (_session != null)
                    TomFilledButton(
                      tomId: 'owner.key.fromVaultButton',
                      tonal: true,
                      key: const Key('tsm-owner-key-from-vault'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'owner.key.fromVaultButton',
                              _importFromVault,
                            ),
                    ),
                ],
              ),
            ] else ...[
              TomText(
                tomId: 'owner.key.keyText',
                key: const Key('tsm-owner-key-words'),
                params: {'words': key.words, 'fingerprint': key.fingerprint},
              ),
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: TomSecretsSpacing.s,
                children: [
                  TomFilledButton(
                    tomId: 'owner.key.copyButton',
                    tonal: true,
                    key: const Key('tsm-owner-key-copy'),
                    onPressed: _actions.trigger(
                      'owner.key.copyButton',
                      () => _copyKey(key),
                    ),
                  ),
                  if (_session != null)
                    TomFilledButton(
                      tomId: 'owner.key.keepInVaultButton',
                      tonal: true,
                      key: const Key('tsm-owner-key-keep'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'owner.key.keepInVaultButton',
                              () => _keepInVault(key),
                            ),
                    ),
                  TomTextButton(
                    tomId: 'owner.key.forgetButton',
                    key: const Key('tsm-owner-key-forget'),
                    onPressed: _actions.trigger(
                      'owner.key.forgetButton',
                      _forgetKey,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        TomSecretsSection(
          title: TomCtr.text(
            TomCtr.resolvePath(
              'owner.servers.serversSection',
              TomScope.current,
            ),
            'title',
          ),
          icon: Icons.dns_rounded,
          children: [
            TomText(
              tomId: 'owner.servers.introText',
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: TomSecretsSpacing.s),
            if (servers.isEmpty) TomText(tomId: 'owner.servers.noneText'),
            Wrap(
              spacing: TomSecretsSpacing.s,
              children: [
                for (final s in servers)
                  ChoiceChip(
                    key: Key('tsm-owner-server-${s.id}'),
                    // The server's name (data).
                    label: Text(s.label),
                    avatar: console.waitingFor(s.id).isEmpty
                        ? null
                        : Badge.count(count: console.waitingFor(s.id).length),
                    selected: s.id == selected?.id,
                    onSelected: (_) => setState(() => _selected = s.id),
                  ),
              ],
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Row(
              children: [
                Expanded(
                  child: TomTextField(
                    tomId: 'owner.servers.addressField',
                    key: const Key('tsm-owner-address'),
                    controller: _address,
                    autocorrect: false,
                    onSubmitted: (_) => unawaited(_lookUp()),
                  ),
                ),
                SizedBox(width: TomSecretsSpacing.s),
                TomFilledButton(
                  tomId: 'owner.servers.lookUpButton',
                  tonal: true,
                  key: const Key('tsm-owner-look-up'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger('owner.servers.lookUpButton', _lookUp),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
                child: TomSecretsErrorText(
                  _error!,
                  textKey: const Key('tsm-owner-error'),
                ),
              ),
          ],
        ),
        if (selected != null) ..._server(context, console, selected),
        if (widget.tenantKeys) TomSecretsTenantKeysSection(),
      ],
    );
  }

  List<Widget> _server(
    BuildContext context,
    TomSecretsOwnerConsole console,
    TomSecretsOwnedServer server,
  ) {
    final view = console.view(server.id);
    final key = console.key;
    final theme = Theme.of(context);
    final mine = key == null ? null : view?.owners.labelOf(key.fingerprint);
    return [
      TomSecretsSection(
        key: Key('tsm-owner-detail-${server.id}'),
        // The server's name and address (data).
        title: server.label,
        description: '${server.address} · ${server.words}',
        icon: Icons.storage_rounded,
        trailing: Wrap(
          children: [
            TomIconButton(
              tomId: 'owner.server.refreshIconButton',
              key: const Key('tsm-owner-refresh'),
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _actions.trigger(
                'owner.server.refreshIconButton',
                () => _run(() => console.refresh(server.id)),
              ),
            ),
            TomIconButton(
              tomId: 'owner.server.forgetIconButton',
              key: const Key('tsm-owner-server-forget'),
              icon: const Icon(Icons.link_off_rounded),
              onPressed: _actions.trigger(
                'owner.server.forgetIconButton',
                () => console.forget(server.id),
              ),
            ),
          ],
        ),
        children: [
          if (key == null)
            TomText(tomId: 'owner.server.noKeyText')
          else if (view == null)
            const LinearProgressIndicator()
          else if (view.error != null)
            TomSecretsErrorText(
              // The server's own message (data).
              '${view.error}',
              textKey: const Key('tsm-owner-server-error'),
            )
          else ...[
            TomText(
              tomId: 'owner.server.ownersText',
              key: const Key('tsm-owner-owners'),
              params: {
                'threshold': view.owners.threshold,
                'count': view.owners.keys.length,
                'mine': mine ?? '',
                'owner': mine != null,
              },
            ),
            // [D] The server's last backup (protocol.md 6.25).
            if (!view.backupsRead)
              TomText(
                tomId: 'owner.server.backupUnknownText',
                key: const Key('tsm-owner-backup'),
              )
            else if (view.lastBackup case final last?)
              TomText(
                tomId: 'owner.server.backupText',
                key: const Key('tsm-owner-backup'),
                params: {
                  'time': _time(DateTime.tryParse('${last['created']}')),
                  'file': '${last['file']}',
                },
              )
            else
              TomText(
                tomId: 'owner.server.noBackupText',
                key: const Key('tsm-owner-backup'),
              ),
          ],
        ],
      ),
      if (view != null && view.error == null) ...[
        _proposals(console, server, view),
        _clients(server, view, theme),
        _realms(view),
        _invitations(server, view),
      ],
    ];
  }

  Widget _proposals(
    TomSecretsOwnerConsole console,
    TomSecretsOwnedServer server,
    TomSecretsOwnerServerView view,
  ) {
    final key = console.key!;
    String who(String? fp) =>
        fp == null ? '' : (view.owners.labelOf(fp) ?? fp.substring(0, 16));
    return TomSecretsSection(
      title: TomCtr.text(
        TomCtr.resolvePath(
          'owner.proposals.proposalsSection',
          TomScope.current,
        ),
        'title',
      ),
      icon: Icons.how_to_vote_rounded,
      children: [
        if (view.proposals.isEmpty) TomText(tomId: 'owner.proposals.noneText'),
        for (final p in view.proposals)
          Card(
            key: Key('tsm-owner-proposal-${p.id}'),
            child: Padding(
              padding: EdgeInsets.all(TomSecretsSpacing.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _whatItDoes(p),
                    key: Key('tsm-owner-proposal-what-${p.id}'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  TomText(
                    tomId: 'owner.proposals.proposalText',
                    params: {
                      'proposedBy': who(p.proposedBy),
                      'signers': [for (final s in p.signers) who(s)],
                      'needed': p.needed,
                      'expires': _time(p.expires),
                    },
                  ),
                  SizedBox(height: TomSecretsSpacing.xs),
                  if (p.signedBy(key.fingerprint))
                    TomText(
                      tomId: 'owner.proposals.signedText',
                      key: Key('tsm-owner-proposal-signed-${p.id}'),
                    )
                  else if (console.declined(server.id, p))
                    TomText(
                      tomId: 'owner.proposals.declinedText',
                      key: Key('tsm-owner-proposal-declined-${p.id}'),
                    )
                  else
                    Wrap(
                      spacing: TomSecretsSpacing.s,
                      children: [
                        TomFilledButton(
                          tomId: 'owner.proposals.signButton',
                          key: Key('tsm-owner-proposal-sign-${p.id}'),
                          onPressed: _busy
                              ? null
                              : _actions.trigger(
                                  'owner.proposals.signButton',
                                  () => _sign(server.id, p),
                                ),
                        ),
                        TomTextButton(
                          tomId: 'owner.proposals.declineButton',
                          key: Key('tsm-owner-proposal-decline-${p.id}'),
                          onPressed: _actions.trigger(
                            'owner.proposals.declineButton',
                            () => console.decline(server.id, p),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// What a proposal does, in words (`owner.ops.*Message`).
  String _whatItDoes(TomSecretsWaitingOwnerRequest p) {
    final r = p.request;
    final client = '${r['client'] ?? ''}';
    return switch (p.op) {
      'owner.client.create' => _texts.text(
        'owner.ops.clientCreateMessage.text',
        params: {'client': client, 'name': '${r['name'] ?? ''}'},
      ),
      'owner.client.update' => _texts.text(
        'owner.ops.clientUpdateMessage.text',
        params: {'client': client},
      ),
      'owner.client.suspend' => _texts.text(
        'owner.ops.clientSuspendMessage.text',
        params: {'client': client, 'suspended': r['suspended'] == true},
      ),
      'owner.client.remove' => _texts.text(
        'owner.ops.clientRemoveMessage.text',
        params: {'client': client, 'purge': r['purge'] == true},
      ),
      'owner.realm.map' => _texts.text(
        'owner.ops.realmMapMessage.text',
        params: {'client': client, 'realm': '${r['realm'] ?? ''}'},
      ),
      'owner.invite.create' => _texts.text(
        'owner.ops.inviteCreateMessage.text',
        params: {'client': client},
      ),
      'owner.invite.revoke' => _texts.text(
        'owner.ops.inviteRevokeMessage.text',
        params: {'invitation': '${r['invitation'] ?? ''}'},
      ),
      'owner.admission.import' => _texts.text(
        'owner.ops.admissionImportMessage.text',
      ),
      'owner.keys.set' => _texts.text(
        'owner.ops.keysSetMessage.text',
        params: {
          'threshold': r['threshold'] ?? 0,
          'count': (r['keys'] as List?)?.length ?? 0,
        },
      ),
      _ => _texts.text('owner.ops.otherMessage.text', params: {'op': p.op}),
    };
  }

  Widget _clients(
    TomSecretsOwnedServer server,
    TomSecretsOwnerServerView view,
    ThemeData theme,
  ) => TomSecretsSection(
    title: TomCtr.text(
      TomCtr.resolvePath('owner.clients.clientsSection', TomScope.current),
      'title',
    ),
    icon: Icons.apartment_rounded,
    trailing: TomFilledButton(
      tomId: 'owner.clients.newButton',
      tonal: true,
      key: const Key('tsm-owner-client-new'),
      onPressed: _busy
          ? null
          : _actions.trigger(
              'owner.clients.newButton',
              () => _newClient(server.id),
            ),
    ),
    children: [
      if (view.clients.isEmpty) TomText(tomId: 'owner.clients.noneText'),
      for (final c in view.clients)
        ListTile(
          key: Key('tsm-owner-client-${c['client']}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          // The client's id and name (data).
          title: Text('${c['client']} · ${c['name']}'),
          subtitle: TomText(
            tomId: 'owner.clients.clientText',
            params: {
              'suspended': c['state'] == 'suspended',
              'realms': (c['realms'] as List?)?.length ?? 0,
              'maxRealms':
                  ((c['policy'] as Map?)?['maxRealms'] as num?)?.toInt() ?? 0,
              'bytes': ((c['usage'] as Map?)?['bytes'] as num?)?.toInt() ?? 0,
              'devices':
                  ((c['usage'] as Map?)?['devices'] as num?)?.toInt() ?? 0,
            },
          ),
          trailing: Wrap(
            children: [
              TomTextButton(
                tomId: 'owner.clients.policyButton',
                key: Key('tsm-owner-client-policy-${c['client']}'),
                onPressed: _actions.trigger(
                  'owner.clients.policyButton',
                  () => _policy(server.id, c),
                ),
              ),
              if (c['state'] == 'suspended')
                TomTextButton(
                  tomId: 'owner.clients.resumeButton',
                  key: Key('tsm-owner-client-resume-${c['client']}'),
                  onPressed: _actions.trigger(
                    'owner.clients.resumeButton',
                    () => _change(server.id, {
                      'op': 'owner.client.suspend',
                      'client': c['client'],
                      'suspended': false,
                    }),
                  ),
                )
              else
                TomTextButton(
                  tomId: 'owner.clients.suspendButton',
                  key: Key('tsm-owner-client-suspend-${c['client']}'),
                  onPressed: _actions.trigger(
                    'owner.clients.suspendButton',
                    () => _change(server.id, {
                      'op': 'owner.client.suspend',
                      'client': c['client'],
                      'suspended': true,
                    }),
                  ),
                ),
              TomIconButton(
                tomId: 'owner.clients.removeIconButton',
                key: Key('tsm-owner-client-remove-${c['client']}'),
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: _actions.trigger(
                  'owner.clients.removeIconButton',
                  () => _removeClient(server.id, '${c['client']}'),
                ),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _realms(TomSecretsOwnerServerView view) => TomSecretsSection(
    title: TomCtr.text(
      TomCtr.resolvePath('owner.realms.realmsSection', TomScope.current),
      'title',
    ),
    icon: Icons.folder_shared_rounded,
    children: [
      if (view.realms.isEmpty) TomText(tomId: 'owner.realms.noneText'),
      for (final r in view.realms)
        ListTile(
          key: Key('tsm-owner-realm-${r['client']}-${r['realm']}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          // The client and realm (data).
          title: Text('${r['client']}/${r['realm']}'),
          subtitle: TomText(
            tomId: 'owner.realms.realmText',
            params: {
              'storage': '${r['storage'] ?? ''}',
              'vaults': (r['vaults'] as num?)?.toInt() ?? 0,
              'bytes': (r['bytes'] as num?)?.toInt() ?? 0,
              'lastWrite': _time(DateTime.tryParse('${r['lastWrite']}')),
            },
          ),
        ),
    ],
  );

  Widget _invitations(
    TomSecretsOwnedServer server,
    TomSecretsOwnerServerView view,
  ) => TomSecretsSection(
    title: TomCtr.text(
      TomCtr.resolvePath(
        'owner.invitations.invitationsSection',
        TomScope.current,
      ),
      'title',
    ),
    icon: Icons.mail_outline_rounded,
    trailing: TomFilledButton(
      tomId: 'owner.invitations.newButton',
      tonal: true,
      key: const Key('tsm-owner-invite-new'),
      onPressed: _busy || view.clients.isEmpty
          ? null
          : _actions.trigger(
              'owner.invitations.newButton',
              () => _newInvitation(server.id, view.clients),
            ),
    ),
    children: [
      if (view.invitations.isEmpty)
        TomText(tomId: 'owner.invitations.noneText'),
      for (final i in view.invitations)
        ListTile(
          key: Key('tsm-owner-invitation-${i['invitation']}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          // The invitation's id and client (data).
          title: Text('${i['client']} · ${i['invitation']}'),
          subtitle: TomText(
            tomId: 'owner.invitations.invitationText',
            params: {
              'state': '${i['state'] ?? ''}',
              'expires': _time(DateTime.tryParse('${i['expires']}')),
            },
          ),
          trailing: i['state'] == 'open'
              ? TomTextButton(
                  tomId: 'owner.invitations.revokeButton',
                  key: Key('tsm-owner-invitation-revoke-${i['invitation']}'),
                  onPressed: _actions.trigger(
                    'owner.invitations.revokeButton',
                    () => _change(server.id, {
                      'op': 'owner.invite.revoke',
                      'invitation': i['invitation'],
                    }),
                  ),
                )
              : null,
        ),
    ],
  );
}

/// Asks for the owner key file: pasted, or read from a file. Answers the
/// file's text, or null.
class _ImportKeyDialog extends TomStatefulWidget {
  _ImportKeyDialog({required this.files});

  final TomSecretsFiles? files;

  @override
  State<_ImportKeyDialog> createState() => _ImportKeyDialogState();
}

class _ImportKeyDialogState extends TomState<_ImportKeyDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final picked = await widget.files?.pick();
    if (picked == null) return;
    _text.text = utf8.decode(picked.bytes, allowMalformed: true);
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'owner.importKey.importDialog',
    content: SizedBox(
      width: 480,
      // The key file holds the secret: masked like every secret typed.
      child: TomSecretsPasswordInput(
        tomId: 'owner.importKey.fileField',
        fieldKey: const Key('tsm-owner-key-file'),
        controller: _text,
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: () => Navigator.pop(context),
      ),
      if (widget.files != null)
        TomTextButton(
          tomId: 'owner.importKey.chooseButton',
          onPressed: _actions.trigger('owner.importKey.chooseButton', _choose),
        ),
      TomFilledButton(
        tomId: 'owner.importKey.keepButton',
        key: const Key('tsm-owner-key-file-keep'),
        onPressed: _actions.trigger(
          'owner.importKey.keepButton',
          () => Navigator.pop(context, _text.text),
        ),
      ),
    ],
  );
}

/// Shows a server's words to compare with its operator's before it is
/// pinned. Answers the name it is kept under, or null.
class _PinDialog extends TomStatefulWidget {
  _PinDialog({required this.info});

  final TomSecretsOwnerServerInfo info;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends TomState<_PinDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _label = TextEditingController(text: widget.info.address.host);

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'owner.pin.pinDialog',
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TomText(
            tomId: 'owner.pin.wordsText',
            key: const Key('tsm-owner-pin-words'),
            params: {
              'address': '${widget.info.address}',
              'words': widget.info.words,
              'threshold': widget.info.owners.threshold,
              'count': widget.info.owners.keys.length,
            },
          ),
          SizedBox(height: TomSecretsSpacing.s),
          TomTextField(
            tomId: 'owner.pin.labelField',
            key: const Key('tsm-owner-pin-label'),
            controller: _label,
          ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'owner.pin.differentButton',
        key: const Key('tsm-owner-pin-different'),
        onPressed: () => Navigator.pop(context),
      ),
      TomFilledButton(
        tomId: 'owner.pin.sameButton',
        key: const Key('tsm-owner-pin-same'),
        onPressed: _actions.trigger(
          'owner.pin.sameButton',
          () => Navigator.pop(context, _label.text),
        ),
      ),
    ],
  );
}

/// A new client: its id, name and how many realms it may make. Answers the
/// `owner.client.create` request, or null.
