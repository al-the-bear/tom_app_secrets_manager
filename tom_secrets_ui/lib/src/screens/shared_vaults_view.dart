// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The shared vaults of the Sharing screen (part-sharing, part-app, phase C;
/// desktop only): a new shared vault for chosen members, an existing one
/// opened by its location, and per vault its members from the recipients
/// file — a member added, a member removed (the vault re-keyed) with the
/// offer to rotate its entries.
library;

import '../widgets/password_input.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/new_vault.dart';
import '../state/relay_settings.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'new_vault_dialog.dart' show TomSecretsServerFields;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart';

/// Why an action failed, for people: a text of the section or the service's
/// error as the app words it, else the message the failing package wrote (a
/// runtime text, i18n.md § 9).
TomSecretsTextRef _describe(Object e) => switch (e) {
  TomSecretsAdminException(details: final d)
      when d['reason'] == 'no_recipients' =>
    tomSecretsRef('sharedVaults.problems.noRecipientsMessage'),
  TomSecretsAdminException() => tomSecretsDescribeAdminError(e),
  TomSecretsSharedVaultException(:final message) => tomSecretsLiteral(message),
  TomSecretsMemberKeyException(:final message) => tomSecretsLiteral(message),
  TomSecretsAgeException(:final message) => tomSecretsLiteral(message),
  TomSecretsRotationException(:final message) => tomSecretsLiteral(message),
  ArgumentError() => tomSecretsArgumentRefusal(e),
  StateError() => tomSecretsStateRefusal(e),
  _ => tomSecretsLiteral('$e'),
};

/// The shared vaults section.
class TomSecretsSharedVaultsSection extends TomStatefulWidget {
  /// The section.
  TomSecretsSharedVaultsSection({super.key});

  @override
  State<TomSecretsSharedVaultsSection> createState() => _SharedVaultsState();
}

