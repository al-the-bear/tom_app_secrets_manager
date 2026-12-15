// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The force-push question (part-stores; protocol.md 6.4): a vault's branch
/// on GitHub was rewritten without a compaction, so the service refused a
/// save and waits for the user's choice — follow the rewritten branch, or
/// merge this copy over it.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Asks what to do with the rewritten branch of [store] and sends the
/// answer; the vault is read again when the service reports the change.
Future<void> tomSecretsShowRewrittenQuestion(
  BuildContext context,
  String store,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return TomDialogs.showDialog<void>(
    context: context,
    builder: (_) => _RewrittenDialog(store: store, connection: connection),
  );
}

class _RewrittenDialog extends TomStatefulWidget {
  _RewrittenDialog({required this.store, required this.connection});

  final String store;
  final TomSecretsServiceConnection connection;

  @override
  State<_RewrittenDialog> createState() => _RewrittenDialogState();
}

class _RewrittenDialogState extends TomState<_RewrittenDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _sending = false;
  TomSecretsTextRef? _error;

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
      // Built after the answer came: in the dialog's scope, given.
      final scope = widget.constructionScope;
      messenger?.showSnackBar(
        takeRemote
            ? TomSnackBar(
                tomId: 'rewritten.forcePush.followsMessage',
                scope: scope,
                params: {'store': widget.store},
              )
            : TomSnackBar(
                scope: scope,
                content: Text(
                  TomTexts(
                    scope,
                  ).count('rewritten.forcePush.mergedMessage', conflicts),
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
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final head = widget.connection.stores[widget.store]?.rewrittenHead;
    return TomAlertDialog(
      tomId: 'rewritten.forcePush.questionDialog',
      params: {'store': widget.store},
      key: const Key('tsm-rewritten-question'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(
              tomId: 'rewritten.forcePush.replacedText',
              params: {
                'head': head?.substring(0, head.length < 12 ? head.length : 12),
              },
            ),
            SizedBox(height: TomSecretsSpacing.m),
            TomText(
              tomId: 'rewritten.forcePush.takeRemoteTitleText',
              style: theme.textTheme.titleSmall,
            ),
            TomText(tomId: 'rewritten.forcePush.takeRemoteText'),
            SizedBox(height: TomSecretsSpacing.s),
            TomText(
              tomId: 'rewritten.forcePush.mergeTitleText',
              style: theme.textTheme.titleSmall,
            ),
            TomText(tomId: 'rewritten.forcePush.mergeText'),
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.s),
                child: TomSecretsErrorText(tomSecretsText(_error!)),
              ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'rewritten.forcePush.laterButton',
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'rewritten.forcePush.laterButton',
                  () => Navigator.of(context).pop(),
                ),
        ),
        TomOutlinedButton(
          tomId: 'rewritten.forcePush.takeRemoteButton',
          key: const Key('tsm-rewritten-remote'),
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'rewritten.forcePush.takeRemoteButton',
                  () => _answer(takeRemote: true),
                ),
        ),
        TomFilledButton(
          tomId: 'rewritten.forcePush.mergeButton',
          key: const Key('tsm-rewritten-merge'),
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'rewritten.forcePush.mergeButton',
                  () => _answer(takeRemote: false),
                ),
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
  return TomDialogs.showDialog<void>(
    context: context,
    builder: (_) => _RolledBackDialog(store: store, connection: connection),
  );
}

class _RolledBackDialog extends TomStatefulWidget {
  _RolledBackDialog({required this.store, required this.connection});

  final String store;
  final TomSecretsServiceConnection connection;

  @override
  State<_RolledBackDialog> createState() => _RolledBackDialogState();
}

class _RolledBackDialogState extends TomState<_RolledBackDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _sending = false;

  /// The service refused to keep this machine's copy: it holds no newer one.
  bool _noNewer = false;
  TomSecretsTextRef? _error;

  Future<void> _answer({required bool keepLocal}) async {
    setState(() {
      _sending = true;
      _noNewer = false;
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
      // Built after the answer came: in the dialog's scope, given.
      final scope = widget.constructionScope;
      messenger?.showSnackBar(
        keepLocal
            ? TomSnackBar(
                tomId: 'rewritten.rolledBack.writtenBackMessage',
                scope: scope,
                params: {'store': widget.store},
              )
            : TomSnackBar(
                tomId: 'rewritten.rolledBack.followsOlderMessage',
                scope: scope,
                params: {'store': widget.store},
              ),
      );
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          if (e.details['reason'] == 'rolled_back') {
            _noNewer = true;
          } else {
            _error = tomSecretsDescribeAdminError(e);
          }
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.connection.stores[widget.store];
    final known = state?.rollbackKnown;
    final found = state?.rollbackFound;
    final error = _noNewer
        ? TomCtr.text(
            TomCtr.resolvePath(
              'rewritten.rolledBack.noNewerMessage',
              widget.constructionScope,
            ),
            'text',
            {'store': widget.store},
          )
        : _error == null
        ? null
        : tomSecretsText(_error!);
    return TomAlertDialog(
      tomId: 'rewritten.rolledBack.questionDialog',
      params: {'store': widget.store},
      key: const Key('tsm-rolled-back-question'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(
              tomId: 'rewritten.rolledBack.olderText',
              params: {
                'versions': known == null || found == null
                    ? null
                    : {'known': known, 'found': found},
              },
            ),
            SizedBox(height: TomSecretsSpacing.m),
            TomText(
              tomId: 'rewritten.rolledBack.keepTitleText',
              style: theme.textTheme.titleSmall,
            ),
            TomText(tomId: 'rewritten.rolledBack.keepText'),
            SizedBox(height: TomSecretsSpacing.s),
            TomText(
              tomId: 'rewritten.rolledBack.takeOlderTitleText',
              style: theme.textTheme.titleSmall,
            ),
            TomText(tomId: 'rewritten.rolledBack.takeOlderText'),
            if (error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.s),
                child: TomSecretsErrorText(
                  error,
                  textKey: const Key('tsm-rolled-back-error'),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'rewritten.rolledBack.laterButton',
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'rewritten.rolledBack.laterButton',
                  () => Navigator.of(context).pop(),
                ),
        ),
        TomOutlinedButton(
          tomId: 'rewritten.rolledBack.takeOlderButton',
          key: const Key('tsm-rolled-back-remote'),
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'rewritten.rolledBack.takeOlderButton',
                  () => _answer(keepLocal: false),
                ),
        ),
        TomFilledButton(
          tomId: 'rewritten.rolledBack.keepButton',
          key: const Key('tsm-rolled-back-keep'),
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'rewritten.rolledBack.keepButton',
                  () => _answer(keepLocal: true),
                ),
        ),
      ],
    );
  }
}
