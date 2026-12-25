// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Moving a `.tsmx` vault between the outer formats (the
/// Keys screen): "Use per-device keys" writes it with a slot per device and
/// one for a new recovery key, whose secret only the emergency sheet holds,
/// so a revoked device opens nothing written afterwards; "Back to the shared
/// key" writes it under its repository key alone again and cuts the
/// history of its GitHub repository.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/emergency_sheet_offer.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart';

/// Asks whether to move [store] to per-device keys ([perDevice]) or back
/// to the shared key, and moves it; answers whether it did.
Future<bool> tomSecretsShowDeviceKeysDialog(
  BuildContext context,
  String store, {
  required bool perDevice,
}) async {
  final session = context.read<TomSecretsSession>();
  final done = await TomDialogs.showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeNotifierProvider.value(
      value: session,
      child: _DeviceKeysDialog(store: store, perDevice: perDevice),
    ),
  );
  return done ?? false;
}

class _DeviceKeysDialog extends TomStatefulWidget {
  _DeviceKeysDialog({required this.store, required this.perDevice});

  final String store;
  final bool perDevice;

  @override
  State<_DeviceKeysDialog> createState() => _DeviceKeysState();
}

class _DeviceKeysState extends TomState<_DeviceKeysDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _busy = false;
  bool _done = false;

  /// Why the move failed: the service's refusal, or the session's message
  /// (a literal, § 9).
  TomSecretsTextRef? _error;
  TomSecretsSlotKeyPair? _recovery;
  List<String> _cut = const [];

  @override
  void dispose() {
    _recovery?.dispose();
    super.dispose();
  }

  Future<void> _move() async {
    final session = context.read<TomSecretsSession>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.perDevice) {
        _recovery = await session.useDeviceKeys(widget.store);
      } else {
        _cut = await session.useSharedKey(widget.store);
      }
      if (mounted) setState(() => _done = true);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsArgumentRefusal(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.read<TomSecretsSession>();
    final store = widget.store;
    final recovery = _recovery;
    final perDevice = widget.perDevice;
    return TomAlertDialog(
      tomId: perDevice
          ? tomSecretsId('deviceKeys.move.perDeviceDialog')
          : tomSecretsId('deviceKeys.move.sharedKeyDialog'),
      params: {'store': store},
      key: const Key('tsm-device-keys-dialog'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_done)
              TomText(
                tomId: perDevice
                    ? tomSecretsId('deviceKeys.move.perDeviceText')
                    : tomSecretsId('deviceKeys.move.sharedKeyText'),
                params: {'store': store},
                key: const Key('tsm-device-keys-text'),
              ),
            if (_done && recovery != null) ...[
              TomText(
                tomId: 'deviceKeys.move.perDeviceDoneText',
                params: {'store': store, 'keyId': recovery.keyIdHex},
                key: const Key('tsm-device-keys-done'),
              ),
              TomSecretsEmergencySheetOffer(
                sheet: () =>
                    session.emergencySheet(recoveryKeys: {store: recovery}),
              ),
            ],
            if (_done && recovery == null)
              TomText(
                tomId: 'deviceKeys.move.sharedKeyDoneText',
                params: {'store': store, 'repositories': _cut},
                key: const Key('tsm-device-keys-done'),
              ),
            if (_error != null) ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomSecretsErrorText(
                tomSecretsText(_error!),
                textKey: const Key('tsm-device-keys-error'),
              ),
            ],
          ],
        ),
      ),
      actions: _done
          ? [
              TomFilledButton(
                tomId: 'common.closeButton',
                key: const Key('tsm-device-keys-close'),
                onPressed: _actions.trigger(
                  'common.closeButton',
                  () => Navigator.of(context).pop(true),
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
                        () => Navigator.of(context).pop(false),
                      ),
              ),
              if (perDevice)
                TomFilledButton(
                  tomId: 'deviceKeys.move.perDeviceButton',
                  key: const Key('tsm-device-keys-go'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'deviceKeys.move.perDeviceButton',
                          _move,
                        ),
                )
              else
                TomFilledButton(
                  tomId: 'deviceKeys.move.sharedKeyButton',
                  key: const Key('tsm-device-keys-go'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'deviceKeys.move.sharedKeyButton',
                          _move,
                        ),
                ),
            ],
    );
  }
}
