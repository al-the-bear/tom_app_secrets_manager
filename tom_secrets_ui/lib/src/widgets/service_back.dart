// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The way back from a start-up gate to the service choice (tsm_ux4): on
/// the connection, claim and unlock screens, "Use the app's own service"
/// (with "stop remembering" when the remembered choice led there) and "Use
/// another service…". Nothing where the app has no choice of service (the
/// phone).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/service_choice.dart';
import 'style.dart' show TomSecretsSpacing;

/// "Use the app's own service" and "Use another service…" under a start-up
/// gate.
class TomSecretsServiceBackActions extends StatefulWidget {
  /// The actions.
  const TomSecretsServiceBackActions({super.key});

  @override
  State<TomSecretsServiceBackActions> createState() =>
      _ServiceBackActionsState();
}

class _ServiceBackActionsState extends State<TomSecretsServiceBackActions> {
  // Stop remembering the choice that led here (offered, on by default).
  bool _forget = true;
  bool _busy = false;

  Future<void> _run(Future<void> Function() step) async {
    setState(() => _busy = true);
    try {
      await step();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final choice = context.watch<TomSecretsServiceChoice?>();
    if (choice == null) return const SizedBox.shrink();
    final own = choice.ownKind;
    final offerOwn = own != null && choice.current != own;
    final remembered = choice.usingRemembered;
    return Column(
      key: const Key('tsm-gate-back'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: TomSecretsSpacing.m),
        const Divider(),
        if (offerOwn) ...[
          OutlinedButton(
            key: const Key('tsm-gate-use-own'),
            onPressed: _busy
                ? null
                : () => unawaited(
                    _run(
                      () => choice.useOwn(
                        forgetRemembered: remembered && _forget,
                      ),
                    ),
                  ),
            child: const Text('Use the app\'s own service'),
          ),
          if (remembered)
            CheckboxListTile(
              key: const Key('tsm-gate-forget-remembered'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _forget,
              onChanged: (v) => setState(() => _forget = v ?? true),
              title: Text(
                'Stop starting with ${choice.nameOf(choice.current)} '
                '(it was remembered)',
              ),
            ),
        ],
        TextButton(
          key: const Key('tsm-gate-other-service'),
          onPressed: _busy ? null : () => unawaited(_run(choice.back)),
          child: const Text('Use another service…'),
        ),
      ],
    );
  }
}
