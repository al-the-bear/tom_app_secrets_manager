// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Above a Settings screen while it is searched (tsm_ux5): the settings
/// that match, each a click away (it scrolls to the setting and focuses
/// it), or that none does, with a way to search the user guide.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../state/settings_search.dart';

import 'actions.dart';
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
class TomSecretsSettingsSearchHeader extends TomStatelessWidget {
  /// The header; [guide] is the user guide searched when nothing matches,
  /// opened with [openUrl] (else its address is shown).
  TomSecretsSettingsSearchHeader({
    super.key,
    required this.guide,
    this.openUrl,
  });

  /// The user guide's address.
  final String guide;

  /// Opens an address in the browser, or null.
  final Future<bool> Function(Uri url)? openUrl;

  @override
  Widget buildContent(BuildContext context) {
    final search = TomSecretsSettingsScope.of(context);
    if (search == null || !search.active) return const SizedBox.shrink();
    final actions = TomSecretsActions();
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
              TomText(
                tomId: 'settingsSearch.header.noMatchText',
                params: {'query': search.query.trim()},
              ),
              SizedBox(height: TomSecretsSpacing.s),
              if (open != null)
                TomOutlinedButton(
                  tomId: 'settingsSearch.header.guideButton',
                  key: const Key('tsm-settings-search-guide'),
                  icon: const Icon(Icons.menu_book_outlined),
                  onPressed: actions.trigger(
                    'settingsSearch.header.guideButton',
                    () => unawaited(open(url)),
                  ),
                )
              else
                TomSelectableText(
                  tomId: 'settingsSearch.header.guideUrlText',
                  key: const Key('tsm-settings-search-guide-url'),
                  params: {'url': '$url'},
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
              TomTexts().count(
                'settingsSearch.header.matchesMessage',
                matching.length,
              ),
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.s,
              children: [
                for (final e in matching)
                  TomActionChip(
                    tomId: 'settingsSearch.header.resultChip',
                    key: Key('tsm-settings-search-result-${e.id}'),
                    params: {'section': e.sectionTitle, 'title': e.title},
                    // Every result shares the element: each trigger sets
                    // its own body right before it runs.
                    onPressed: actions.trigger(
                      'settingsSearch.header.resultChip',
                      () => search.select(e.id),
                    ),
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
class TomSecretsSettingsSearchField extends TomStatefulWidget {
  /// The field over [search].
  TomSecretsSettingsSearchField({super.key, required this.search});

  /// The search it drives.
  final TomSecretsSettingsSearch search;

  @override
  State<TomSecretsSettingsSearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends TomState<TomSecretsSettingsSearchField> {
  late final _actions = TomSecretsActions(widget.constructionScope);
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
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final clear = _actions.trigger(
      'settingsSearch.field.clearIconButton',
      _clear,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        TomSecretsSpacing.m,
        TomSecretsSpacing.s,
        TomSecretsSpacing.m,
        TomSecretsSpacing.xs,
      ),
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): clear},
        child: ListenableBuilder(
          listenable: widget.search,
          builder: scope.wrap2(
            (context, _) => TomTextField(
              tomId: 'settingsSearch.field.settingsSearchField',
              key: const Key('tsm-settings-search-field'),
              controller: _query,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                suffixIcon: widget.search.active
                    ? TomIconButton(
                        tomId: 'settingsSearch.field.clearIconButton',
                        key: const Key('tsm-settings-search-clear'),
                        icon: const Icon(Icons.close_rounded),
                        onPressed: clear,
                      )
                    : null,
              ),
              onChanged: (q) => widget.search.query = q,
              onSubmitted: (_) => widget.search.selectFirst(),
            ),
          ),
        ),
      ),
    );
  }
}
