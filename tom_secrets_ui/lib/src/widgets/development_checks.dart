// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The checks a development vault relaxes for its secrets (protocol.md
/// 7.1, 7.3): their names, the switches in the New vault dialog and the
/// vault's "Development checks…", and the line the approval prompt shows.
library;

import 'package:flutter/material.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

/// What relaxing [r] means, as the switches say it.
String tomSecretsRelaxationLabel(TomSecretsDevelopmentRelaxation r) =>
    switch (r) {
      TomSecretsDevelopmentRelaxation.injectionVariables =>
        'Serve programs started with injection variables (LD_PRELOAD, '
            'PYTHONPATH, NODE_OPTIONS, ...)',
      TomSecretsDevelopmentRelaxation.folderPin =>
        'Pin the program file only, not the other files of its folder',
      TomSecretsDevelopmentRelaxation.pins =>
        'Do not pin lasting answers unless you pin them',
      TomSecretsDevelopmentRelaxation.tsmRunCommand =>
        'Do not pin the command tsm run starts',
      TomSecretsDevelopmentRelaxation.prompts =>
        'Let prompts wait 10 minutes, without rate limits',
      TomSecretsDevelopmentRelaxation.folderDecision =>
        'Preselect "Always for this folder" in the prompt',
    };

/// [r] in the prompt's line, short.
String tomSecretsRelaxationShort(TomSecretsDevelopmentRelaxation r) =>
    switch (r) {
      TomSecretsDevelopmentRelaxation.injectionVariables =>
        'injection variables allowed',
      TomSecretsDevelopmentRelaxation.folderPin => 'its folder not pinned',
      TomSecretsDevelopmentRelaxation.pins => 'not pinned by default',
      TomSecretsDevelopmentRelaxation.tsmRunCommand =>
        'the tsm run command not pinned',
      TomSecretsDevelopmentRelaxation.prompts => 'no prompt limits',
      TomSecretsDevelopmentRelaxation.folderDecision =>
        'the folder preselected',
    };

/// The prompt's line for a request of development secrets relaxing
/// [relaxations]: "Development secrets: injection variables allowed, ...".
String tomSecretsDevelopmentLine(
  Set<TomSecretsDevelopmentRelaxation> relaxations,
) =>
    'Development secrets, checked less strictly: '
    '${[for (final r in TomSecretsDevelopmentRelaxation.values)
      if (relaxations.contains(r)) tomSecretsRelaxationShort(r)].join(', ')}.';

/// The switches of a development vault's relaxations, one per check.
class TomSecretsDevelopmentChecks extends StatelessWidget {
  /// The switches of [value]; [onChanged] gets the new set (null: shown
  /// read-only).
  const TomSecretsDevelopmentChecks({
    super.key,
    required this.value,
    this.onChanged,
  });

  /// The relaxations switched on.
  final Set<TomSecretsDevelopmentRelaxation> value;

  /// Takes a changed set, or null.
  final ValueChanged<Set<TomSecretsDevelopmentRelaxation>>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final r in TomSecretsDevelopmentRelaxation.values)
        CheckboxListTile(
          key: Key('tsm-dev-check-${r.id}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: value.contains(r),
          onChanged: onChanged == null
              ? null
              : (on) => onChanged!(
                  on == true ? ({...value, r}) : ({...value}..remove(r)),
                ),
          title: Text(tomSecretsRelaxationLabel(r)),
        ),
      Text(
        'Only a request whose every secret is in a development vault '
        'relaxing a check is decided with it relaxed; one that also names '
        'another secret is decided strictly. A server serves a development '
        'vault only when its served vaults name it.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

/// The dialog of a development vault's checks, starting at [initial];
/// answers the set chosen, or null when cancelled.
Future<Set<TomSecretsDevelopmentRelaxation>?>
tomSecretsShowDevelopmentChecksDialog(
  BuildContext context, {
  required String store,
  required Set<TomSecretsDevelopmentRelaxation> initial,
}) => showDialog<Set<TomSecretsDevelopmentRelaxation>>(
  context: context,
  builder: (context) {
    var chosen = {...initial};
    return StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        key: const Key('tsm-dev-checks-dialog'),
        title: Text('Development checks of $store'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: TomSecretsDevelopmentChecks(
              value: chosen,
              onChanged: (v) => setState(() => chosen = v),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-dev-checks-save'),
            onPressed: () => Navigator.pop(context, chosen),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  },
);
