// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's look: a compact Material 3 theme for a desktop tool, a colour
/// per vault and per entry type, type avatars, tinted chips and section
/// cards. Colours stay readable through `tom_ui_support`'s
/// `tomReadableOn` / `tomTintedChip`.
///
/// Every value comes from the theme resource
/// `lib/resources/theme/tom_secrets_ui_theme.json` (tsm_i18n3), read at start with
/// [tomSecretsLoadTheme] and installed with [tomSecretsInstallTheme]; a
/// value the resource lacks falls back to the one written here.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:tom_flutter_ui/tom_flutter_ui.dart'
    show TomThemeResources, TomTheme;
import 'package:tom_ui_support/tom_ui_support.dart'
    show tomReadableOn, tomTintedChip;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import 'setting_anchor.dart';
import 'selectable.dart' show TomSecretsCopyBlock, TomSecretsCopyButton;

/// The theme resource as the package ships it, an asset of this package.
const String tomSecretsThemeAsset =
    'packages/tom_secrets_ui/lib/resources/theme/tom_secrets_ui_theme.json';

TomThemeResources _theme = TomThemeResources.empty;

/// The installed theme resource ([TomThemeResources.empty] until
/// [tomSecretsInstallTheme]: every value then its fallback).
TomThemeResources get tomSecretsThemeResources => _theme;

/// Installs [theme] as the app's theme resource. Called at start, before the
/// first widget; the theme builders and helpers read it from then on.
void tomSecretsInstallTheme(TomThemeResources theme) => _theme = theme;

/// Reads the shipped theme resource with [read] (default: the asset bundle)
/// and lays [overrides] over it (a theme overrides file, decoded; see
/// [TomThemeResources.overlaidWith]).
Future<TomThemeResources> tomSecretsLoadTheme({
  Future<String> Function(String path)? read,
  Map<String, dynamic>? overrides,
}) async {
  final load = read ?? rootBundle.loadString;
  return TomThemeResources.fromJson(
    await load(tomSecretsThemeAsset),
  ).overlaidWith(overrides);
}

/// The theme overrides file [source] (JSON) decoded, or `null` when it is
/// no JSON object: a broken override file leaves the shipped theme.
Map<String, dynamic>? tomSecretsThemeOverrides(String source) {
  try {
    final decoded = jsonDecode(source);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

// The resource's values both brightnesses share (palettes, sizes) are read
// through the light section, which falls through to `shared`.
double _number(String path, double fallback) =>
    _theme.number(Brightness.light, path) ?? fallback;

/// The seed colour of the app's scheme.
Color get tomSecretsSeed =>
    _theme.color(Brightness.light, 'colorScheme.seed') ??
    const Color(0xFF2E6B5A);

/// The app's [TomTheme] in [brightness]: how read-only and disabled widgets
/// look.
TomTheme tomSecretsTomTheme(Brightness brightness) =>
    _theme.tomTheme(brightness);

/// The text style of monospace values (keys, codes, fingerprints) at
/// [fontSize] (default the inherited size).
TextStyle tomSecretsMonospace({double? fontSize}) =>
    (_theme.textStyle(Brightness.light, 'monospace') ??
            const TextStyle(fontFamily: 'monospace'))
        .copyWith(fontSize: fontSize);

/// What a status colour says.
enum TomSecretsStatus {
  /// Done, saved, in place.
  success,

  /// Needs attention.
  warning,
}

/// The colour of [status].
Color tomSecretsStatusColour(TomSecretsStatus status) =>
    _theme.color(Brightness.light, 'status.${status.name}') ??
    switch (status) {
      TomSecretsStatus.success => const Color(0xFF4CAF50),
      TomSecretsStatus.warning => const Color(0xFFFF9800),
    };

/// The app's theme in [brightness]: compact density, smaller type in lists
/// and fields, outlined dense inputs, flat cards.
ThemeData tomSecretsTheme(Brightness brightness) {
  final base = _theme
      .overlaidWith(_fallbackTheme)
      .themeData(brightness, fallbackSeed: tomSecretsSeed);
  final scheme = base.colorScheme;
  final text = base.textTheme;
  final tileRadius = _number('radius.tile', 8);
  final inputPadding = _number('input.padding', 10);
  return base.copyWith(
    listTileTheme: ListTileThemeData(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.symmetric(
        horizontal: _number('listTile.padding', 10),
      ),
      horizontalTitleGap: _number('listTile.titleGap', 10),
      minLeadingWidth: _number('listTile.minLeadingWidth', 20),
      selectedTileColor: scheme.secondaryContainer.withValues(
        alpha: _number('listTile.selectedAlpha', 0.6),
      ),
      selectedColor: scheme.onSecondaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tileRadius),
      ),
      titleTextStyle: text.bodyMedium?.copyWith(
        fontSize: _number('listTile.titleFontSize', 13),
        color: scheme.onSurface,
      ),
      subtitleTextStyle: text.bodySmall?.copyWith(
        fontSize: _number('listTile.subtitleFontSize', 11.5),
        color: scheme.onSurfaceVariant,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(_number('radius.input', 8)),
      ),
      contentPadding: EdgeInsets.symmetric(
        horizontal: inputPadding,
        vertical: inputPadding,
      ),
      // Helper and error texts wrap instead of being cut; a hint may take
      // two lines (tsm_ux6). A label cannot wrap: it stays short.
      helperMaxLines: 6,
      errorMaxLines: 4,
      hintMaxLines: 2,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.only(bottom: TomSecretsSpacing.m),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_number('radius.card', 12)),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(
            alpha: _number('card.borderAlpha', 0.6),
          ),
        ),
      ),
    ),
    iconTheme: base.iconTheme.copyWith(size: _number('icon.size', 20)),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.primaryContainer,
      selectedIconTheme: IconThemeData(color: scheme.onPrimaryContainer),
      labelType: NavigationRailLabelType.all,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}

