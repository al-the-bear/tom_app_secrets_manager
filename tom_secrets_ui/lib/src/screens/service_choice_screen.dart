// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The start-up choice of the service the app uses (part-app, "Which
/// service"): the app's own service first, then the services used before,
/// last used first, then another running service; "Remember my choice".
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ports/service_host.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';
import 'gate_screens.dart';

/// The choice of the service.
class TomSecretsServiceChoiceScreen extends StatefulWidget {
  /// The screen.
  const TomSecretsServiceChoiceScreen({super.key});

  @override
  State<TomSecretsServiceChoiceScreen> createState() =>
      _TomSecretsServiceChoiceScreenState();
}

class _TomSecretsServiceChoiceScreenState
    extends State<TomSecretsServiceChoiceScreen> {
  late final TomSecretsServiceChoice _choice = context
      .read<TomSecretsServiceChoice>();
  late TomSecretsServiceKind _kind = _choice.preselected;
  // Remembered unless the user asks at every start; a first choice is
  // remembered by default, so the dialog does not come at every start.
  late bool _remember = _choice.remembered != null || _choice.history.isEmpty;

  static String _date(DateTime d) {
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }

  @override
  Widget build(BuildContext context) {
    final choice = context.watch<TomSecretsServiceChoice>();
    final attached =
        context.watch<TomSecretsServiceConnection>().phase ==
        TomSecretsConnectionPhase.attached;
    final theme = Theme.of(context);
    final used = {
      for (final s in choice.history)
        if (s.kind != TomSecretsServiceKind.inApp) s.kind: s,
    };
    return TomSecretsGateCard(
      title: 'Which secrets service?',
      icon: Icons.dns_outlined,
      children: [
        if (choice.reason case final reason?) ...[
          Text(
            'The service chosen before did not answer: $reason',
            key: const Key('tsm-service-choice-reason'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          const SizedBox(height: 12),
        ],
        RadioGroup<TomSecretsServiceKind>(
          groupValue: _kind,
          onChanged: (k) => setState(() => _kind = k ?? _kind),
          child: Column(
            children: [
              if (choice.kinds.contains(TomSecretsServiceKind.inApp))
                const RadioListTile<TomSecretsServiceKind>(
                  key: Key('tsm-service-choice-in-app'),
                  value: TomSecretsServiceKind.inApp,
                  title: Text('Run the service in this app'),
                  subtitle: Text(
                    'Connect directly. It ends with the app; programs on '
                    'this machine (tsm get, ssh, git, the browser) need a '
                    'service of its own (Settings › This machine).',
                  ),
                ),
              for (final s in used.values)
                RadioListTile<TomSecretsServiceKind>(
                  key: Key('tsm-service-choice-used-${s.kind.name}'),
                  value: s.kind,
                  title: const Text('This machine\'s running service'),
                  subtitle: Text(
                    [?s.words, 'last used ${_date(s.lastUsed)}'].join(' · '),
                  ),
                ),
              if (choice.kinds.contains(TomSecretsServiceKind.local) &&
                  !used.containsKey(TomSecretsServiceKind.local))
                const RadioListTile<TomSecretsServiceKind>(
                  key: Key('tsm-service-choice-another'),
                  value: TomSecretsServiceKind.local,
                  title: Text('Connect to another running service…'),
                  subtitle: Text(
                    'A service running on this machine on its own (tsm '
                    'install, tsm start), which programs reach too. You '
                    'compare its words before the app sends it anything.',
                  ),
                ),
            ],
          ),
        ),
        CheckboxListTile(
          key: const Key('tsm-service-choice-remember'),
          value: _remember,
          onChanged: (v) => setState(() => _remember = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Remember my choice'),
          subtitle: const Text(
            'Change it in Settings › This machine, or hold Shift (Alt on '
            'Windows) while the app starts.',
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('tsm-service-choice-continue'),
          onPressed: () => unawaited(choice.choose(_kind, remember: _remember)),
          child: const Text('Continue'),
        ),
        if (attached) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('tsm-service-choice-cancel'),
            onPressed: choice.cancel,
            child: const Text('Keep the service in use'),
          ),
        ],
      ],
    );
  }
}
