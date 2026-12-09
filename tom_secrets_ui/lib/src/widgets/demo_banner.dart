// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The banner of the public demo vault: wherever one is open, the app says
/// that anything stored there is public, and offers "Reset the demo vault"
/// (store publishing, D8).
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/demo_vault.dart';
import '../state/session_state.dart';

/// The open vaults of [session] that are demo vaults.
List<String> tomSecretsOpenDemoVaults(TomSecretsSession session) => [
  for (final v in session.vaults)
    if (tomSecretsIsDemoVault(v.location)) v.store,
];

/// Whether [session] holds a demo vault open.
bool tomSecretsShowsDemoVault(TomSecretsSession session) =>
    tomSecretsOpenDemoVaults(session).isNotEmpty;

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
      ],
    );
  }
}
