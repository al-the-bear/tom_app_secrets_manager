// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The banner of the public demo vault: wherever one is open, the app says
/// that anything stored there is public, and offers "Reset the demo vault"
/// (store publishing, D8); on a desktop whose primary is the demo vault,
/// also "Leave the demo vault": back to the First run in one step.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../ports/service_host.dart';
import '../state/demo_vault.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';

/// The open vaults of [session] that are demo vaults.
List<String> tomSecretsOpenDemoVaults(TomSecretsSession session) => [
  for (final v in session.vaults)
    if (tomSecretsIsDemoVault(v.location)) v.store,
];

/// Whether [session] holds a demo vault open.
bool tomSecretsShowsDemoVault(TomSecretsSession session) =>
    tomSecretsOpenDemoVaults(session).isNotEmpty;

/// Whether this machine may leave its demo vault here: the host moves a
/// setup aside ([TomSecretsHost.leaveDemo]), the primary is a demo vault,
/// and the service is this machine's (not a remote one).
bool tomSecretsMayLeaveDemo(BuildContext context) {
  if (context.read<TomSecretsHost>().leaveDemo == null) return false;
  final choice = context.read<TomSecretsServiceChoice?>();
  if (choice?.current.remoteId != null) return false;
  final session = context.watch<TomSecretsSession>();
  return tomSecretsIsDemoVault(session.vaults.firstOrNull?.location);
}

/// "Leave the demo vault": asks, stops the service (a service running on
/// its own too, which the question says), moves this machine's demo setup
/// aside ([TomSecretsHost.leaveDemo]) and attaches again, which finds the
/// machine not set up: the First run opens. The demo vault stays on GitHub.
Future<void> tomSecretsLeaveDemo(BuildContext context) async {
  final leave = context.read<TomSecretsHost>().leaveDemo;
  if (leave == null) return;
  final connection = context.read<TomSecretsServiceConnection>();
  final standalone =
      context.read<TomSecretsServiceChoice?>()?.current ==
      TomSecretsServiceKind.local;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Leave the demo vault?'),
      content: Text(
        'This machine goes back to the First run, where you set up your own '
        'vault. The demo vault stays on GitHub; this machine\'s demo setup '
        'is moved aside to a folder next to the app\'s data folder, and '
        'nothing is deleted.'
        '${standalone ? '\n\nThe service runs on its own on this machine '
                  '(tsm install or tsm start): it is stopped.' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-demo-leave-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Leave the demo vault'),
        ),
      ],
    ),
  );
  if (sure != true) return;
  try {
    await connection.stopService();
    final aside = await leave();
    await connection.connect();
    tomShowNotice(
      messenger,
      kind: 'demo-leave',
      message:
          'The demo setup was moved to $aside. Set up your own vault; '
          'delete that folder once you no longer need it.',
    );
  } on Object catch (e) {
    tomShowNotice(
      messenger,
      kind: 'demo-leave',
      message: 'The demo vault was not left: $e',
    );
    // Whatever happened, the app shows where the machine stands now.
    await connection.connect();
  }
}

/// "Demo vault: anything you store here is public." [hint] says how to
/// leave it on this device; "Reset the demo vault" puts its demo entries
/// back, after asking.
class TomSecretsDemoBanner extends StatefulWidget {
  /// The banner, with [hint] after the warning.
  const TomSecretsDemoBanner({super.key, this.hint});

  /// How to leave the demo here, or null.
  final String? hint;

  @override
  State<TomSecretsDemoBanner> createState() => _DemoBannerState();
}

class _DemoBannerState extends State<TomSecretsDemoBanner> {
  bool _resetting = false;

  Future<void> _reset() async {
    final session = context.read<TomSecretsSession>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset the demo vault?'),
        content: const Text(
          'Every entry goes back to the demo entries: what you added, '
          'changed or deleted is gone, on every device using this demo vault.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-demo-reset-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _resetting = true);
    try {
      for (final store in tomSecretsOpenDemoVaults(session)) {
        await session.resetDemoVault(store);
      }
      tomShowNotice(
        messenger,
        kind: 'demo-reset',
        message: 'The demo vault has its demo entries back.',
      );
    } on Object catch (e) {
      tomShowNotice(
        messenger,
        kind: 'demo-reset',
        message: 'The demo vault was not reset: $e',
      );
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hint = widget.hint;
    return MaterialBanner(
      key: const Key('tsm-demo-banner'),
      dividerColor: Colors.transparent,
      backgroundColor: scheme.errorContainer,
      leading: Icon(Icons.public_rounded, color: scheme.error),
      content: Text(
        hint == null
            ? tomSecretsDemoVaultWarning
            : '$tomSecretsDemoVaultWarning $hint',
        style: TextStyle(color: scheme.onErrorContainer),
      ),
      actions: [
        TextButton(
          key: const Key('tsm-demo-reset'),
          onPressed: _resetting ? null : _reset,
          child: const Text('Reset the demo vault'),
        ),
        if (tomSecretsMayLeaveDemo(context))
          TextButton(
            key: const Key('tsm-demo-leave'),
            onPressed: _resetting ? null : () => tomSecretsLeaveDemo(context),
            child: const Text('Leave the demo vault'),
          ),
      ],
    );
  }
}
