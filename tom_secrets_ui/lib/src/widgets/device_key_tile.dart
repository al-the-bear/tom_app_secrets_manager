// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// This device's key for its slot in the vaults with per-device keys
/// (protocol.md 6.6): its short id and a Copy button. Another device sets
/// it by hand when its record has none (the Pairing screen's "Set its
/// device key…"). Shown on the desktop's Status and the phone's Settings.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/service_connection.dart';

/// The tile of this device's key; empty until the service has one (its
/// first unlock makes it).
class TomSecretsDeviceKeyTile extends StatelessWidget {
  /// The tile.
  const TomSecretsDeviceKeyTile({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final key = c.deviceKey;
    if (key == null) return const SizedBox.shrink();
    return ListTile(
      key: const Key('tsm-device-key'),
      title: const Text('Device key'),
      subtitle: Text(
        '${c.deviceKeyId ?? ''}\nThis device\'s key for its slot in the '
        'vaults with per-device keys. When another device lists it with no '
        'device key yet, copy it here and paste it there ("Set its device '
        'key…" on the Pairing screen).',
      ),
      trailing: TextButton.icon(
        key: const Key('tsm-device-key-copy'),
        icon: const Icon(Icons.copy, size: 18),
        label: const Text('Copy'),
        onPressed: () async {
          final messenger = ScaffoldMessenger.maybeOf(context);
          await Clipboard.setData(ClipboardData(text: key));
          tomShowNotice(
            messenger,
            kind: 'copied',
            message: 'This device\'s key is on the clipboard.',
          );
        },
      ),
    );
  }
}
