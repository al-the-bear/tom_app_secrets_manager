// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The index test of the Settings screens (tsm_ux5), for the desktop's and
/// the phone's tests: every setting widget must sit inside a
/// `TomSecretsSetting` whose id has an entry in the screen's index, so a
/// setting added without one fails. Checked twice: in the source (every
/// construction of a setting widget, dialogs left out) and at run time
/// ([tomSecretsIsSettingControl] over the screen as pumped). Not part of the
/// app; imported by tests only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

/// Whether [widget] is a control a user changes a setting with.
bool tomSecretsIsSettingControl(Widget widget) =>
    widget is SwitchListTile ||
    widget is CheckboxListTile ||
    widget is RadioListTile ||
    widget is Switch ||
    widget is Checkbox ||
    widget is DropdownButton ||
    widget is SegmentedButton ||
    widget is TextField ||
    widget is Slider ||
    widget is IconButton ||
    widget is ButtonStyleButton ||
    (widget is ListTile && widget.onTap != null) ||
    // The Tom wrappers of the same controls (tsm_i18n8).
    widget is TomSwitchListTile ||
    widget is TomCheckboxListTile ||
    widget is TomRadioListTile ||
    widget is TomSwitch ||
    widget is TomCheckbox ||
    widget is TomDropdownButton ||
    widget is TomDropdownButtonFormField ||
    widget is TomSegmentedButton ||
    widget is TomTextField ||
    widget is TomSlider ||
    widget is TomIconButton ||
    widget is TomFilledButton ||
    widget is TomOutlinedButton ||
    widget is TomTextButton ||
    widget is TomElevatedButton ||
    (widget is TomListTile && widget.onTap != null);

// A Flutter control, or its Tom wrapper (`Tom` before the name).
const _settingWidgets =
    r'\b(SwitchListTile|CheckboxListTile|RadioListTile|DropdownButton|'
    r'SegmentedButton|TextField|Slider|Switch|Checkbox|FilledButton|'
    r'OutlinedButton|TextButton|ElevatedButton|IconButton|ListTile|'
    r'Tom(?:SwitchListTile|CheckboxListTile|RadioListTile|'
    r'DropdownButtonFormField|DropdownButton|SegmentedButton|TextField|'
    r'Slider|Switch|Checkbox|FilledButton|OutlinedButton|TextButton|'
    r'ElevatedButton|IconButton|ListTile))\b'
    r'(?=\s*[(<.])';

/// The setting widgets of [source] (Flutter's controls and their Tom
/// wrappers) outside a `TomSecretsSetting(...)` (dialogs, `AlertDialog(...)`
/// and `TomAlertDialog(...)`, left out), as `line: widget`.
List<String> tomSecretsLooseSettingWidgets(String source) {
  final scan = _Scan(source);
  final anchors = scan.callSpans('TomSecretsSetting');
  final dialogs = [
    ...scan.callSpans('AlertDialog'),
    ...scan.callSpans('TomAlertDialog'),
  ];
  bool inside(int at, List<(int, int)> spans) =>
      spans.any((s) => s.$1 < at && at < s.$2);
  final loose = <String>[];
  for (final m in RegExp(_settingWidgets).allMatches(source)) {
    if (!scan.isCode(m.start)) continue;
    if (inside(m.start, anchors) || inside(m.start, dialogs)) continue;
    final line = '\n'.allMatches(source.substring(0, m.start)).length + 1;
    loose.add('$line: ${m.group(1)}');
  }
  return loose;
}

/// The literal ids of `TomSecretsSetting(id: '...')` in [source] that have
/// none of the index's [ids]; an id built from parts (`'alerts-$key'`)
/// needs an id starting with its literal part.
List<String> tomSecretsUnknownSettingIds(String source, Iterable<String> ids) {
  final known = ids.toSet();
  final unknown = <String>[];
  for (final m in RegExp(
    r"TomSecretsSetting\(\s*id:\s*'([^']*)'",
  ).allMatches(source)) {
    final id = m.group(1)!;
    final dollar = id.indexOf(r'$');
    final found = dollar < 0
        ? known.contains(id)
        : known.any((i) => i.startsWith(id.substring(0, dollar)));
    if (!found) unknown.add(id);
  }
  return unknown;
}

/// Brackets, strings and comments of a Dart source, enough to tell code
/// from text and to find where a call ends.
final class _Scan {
  _Scan(this.source) {
    _run();
  }

  final String source;
  final Map<int, int> _parens = {};
  late final List<bool> _code = List.filled(source.length, false);

  bool isCode(int at) => _code[at];

  /// The spans `(start, end)` of every call of [name] in code.
  List<(int, int)> callSpans(String name) => [
    for (final m in RegExp('\\b$name\\s*\\(').allMatches(source))
      if (isCode(m.start))
        (m.start, _parens[source.indexOf('(', m.start)] ?? source.length),
  ];

  void _run() {
    final stack = <int>[];
    // String modes: a quote, or an interpolation's brace depth.
    final modes = <(String, int)>[];
    var i = 0;
    final n = source.length;
    bool inString() => modes.isNotEmpty && modes.last.$1 != r'${';
    while (i < n) {
      final c = source[i];
      if (inString()) {
        final q = modes.last.$1;
        if (c == r'\') {
          i += 2;
          continue;
        }
        if (c == r'$' && i + 1 < n && source[i + 1] == '{') {
          modes.add((r'${', 0));
          i += 2;
          continue;
        }
        if (source.startsWith(q, i)) {
          modes.removeLast();
          i += q.length;
          continue;
        }
        i++;
        continue;
      }
      if (source.startsWith('//', i)) {
        final end = source.indexOf('\n', i);
        i = end < 0 ? n : end;
        continue;
      }
      if (c == "'" || c == '"') {
        final q = source.startsWith(c * 3, i) ? c * 3 : c;
        final raw = i > 0 && source[i - 1] == 'r';
        if (raw) {
          final end = source.indexOf(q, i + q.length);
          i = end < 0 ? n : end + q.length;
          continue;
        }
        modes.add((q, 0));
        i += q.length;
        continue;
      }
      _code[i] = true;
      if (c == '{') {
        if (modes.isNotEmpty) modes.last = (modes.last.$1, modes.last.$2 + 1);
      } else if (c == '}') {
        if (modes.isNotEmpty) {
          if (modes.last.$2 == 0) {
            modes.removeLast();
            i++;
            continue;
          }
          modes.last = (modes.last.$1, modes.last.$2 - 1);
        }
      } else if (c == '(') {
        stack.add(i);
      } else if (c == ')') {
        if (stack.isNotEmpty) _parens[stack.removeLast()] = i;
      }
      i++;
    }
  }
}
