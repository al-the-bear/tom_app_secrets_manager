// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** The approval of a device change another machine asks for
/// (protocol.md 9.7 `devicechange_needed`): a revocation, a slot
/// key set by hand or a revoked device forgotten is carried out there only
/// once this device approves it, so whoever holds that machine alone
/// cannot lock the other devices out. Shown on top like an approval prompt.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Shows the device change [approvalId] as a dialog on top; it closes
/// itself when the change is answered elsewhere or ends.
Future<void> tomSecretsShowDeviceChangePrompt(
  BuildContext context,
  String approvalId,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return TomDialogs.showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeNotifierProvider.value(
      value: connection,
      child: TomSecretsDeviceChangePromptDialog(approvalId: approvalId),
    ),
  );
}

/// The dialog of one device change to approve.
class TomSecretsDeviceChangePromptDialog extends TomStatefulWidget {
  /// The dialog of [approvalId].
  TomSecretsDeviceChangePromptDialog({super.key, required this.approvalId});

  /// The change's id.
  final String approvalId;

  @override
  State<TomSecretsDeviceChangePromptDialog> createState() =>
      _DeviceChangePromptState();
}

class _DeviceChangePromptState
    extends TomState<TomSecretsDeviceChangePromptDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _sending = false;
  bool _closing = false;
  TomSecretsAdminException? _error;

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
        _error = e;
      });
    }
  }

  @override
  Widget buildContent(BuildContext context) {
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
    const whatKey = Key('tsm-devicechange-what');
    final device = {'device': prompt.device};
    return TomAlertDialog(
      tomId: 'deviceChange.approveDialog',
      params: {'host': prompt.host},
      key: const Key('tsm-devicechange-prompt'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // [D] The realm the change is of (protocol.md 6.15).
            if (context.read<TomSecretsServiceConnection>().hasRealms)
              Padding(
                padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
                child: TomText(
                  tomId: 'realms.prompt.realmText',
                  key: const Key('tsm-devicechange-realm'),
                  params: {
                    'realm':
                        prompt.realm ??
                        context
                            .read<TomSecretsServiceConnection>()
                            .defaultRealmName,
                  },
                ),
              ),
            switch (prompt.action) {
              'revoke' => TomText(
                tomId: 'deviceChange.revokeText',
                params: device,
                key: whatKey,
              ),
              'slot' => switch (prompt.deviceKeyId) {
                final id? => TomText(
                  tomId: 'deviceChange.slotText',
                  params: {...device, 'keyId': id},
                  key: whatKey,
                ),
                null => TomText(
                  tomId: 'deviceChange.slotUnreadableText',
                  params: device,
                  key: whatKey,
                ),
              },
              'forget' => TomText(
                tomId: 'deviceChange.forgetText',
                params: device,
                key: whatKey,
              ),
              _ => TomText(
                tomId: 'deviceChange.otherText',
                params: {...device, 'action': prompt.action},
                key: whatKey,
              ),
            },
            if (prompt.action == 'slot' && prompt.deviceKeyId != null) ...[
              SizedBox(height: TomSecretsSpacing.m),
              TomText(
                tomId: 'deviceChange.deviceKeyIdText',
                style: theme.textTheme.labelMedium,
              ),
              SelectableText(
                prompt.deviceKeyId!,
                key: const Key('tsm-devicechange-key-id'),
                style: theme.textTheme.titleMedium!
                    .merge(tomSecretsMonospace())
                    .copyWith(fontWeight: FontWeight.w600, letterSpacing: 1.2),
              ),
              SizedBox(height: TomSecretsSpacing.xs),
              TomText(
                tomId: 'deviceChange.compareText',
                params: device,
                key: const Key('tsm-devicechange-compare'),
              ),
            ],
            SizedBox(height: TomSecretsSpacing.s),
            TomText(
              tomId: 'deviceChange.preparedText',
              params: {'preparedBy': prompt.preparedBy},
              style: TextStyle(color: theme.hintColor),
            ),
            if (_error case final error?) ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomSecretsErrorText(
                error.kind == 'not_found'
                    ? TomCtr.text(
                        TomCtr.resolvePath(
                          'deviceChange.endedMessage',
                          TomScope.current,
                        ),
                        'text',
                      )
                    : tomSecretsText(tomSecretsDescribeAdminError(error)),
                textKey: const Key('tsm-devicechange-error'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'deviceChange.refuseButton',
          key: const Key('tsm-devicechange-refuse'),
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'deviceChange.refuseButton',
                  () => _answer(false),
                ),
        ),
        TomFilledButton(
          tomId: 'deviceChange.approveButton',
          key: const Key('tsm-devicechange-approve'),
          // Why: a device key that cannot be read cannot be compared.
          onPressed:
              _sending ||
                  (prompt.action == 'slot' && prompt.deviceKeyId == null)
              ? null
              : _actions.trigger(
                  'deviceChange.approveButton',
                  () => _answer(true),
                ),
        ),
      ],
    );
  }
}
