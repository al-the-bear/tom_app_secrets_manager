// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The settings search (tsm_ux5): every setting of a Settings screen has an
/// entry in that screen's index — its id, title, section and keywords — so
/// a search finds it by its name or a keyword without reading the screen.
/// The search holds the query, the settings it matches and the one chosen
/// to scroll to.
library;

import 'package:flutter/foundation.dart';

/// One setting of a Settings screen as the search works on it: the [id]
/// its anchor carries, its [title] as the screen names it, the key of the
/// [section] it is in (what a section gate names it by), the section's
/// shown name [sectionTitle], and [keywords] a user may search for instead.
@immutable
final class TomSecretsSettingEntry {
  /// An entry whose section is shown as its key [section].
  const TomSecretsSettingEntry(
    this.id,
    this.title,
    this.section, [
    this.keywords = const [],
  ]) : _sectionTitle = null;

  /// An entry of [section] whose shown name is [sectionTitle].
  const TomSecretsSettingEntry.titled(
    this.id,
    this.title,
    this.section, {
    required String sectionTitle,
    this.keywords = const [],
  }) : _sectionTitle = sectionTitle;

  /// The anchor's id, unique in its index.
  final String id;

  /// The setting's name.
  final String title;

  /// The key of the section that holds it.
  final String section;

  final String? _sectionTitle;

  /// The shown name of the section that holds it ([section] when the entry
  /// names none).
  String get sectionTitle => _sectionTitle ?? section;

  /// Other words it is found by.
  final List<String> keywords;

  /// Whether every word of [query] is in the title, the section's name or a
  /// keyword (any case); an empty query matches everything.
  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return true;
    final text = [title, sectionTitle, ...keywords].join(' ').toLowerCase();
    return words.every(text.contains);
  }
}

/// The search over one screen's [index].
class TomSecretsSettingsSearch extends ChangeNotifier {
  /// A search over [index].
  TomSecretsSettingsSearch(this.index);

  /// The screen's settings.
  final List<TomSecretsSettingEntry> index;

  String _query = '';
  String? _selected;
  int _selections = 0;

  /// The query typed.
  String get query => _query;

  /// Whether a search is under way.
  bool get active => _query.trim().isNotEmpty;

  /// The entries the query matches, in the screen's order.
  List<TomSecretsSettingEntry> get matching => [
    for (final e in index)
      if (e.matches(_query)) e,
  ];

  /// Whether the setting [id] is shown: no search, or it matches.
  bool shows(String id) {
    if (!active) return true;
    final entry = index.where((e) => e.id == id).firstOrNull;
    return entry != null && entry.matches(_query);
  }

  /// Whether some setting of the section keyed [section] is shown.
  bool showsSection(String section) =>
      !active || index.any((e) => e.section == section && e.matches(_query));

  /// The setting chosen last ([select]), or null.
  String? get selected => _selected;

  /// Counts the choices, so choosing the same setting again scrolls again.
  int get selections => _selections;

  /// Sets the query; the screen filters as it changes.
  set query(String value) {
    if (value == _query) return;
    _query = value;
    notifyListeners();
  }

  /// Chooses [id]: its anchor scrolls to it and focuses it.
  void select(String id) {
    _selected = id;
    _selections++;
    notifyListeners();
  }

  /// Chooses the first match (Enter); false when nothing matches.
  bool selectFirst() {
    final first = matching.firstOrNull;
    if (first == null) return false;
    select(first.id);
    return true;
  }

  /// Clears the search (Esc): every setting shows again.
  void clear() {
    _query = '';
    _selected = null;
    notifyListeners();
  }
}
