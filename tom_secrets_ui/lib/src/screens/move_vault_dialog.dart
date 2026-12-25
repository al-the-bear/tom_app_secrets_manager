// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Moving a further vault to another backend (part-app, the vault
/// browser's "Move to another backend…"; protocol.md 6.4 `vault.relocate`,
/// `vault.dropCopy`): another GitHub repository, a file on this machine or
/// a realm of a tsm server, in either direction. The service writes the
/// file it holds at the new place first, then the primary's entry names it;
/// the old copy is removed only once the user confirmed.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/new_vault.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'new_vault_dialog.dart' show TomSecretsServerFields;

/// Shows the Move dialog for [vault]; answers whether it was moved.
Future<bool> tomSecretsShowMoveVaultDialog(
  BuildContext context,
  TomSecretsOpenVault vault,
) async {
  final session = context.read<TomSecretsSession>();
  final moved = await TomDialogs.showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => TomSecretsMoveVaultDialog(vault: vault, session: session),
  );
  return moved ?? false;
}

/// The Move dialog.
class TomSecretsMoveVaultDialog extends TomStatefulWidget {
  /// The dialog for [vault] of [session].
  TomSecretsMoveVaultDialog({
    super.key,
    required this.vault,
    required this.session,
  });

  /// The vault moved.
  final TomSecretsOpenVault vault;

  /// The session.
  final TomSecretsSession session;

  @override
  State<TomSecretsMoveVaultDialog> createState() => _MoveVaultState();
}

