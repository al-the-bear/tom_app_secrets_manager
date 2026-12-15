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
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/service_connection.dart';
import 'actions.dart';

/// The tile of this device's key; empty until the service has one (its
/// first unlock makes it). Its texts are the section `deviceKeyTile` under
/// the scope it is constructed in.
class TomSecretsDeviceKeyTile extends TomStatelessWidget {
  /// The tile.
  TomSecretsDeviceKeyTile({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final key = c.deviceKey;
    if (key == null) return const SizedBox.shrink();
    final actions = TomSecretsActions();
    final texts = TomTexts();
    return TomListTile(
      tomId: 'deviceKeyTile.deviceKeyTile',
      params: {'id': c.deviceKeyId},
      key: const Key('tsm-device-key'),
      trailing: TomTextButton(
        tomId: 'deviceKeyTile.copyButton',
        key: const Key('tsm-device-key-copy'),
        icon: const Icon(Icons.copy, size: 18),
        onPressed: actions.trigger('deviceKeyTile.copyButton', () async {
          final messenger = ScaffoldMessenger.maybeOf(context);
          await Clipboard.setData(ClipboardData(text: key));
          tomShowNotice(
            messenger,
            kind: 'copied',
            message: texts.text('deviceKeyTile.copiedMessage.text'),
          );
        }),
      ),
    );
  }
}
