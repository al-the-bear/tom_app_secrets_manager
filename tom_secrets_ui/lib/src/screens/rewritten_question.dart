// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The force-push question (part-stores; protocol.md 6.4): a vault's branch
/// on GitHub was rewritten without a compaction, so the service refused a
/// save and waits for the user's choice — follow the rewritten branch, or
/// merge this copy over it.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;

/// Asks what to do with the rewritten branch of [store] and sends the
/// answer; the vault is read again when the service reports the change.
Future<void> tomSecretsShowRewrittenQuestion(
  BuildContext context,
  String store,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return showDialog<void>(
    context: context,
    builder: (_) => _RewrittenDialog(store: store, connection: connection),
  );
}

class _RewrittenDialog extends StatefulWidget {
  const _RewrittenDialog({required this.store, required this.connection});

  final String store;
  final TomSecretsServiceConnection connection;

  @override
  State<_RewrittenDialog> createState() => _RewrittenDialogState();
}

class _RewrittenDialogState extends State<_RewrittenDialog> {
  bool _sending = false;
  String? _error;

  Future<void> _answer({required bool takeRemote}) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final conflicts = await widget.connection.resolveRewritten(
        widget.store,
        takeRemote: takeRemote,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            takeRemote
                ? '${widget.store} follows the file on GitHub now.'
                : conflicts == 0
                ? 'This copy was merged over the file on GitHub.'
                : 'Merged; $conflicts fields changed on both sides wait '
                      'under Conflicts.',
          ),
        ),
      );
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = tomSecretsDescribeAdminError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = widget.connection.stores[widget.store]?.rewrittenHead;
    return AlertDialog(
      key: const Key('tsm-rewritten-question'),
      title: Text('${widget.store}: the branch on GitHub was rewritten'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Someone replaced the history of the vault\'s branch on GitHub '
              '(a force push${head == null ? '' : ' to ${head.substring(0, head.length < 12 ? head.length : 12)}'}), '
              'not by a compaction. Your last change was not written, and the '
              'vault is not read again until you choose.',
            ),
            const SizedBox(height: TomSecretsSpacing.m),
            Text('Take the file on GitHub', style: theme.textTheme.titleSmall),
            const Text(
              'Follow the rewritten branch as it is. Your change that was '
              'refused is dropped; make it again if it is still needed.',
            ),
            const SizedBox(height: TomSecretsSpacing.s),
            Text('Merge this copy over it', style: theme.textTheme.titleSmall),
            const Text(
              'Merge the copy this machine holds, your change included, '
              'into the file on GitHub, without taking anything as deleted, '
              'and commit it on top. Fields changed on both sides are kept '
              'as conflicts.',
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        OutlinedButton(
          key: const Key('tsm-rewritten-remote'),
          onPressed: _sending ? null : () => _answer(takeRemote: true),
          child: const Text('Take the file on GitHub'),
        ),
        FilledButton(
          key: const Key('tsm-rewritten-merge'),
          onPressed: _sending ? null : () => _answer(takeRemote: false),
          child: const Text('Merge this copy over it'),
        ),
      ],
    );
  }
}

/// Asks what to do with the rolled-back [store] (protocol.md 6.8): its file
/// is older than the version this machine has seen, so someone who can
/// write its repository or folder put an earlier file back. Keep this
/// machine's copy (written back over it), or take the older file.
Future<void> tomSecretsShowRolledBackQuestion(
  BuildContext context,
  String store,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return showDialog<void>(
    context: context,
    builder: (_) => _RolledBackDialog(store: store, connection: connection),
  );
}

class _RolledBackDialog extends StatefulWidget {
  const _RolledBackDialog({required this.store, required this.connection});

  final String store;
  final TomSecretsServiceConnection connection;

  @override
  State<_RolledBackDialog> createState() => _RolledBackDialogState();
}

class _RolledBackDialogState extends State<_RolledBackDialog> {
  bool _sending = false;
  String? _error;

  Future<void> _answer({required bool keepLocal}) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.connection.resolveRollback(
        widget.store,
        keepLocal: keepLocal,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            keepLocal
                ? 'This machine\'s copy of ${widget.store} was written back.'
                : '${widget.store} follows the older file now.',
          ),
        ),
      );
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.details['reason'] == 'rolled_back'
              ? 'This machine holds no newer copy of ${widget.store} (it '
                    'was opened only after the older file was put back): '
                    'take the older file, or keep the vault untouched and '
                    'open it on a device that has the newer copy.'
              : tomSecretsDescribeAdminError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.connection.stores[widget.store];
    final known = state?.rollbackKnown;
    final found = state?.rollbackFound;
    return AlertDialog(
      key: const Key('tsm-rolled-back-question'),
      title: Text('${widget.store}: an older file was put back'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The vault\'s file is older than the one this machine has '
              'seen${known == null || found == null ? '' : ' (version $found, where this machine knew version $known)'}. '
              'Only someone who can write its repository or folder can put '
              'an earlier file back; no one holding its keys writes an '
              'older version. This machine serves the copy it holds and '
              'writes nothing to the vault until you choose. If you did not '
              'restore the vault yourself, check who can write its '
              'repository and renew its tokens.',
            ),
            const SizedBox(height: TomSecretsSpacing.m),
            Text(
              'Keep this machine\'s copy',
              style: theme.textTheme.titleSmall,
            ),
            const Text(
              'Write the copy this machine holds back over the older file, '
              'as a new version.',
            ),
            const SizedBox(height: TomSecretsSpacing.s),
            Text('Take the older file', style: theme.textTheme.titleSmall),
            const Text(
              'Follow the older file as it is (you restored it on purpose): '
              'changes made since are gone from this vault.',
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const Key('tsm-rolled-back-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        OutlinedButton(
          key: const Key('tsm-rolled-back-remote'),
          onPressed: _sending ? null : () => _answer(keepLocal: false),
          child: const Text('Take the older file'),
        ),
        FilledButton(
          key: const Key('tsm-rolled-back-keep'),
          onPressed: _sending ? null : () => _answer(keepLocal: true),
          child: const Text('Keep this machine\'s copy'),
        ),
      ],
    );
  }
}
