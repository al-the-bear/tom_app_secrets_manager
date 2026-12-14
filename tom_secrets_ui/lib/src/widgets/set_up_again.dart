// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Set this machine up again…" (tsm_ux16): from Settings › This machine,
/// and from the Unlock screen when the primary cannot be opened with the
/// keys this machine holds. The service is stopped, this machine's setup
/// moved aside to a folder next to the data folder (nothing is deleted),
/// its keychain items removed ([TomSecretsHost.setUpAgain]), and the app
/// attaches again: the machine is not set up, the First run opens, where
/// it is set up by pairing with another device or from the emergency
/// sheet.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../ports/service_host.dart' show TomSecretsServiceKind;
import '../state/relay_settings.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';

/// Whether this machine can be set up again here: the host moves a setup
/// aside ([TomSecretsHost.setUpAgain]) and the service is this machine's,
/// not a paired remote one.
bool tomSecretsMaySetUpAgain(BuildContext context) {
  if (context.read<TomSecretsHost>().setUpAgain == null) return false;
  return context.read<TomSecretsServiceChoice?>()?.current.remoteId == null;
}

/// What becomes of the old device record on the primary when the machine
/// is paired again (said in the question and the guide).
const String tomSecretsSetUpAgainRecordNote =
    'The primary vault keeps this machine\'s device record. Paired again '
    'under the same name, the machine gets a new record beside it; the '
    'Pairing screen shows the newer one.';

/// "Set this machine up again…": asks, then stops the service (a service
/// running on its own too), moves the setup aside and attaches again, so
/// the First run opens.
Future<void> tomSecretsSetUpAgain(BuildContext context) async {
  final host = context.read<TomSecretsHost>();
  final setUpAgain = host.setUpAgain;
  if (setUpAgain == null) return;
  final standalone =
      context.read<TomSecretsServiceChoice?>()?.current ==
      TomSecretsServiceKind.local;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Set this machine up again?'),
      content: SingleChildScrollView(
        child: Text(
          'This machine goes back to the First run, where you set it up by '
          'pairing with another of your devices or from your emergency '
          'sheet (the primary vault\'s master password, key file and '
          'repository key).\n\n'
          'Its setup (the data folder) is moved aside to a folder next to '
          'it, named with today\'s date; nothing is deleted. The keychain '
          'items of this setup are removed: the keys of the primary vault, '
          'its GitHub token, the device key and the device settings\' key. '
          'Your vaults on GitHub stay as they are.\n\n'
          '$tomSecretsSetUpAgainRecordNote'
          '${standalone ? '\n\nThe service runs on its own on this machine '
                    '(tsm install or tsm start): it is stopped.' : ''}',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-set-up-again-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Set it up again'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;
  final relays = [
    for (final r in TomSecretsRelaySettings(host.preferences).relays)
      r.toString(),
  ];
  await tomSecretsMoveSetupAside(
    context,
    kind: 'set-up-again',
    move: () => setUpAgain(relays),
    done: (aside) =>
        'This machine\'s setup was moved to $aside. Set it up again; '
        'delete that folder once you no longer need it.',
    failed: 'This machine was not set up again',
  );
}

/// Stops the service, runs [move] (which moves the setup aside and answers
/// where to) and attaches again; tells the user [done] or [failed] with
/// the reason, under the notice [kind]. Shared by "Leave the demo vault"
/// and "Set this machine up again".
Future<void> tomSecretsMoveSetupAside(
  BuildContext context, {
  required String kind,
  required Future<String> Function() move,
  required String Function(String aside) done,
  required String failed,
}) async {
  final connection = context.read<TomSecretsServiceConnection>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await connection.stopService();
    final aside = await move();
    await connection.connect();
    tomShowNotice(messenger, kind: kind, message: done(aside));
  } on Object catch (e) {
    tomShowNotice(messenger, kind: kind, message: '$failed: $e');
    // Whatever happened, the app shows where the machine stands now.
    await connection.connect();
  }
}
