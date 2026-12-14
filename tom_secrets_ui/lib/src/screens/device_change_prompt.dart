// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** The approval of a device change another machine asks for
/// (protocol.md 9.7 `devicechange_needed`): a revocation, a slot
/// key set by hand or a revoked device forgotten is carried out there only
/// once this device approves it, so whoever holds that machine alone
/// cannot lock the other devices out. Shown on top like an approval prompt.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Shows the device change [approvalId] as a dialog on top; it closes
/// itself when the change is answered elsewhere or ends.
Future<void> tomSecretsShowDeviceChangePrompt(
  BuildContext context,
  String approvalId,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeNotifierProvider.value(
      value: connection,
      child: TomSecretsDeviceChangePromptDialog(approvalId: approvalId),
    ),
  );
}

/// The dialog of one device change to approve.
class TomSecretsDeviceChangePromptDialog extends StatefulWidget {
  /// The dialog of [approvalId].
  const TomSecretsDeviceChangePromptDialog({
    super.key,
    required this.approvalId,
  });

  /// The change's id.
  final String approvalId;

  @override
  State<TomSecretsDeviceChangePromptDialog> createState() =>
      _DeviceChangePromptState();
}

class _DeviceChangePromptState
    extends State<TomSecretsDeviceChangePromptDialog> {
  bool _sending = false;
  bool _closing = false;
  String? _error;

  Future<void> _answer(bool approve) async {
    final c = context.read<TomSecretsServiceConnection>();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await c.answerDeviceChange(widget.approvalId, approve: approve);
      if (mounted) Navigator.of(context).pop();
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.kind == 'not_found'
            ? 'The change ended meanwhile.'
            : tomSecretsDescribeAdminError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final prompt = c.deviceChangePrompt(widget.approvalId);
    if (prompt == null) {
      if (!_closing && !_sending) {
        _closing = true;
        scheduleMicrotask(() {
          if (mounted) Navigator.of(context).pop();
        });
      }
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('tsm-devicechange-prompt'),
      title: Text('${prompt.host} asks you to approve a device change'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(prompt.what, key: const Key('tsm-devicechange-what')),
            if (prompt.action == 'slot' && prompt.deviceKeyId != null) ...[
              const SizedBox(height: TomSecretsSpacing.m),
              Text('Device key id', style: theme.textTheme.labelMedium),
              SelectableText(
                prompt.deviceKeyId!,
                key: const Key('tsm-devicechange-key-id'),
                style: theme.textTheme.titleMedium!.copyWith(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: TomSecretsSpacing.xs),
              Text(
                'Compare it with the id under Status › Device key on '
                '${prompt.device} (or `tsm status` there). Approve only if '
                'it is the same: another key would let whoever holds it '
                'open every vault with per-device keys.',
                key: const Key('tsm-devicechange-compare'),
              ),
            ],
            const SizedBox(height: TomSecretsSpacing.s),
            Text(
              'Prepared on ${prompt.preparedBy}. Approve it only if you, or '
              'someone you trust, asked for it there: a device someone else '
              'holds cannot do this without you.',
              style: TextStyle(color: theme.hintColor),
            ),
            if (_error != null) ...[
              const SizedBox(height: TomSecretsSpacing.s),
              TomSecretsErrorText(
                _error!,
                textKey: const Key('tsm-devicechange-error'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('tsm-devicechange-refuse'),
          onPressed: _sending ? null : () => unawaited(_answer(false)),
          child: const Text('Refuse'),
        ),
        FilledButton(
          key: const Key('tsm-devicechange-approve'),
          // Why: a device key that cannot be read cannot be compared.
          onPressed:
              _sending ||
                  (prompt.action == 'slot' && prompt.deviceKeyId == null)
              ? null
              : () => unawaited(_answer(true)),
          child: const Text('Approve'),
        ),
      ],
    );
  }
}
