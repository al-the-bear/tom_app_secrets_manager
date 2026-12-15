// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The language picker (tsm_i18n12): the First run's first page and
/// Settings › This app, on the desktop and the phone. It shows
/// [TomSecretsLanguage.current] and switches it at once; nothing is shown
/// where no language is installed (a screen tested alone).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../language.dart';

/// The languages offered, each by its own name, with the line that the OS
/// integrations follow the system's language when [withNote].
class TomSecretsLanguagePicker extends TomStatefulWidget {
  /// A picker over [TomSecretsLanguage.current].
  TomSecretsLanguagePicker({super.key, this.withNote = true});

  /// Whether the line about the system's language is shown under it.
  final bool withNote;

  @override
  State<TomSecretsLanguagePicker> createState() => _LanguagePickerState();
}

class _LanguagePickerState extends TomState<TomSecretsLanguagePicker> {
  TomSecretsLanguage? _language;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _language = TomSecretsLanguage.current?..addListener(_changed);
  }

  @override
  void dispose() {
    _language?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _choose(String code) async {
    setState(() => _busy = true);
    try {
      await _language!.choose(code);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final language = _language;
    if (language == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Icon(Icons.translate_rounded, size: 20),
            const SizedBox(width: 8),
            TomText(tomId: 'language.languageText'),
            const SizedBox(width: 8),
            TomDropdownButton<String>(
              itemHeight: kMinInteractiveDimension,
              tomId: 'language.languageSelect',
              key: const Key('tsm-language'),
              value: language.code,
              isDense: true,
              items: [
                for (final code in tomSecretsLanguages)
                  TomDropdownMenuItem(
                    tomId: 'language.languageOption',
                    key: Key('tsm-language-$code'),
                    value: code,
                    child: TomText(
                      tomId: 'language.languageOption',
                      params: {'language': tomSecretsLanguageNames[code]!},
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (code) {
                      if (code != null) unawaited(_choose(code));
                    },
            ),
          ],
        ),
        if (widget.withNote)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TomText(
              tomId: 'language.outsideAppText',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
