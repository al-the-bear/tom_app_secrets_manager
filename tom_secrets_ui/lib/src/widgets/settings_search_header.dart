// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Above a Settings screen while it is searched (tsm_ux5): the settings
/// that match, each a click away (it scrolls to the setting and focuses
/// it), or that none does, with a way to search the user guide.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/settings_search.dart';

import 'setting_anchor.dart';
import 'style.dart' show TomSecretsSpacing;

/// The desktop app's user guide, searched when no setting matches.
const String tomSecretsDesktopUserGuide =
    'https://github.com/al-the-bear/tom_app_secrets_manager/blob/main/'
    'tom_secrets_app/doc/user_guide.md';

/// The mobile app's user guide, searched when no setting matches.
const String tomSecretsMobileUserGuide =
    'https://github.com/al-the-bear/tom_app_secrets_manager/blob/main/'
    'tom_secrets_mobile/doc/user_guide.md';

/// A search of the user guide at [guide] (a file of the app's public
/// repository) for [query]: GitHub's code search in that file.
Uri tomSecretsUserGuideSearch(String guide, String query) {
  final path = guide.split('/blob/main/').last;
  return Uri.https('github.com', '/search', {
    'q': 'repo:al-the-bear/tom_app_secrets_manager path:$path $query',
    'type': 'code',
  });
}

/// The matches of the search above the settings, or "No setting matches".
class TomSecretsSettingsSearchHeader extends StatelessWidget {
  /// The header; [guide] is the user guide searched when nothing matches,
  /// opened with [openUrl] (else its address is shown).
  const TomSecretsSettingsSearchHeader({
    super.key,
    required this.guide,
    this.openUrl,
  });

  /// The user guide's address.
  final String guide;

  /// Opens an address in the browser, or null.
  final Future<bool> Function(Uri url)? openUrl;

  @override
  Widget build(BuildContext context) {
    final search = TomSecretsSettingsScope.of(context);
    if (search == null || !search.active) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final matching = search.matching;
    if (matching.isEmpty) {
      final url = tomSecretsUserGuideSearch(guide, search.query.trim());
      final open = openUrl;
      return Card(
        key: const Key('tsm-settings-search-none'),
        child: Padding(
          padding: EdgeInsets.all(TomSecretsSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('No setting matches "${search.query.trim()}".'),
              SizedBox(height: TomSecretsSpacing.s),
              if (open != null)
                OutlinedButton.icon(
                  key: const Key('tsm-settings-search-guide'),
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('Search the user guide'),
                  onPressed: () => unawaited(open(url)),
                )
              else
                SelectableText(
                  'Search the user guide: $url',
                  key: const Key('tsm-settings-search-guide-url'),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      );
    }
    return Card(
      key: const Key('tsm-settings-search-results'),
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              matching.length == 1
                  ? '1 setting matches; Enter goes to it.'
                  : '${matching.length} settings match; Enter goes to the '
                        'first.',
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.s,
              children: [
                for (final e in matching)
                  ActionChip(
                    key: Key('tsm-settings-search-result-${e.id}'),
                    label: Text('${e.section} › ${e.title}'),
                    onPressed: () => search.select(e.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A search field of its own for a Settings screen without a top bar search
/// (the phone): typing searches, Enter goes to the first match, Esc or the
/// clear button shows everything again.
class TomSecretsSettingsSearchField extends StatefulWidget {
  /// The field over [search].
  const TomSecretsSettingsSearchField({super.key, required this.search});

  /// The search it drives.
  final TomSecretsSettingsSearch search;

  @override
  State<TomSecretsSettingsSearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<TomSecretsSettingsSearchField> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _clear() {
    _query.clear();
    widget.search.clear();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      TomSecretsSpacing.m,
      TomSecretsSpacing.s,
      TomSecretsSpacing.m,
      TomSecretsSpacing.xs,
    ),
    child: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _clear},
      child: ListenableBuilder(
        listenable: widget.search,
        builder: (context, _) => TextField(
          key: const Key('tsm-settings-search-field'),
          controller: _query,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: 'Search settings',
            isDense: true,
            suffixIcon: widget.search.active
                ? IconButton(
                    key: const Key('tsm-settings-search-clear'),
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _clear,
                  )
                : null,
          ),
          onChanged: (q) => widget.search.query = q,
          onSubmitted: (_) => widget.search.selectFirst(),
        ),
      ),
    ),
  );
}
