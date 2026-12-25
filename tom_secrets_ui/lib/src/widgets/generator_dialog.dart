// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The password generator of the entry editor (part-app, Screens › Entry
/// editor): length, character classes, ambiguous characters, the strength,
/// a preview and "Use".
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/text_ref.dart' show tomSecretsId;
import 'actions.dart';
import 'style.dart';
import 'selectable.dart' show TomSecretsNoSelect;

/// Shows the generator; answers the password chosen, or null. The dialog
/// takes the scope of the nearest Tom widget above [context].
Future<String?> tomSecretsShowGenerator(
  BuildContext context, {
  TomSecretsPasswordGenerator? generator,
}) => TomDialogs.showDialog<String>(
  context: context,
  builder: (_) => TomSecretsGeneratorDialog(generator: generator),
);

/// The generator dialog.
class TomSecretsGeneratorDialog extends TomStatefulWidget {
  /// The dialog over [generator] (default a secure one).
  TomSecretsGeneratorDialog({super.key, this.generator});

  /// The generator.
  final TomSecretsPasswordGenerator? generator;

  @override
  State<TomSecretsGeneratorDialog> createState() =>
      _TomSecretsGeneratorDialogState();
}

class _TomSecretsGeneratorDialogState
    extends TomState<TomSecretsGeneratorDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsPasswordGenerator _generator =
      widget.generator ?? TomSecretsPasswordGenerator();
  TomSecretsPasswordPolicy _policy = TomSecretsPasswordPolicy();
  late String _password = _generator.generate(_policy);

  void _apply(TomSecretsPasswordPolicy Function() change) {
    try {
      final policy = change();
      setState(() {
        _policy = policy;
        _password = _generator.generate(policy);
      });
    } on ArgumentError {
      // The last class cannot be switched off, nor the length shortened
      // below the classes: the control stays as it is.
    }
  }

  Widget _strength() {
    final bits = _policy.entropyBits;
    final params = {'bits': bits.round()};
    const key = Key('tsm-strength');
    return bits >= 128
        ? TomText(tomId: 'generator.veryStrongText', key: key, params: params)
        : bits >= 80
        ? TomText(tomId: 'generator.strongText', key: key, params: params)
        : bits >= 60
        ? TomText(tomId: 'generator.fairText', key: key, params: params)
        : TomText(tomId: 'generator.weakText', key: key, params: params);
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'generator.generateDialog',
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                // Selectable on its own, never with the dialog (tsm_ux15).
                child: TomSecretsNoSelect(
                  child: SelectableText(
                    _password,
                    key: const Key('tsm-generated'),
                    style: TextStyle(
                      fontFamily: tomSecretsMonospace().fontFamily,
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
              TomIconButton(
                tomId: 'generator.regenerateIconButton',
                key: const Key('tsm-regenerate'),
                icon: const Icon(Icons.refresh),
                onPressed: _actions.trigger(
                  'generator.regenerateIconButton',
                  () => _apply(() => _policy),
                ),
              ),
            ],
          ),
          _strength(),
          SizedBox(height: TomSecretsSpacing.m),
          Row(
            children: [
              TomText(
                tomId: 'generator.lengthText',
                params: {'length': _policy.length},
              ),
              Expanded(
                child: TomSlider(
                  tomId: 'generator.lengthSlider',
                  key: const Key('tsm-length'),
                  value: _policy.length.toDouble(),
                  min: 8,
                  max: 64,
                  divisions: 56,
                  onChanged: (v) =>
                      _apply(() => _policy.copyWith(length: v.round())),
                ),
              ),
            ],
          ),
          for (final cls in TomSecretsCharacterClass.values)
            TomCheckboxListTile(
              tomId: switch (cls) {
                TomSecretsCharacterClass.lower => tomSecretsId(
                  'generator.lowerCheckbox',
                ),
                TomSecretsCharacterClass.upper => tomSecretsId(
                  'generator.upperCheckbox',
                ),
                TomSecretsCharacterClass.digits => tomSecretsId(
                  'generator.digitsCheckbox',
                ),
                TomSecretsCharacterClass.symbols => tomSecretsId(
                  'generator.symbolsCheckbox',
                ),
              },
              key: Key('tsm-class-${cls.name}'),
              dense: true,
              value: _policy.classes.contains(cls),
              onChanged: (on) => _apply(
                () => _policy.copyWith(
                  classes: on == true
                      ? {..._policy.classes, cls}
                      : (_policy.classes.toSet()..remove(cls)),
                ),
              ),
            ),
          TomCheckboxListTile(
            tomId: 'generator.ambiguousCheckbox',
            key: const Key('tsm-ambiguous'),
            dense: true,
            value: _policy.excludeAmbiguous,
            onChanged: (on) =>
                _apply(() => _policy.copyWith(excludeAmbiguous: on == true)),
          ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.of(context).pop(),
        ),
      ),
      TomFilledButton(
        tomId: 'generator.useButton',
        key: const Key('tsm-use-generated'),
        onPressed: _actions.trigger(
          'generator.useButton',
          () => Navigator.of(context).pop(_password),
        ),
      ),
    ],
  );
}