class _SharedVaultsState extends TomState<TomSecretsSharedVaultsSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// Each vault's recipients file as read, by store (read when expanded).
  final Map<String, TomSecretsSharedVaultRead> _read = {};
  final Map<String, TomSecretsTextRef> _problems = {};

  /// The message under the buttons: a text of the section, or why an
  /// action failed ([_failure], as [_describe] words it).
  TomSecretsTextRef? _message;
  TomSecretsTextRef? _failure;
  bool _busy = false;

  @override
  void dispose() {
    for (final r in _read.values) {
      r.keys.dispose();
    }
    super.dispose();
  }

  Future<void> _load(String store) async {
    try {
      final read = await context.read<TomSecretsSession>().readSharedVault(
        store: store,
      );
      if (!mounted) {
        read.keys.dispose();
        return;
      }
      setState(() {
        _read.remove(store)?.keys.dispose();
        _read[store] = read;
        _problems.remove(store);
      });
    } on Object catch (e) {
      if (mounted) setState(() => _problems[store] = _describe(e));
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _message = null;
      _failure = null;
    });
    try {
      await f();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _message = null;
          _failure = _describe(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    final session = context.read<TomSecretsSession>();
    final made = await TomDialogs.showDialog<_NewShared>(
      context: context,
      builder: (_) => _NewSharedVaultDialog(
        members: [
          for (final m in session.members)
            if (m.canJoinSharedVaults) m,
        ],
      ),
    );
    if (made == null || !mounted) return;
    await _run(() => session.createSharedVault(made.spec, made.members));
  }

  Future<void> _join() async {
    final session = context.read<TomSecretsSession>();
    final join = await TomDialogs.showDialog<_Join>(
      context: context,
      builder: (_) => _JoinDialog(),
    );
    if (join == null || !mounted) return;
    await _run(
      () => session.joinSharedVault(
        location: join.location,
        name: join.name,
        githubToken: join.token,
        serverIdentity: join.serverIdentity,
      ),
    );
  }

  Future<void> _addMember(String store) async {
    final session = context.read<TomSecretsSession>();
    final read = _read[store];
    if (read == null) return;
    final candidates = [
      for (final m in session.members)
        if (m.canJoinSharedVaults && !read.keys.hasMember(m.recipient)) m,
    ];
    final chosen = await TomDialogs.showDialog<TomSecretsMember>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomSimpleDialog(
          tomId: 'sharedVaults.addMember.addMemberDialog',
          params: {'store': store},
          children: [
            if (candidates.isEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  TomSecretsSpacing.xl,
                  TomSecretsSpacing.s,
                  TomSecretsSpacing.xl,
                  TomSecretsSpacing.l,
                ),
                child: TomText(tomId: 'sharedVaults.addMember.everyoneInText'),
              ),
            for (final m in candidates)
              TomSimpleDialogOption(
                tomId: 'sharedVaults.addMember.memberOption',
                key: Key('tsm-shared-add-${m.recipient.fingerprint}'),
                onPressed: actions.trigger(
                  'sharedVaults.addMember.memberOption',
                  () => Navigator.pop(context, m),
                ),
                child: TomText(
                  tomId: 'sharedVaults.addMember.memberOption',
                  params: {'name': m.name, 'fingerprint': m.shortFingerprint},
                ),
              ),
          ],
        );
      },
    );
    if (chosen == null || !mounted) return;
    await _run(() async {
      await session.addSharedVaultMember(store, chosen);
      await _load(store);
    });
  }

  Future<void> _removeMember(
    String store,
    TomSecretsSharedVaultMember member,
  ) async {
    final session = context.read<TomSecretsSession>();
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'sharedVaults.removeMember.removeDialog',
          params: {'name': member.name, 'store': store},
          content: SizedBox(
            width: 460,
            child: TomText(tomId: 'sharedVaults.removeMember.explanationText'),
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
              tomId: 'sharedVaults.removeMember.removeButton',
              key: const Key('tsm-shared-remove-go'),
              onPressed: actions.trigger(
                'sharedVaults.removeMember.removeButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    List<TomSecretsEntryRef>? entries;
    await _run(() async {
      entries = await session.removeSharedVaultMember(store, member.recipient);
      await _load(store);
    });
    if (entries == null || entries!.isEmpty || !mounted) return;
    final chosen = await TomDialogs.showDialog<List<TomSecretsEntryRef>>(
      context: context,
      builder: (_) => ChangeNotifierProvider.value(
        value: session,
        child: _RotationOffer(store: store, entries: entries!),
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    await _run(() => session.markForRotation(chosen));
  }

  Future<void> _rotate(String store) async {
    final session = context.read<TomSecretsSession>();
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'sharedVaults.rotate.rotateDialog',
          params: {'store': store},
          content: SizedBox(
            width: 460,
            child: TomText(tomId: 'sharedVaults.rotate.explanationText'),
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
              tomId: 'sharedVaults.rotate.rotateButton',
              key: const Key('tsm-shared-rotate-go'),
              onPressed: actions.trigger(
                'sharedVaults.rotate.rotateButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await _run(() async {
      await session.rotateSharedVaultKeys(store);
      await _load(store);
    });
  }

  Future<void> _finishRotation(String store, {required bool early}) async {
    final session = context.read<TomSecretsSession>();
    await _run(() async {
      final failed = await session.finishSharedVaultRotation(
        store,
        early: early,
      );
      if (failed != null && mounted) {
        setState(() {
          _message = tomSecretsRef(
            'sharedVaults.problems.compactFailedMessage',
            // Why the compaction failed, as the session words it (data).
            params: {'error': failed},
          );
          _failure = null;
        });
      }
    });
  }

  Widget _rotationOf(
    BuildContext context,
    String store,
    TomSecretsRotation r,
    bool writable,
  ) {
    final due = r.isDueAt(DateTime.now());
    String day(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);
    return Padding(
      key: Key('tsm-shared-rotation-$store'),
      padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TomText(
            tomId: 'sharedVaults.rotation.rotatedText',
            params: {
              'started': day(r.started),
              'by': r.by,
              'due': due,
              'endsAt': day(r.endsAt),
            },
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Wrap(
            spacing: 8,
            children: [
              TomFilledButton(
                tomId: 'sharedVaults.rotation.finishButton',
                tonal: true,
                key: Key('tsm-shared-finish-$store'),
                onPressed: writable && due
                    ? _actions.trigger(
                        'sharedVaults.rotation.finishButton',
                        () => _finishRotation(store, early: false),
                      )
                    : null,
              ),
              TomTextButton(
                tomId: 'sharedVaults.rotation.finishNowButton',
                key: Key('tsm-shared-finish-now-$store'),
                onPressed: writable && !due
                    ? _actions.trigger(
                        'sharedVaults.rotation.finishNowButton',
                        () => _finishRotation(store, early: true),
                      )
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final theme = Theme.of(context);
    final ready =
        !_busy &&
        session.memberKeyRecipient != null &&
        session.sharingReadOnlyReason == null;
    final shown = _failure ?? _message;
    final error = shown == null ? null : tomSecretsText(shown);
    return TomSecretsSection(
      title: TomCtr.text(
        TomCtr.resolvePath(
          'sharedVaults.overview.sharedVaultsSection',
          TomScope.current,
        ),
        'title',
      ),
      icon: Icons.folder_shared_rounded,
      children: [
        TomText(
          tomId: 'sharedVaults.overview.explanationText',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            TomFilledButton(
              tomId: 'sharedVaults.overview.newButton',
              key: const Key('tsm-shared-new'),
              icon: const Icon(Icons.create_new_folder_rounded),
              onPressed: ready
                  ? _actions.trigger('sharedVaults.overview.newButton', _create)
                  : null,
            ),
            TomOutlinedButton(
              tomId: 'sharedVaults.overview.openButton',
              key: const Key('tsm-shared-join'),
              icon: const Icon(Icons.login_rounded),
              onPressed: ready
                  ? _actions.trigger('sharedVaults.overview.openButton', _join)
                  : null,
            ),
          ],
        ),
        if (_busy)
          Padding(
            padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.s),
            child: LinearProgressIndicator(),
          ),
        if (error != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: TomSecretsErrorText(
              error,
              textKey: const Key('tsm-shared-error'),
            ),
          ),
        if (session.sharedKeysTakenUp.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: TomText(
              tomId: 'sharedVaults.overview.takenUpText',
              key: const Key('tsm-shared-taken-up'),
              // The vaults (data).
              params: {'stores': session.sharedKeysTakenUp},
            ),
          ),
        if (session.sharedVaults.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: TomText(
              tomId: 'sharedVaults.overview.noneText',
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final store in session.sharedVaults) _vault(context, store),
      ],
    );
  }

  Widget _vault(BuildContext context, String store) {
    final theme = Theme.of(context);
    final session = context.read<TomSecretsSession>();
    final read = _read[store];
    final own = session.memberKeyRecipient;
    final writable = session.readOnlyReason(store) == null && !_busy;
    return TomExpansionTile(
      tomId: 'sharedVaults.vault.vaultTile',
      // The vault's name (data).
      params: {'store': store},
      // The theme's dense list tiles, as ExpansionTile took them.
      dense: true,
      key: Key('tsm-shared-$store'),
      tilePadding: EdgeInsets.zero,
      leading: const Icon(Icons.folder_shared_outlined),
      // Where the vault is (data).
      subtitle: read == null ? null : Text(read.location),
      onExpansionChanged: (open) {
        if (open && read == null) _load(store);
      },
      children: [
        if (_problems[store] case final p?)
          Text(
            tomSecretsText(p),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (read == null && _problems[store] == null)
          const LinearProgressIndicator(),
        if (read != null) ...[
          for (final m in read.keys.members)
            ListTile(
              key: Key('tsm-shared-$store-${m.recipient.fingerprint}'),
              dense: true,
              leading: Icon(
                m.recipient == own
                    ? Icons.person_rounded
                    : Icons.person_outline_rounded,
              ),
              // The member's name and fingerprint (data).
              title: m.recipient == own
                  ? TomText(
                      tomId: 'sharedVaults.vault.youText',
                      params: {'name': m.name},
                    )
                  : Text(m.name),
              subtitle: Text(m.recipient.shortFingerprint),
              trailing: m.recipient == own || !writable
                  ? null
                  : TomIconButton(
                      tomId: 'sharedVaults.vault.removeIconButton',
                      key: Key(
                        'tsm-shared-remove-$store-${m.recipient.fingerprint}',
                      ),
                      icon: const Icon(Icons.person_remove_outlined),
                      onPressed: _actions.trigger(
                        'sharedVaults.vault.removeIconButton',
                        () => _removeMember(store, m),
                      ),
                    ),
            ),
          Wrap(
            spacing: 8,
            children: [
              TomTextButton(
                tomId: 'sharedVaults.vault.addMemberButton',
                key: Key('tsm-shared-add-member-$store'),
                icon: const Icon(Icons.person_add_alt_1_rounded),
                onPressed: writable
                    ? _actions.trigger(
                        'sharedVaults.vault.addMemberButton',
                        () => _addMember(store),
                      )
                    : null,
              ),
              if (session.sharedVaultRotation(store) == null)
                TomTextButton(
                  tomId: 'sharedVaults.vault.rotateButton',
                  key: Key('tsm-shared-rotate-$store'),
                  icon: const Icon(Icons.autorenew_rounded),
                  onPressed: writable
                      ? _actions.trigger(
                          'sharedVaults.vault.rotateButton',
                          () => _rotate(store),
                        )
                      : null,
                ),
            ],
          ),
          if (session.sharedVaultRotation(store) case final r?)
            _rotationOf(context, store, r, writable),
          _mailboxRelay(context, store, writable),
        ],
      ],
    );
  }

  /// The vault's mailbox relay (part-relay): its own repository's inbox
  /// folders, or a relay of the settings that offers a mailbox; kept in the
  /// vault's metadata, so every member's app reads the same one.
  Widget _mailboxRelay(BuildContext context, String store, bool writable) {
    final session = context.read<TomSecretsSession>();
    final theme = Theme.of(context);
    final current = session.mailboxRelayOf(store);
    final relays = TomSecretsRelaySettings(
      context.read<TomSecretsHost>().preferences,
    ).offering(TomSecretsRelayService.mailbox);
    // GitHub's mailbox is the vault's own repository: other repositories
    // are not offered, only relays with a mailbox of their own.
    final options = {
      for (final r in relays)
        if (r.kind != TomSecretsRelayKind.github) r.text,
      ?current?.text,
    }.toList();
    return Padding(
      padding: EdgeInsets.only(
        top: TomSecretsSpacing.xs,
        bottom: TomSecretsSpacing.s,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              TomText(tomId: 'sharedVaults.mailbox.mailboxText'),
              TomDropdownButton<String>(
                tomId: 'sharedVaults.mailbox.mailboxSelect',
                key: Key('tsm-shared-mailbox-$store'),
                value: current?.text ?? '',
                items: [
                  TomDropdownMenuItem(
                    tomId: 'sharedVaults.mailbox.repositoryOption',
                    value: '',
                    child: TomText(
                      tomId: 'sharedVaults.mailbox.repositoryOption',
                    ),
                  ),
                  // The relays (data).
                  for (final o in options)
                    DropdownMenuItem(value: o, child: Text(o)),
                ],
                onChanged: !writable
                    ? null
                    : (v) => unawaited(
                        _run(
                          () => session.setVaultMailboxRelay(
                            store,
                            v == null || v.isEmpty
                                ? null
                                : TomSecretsRelayId.parse(v),
                          ),
                        ),
                      ),
              ),
            ],
          ),
          if (current == null)
            TomText(
              tomId: 'sharedVaults.mailbox.inboxNoteText',
              key: Key('tsm-shared-mailbox-note-$store'),
              style: theme.textTheme.bodySmall,
            )
          else
            TomText(
              tomId: 'sharedVaults.mailbox.relayNoteText',
              key: Key('tsm-shared-mailbox-note-$store'),
              // The relay (data).
              params: {'relay': current.text},
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

typedef _NewShared = ({
  TomSecretsNewVaultSpec spec,
  List<TomSecretsMember> members,
});

class _NewSharedVaultDialog extends TomStatefulWidget {
  _NewSharedVaultDialog({required this.members});

  final List<TomSecretsMember> members;

  @override
  State<_NewSharedVaultDialog> createState() => _NewSharedState();
}

class _NewSharedState extends TomState<_NewSharedVaultDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _name = TextEditingController();
  final _repository = TextEditingController();
  final _folder = TextEditingController();
  final _token = TextEditingController();
  // [D] On a tsm server: the members are devices of the server's client.
  final _serverAddress = TextEditingController();
  final _client = TextEditingController();
  final _realm = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _wordsConfirmed = false;
  bool _reading = false;
  TomSecretsTextRef? _serverError;
  TomSecretsNewVaultPlace _place = TomSecretsNewVaultPlace.github;
  bool _outer = false;
  final Set<TomSecretsMember> _chosen = {};

  @override
  void dispose() {
    for (final c in [
      _name,
      _repository,
      _folder,
      _token,
      _serverAddress,
      _client,
      _realm,
      _serverKey,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _ok =>
      tomSecretsStoreNamePattern.hasMatch(_name.text.trim()) &&
      (_place != TomSecretsNewVaultPlace.github ||
          _repository.text.trim().isNotEmpty) &&
      (_place != TomSecretsNewVaultPlace.file ||
          _folder.text.trim().isNotEmpty) &&
      (_place != TomSecretsNewVaultPlace.tsmServer ||
          (_server != null &&
              _wordsConfirmed &&
              _client.text.trim().isNotEmpty &&
              _realm.text.trim().isNotEmpty));

  Future<void> _readServer() async {
    setState(() {
      _reading = true;
      _server = null;
      _wordsConfirmed = false;
      _serverError = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _serverAddress.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _serverError = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'sharedVaults.newVault.newVaultDialog',
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomTextField(
              tomId: 'sharedVaults.newVault.nameField',
              key: const Key('tsm-shared-new-name'),
              controller: _name,
              decoration: const InputDecoration(),
              onChanged: (_) => setState(() {}),
            ),
            SizedBox(height: TomSecretsSpacing.s),
            TomDropdownButtonFormField<TomSecretsNewVaultPlace>(
              tomId: 'sharedVaults.newVault.placeSelect',
              key: const Key('tsm-shared-new-place'),
              value: _place,
              items: [
                TomDropdownMenuItem(
                  tomId: 'sharedVaults.newVault.githubOption',
                  value: TomSecretsNewVaultPlace.github,
                  child: TomText(tomId: 'sharedVaults.newVault.githubOption'),
                ),
                TomDropdownMenuItem(
                  tomId: 'sharedVaults.newVault.besidePrimaryOption',
                  value: TomSecretsNewVaultPlace.besidePrimary,
                  child: TomText(
                    tomId: 'sharedVaults.newVault.besidePrimaryOption',
                  ),
                ),
                TomDropdownMenuItem(
                  tomId: 'sharedVaults.newVault.folderOption',
                  value: TomSecretsNewVaultPlace.file,
                  child: TomText(tomId: 'sharedVaults.newVault.folderOption'),
                ),
                TomDropdownMenuItem(
                  tomId: 'sharedVaults.newVault.tsmServerOption',
                  value: TomSecretsNewVaultPlace.tsmServer,
                  child: TomText(
                    tomId: 'sharedVaults.newVault.tsmServerOption',
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _place = v ?? _place),
            ),
            if (_place == TomSecretsNewVaultPlace.tsmServer) ...[
              TomText(
                tomId: 'sharedVaults.newVault.tsmServerText',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              TomSecretsServerFields(
                address: _serverAddress,
                client: _client,
                realm: _realm,
                serverKey: _serverKey,
                server: _server,
                confirmed: _wordsConfirmed,
                enabled: true,
                reading: _reading,
                onChanged: () => setState(() {
                  _server = null;
                  _wordsConfirmed = false;
                  _serverError = null;
                }),
                onNameChanged: () => setState(() {}),
                onRead: _readServer,
                onConfirmed: (v) => setState(() => _wordsConfirmed = v),
              ),
              if (_serverError != null)
                TomSecretsErrorText(tomSecretsText(_serverError!)),
            ],
            if (_place == TomSecretsNewVaultPlace.github) ...[
              TomTextField(
                tomId: 'sharedVaults.newVault.repositoryField',
                key: const Key('tsm-shared-new-repository'),
                controller: _repository,
                decoration: const InputDecoration(),
                onChanged: (_) => setState(() {}),
              ),
              TomSecretsPasswordInput(
                tomId: 'sharedVaults.newVault.tokenField',
                fieldKey: const Key('tsm-shared-new-token'),
                controller: _token,
              ),
            ],
            if (_place != TomSecretsNewVaultPlace.besidePrimary &&
                _place != TomSecretsNewVaultPlace.tsmServer)
              TomTextField(
                tomId: _place == TomSecretsNewVaultPlace.file
                    ? tomSecretsId('sharedVaults.newVault.folderField')
                    : tomSecretsId(
                        'sharedVaults.newVault.repositoryFolderField',
                      ),
                key: const Key('tsm-shared-new-folder'),
                controller: _folder,
                decoration: const InputDecoration(),
                onChanged: (_) => setState(() {}),
              ),
            TomCheckboxListTile(
              tomId: 'sharedVaults.newVault.outerCheckbox',
              contentPadding: EdgeInsets.zero,
              value: _outer,
              onChanged: (v) => setState(() => _outer = v ?? false),
            ),
            SizedBox(height: TomSecretsSpacing.s),
            TomText(
              tomId: 'sharedVaults.newVault.membersText',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if (widget.members.isEmpty)
              TomText(tomId: 'sharedVaults.newVault.noMembersText'),
            for (final m in widget.members)
              TomCheckboxListTile(
                tomId: 'sharedVaults.newVault.memberCheckbox',
                key: Key('tsm-shared-new-member-${m.recipient.fingerprint}'),
                // The member's name and fingerprint (data).
                params: {'name': m.name, 'fingerprint': m.shortFingerprint},
                contentPadding: EdgeInsets.zero,
                value: _chosen.contains(m),
                onChanged: (v) => setState(
                  () => v == true ? _chosen.add(m) : _chosen.remove(m),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.pop(context),
        ),
      ),
      TomFilledButton(
        tomId: 'sharedVaults.newVault.createButton',
        key: const Key('tsm-shared-new-go'),
        onPressed: !_ok
            ? null
            : _actions.trigger(
                'sharedVaults.newVault.createButton',
                () => Navigator.pop(context, (
                  spec: TomSecretsNewVaultSpec(
                    name: _name.text.trim(),
                    kind: TomSecretsVaultKind.shared,
                    place: _place,
                    repository: _repository.text.trim(),
                    folder: _folder.text.trim(),
                    outer: _outer,
                    githubToken: _token.text.trim(),
                    serverAddress: _serverAddress.text,
                    client: _client.text,
                    realm: _realm.text,
                    serverIdentity: _wordsConfirmed ? _server?.identity : null,
                  ),
                  members: [
                    for (final m in widget.members)
                      if (_chosen.contains(m)) m,
                  ],
                )),
              ),
      ),
    ],
  );
}

typedef _Join = ({
  String location,
  String? name,
  String? token,
  String? serverIdentity,
});

class _JoinDialog extends TomStatefulWidget {
  _JoinDialog();

  @override
  State<_JoinDialog> createState() => _JoinState();
}

class _JoinState extends TomState<_JoinDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _location = TextEditingController();
  final _name = TextEditingController();
  final _token = TextEditingController();
  // [D] A vault on a tsm server: its server's words compared first.
  final _serverAddress = TextEditingController();
  final _client = TextEditingController();
  final _realm = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _wordsConfirmed = false;
  bool _reading = false;
  TomSecretsTextRef? _serverError;

  @override
  void dispose() {
    for (final c in [
      _location,
      _name,
      _token,
      _serverAddress,
      _client,
      _realm,
      _serverKey,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _onServer => _location.text.trim().startsWith('tsm:');

  /// The location changed: a `tsm:` one names its server's address.
  void _locationChanged() {
    setState(() {
      _server = null;
      _wordsConfirmed = false;
      _serverError = null;
    });
    try {
      final at = TomSecretsTsmLocator.parse(_location.text.trim());
      _serverAddress.text = at.serverAddress;
    } on Object {
      // Not a tsm: location (yet).
    }
  }

  Future<void> _readServer() async {
    setState(() {
      _reading = true;
      _server = null;
      _wordsConfirmed = false;
      _serverError = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _serverAddress.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _serverError = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'sharedVaults.join.joinDialog',
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TomText(tomId: 'sharedVaults.join.explanationText'),
          TomTextField(
            tomId: 'sharedVaults.join.locationField',
            key: const Key('tsm-shared-join-location'),
            controller: _location,
            decoration: const InputDecoration(),
            onChanged: (_) => _locationChanged(),
          ),
          if (_onServer) ...[
            TomSecretsServerFields(
              address: _serverAddress,
              client: _client,
              realm: _realm,
              serverKey: _serverKey,
              server: _server,
              confirmed: _wordsConfirmed,
              enabled: true,
              reading: _reading,
              showRealm: false,
              onChanged: () => setState(() {
                _server = null;
                _wordsConfirmed = false;
              }),
              onNameChanged: () => setState(() {}),
              onRead: _readServer,
              onConfirmed: (v) => setState(() => _wordsConfirmed = v),
            ),
            if (_serverError != null)
              TomSecretsErrorText(tomSecretsText(_serverError!)),
          ] else
            TomSecretsPasswordInput(
              tomId: 'sharedVaults.join.tokenField',
              fieldKey: const Key('tsm-shared-join-token'),
              controller: _token,
            ),
          TomTextField(
            tomId: 'sharedVaults.join.nameField',
            key: const Key('tsm-shared-join-name'),
            controller: _name,
            decoration: const InputDecoration(),
          ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.pop(context),
        ),
      ),
      TomFilledButton(
        tomId: 'sharedVaults.join.openButton',
        key: const Key('tsm-shared-join-go'),
        onPressed:
            _location.text.trim().isEmpty ||
                (_onServer && (_server == null || !_wordsConfirmed))
            ? null
            : _actions.trigger(
                'sharedVaults.join.openButton',
                () => Navigator.pop(context, (
                  location: _location.text.trim(),
                  name: _name.text.trim().isEmpty ? null : _name.text.trim(),
                  token: _onServer || _token.text.trim().isEmpty
                      ? null
                      : _token.text.trim(),
                  serverIdentity: _onServer ? _server?.identity : null,
                )),
              ),
      ),
    ],
  );
}

/// After a member was removed: the vault's entries, the important ones to
/// mark for rotation.
class _RotationOffer extends TomStatefulWidget {
  _RotationOffer({required this.store, required this.entries});

  final String store;
  final List<TomSecretsEntryRef> entries;

  @override
  State<_RotationOffer> createState() => _RotationOfferState();
}

class _RotationOfferState extends TomState<_RotationOffer> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final Set<TomSecretsEntryRef> _chosen = {};

  @override
  Widget buildContent(BuildContext context) {
    final session = context.read<TomSecretsSession>();
    return TomAlertDialog(
      tomId: 'sharedVaults.rotationOffer.rotationOfferDialog',
      params: {'store': widget.store},
      content: SizedBox(
        width: 480,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(tomId: 'sharedVaults.rotationOffer.explanationText'),
            SizedBox(height: TomSecretsSpacing.s),
            Expanded(
              child: ListView(
                children: [
                  for (final ref in widget.entries)
                    TomCheckboxListTile(
                      tomId: 'sharedVaults.rotationOffer.entryCheckbox',
                      key: Key('tsm-rotate-${tomSecretsUuidHex(ref.uuid)}'),
                      // The entry's title (data).
                      params: {'label': session.entryOf(ref)?.label ?? ''},
                      dense: true,
                      value: _chosen.contains(ref),
                      onChanged: (v) => setState(
                        () =>
                            v == true ? _chosen.add(ref) : _chosen.remove(ref),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'sharedVaults.rotationOffer.notNowButton',
          onPressed: _actions.trigger(
            'sharedVaults.rotationOffer.notNowButton',
            () => Navigator.pop(context, const <TomSecretsEntryRef>[]),
          ),
        ),
        TomFilledButton(
          tomId: 'sharedVaults.rotationOffer.markButton',
          key: const Key('tsm-rotate-go'),
          onPressed: _chosen.isEmpty
              ? null
              : _actions.trigger(
                  'sharedVaults.rotationOffer.markButton',
                  () => Navigator.pop(context, _chosen.toList()),
                ),
        ),
      ],
    );
  }
}
