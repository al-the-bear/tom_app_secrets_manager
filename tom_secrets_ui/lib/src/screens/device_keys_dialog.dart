// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Moving a `.tsmx` vault between the outer formats (the
/// Keys screen): "Use per-device keys" writes it with a slot per device and
/// one for a new recovery key, whose secret only the emergency sheet holds,
/// so a revoked device opens nothing written afterwards; "Back to the shared
/// key" writes it under its repository key alone again and cuts the
/// history of its GitHub repository.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/session_state.dart';
import '../widgets/emergency_sheet_offer.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart' show tomSecretsInScopeOf;

/// Asks whether to move [store] to per-device keys ([perDevice]) or back
/// to the shared key, and moves it; answers whether it did.
Future<bool> tomSecretsShowDeviceKeysDialog(
  BuildContext context,
  String store, {
  required bool perDevice,
}) async {
  final session = context.read<TomSecretsSession>();
  final done = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeNotifierProvider.value(
      value: session,
      child: _DeviceKeysDialog(store: store, perDevice: perDevice),
    ),
  );
  return done ?? false;
}

class _DeviceKeysDialog extends StatefulWidget {
  const _DeviceKeysDialog({required this.store, required this.perDevice});

  final String store;
  final bool perDevice;

  @override
  State<_DeviceKeysDialog> createState() => _DeviceKeysState();
}

class _DeviceKeysState extends State<_DeviceKeysDialog> {
  bool _busy = false;
  bool _done = false;
  String? _error;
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
      if (mounted) setState(() => _error = '${e.message}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.read<TomSecretsSession>();
    final store = widget.store;
    final recovery = _recovery;
    return AlertDialog(
      key: const Key('tsm-device-keys-dialog'),
      title: Text(
        widget.perDevice
            ? 'Use per-device keys for $store?'
            : 'Back to the shared key for $store?',
      ),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_done)
              Text(
                widget.perDevice
                    ? '$store is written again with a slot for each of your '
                          'devices and one for a new recovery key. A device '
                          'you revoke then opens nothing written afterwards, '
                          'and the others need no new key. The recovery key '
                          'is shown once, on the emergency sheet: print it '
                          'now. A device that has no device key yet (one not '
                          'updated) opens it once another device writes it '
                          'after its update.'
                    : '$store is written again under its repository key '
                          'alone, which every device holds (a device revoked '
                          'meanwhile holds it too: rotate the repository key '
                          'afterwards if one was), and the history of its '
                          'repository is cut.',
                key: const Key('tsm-device-keys-text'),
              ),
            if (_done && recovery != null) ...[
              Text(
                '$store uses per-device keys. Its recovery key '
                '(${recovery.keyIdHex}) is on this emergency sheet only: '
                'print it or save it now.',
                key: const Key('tsm-device-keys-done'),
              ),
              tomSecretsInScopeOf(
                context,
                () => TomSecretsEmergencySheetOffer(
                  sheet: () =>
                      session.emergencySheet(recoveryKeys: {store: recovery}),
                ),
              ),
            ],
            if (_done && recovery == null)
              Text(
                '$store uses the shared repository key again.'
                '${_cut.isEmpty ? '' : ' The history of ${_cut.join(', ')} is cut.'}',
                key: const Key('tsm-device-keys-done'),
              ),
            if (_error != null) ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomSecretsErrorText(
                _error!,
                textKey: const Key('tsm-device-keys-error'),
              ),
            ],
          ],
        ),
      ),
      actions: _done
          ? [
              FilledButton(
                key: const Key('tsm-device-keys-close'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Close'),
              ),
            ]
          : [
              TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('tsm-device-keys-go'),
                onPressed: _busy ? null : () => unawaited(_move()),
                child: Text(
                  widget.perDevice
                      ? 'Use per-device keys'
                      : 'Back to the shared key',
                ),
              ),
            ],
    );
  }
}