/// The values the theme holds when the resource names none of them: the
/// scheme's density and the text roles.
const Map<String, dynamic> _fallbackTheme = {
  'shared': {
    'visualDensity': 'compact',
    'textTheme': {
      'bodyLarge': {'fontSize': 14},
      'bodyMedium': {'fontSize': 13},
      'bodySmall': {'fontSize': 11.5},
      'titleMedium': {'fontSize': 14.5},
      'titleSmall': {
        'fontSize': 12.5,
        'fontWeight': 'w600',
        'letterSpacing': 0.2,
      },
      'labelLarge': {'fontSize': 13},
    },
  },
};

const List<Color> _vaultPalette = [
  Color(0xFF1E88E5),
  Color(0xFF8E24AA),
  Color(0xFF00897B),
  Color(0xFFF4511E),
  Color(0xFF3949AB),
  Color(0xFF7CB342),
  Color(0xFFD81B60),
  Color(0xFF6D4C41),
];

/// The colour of the vault [store], the same on every start.
Color tomSecretsVaultColour(String store) {
  final palette =
      _theme.colors(Brightness.light, 'vaultPalette') ?? _vaultPalette;
  var h = 0;
  for (final c in store.codeUnits) {
    h = (h * 31 + c) % 0x7fffffff;
  }
  return palette[h % palette.length];
}

/// The colour of an entry [type].
Color tomSecretsTypeColour(TomSecretsEntryType type) =>
    _theme.color(Brightness.light, 'typeColours.${type.name}') ??
    switch (type) {
      TomSecretsEntryType.apiToken => const Color(0xFFE6A100),
      TomSecretsEntryType.note => const Color(0xFF43A047),
      TomSecretsEntryType.sshKey => const Color(0xFF5E35B1),
      TomSecretsEntryType.certificate => const Color(0xFF00838F),
      TomSecretsEntryType.pgpKey => const Color(0xFF6D4C41),
      TomSecretsEntryType.memberKey => const Color(0xFFC2185B),
      TomSecretsEntryType.member => const Color(0xFFAD1457),
      TomSecretsEntryType.envProfile => const Color(0xFF00838F),
      TomSecretsEntryType.config => const Color(0xFF546E7A),
      TomSecretsEntryType.login => const Color(0xFF1E88E5),
    };

/// The icon of an entry [type].
IconData tomSecretsTypeIcon(TomSecretsEntryType type) => switch (type) {
  TomSecretsEntryType.apiToken => Icons.vpn_key_rounded,
  TomSecretsEntryType.note => Icons.sticky_note_2_rounded,
  TomSecretsEntryType.sshKey => Icons.terminal_rounded,
  TomSecretsEntryType.certificate => Icons.verified_rounded,
  TomSecretsEntryType.pgpKey => Icons.enhanced_encryption_rounded,
  TomSecretsEntryType.memberKey => Icons.badge_rounded,
  TomSecretsEntryType.member => Icons.group_rounded,
  TomSecretsEntryType.envProfile => Icons.tune_rounded,
  TomSecretsEntryType.config => Icons.settings_applications_rounded,
  TomSecretsEntryType.login => Icons.person_rounded,
};

/// A round avatar in [colour] with [icon].
class TomSecretsAvatar extends StatelessWidget {
  /// An avatar of [icon] in [colour], [size] across.
  const TomSecretsAvatar({
    super.key,
    required this.icon,
    required this.colour,
    this.size = 28,
  });

  /// The icon.
  final IconData icon;

  /// The colour.
  final Color colour;

  /// The diameter.
  final double size;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final chip = tomTintedChip(colour, surface);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color.alphaBlend(colour.withValues(alpha: 0.18), surface),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: size * 0.58, color: chip.foreground),
    );
  }
}

/// The avatar of an entry [type].
class TomSecretsTypeAvatar extends StatelessWidget {
  /// The avatar of [type].
  const TomSecretsTypeAvatar(this.type, {super.key, this.size = 28});

  /// The type.
  final TomSecretsEntryType type;

  /// The diameter.
  final double size;

