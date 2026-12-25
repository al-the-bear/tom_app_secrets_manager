// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The checks a development vault relaxes for its secrets (protocol.md
/// 7.1, 7.3): their names, the switches in the New vault dialog and the
/// vault's "Development checks…", and the line the approval prompt shows.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/text_ref.dart' show tomSecretsId;
import 'actions.dart';

/// The `Checkbox` element of relaxing [r] (its label says what it means).
String tomSecretsRelaxationCheckboxId(TomSecretsDevelopmentRelaxation r) =>
    switch (r) {
      TomSecretsDevelopmentRelaxation.injectionVariables => tomSecretsId(
        'developmentChecks.injectionVariablesCheckbox',
      ),
      TomSecretsDevelopmentRelaxation.folderPin => tomSecretsId(
        'developmentChecks.folderPinCheckbox',
      ),
      TomSecretsDevelopmentRelaxation.pins => tomSecretsId(
        'developmentChecks.pinsCheckbox',
      ),
      TomSecretsDevelopmentRelaxation.tsmRunCommand => tomSecretsId(
        'developmentChecks.tsmRunCommandCheckbox',
      ),
      TomSecretsDevelopmentRelaxation.prompts => tomSecretsId(
        'developmentChecks.promptsCheckbox',
      ),
      TomSecretsDevelopmentRelaxation.folderDecision => tomSecretsId(
        'developmentChecks.folderDecisionCheckbox',
      ),
    };

/// The `Text` element of [r] in the prompt's line, short.
String tomSecretsRelaxationShortId(TomSecretsDevelopmentRelaxation r) =>
    switch (r) {
      TomSecretsDevelopmentRelaxation.injectionVariables => tomSecretsId(
        'developmentChecks.injectionVariablesText',
      ),
      TomSecretsDevelopmentRelaxation.folderPin => tomSecretsId(
        'developmentChecks.folderPinText',
      ),
      TomSecretsDevelopmentRelaxation.pins => tomSecretsId(
        'developmentChecks.pinsText',
      ),
      TomSecretsDevelopmentRelaxation.tsmRunCommand => tomSecretsId(
        'developmentChecks.tsmRunCommandText',
      ),
      TomSecretsDevelopmentRelaxation.prompts => tomSecretsId(
        'developmentChecks.promptsText',
      ),
      TomSecretsDevelopmentRelaxation.folderDecision => tomSecretsId(
        'developmentChecks.folderDecisionText',
      ),
    };

/// The prompt's line for a request of development secrets relaxing
/// [relaxations]: "Development secrets, checked less strictly: injection
/// variables allowed, ...", read under the current scope (a widget's
/// `buildContent`).
String tomSecretsDevelopmentLine(
  Set<TomSecretsDevelopmentRelaxation> relaxations,
) {
  final texts = TomTexts();
  return texts.text(
    'developmentChecks.lineMessage.text',
    params: {
      'relaxations': [
        for (final r in TomSecretsDevelopmentRelaxation.values)
          if (relaxations.contains(r)) _shortLabel(texts, r),
      ],
    },
  );
}

/// The switches of a development vault's relaxations, one per check.
class TomSecretsDevelopmentChecks extends TomStatelessWidget {
  /// The switches of [value]; [onChanged] gets the new set (null: shown
  /// read-only).
  TomSecretsDevelopmentChecks({super.key, required this.value, this.onChanged});

  /// The relaxations switched on.
  final Set<TomSecretsDevelopmentRelaxation> value;

  /// Takes a changed set, or null.
  final ValueChanged<Set<TomSecretsDevelopmentRelaxation>>? onChanged;

  @override
  Widget buildContent(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final r in TomSecretsDevelopmentRelaxation.values)
        TomCheckboxListTile(
          tomId: tomSecretsRelaxationCheckboxId(r),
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
        ),
      TomText(
        tomId: 'developmentChecks.strictText',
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
}) => TomDialogs.showDialog<Set<TomSecretsDevelopmentRelaxation>>(
  context: context,
  builder: (context) {
    var chosen = {...initial};
    final actions = TomSecretsActions();
    // The StatefulBuilder builds later, outside the dialog's scope.
    final scope = ScopeCapture();
    return StatefulBuilder(
      builder: scope.wrap2(
        (context, setState) => TomAlertDialog(
          tomId: 'developmentChecks.checksDialog',
          params: {'store': store},
          key: const Key('tsm-dev-checks-dialog'),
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
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(context),
              ),
            ),
            TomFilledButton(
              tomId: 'developmentChecks.saveButton',
              key: const Key('tsm-dev-checks-save'),
              onPressed: actions.trigger(
                'developmentChecks.saveButton',
                () => Navigator.pop(context, chosen),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

/// The short label of [relaxation] (its element answered by
/// [tomSecretsRelaxationShortId]).
String _shortLabel(TomTexts texts, TomSecretsDevelopmentRelaxation relaxation) {
  final label = '${tomSecretsRelaxationShortId(relaxation)}.label';
  return texts.text(label);
}
