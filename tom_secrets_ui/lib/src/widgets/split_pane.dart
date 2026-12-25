// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Side-by-side panes with draggable dividers (tsm_ux13): every pane but
/// the last has a width the user drags, the last takes the rest. Each pane
/// keeps its minimum; the widths are remembered in the preferences under
/// [TomSecretsSplitPane.preferenceKey] and clamped when the window is
/// smaller. A divider is an 8 px hit area with a 1 px line and the resize
/// cursor; a double-click restores its pane's default; focused, the arrow
/// keys move it (Shift: further), and screen readers read it as an
/// adjustable divider with its width.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;

import '../ports/desktop_ports.dart' show TomSecretsPreferences;
import 'actions.dart' show tomSecretsInScopeOf;

/// The preferences the split screens keep their widths under.
abstract final class TomSecretsLayoutPreferences {
  /// The vault browser's tree view: the tree and the list.
  static const String vaultsTree = 'layout.vaults.tree';

  /// The vault browser's list view: the filters and the list.
  static const String vaultsList = 'layout.vaults.list';

  /// The vault browser's two panes below its narrow width: the left pane.
  static const String vaultsNarrow = 'layout.vaults.narrow';

  /// The Environments screen: its key column.
  static const String environments = 'layout.environments';
}

/// One pane of a [TomSecretsSplitPane].
@immutable
final class TomSecretsPane {
  /// A pane showing [child], named [name] (for the divider's label and the
  /// preference), [defaultWidth] wide unless dragged, never narrower than
  /// [minWidth]. The last pane's [defaultWidth] is unused: it takes the
  /// rest.
  const TomSecretsPane({
    required this.name,
    required this.child,
    required this.minWidth,
    this.defaultWidth = 0,
  });

  /// Its name: `tree`, `list`, `editor`.
  final String name;

  /// What it shows.
  final Widget child;

  /// Its width when nothing was dragged.
  final double defaultWidth;

  /// The narrowest it gets.
  final double minWidth;
}

/// Panes side by side with a draggable divider between each two.
class TomSecretsSplitPane extends StatefulWidget {
  /// [panes] (at least two), their widths kept under [preferenceKey] in
  /// [preferences] (none: not remembered).
  const TomSecretsSplitPane({
    super.key,
    required this.panes,
    required this.preferenceKey,
    this.preferences,
  }) : assert(panes.length >= 2, 'a split has two panes or more');

  /// The panes, left to right; the last takes the rest.
  final List<TomSecretsPane> panes;

  /// The preference the dragged widths are kept under, e.g.
  /// `layout.vaults.tree`; one per layout.
  final String preferenceKey;

  /// Where the widths are remembered.
  final TomSecretsPreferences? preferences;

  /// The width of the hit area of a divider.
  static const double dividerWidth = 8;

  /// How far an arrow key moves a divider (Shift: four times).
  static const double keyStep = 16;

  /// The widths [stored] (by pane name) clamped to fit [available]: each
  /// fixed pane at least its minimum, the last pane at least its minimum;
  /// what does not fit is taken from the right-most fixed panes first.
  static List<double> fit(
    List<TomSecretsPane> panes,
    Map<String, double> stored,
    double available,
  ) {
    final fixed = panes.sublist(0, panes.length - 1);
    final widths = [
      for (final p in fixed)
        math.max(p.minWidth, stored[p.name] ?? p.defaultWidth),
    ];
    final room =
        available - panes.last.minWidth - dividerWidth * (panes.length - 1);
    var over = widths.fold<double>(0, (a, b) => a + b) - room;
    for (var i = widths.length - 1; i >= 0 && over > 0; i--) {
      final give = math.min(over, widths[i] - fixed[i].minWidth);
      widths[i] -= give;
      over -= give;
    }
    return widths;
  }

  @override
  State<TomSecretsSplitPane> createState() => _SplitPaneState();
}

class _SplitPaneState extends State<TomSecretsSplitPane> {
  late Map<String, double> _widths = _read();

  Map<String, double> _read() {
    final text = widget.preferences?.read(widget.preferenceKey);
    final out = <String, double>{};
    for (final part in (text ?? '').split(',')) {
      final at = part.indexOf('=');
      if (at <= 0) continue;
      final v = double.tryParse(part.substring(at + 1));
      if (v != null && v.isFinite && v > 0) out[part.substring(0, at)] = v;
    }
    return out;
  }

  @override
  void didUpdateWidget(TomSecretsSplitPane old) {
    super.didUpdateWidget(old);
    if (old.preferenceKey != widget.preferenceKey) _widths = _read();
  }

  void _save() {
    final p = widget.preferences;
    if (p == null) return;
    final text = _widths.isEmpty
        ? null
        : [
            for (final e in _widths.entries)
              '${e.key}=${e.value.toStringAsFixed(0)}',
          ].join(',');
    p.write(widget.preferenceKey, text);
  }