  @override
  Widget build(BuildContext context) => TomSecretsAvatar(
    icon: tomSecretsTypeIcon(type),
    colour: tomSecretsTypeColour(type),
    size: size,
  );
}

/// A small tinted chip: a tag, a badge.
class TomSecretsChip extends StatelessWidget {
  /// A chip saying [label] in [colour], with an optional [icon].
  const TomSecretsChip(this.label, {super.key, this.colour, this.icon});

  /// What it says.
  final String label;

  /// Its hue (default the scheme's tertiary).
  final Color? colour;

  /// An icon before the label.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = tomTintedChip(colour ?? scheme.tertiary, scheme.surface);
    final style =
        _theme.textStyle(Brightness.light, 'chip') ??
        const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: _number('chip.paddingH', 6),
        vertical: _number('chip.paddingV', 1),
      ),
      decoration: BoxDecoration(
        color: c.background,
        borderRadius: BorderRadius.circular(_number('radius.chip', 6)),
        border: Border.all(
          color: c.border,
          width: _number('chip.borderWidth', 0.6),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: _number('chip.iconSize', 11), color: c.foreground),
            SizedBox(width: _number('chip.gap', 3)),
          ],
          Text(label, style: style.copyWith(color: c.foreground)),
        ],
      ),
    );
  }
}

/// The colour of a tag: a stable hue per tag text.
Color tomSecretsTagColour(String tag) => tomSecretsVaultColour('#$tag');

/// The spacing scale of every screen (tsm_ux6): gaps are one of these, so
/// fields and controls stand evenly apart and never touch. The values are
/// the theme resource's `spacing` (tsm_i18n3).
abstract final class TomSecretsSpacing {
  /// A hairline gap: a badge beside its text.
  static double get xxs => _number('spacing.xxs', 2);

  /// Inside a control group: an icon and its text.
  static double get xs => _number('spacing.xs', 4);

  /// Between small parts of one control: a chip row, a dense list's inset.
  static double get sm => _number('spacing.sm', 6);

  /// Between two controls or rows: the smallest gap between controls.
  static double get s => _number('spacing.s', 8);

  /// A dense control's inset.
  static double get ms => _number('spacing.ms', 10);

  /// Between a section's description and its rows, a card's top inset.
  static double get m => _number('spacing.m', 12);

  /// Between a heading and the block under it.
  static double get ml => _number('spacing.ml', 14);

  /// A card's side and bottom inset, between groups of rows.
  static double get l => _number('spacing.l', 16);

  /// Between a group and the next on a roomy screen.
  static double get lx => _number('spacing.lx', 20);

  /// Between sections, around a screen's content.
  static double get xl => _number('spacing.xl', 24);

  /// Around a screen's single centred block.
  static double get xxl => _number('spacing.xxl', 36);
}

/// A section of a form: a card with an icon, a title, an optional
/// [description] (whose it is, what it holds) and its rows, each
/// [TomSecretsSpacing.s] apart on the shared spacing scale. A row a
/// settings search hides takes no gap.
class TomSecretsSection extends StatelessWidget {
  /// A section titled [title] with [icon].
  const TomSecretsSection({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.description,
    this.trailing,
    this.copyable = false,
  });

  /// The title.
  final String title;

  /// The icon beside it.
  final IconData icon;

  /// A line under the title, muted, or null.
  final String? description;

  /// The rows.
  final List<Widget> children;

  /// An action at the right of the title.
  final Widget? trailing;

  /// Whether a "Copy details" button copies its lines (tsm_ux15).
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final search = TomSecretsSettingsScope.of(context);
    bool hidden(Widget w) =>
        search != null && w is TomSecretsSetting && !search.shows(w.id);
    final rows = <Widget>[];
    var shown = 0;
    for (final child in children) {
      final gap = !hidden(child) && shown++ > 0;
      rows.add(
        gap
            ? Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.s),
                child: child,
              )
            : child,
      );
    }
    final card = Card(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          TomSecretsSpacing.l,
          TomSecretsSpacing.m,
          TomSecretsSpacing.l,
          TomSecretsSpacing.l,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  size: _number('icon.sectionSize', 16),
                  color: theme.colorScheme.primary,
                ),
                SizedBox(width: TomSecretsSpacing.s),
                // A long title wraps on a narrow screen (a phone).
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
                if (copyable)
                  TomSecretsCopyButton(key: Key('tsm-section-copy-$title')),
                ?trailing,
              ],
            ),
            SizedBox(height: TomSecretsSpacing.s),
            if (description case final text?) ...[
              Text(
                text,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              SizedBox(height: TomSecretsSpacing.m),
            ],
            ...rows,
          ],
        ),
      ),
    );
    return copyable ? TomSecretsCopyBlock(child: card) : card;
  }
}

/// [colour] made readable on the theme's surface, for icons.
Color tomSecretsOnSurface(BuildContext context, Color colour) =>
    tomReadableOn(colour, Theme.of(context).colorScheme.surface, ratio: 3);
