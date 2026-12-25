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

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../ports/service_host.dart' show TomSecretsServiceKind;
import '../state/relay_settings.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';
import 'actions.dart';

/// Whether this machine can be set up again here: the host moves a setup
/// aside ([TomSecretsHost.setUpAgain]) and the service is this machine's,
/// not a paired remote one.
bool tomSecretsMaySetUpAgain(BuildContext context) {
  if (context.read<TomSecretsHost>().setUpAgain == null) return false;
  return context.read<TomSecretsServiceChoice?>()?.current.remoteId == null;
}

/// "Set this machine up again…": asks, then stops the service (a service
/// running on its own too), moves the setup aside and attaches again, so
/// the First run opens.
Future<void> tomSecretsSetUpAgain(BuildContext context) async {
  final host = context.read<TomSecretsHost>();
  final setUpAgain = host.setUpAgain;
  if (setUpAgain == null) return;
  // The notices in the words of the screen it was asked from.
  final texts = tomSecretsInScopeOf(context, TomTexts.new);
  final standalone =
      context.read<TomSecretsServiceChoice?>()?.current ==
      TomSecretsServiceKind.local;
  final sure = await TomDialogs.showDialog<bool>(
    context: context,
    builder: (context) {
      final actions = TomSecretsActions();
      return TomAlertDialog(
        tomId: 'setUpAgain.confirmDialog',
        content: SingleChildScrollView(
          child: TomText(
            tomId: 'setUpAgain.explanationText',
            params: {'standalone': standalone},
          ),
        ),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: actions.trigger(
              'common.cancelButton',
              () => Navigator.pop(context, false),
            ),
          ),
          TomFilledButton(
            tomId: 'setUpAgain.confirmButton',
            key: const Key('tsm-set-up-again-confirm'),
            onPressed: actions.trigger(
              'setUpAgain.confirmButton',
              () => Navigator.pop(context, true),
            ),
          ),
        ],
      );
    },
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
        texts.text('setUpAgain.movedMessage.text', params: {'aside': aside}),
    failed: (error) =>
        texts.text('setUpAgain.notMovedMessage.text', params: {'error': error}),
  );
}

/// Stops the service, runs [move] (which moves the setup aside and answers
/// where to) and attaches again; tells the user [done] (the folder it was
/// moved to) or [failed] (the error), resolved by the caller, under the
/// notice [kind]. Shared by "Leave the demo vault" and "Set this machine up
/// again".
Future<void> tomSecretsMoveSetupAside(
  BuildContext context, {
  required String kind,
  required Future<String> Function() move,
  required String Function(String aside) done,
  required String Function(Object error) failed,
}) async {
  final connection = context.read<TomSecretsServiceConnection>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await connection.stopService();
    final aside = await move();
    await connection.connect();
    tomShowNotice(messenger, kind: kind, message: done(aside));
  } on Object catch (e) {
    tomShowNotice(messenger, kind: kind, message: failed(e));
    // Whatever happened, the app shows where the machine stands now.
    await connection.connect();
  }
}
