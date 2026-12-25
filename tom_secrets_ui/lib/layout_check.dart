// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The layout check of the screens (tsm_ux6), for the desktop's and the
/// phone's tests: controls that touch or nearly touch (closer than the
/// spacing scale's 8 px) and texts cut short, measured on the screen as
/// pumped. Overflows are the test framework's own errors. Not part of the
/// app; imported by tests only.
///
/// A control is measured where it shows: a button by its outline, an icon
/// button by its icon (its 48 px hit area overlaps its neighbour's by
/// design), a switch, a checkbox, a field, a dropdown. A list row (a
/// `ListTile`) is no control here — its switch or checkbox is. Controls
/// inside another control (a field's reveal button, a segmented button's
/// segments) are part of it. What is offstage (a search hides it, a page an
/// `IndexedStack` keeps but does not show, which it wraps in `Visibility`),
/// off the screen or scrolled out of its viewport (under a bar) is left
/// out.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

/// The smallest gap between two controls: the spacing scale's 8 px.
const double tomSecretsMinControlGap = 8;

/// A control as measured: what it is and where.
typedef TomSecretsMeasuredControl = ({String label, Rect rect});

bool _isControl(Widget w) =>
    w is ButtonStyleButton ||
    w is IconButton ||
    w is Switch ||
    w is Checkbox ||
    w is Radio ||
    w is DropdownButton ||
    w is DropdownMenu ||
    w is SegmentedButton ||
    w is TextField ||
    w is Slider ||
    w is ActionChip ||
    w is FilterChip ||
    w is InputChip ||
    w is ChoiceChip ||
    w is PopupMenuButton;

Rect? _rectOf(Element e) {
  final box = e.renderObject;
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  if (box.size.isEmpty) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

String _labelOf(Element e) {
  final key = e.widget.key;
  if (key is ValueKey) return '${e.widget.runtimeType} ${key.value}';
  String? text;
  void find(Element c) {
    if (text != null) return;
    final w = c.widget;
    if (w is Text && w.data != null) {
      text = w.data;
      return;
    }
    if (w is Tooltip && w.message != null) {
      text = w.message;
      return;
    }
    c.visitChildElements(find);
  }

  find(e);
  return '${e.widget.runtimeType} "${text ?? '?'}"';
}

/// The controls under [root] shown inside [screen].
List<TomSecretsMeasuredControl> tomSecretsMeasureControls(
  Element root,
  Rect screen,
) {
  final out = <TomSecretsMeasuredControl>[];
  void walk(Element e, Rect visible) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (w is Visibility && !w.visible) return;
    var inside = visible;
    if (w is Scrollable) {
      // What scrolled out of the viewport (under a bar) is not shown.
      final r = _rectOf(e);
      if (r != null) inside = visible.intersect(r);
    }
    if (_isControl(w)) {
      Rect? rect;
      if (w is IconButton || w is PopupMenuButton) {
        // Its icon: the hit area around it is no visible part of it.
        Element? icon;
        void findIcon(Element c) {
          if (icon != null) return;
          if (c.widget is Icon) {
            icon = c;
            return;
          }
          c.visitChildElements(findIcon);
        }

        e.visitChildElements(findIcon);
        rect = icon == null ? null : _rectOf(icon!);
      } else {
        rect = _rectOf(e);
      }
      // Measured only where wholly shown: a control cut by its viewport's
      // edge is half under a bar.
      if (rect != null &&
          inside.contains(rect.topLeft) &&
          inside.contains(rect.bottomRight - const Offset(0.5, 0.5))) {
        out.add((label: _labelOf(e), rect: rect));
      }
      return;
    }
    e.visitChildElements((c) => walk(c, inside));
  }

  root.visitChildElements((c) => walk(c, screen));
  return out;
}

/// The gap between [a] and [b]: 0 where they overlap, else the larger of
/// the horizontal and the vertical gap (two rectangles side by side are as
/// far apart as their facing edges).
double tomSecretsGapBetween(Rect a, Rect b) {
  final dx = math.max(0.0, math.max(a.left - b.right, b.left - a.right));
  final dy = math.max(0.0, math.max(a.top - b.bottom, b.top - a.bottom));
  return math.max(dx, dy);
}

/// The pairs of controls under [root], inside [screen], closer than
/// [minGap]: `label — label (gap px)`. A control inside another's
/// rectangle (a field's inner part) is no pair.
List<String> tomSecretsCrowdedControls(
  Element root,
  Rect screen, {
  double minGap = tomSecretsMinControlGap,
}) {
  final controls = tomSecretsMeasureControls(root, screen);
  final crowded = <String>[];
  for (var i = 0; i < controls.length; i++) {
    for (var j = i + 1; j < controls.length; j++) {
      final a = controls[i].rect;
      final b = controls[j].rect;
      if (a.expandToInclude(b) == a || a.expandToInclude(b) == b) continue;
      final gap = tomSecretsGapBetween(a, b);
      if (gap < minGap) {
        crowded.add(
          '${controls[i].label} — ${controls[j].label} '
          '(${gap.toStringAsFixed(1)} px)',
        );
      }
    }
  }
  return crowded;
}

/// The labels under [root], inside [screen], cut short (more than their
/// lines allow, ellipsis or clip): a field's label, hint, helper or error
/// text and a button's label. A list row's subtitle or a grid cell
/// ellipsized on purpose is no label. Answers their first words.
List<String> tomSecretsCutTexts(Element root, Rect screen) {
  final cut = <String>[];
  void walk(Element e, Rect visible, bool label) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (w is Visibility && !w.visible) return;
    var inside = visible;
    if (w is Scrollable) {
      final r = _rectOf(e);
      if (r != null) inside = visible.intersect(r);
    }
    final isLabel = label || w is InputDecorator || w is ButtonStyleButton;
    final box = e.renderObject;
    if (isLabel &&
        box is RenderParagraph &&
        box.attached &&
        box.hasSize &&
        box.didExceedMaxLines) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.overlaps(inside)) {
        final text = box.text.toPlainText();
        final shown = text.length > 60 ? '${text.substring(0, 60)}…' : text;
        cut.add(
          '$shown (in ${rect.width.toStringAsFixed(0)} x '
          '${rect.height.toStringAsFixed(0)} px at '
          '${rect.left.toStringAsFixed(0)}, ${rect.top.toStringAsFixed(0)})',
        );
      }
    }
    e.visitChildElements((c) => walk(c, inside, isLabel));
  }

  root.visitChildElements((c) => walk(c, screen, false));
  return cut;
}
