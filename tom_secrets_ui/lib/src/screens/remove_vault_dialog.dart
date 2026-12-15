// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Removing a further vault (part-app, the vault browser; protocol.md 6.4
/// `vault.remove`): off the primary's list, its file deleted or kept, its
/// repository's history cut when its file is deleted from GitHub, and its
/// keys kept in the primary for adding it again, or forgotten.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/session_state.dart';
import '../widgets/actions.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Asks how to remove [vault] and removes it; answers whether it was.
Future<bool> tomSecretsRemoveVaultDialog(
  BuildContext context,
  TomSecretsOpenVault vault,
) async {
  final session = context.read<TomSecretsSession>();
  final removed = await TomDialogs.showDialog<bool>(
    context: context,
    builder: (_) => _RemoveVaultDialog(vault: vault, session: session),
  );
  return removed ?? false;
}

class _RemoveVaultDialog extends TomStatefulWidget {
  _RemoveVaultDialog({required this.vault, required this.session});

  final TomSecretsOpenVault vault;
  final TomSecretsSession session;

  @override
  State<_RemoveVaultDialog> createState() => _RemoveVaultState();
}

class _RemoveVaultState extends TomState<_RemoveVaultDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _deleteFile = false;
  bool _cutHistory = false;
  bool _forgetKeys = false;
  bool _busy = false;
  String? _error;

  TomSecretsVaultLocator get _locator =>
      TomSecretsVaultLocator.parse(widget.vault.location);

  Future<void> _remove() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    final store = widget.vault.store;
    try {
      final done = await widget.session.removeVault(
        store,
        keepKeys: !_forgetKeys,
        deleteFile: _deleteFile,
        cutHistory: _deleteFile && _cutHistory,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      final note = [
        '$store is removed.',
        if (_deleteFile) 'Its file is deleted.',
        if (_cutHistory && done.historyCut) 'The repository\'s history is cut.',
        if (done.historyError != null)
          'The history was not cut: ${done.historyError}',
        if (!_forgetKeys) 'Its keys are kept for adding it again.',
      ].join(' ');
      if (messenger != null) {
        tomShowNotice(messenger, kind: 'vault-removed', message: note);
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final locator = _locator;
    final github = locator is TomSecretsGitHubLocator;
    final muted = TextStyle(color: Theme.of(context).hintColor);
    final store = widget.vault.store;
    return TomAlertDialog(
      tomId: 'removeVault.removeDialog',
      params: {'store': store},
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(tomId: 'removeVault.leavesText', params: {'store': store}),
            SizedBox(height: TomSecretsSpacing.s),
            TomCheckboxListTile(
              tomId: 'removeVault.deleteFileCheckbox',
              params: switch (locator) {
                TomSecretsGitHubLocator() => {
                  'where': 'github',
                  'repository': locator.repositorySlug,
                  'path': locator.path,
                },
                TomSecretsFileLocator() => {
                  'where': 'disk',
                  'path': locator.path,
                },
                _ => {'where': null},
              },
              key: const Key('tsm-remove-file'),
              contentPadding: EdgeInsets.zero,
              value: _deleteFile,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _deleteFile = v ?? false;
                      if (!_deleteFile) _cutHistory = false;
                    }),
            ),
            if (_deleteFile && github)
              TomCheckboxListTile(
                tomId: 'removeVault.cutHistoryCheckbox',
                params: {'repository': locator.repositorySlug},
                key: const Key('tsm-remove-history'),
                contentPadding: EdgeInsets.zero,
                value: _cutHistory,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _cutHistory = v ?? false),
                subtitle: TomText(
                  tomId: 'removeVault.historyWarningText',
                  key: const Key('tsm-remove-history-warning'),
                ),
              ),
            TomCheckboxListTile(
              tomId: 'removeVault.forgetKeysCheckbox',
              key: const Key('tsm-remove-forget'),
              contentPadding: EdgeInsets.zero,
              value: _forgetKeys,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _forgetKeys = v ?? false),
            ),
            if (_deleteFile && _forgetKeys)
              TomText(
                tomId: 'removeVault.nothingLeftText',
                params: {'store': store},
                key: const Key('tsm-remove-nothing-left'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else
              TomText(
                tomId: 'removeVault.keptText',
                params: {'deleteFile': _deleteFile, 'forgetKeys': _forgetKeys},
                style: muted,
              ),
            if (_error != null) ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomSecretsErrorText(
                _error!,
                textKey: const Key('tsm-remove-error'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _busy
              ? null
              : _actions.trigger(
                  'common.cancelButton',
                  () => Navigator.of(context).pop(false),
                ),
        ),
        TomFilledButton(
          tomId: 'removeVault.removeButton',
          params: {'store': store},
          key: const Key('tsm-remove-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: _busy
              ? null
              : _actions.trigger('removeVault.removeButton', _remove),
        ),
      ],
    );
  }
}
