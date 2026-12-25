// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Where the settings search meets the screen (tsm_ux5): a
/// [TomSecretsSetting] around each setting hides it while a search does not
/// match it, highlights it while one does, and scrolls to and focuses it
/// when it is chosen; a [TomSecretsSettingsSectionGate] hides a section
/// none of whose settings match. Without a [TomSecretsSettingsScope] above
/// them they show their child as it is.
library;

import 'package:material_ui/material_ui.dart';

import '../state/settings_search.dart';

/// The search the settings below it follow.
class TomSecretsSettingsScope
    extends InheritedNotifier<TomSecretsSettingsSearch> {
  /// [search] for the settings in [child].
  const TomSecretsSettingsScope({
    super.key,
    required TomSecretsSettingsSearch search,
    required super.child,
  }) : super(notifier: search);

  /// The search above [context], or null.
  static TomSecretsSettingsSearch? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TomSecretsSettingsScope>()
      ?.notifier;
}

/// One setting, [id] its entry in the screen's index.
class TomSecretsSetting extends StatefulWidget {
  /// The setting [id] around [child].
  const TomSecretsSetting({super.key, required this.id, required this.child});

  /// Its entry's id.
  final String id;

  /// The setting's widgets.
  final Widget child;

  @override
  State<TomSecretsSetting> createState() => _SettingState();
}

class _SettingState extends State<TomSecretsSetting> {
  final FocusNode _focus = FocusNode(
    debugLabel: 'setting',
    skipTraversal: true,
  );
  int _handled = 0;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _follow(TomSecretsSettingsSearch search) {
    if (search.selected != widget.id || search.selections == _handled) return;
    _handled = search.selections;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await Scrollable.ensureVisible(
        context,
        alignment: 0.2,
        duration: const Duration(milliseconds: 200),
      );
      if (!mounted) return;
      // The setting's first control takes the focus, else the setting.
      final first = _focus.traversalDescendants
          .where((n) => n.canRequestFocus)
          .firstOrNull;
      (first ?? _focus).requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final search = TomSecretsSettingsScope.of(context);
    if (search == null) return widget.child;
    assert(
      search.index.any((e) => e.id == widget.id),
      'the setting ${widget.id} has no entry in the settings index',
    );
    final shown = search.shows(widget.id);
    if (shown) _follow(search);
    final highlighted = search.active && shown;
    final scheme = Theme.of(context).colorScheme;
    // The same widgets with or without a search, so a search never resets
    // a setting's state; hidden, it is kept offstage.
    return Visibility(
      key: Key('tsm-setting-${widget.id}'),
      visible: shown,
      maintainState: true,
      // A Material, not a coloured box: a list row inside it paints its ink
      // on it.
      child: Material(
        color: highlighted
            ? scheme.primaryContainer.withValues(alpha: 0.45)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: EdgeInsets.all(highlighted ? 4 : 0),
          child: Focus(focusNode: _focus, child: widget.child),
        ),
      ),
    );
  }
}

/// A section of a Settings screen, hidden while a search matches none of
/// its settings.
class TomSecretsSettingsSectionGate extends StatelessWidget {
  /// The section keyed [section] (the key the index's entries carry, never
  /// shown) around [child].
  const TomSecretsSettingsSectionGate({
    super.key,
    required this.section,
    required this.child,
  });

  /// The section's key in the index.
  final String section;

  /// The section.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final search = TomSecretsSettingsScope.of(context);
    return Visibility(
      visible: search == null || search.showsSection(section),
      maintainState: true,
      child: child,
    );
  }
}
