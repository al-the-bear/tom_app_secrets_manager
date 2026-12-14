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
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/session_state.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Asks how to remove [vault] and removes it; answers whether it was.
Future<bool> tomSecretsRemoveVaultDialog(
  BuildContext context,
  TomSecretsOpenVault vault,
) async {
  final session = context.read<TomSecretsSession>();
  final removed = await showDialog<bool>(
    context: context,
    builder: (_) => _RemoveVaultDialog(vault: vault, session: session),
  );
  return removed ?? false;
}

class _RemoveVaultDialog extends StatefulWidget {
  const _RemoveVaultDialog({required this.vault, required this.session});

  final TomSecretsOpenVault vault;
  final TomSecretsSession session;

  @override
  State<_RemoveVaultDialog> createState() => _RemoveVaultState();
}

class _RemoveVaultState extends State<_RemoveVaultDialog> {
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
  Widget build(BuildContext context) {
    final locator = _locator;
    final github = locator is TomSecretsGitHubLocator;
    final where = switch (locator) {
      TomSecretsGitHubLocator() =>
        'from GitHub (${locator.repositorySlug}/${locator.path})',
      TomSecretsFileLocator() => 'from this disk (${locator.path})',
      _ => '',
    };
    final muted = TextStyle(color: Theme.of(context).hintColor);
    final store = widget.vault.store;
    return AlertDialog(
      title: Text('Remove the vault $store?'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$store leaves the primary vault\'s list: no device serves it '
              'any more.',
            ),
            const SizedBox(height: TomSecretsSpacing.s),
            CheckboxListTile(
              key: const Key('tsm-remove-file'),
              contentPadding: EdgeInsets.zero,
              value: _deleteFile,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _deleteFile = v ?? false;
                      if (!_deleteFile) _cutHistory = false;
                    }),
              title: Text('Also delete its file $where'),
              subtitle: const Text(
                'Off: the file stays where it is, and the vault can be added '
                'again.',
              ),
            ),
            if (_deleteFile && github)
              CheckboxListTile(
                key: const Key('tsm-remove-history'),
                contentPadding: EdgeInsets.zero,
                value: _cutHistory,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _cutHistory = v ?? false),
                title: Text(
                  'Also remove its history: cut the history of '
                  '${locator.repositorySlug}',
                ),
                subtitle: Text(
                  'No commit keeps the file afterwards. Git cannot remove one '
                  'file from the history alone: every vault in this '
                  'repository keeps only its current state, as a compaction '
                  'with nothing retained does. Other devices follow the new '
                  'history by themselves.',
                  key: const Key('tsm-remove-history-warning'),
                ),
              ),
            CheckboxListTile(
              key: const Key('tsm-remove-forget'),
              contentPadding: EdgeInsets.zero,
              value: _forgetKeys,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _forgetKeys = v ?? false),
              title: const Text('Forget its keys'),
              subtitle: const Text(
                'Off: its password, key file and repository key stay in the '
                'primary vault, so adding the vault again asks for none of '
                'them.',
              ),
            ),
            if (_deleteFile && _forgetKeys)
              Text(
                'Nothing of $store is left afterwards.',
                key: const Key('tsm-remove-nothing-left'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else
              Text(
                _deleteFile
                    ? 'Its keys are kept; the file is gone.'
                    : 'The file and ${_forgetKeys ? 'nothing else' : 'its keys'} '
                          'stay.',
                style: muted,
              ),
            if (_error != null) ...[
              const SizedBox(height: TomSecretsSpacing.s),
              TomSecretsErrorText(
                _error!,
                textKey: const Key('tsm-remove-error'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-remove-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: _busy ? null : () => unawaited(_remove()),
          child: Text('Remove $store'),
        ),
      ],
    );
  }
}