class _MoveVaultState extends TomState<TomSecretsMoveVaultDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late TomSecretsNewVaultPlace _place = _defaultPlace;
  final _repository = TextEditingController();
  final _folder = TextEditingController();
  final _token = TextEditingController();
  final _serverAddress = TextEditingController();
  final _client = TextEditingController();
  final _realm = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _wordsConfirmed = false;
  bool _reading = false;
  bool _busy = false;
  TomSecretsTextRef? _error;

  /// Set once the vault was moved: where its old copy stays (null when the
  /// service named none), and whether that copy was removed.
  bool _moved = false;
  String? _previous;
  bool _dropped = false;

  String get _store => widget.vault.store;

  /// A tsm server for a vault on GitHub or a file, else GitHub.
  TomSecretsNewVaultPlace get _defaultPlace =>
      tomSecretsBackendOfLocation(widget.vault.location) == 'tsm'
      ? TomSecretsNewVaultPlace.github
      : TomSecretsNewVaultPlace.tsmServer;

  @override
  void dispose() {
    for (final c in [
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

  /// The target's locator (the vault keeps its name and its outer
  /// encryption), or why it cannot be named.
  ({String? location, TomSecretsTextRef? refusal}) get _target {
    try {
      final location = tomSecretsNewVaultLocation(
        TomSecretsNewVaultSpec(
          name: _store,
          place: _place,
          repository: _repository.text,
          folder: _folder.text,
          outer: widget.vault.location.endsWith(tomSecretsOuterSuffix),
          serverAddress: _serverAddress.text,
          client: _client.text,
          realm: _realm.text,
        ),
        widget.vault.location,
      );
      return (location: location, refusal: null);
    } on ArgumentError catch (e) {
      return (location: null, refusal: tomSecretsNewVaultRefusal(e));
    }
  }

  bool get _ready {
    final location = _target.location;
    return location != null &&
        location != widget.vault.location &&
        (_place != TomSecretsNewVaultPlace.tsmServer ||
            (_server != null && _wordsConfirmed));
  }

  Future<void> _readServer() async {
    setState(() {
      _reading = true;
      _server = null;
      _wordsConfirmed = false;
      _error = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _serverAddress.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _move() async {
    final location = _target.location!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final previous = await widget.session.relocateVault(
        _store,
        location,
        githubToken: _place == TomSecretsNewVaultPlace.github
            ? _token.text
            : null,
        serverIdentity: _place == TomSecretsNewVaultPlace.tsmServer
            ? _server!.identity
            : null,
      );
      if (mounted) {
        setState(() {
          _moved = true;
          _previous = previous;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dropOld() async {
    final previous = _previous!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.session.dropVaultCopy(previous);
      if (mounted) setState(() => _dropped = true);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    return TomAlertDialog(
      tomId: 'moveVault.moveDialog',
      params: {'store': _store},
      key: const Key('tsm-move-vault'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: _moved ? _result(context) : _form(context),
        ),
      ),
      actions: _moved
          ? [
              if (_previous != null && !_dropped) ...[
                TomTextButton(
                  tomId: 'moveVault.keepOldButton',
                  key: const Key('tsm-move-keep-old'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'moveVault.keepOldButton',
                          () => Navigator.pop(context, true),
                        ),
                ),
                TomFilledButton(
                  tomId: 'moveVault.removeOldButton',
                  params: {'running': _busy},
                  key: const Key('tsm-move-remove-old'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'moveVault.removeOldButton',
                          () => unawaited(_dropOld()),
                        ),
                ),
              ] else
                TomFilledButton(
                  tomId: 'moveVault.doneButton',
                  key: const Key('tsm-move-done'),
                  onPressed: _actions.trigger(
                    'moveVault.doneButton',
                    () => Navigator.pop(context, true),
                  ),
                ),
            ]
          : [
              TomTextButton(
                tomId: 'common.cancelButton',
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'common.cancelButton',
                        () => Navigator.pop(context, false),
                      ),
              ),
              TomFilledButton(
                tomId: 'moveVault.moveButton',
                params: {'running': _busy},
                key: const Key('tsm-move-go'),
                onPressed: _busy || !_ready
                    ? null
                    : _actions.trigger(
                        'moveVault.moveButton',
                        () => unawaited(_move()),
                      ),
              ),
            ],
    );
  }

  Widget _form(BuildContext context) {
    final theme = Theme.of(context);
    final target = _target;
    void changed(String _) => setState(() => _error = null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'moveVault.nowText',
          params: {
            'location': widget.vault.location,
            'backend': tomSecretsBackendOfLocation(widget.vault.location),
          },
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomText(
          tomId: 'moveVault.explanationText',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        RadioGroup<TomSecretsNewVaultPlace>(
          groupValue: _place,
          onChanged: (p) {
            if (!_busy && p != null) {
              setState(() {
                _place = p;
                _error = null;
              });
            }
          },
          child: Column(
            children: [
              TomRadioListTile(
                tomId: 'moveVault.githubRadio',
                key: const Key('tsm-move-place-github'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.github,
              ),
              TomRadioListTile(
                tomId: 'moveVault.fileRadio',
                key: const Key('tsm-move-place-file'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.file,
              ),
              TomRadioListTile(
                tomId: 'moveVault.tsmServerRadio',
                key: const Key('tsm-move-place-tsm'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.tsmServer,
              ),
            ],
          ),
        ),
        if (_place == TomSecretsNewVaultPlace.github) ...[
          TomTextField(
            tomId: 'newVault.create.repositoryField',
            key: const Key('tsm-move-repo'),
            controller: _repository,
            enabled: !_busy,
            onChanged: changed,
          ),
          TomSecretsPasswordInput(
            tomId: 'newVault.create.tokenField',
            fieldKey: const Key('tsm-move-token'),
            controller: _token,
            enabled: !_busy,
          ),
        ],
        if (_place == TomSecretsNewVaultPlace.tsmServer)
          TomSecretsServerFields(
            address: _serverAddress,
            client: _client,
            realm: _realm,
            serverKey: _serverKey,
            server: _server,
            confirmed: _wordsConfirmed,
            enabled: !_busy,
            reading: _reading,
            onChanged: () => setState(() {
              _server = null;
              _wordsConfirmed = false;
              _error = null;
            }),
            onNameChanged: () => setState(() => _error = null),
            onRead: _readServer,
            onConfirmed: (v) => setState(() => _wordsConfirmed = v),
          ),
        TomTextField(
          tomId: switch (_place) {
            TomSecretsNewVaultPlace.file => tomSecretsId(
              'newVault.create.fileFolderField',
            ),
            TomSecretsNewVaultPlace.tsmServer => tomSecretsId(
              'newVault.create.realmFolderField',
            ),
            _ => tomSecretsId('newVault.create.repositoryFolderField'),
          },
          key: const Key('tsm-move-folder'),
          controller: _folder,
          enabled: !_busy,
          onChanged: changed,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Text(
          // The target location is data; a refusal the state's text or
          // the locator's own message (a literal).
          target.location ??
              switch (target.refusal) {
                final why? => tomSecretsText(why),
                null => '',
              },
          key: const Key('tsm-move-location'),
          style: target.location == null
              ? TextStyle(color: theme.colorScheme.error)
              : tomSecretsMonospace(),
        ),
        if (_error case final error?) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(error),
            textKey: const Key('tsm-move-error'),
          ),
        ],
      ],
    );
  }

  Widget _result(BuildContext context) {
    final primary = widget.session.vaults.firstOrNull;
    // Where the primary lists the vault now.
    final location = primary == null
        ? null
        : TomSecretsPrimaryVaults(primary.file).byName(_store)?.locator;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'moveVault.movedText',
          key: const Key('tsm-move-moved'),
          params: {'store': _store, 'location': location},
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (_previous case final previous?)
          TomText(
            tomId: _dropped
                ? tomSecretsId('moveVault.oldRemovedText')
                : tomSecretsId('moveVault.oldStaysText'),
            key: const Key('tsm-move-old'),
            params: {'location': previous},
          ),
        if (_error case final error?) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(error),
            textKey: const Key('tsm-move-error'),
          ),
        ],
      ],
    );
  }
}