  /// Pane [i]'s width set to [to] within what [available] allows.
  void _set(int i, double to, List<double> shown, double available) {
    final panes = widget.panes;
    final others = shown.fold<double>(0, (a, b) => a + b) - shown[i];
    final max =
        available -
        others -
        panes.last.minWidth -
        TomSecretsSplitPane.dividerWidth * (panes.length - 1);
    final clamped = to
        .clamp(panes[i].minWidth, math.max(panes[i].minWidth, max))
        .toDouble();
    setState(() => _widths = {..._widths, panes[i].name: clamped});
    _save();
  }

  void _reset(int i) {
    setState(() => _widths = {..._widths}..remove(widget.panes[i].name));
    _save();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // The screen readers' words, in the scope of the screen above it.
      final texts = tomSecretsInScopeOf(context, TomTexts.new);
      final available = constraints.maxWidth;
      final panes = widget.panes;
      final shown = TomSecretsSplitPane.fit(panes, _widths, available);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            SizedBox(
              key: Key('tsm-pane-${panes[i].name}'),
              width: shown[i],
              child: panes[i].child,
            ),
            TomSecretsDividerHandle(
              key: Key('tsm-divider-${panes[i].name}'),
              label: texts.text(
                'splitPane.dividerMessage.text',
                params: {'pane': panes[i].name},
              ),
              width: shown[i],
              onDrag: (dx) => _set(i, shown[i] + dx, shown, available),
              onReset: () => _reset(i),
            ),
          ],
          Expanded(
            key: Key('tsm-pane-${panes.last.name}'),
            child: panes.last.child,
          ),
        ],
      );
    },
  );
}

/// A draggable divider: an 8 px hit area with a line, the resize cursor,
/// a double-click to reset, the arrow keys (Shift: further) and Home while
/// focused, and for screen readers an adjustable value (its [width]).
class TomSecretsDividerHandle extends StatefulWidget {
  /// A divider named [label] after a pane [width] wide; [onDrag] moves it
  /// by a distance, [onReset] restores the default.
  const TomSecretsDividerHandle({
    super.key,
    required this.label,
    required this.width,
    required this.onDrag,
    required this.onReset,
  });

  /// What a screen reader names it.
  final String label;

  /// The width of the pane before it.
  final double width;

  /// Moves it by a distance (negative: to the left).
  final void Function(double dx) onDrag;

  /// Restores the pane's default width.
  final VoidCallback onReset;

  @override
  State<TomSecretsDividerHandle> createState() => _DividerState();
}

class _DividerState extends State<TomSecretsDividerHandle> {
  final FocusNode _node = FocusNode(debugLabel: 'divider');
  bool _focused = false;

  /// Where a drag went down and the width then: the divider follows the
  /// pointer from there, the slop included.
  double? _downX;
  double _downWidth = 0;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  bool _hovered = false;

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final step =
        TomSecretsSplitPane.keyStep *
        (HardwareKeyboard.instance.isShiftPressed ? 4 : 1);
    if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
      widget.onDrag(-step);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
      widget.onDrag(step);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.home) {
      widget.onReset();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = _focused || _hovered;
    // The screen readers' words, in the scope of the screen above it.
    final texts = tomSecretsInScopeOf(context, TomTexts.new);
    String pixels(double width) =>
        texts.count('splitPane.pixelsMessage', width.round());
    return Semantics(
      label: widget.label,
      value: pixels(widget.width),
      increasedValue: pixels(widget.width + TomSecretsSplitPane.keyStep),
      decreasedValue: pixels(widget.width - TomSecretsSplitPane.keyStep),
      onIncrease: () => widget.onDrag(TomSecretsSplitPane.keyStep),
      onDecrease: () => widget.onDrag(-TomSecretsSplitPane.keyStep),
      child: Focus(
        focusNode: _node,
        onKeyEvent: _key,
        onFocusChange: (f) => setState(() => _focused = f),
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeColumn,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          // A press focuses it at once, so the arrow keys move it next.
          child: Listener(
            onPointerDown: (e) {
              _node.requestFocus();
              _downX = e.position.dx;
              _downWidth = widget.width;
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // The divider says itself as an adjustable value (above).
              excludeFromSemantics: true,
              onHorizontalDragUpdate: (d) {
                final from = _downX;
                if (from == null) return;
                widget.onDrag(
                  _downWidth + (d.globalPosition.dx - from) - widget.width,
                );
              },
              onHorizontalDragEnd: (_) => _downX = null,
              onDoubleTap: widget.onReset,
              child: SizedBox(
                width: TomSecretsSplitPane.dividerWidth,
                child: Center(
                  child: Container(
                    width: active ? 3 : 1,
                    color: active
                        ? scheme.primary
                        : Theme.of(context).dividerColor,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
