// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A protected value in the editor (part-app, Screens › Entry editor):
/// masked, revealed one at a time for a limited time, copied through the
/// protected clipboard, and a masked field offers no cut or copy
/// (`TomEditingSurface`, kind password). A masked field still takes a paste
/// (the shortcut, the context menu, the phone's long-press menu) and Select
/// all; its value leaves it only through the Copy button, which clears the
/// clipboard after 30 seconds.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart' show ScopeCapture;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart';

import '../state/text_ref.dart' show tomSecretsId;
import 'actions.dart';
import 'selectable.dart' show TomSecretsNoSelect;

/// How long a revealed value stays readable.
const Duration tomSecretsRevealFor = Duration(seconds: 30);

/// Which protected field of the editor is revealed: at most one at a time.
class TomSecretsRevealController extends ChangeNotifier {
  /// A controller revealing for [duration].
  TomSecretsRevealController({this.duration = tomSecretsRevealFor});

  /// How long a reveal lasts.
  final Duration duration;

  String? _revealed;
  Timer? _timer;

  /// The field revealed now, or null.
  String? get revealed => _revealed;

  /// Reveals [field] (masking any other); [field] again masks it.
  void toggle(String field) {
    _timer?.cancel();
    if (_revealed == field) {
      _revealed = null;
    } else {
      _revealed = field;
      _timer = Timer(duration, hide);
    }
    notifyListeners();
  }

  /// Masks every field.
  void hide() {
    _timer?.cancel();
    if (_revealed == null) return;
    _revealed = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// A protected field: masked unless revealed, with reveal, copy and an
/// optional extra action (the generator).
class TomSecretsProtectedField extends TomStatelessWidget {
  /// A field [name] editing [controller]. Its label is [label] (a text the
  /// caller read) or, without one, the `label` of the field element
  /// [tomId]; the field's grade is [tomId]'s, by default the element
  /// `protectedValue.valueField`.
  TomSecretsProtectedField({
    super.key,
    required this.name,
    this.tomId,
    this.label,
    required this.controller,
    required this.reveal,
    required this.clipboard,
    this.readOnly = false,
    this.extra,
    this.onCopied,
  }) : assert(tomId != null || label != null, 'a tomId or a label');

  /// The field's name (its reveal and widget keys).
  final String name;

  /// The field's `Field` element (`<section>.<name>Field`), or null for
  /// `protectedValue.valueField` with the caller's [label].
  final String? tomId;

  /// The label, or null for the label of [tomId].
  final String? label;

  /// The text.
  final TextEditingController controller;

  /// Which field is revealed.
  final TomSecretsRevealController reveal;

  /// The clipboard that clears itself.
  final TomProtectedClipboard clipboard;

  /// Whether it cannot be edited.
  final bool readOnly;

  /// An action beside reveal and copy.
  final Widget? extra;

  /// Told after a copy (a notice).
  final void Function()? onCopied;

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final actions = TomSecretsActions();
    return ListenableBuilder(
      listenable: reveal,
      builder: scope.wrap2((BuildContext context, Widget? _) {
        final shown = reveal.revealed == name;
        Future<void> copy() async {
          await clipboard.copy(controller.text);
          onCopied?.call();
        }

        final field = TomTextField(
          tomId: tomId ?? tomSecretsId('protectedValue.valueField'),
          key: Key('tsm-field-$name'),
          // The caller's label, shown by the element of the default id.
          params: {'label': label},
          controller: controller,
          readOnly: readOnly,
          obscureText: !shown,
          contextMenuBuilder: tomSecretsMaskedContextMenu(masked: !shown),
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: tomId == null ? null : label,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (shown)
                  TomIconButton(
                    tomId: 'protectedValue.hideIconButton',
                    key: Key('tsm-reveal-$name'),
                    icon: const Icon(Icons.visibility_off),
                    onPressed: actions.trigger(
                      'protectedValue.hideIconButton',
                      () => reveal.toggle(name),
                    ),
                  )
                else
                  TomIconButton(
                    tomId: 'protectedValue.revealIconButton',
                    key: Key('tsm-reveal-$name'),
                    icon: const Icon(Icons.visibility),
                    onPressed: actions.trigger(
                      'protectedValue.revealIconButton',
                      () => reveal.toggle(name),
                    ),
                  ),
                TomIconButton(
                  tomId: 'protectedValue.copyIconButton',
                  key: Key('tsm-copy-$name'),
                  icon: const Icon(Icons.copy),
                  onPressed: controller.text.isEmpty
                      ? null
                      : actions.trigger('protectedValue.copyIconButton', copy),
                ),
                ?extra,
              ],
            ),
          ),
        );
        return TomSecretsMaskGuard(masked: !shown, child: field);
      }),
    );
  }
}

/// The shortcuts a masked field turns off: copy and cut, on every platform.
const Map<ShortcutActivator, Intent> _maskedShortcuts = {
  SingleActivator(LogicalKeyboardKey.keyC, meta: true):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.keyX, meta: true):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.keyC, control: true):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.keyX, control: true):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.copy):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.cut):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.insert, control: true):
      DoNothingAndStopPropagationTextIntent(),
  SingleActivator(LogicalKeyboardKey.delete, shift: true):
      DoNothingAndStopPropagationTextIntent(),
};

/// Around a field that masks a secret (an obscured `TextField`): while
/// [masked], the copy and cut shortcuts do nothing (the obscured field
/// refuses them too) and paste and select all stay; the field marks itself
/// as a password surface. The field itself takes
/// [tomSecretsMaskedContextMenu] as its `contextMenuBuilder`. Every obscured
/// field of the app is inside one (`TomSecretsPasswordInput`,
/// `TomSecretsProtectedField`, the editable value cells).
class TomSecretsMaskGuard extends StatelessWidget {
  /// Guards [child] while [masked].
  const TomSecretsMaskGuard({
    super.key,
    required this.masked,
    required this.child,
  });

  /// Whether the field masks its text now.
  final bool masked;

  /// The field.
  final Widget child;

  // Always the same widgets, so a reveal keeps the field (and its focus).
  // Never part of a selection over the screen (tsm_ux15): a secret leaves
  // only through its own Copy button.
  @override
  Widget build(BuildContext context) => TomSecretsNoSelect(
    child: TomEditingSurface(
      kind: TomEditingSurfaceKind.password,
      child: Shortcuts(
        shortcuts: masked ? _maskedShortcuts : const {},
        child: child,
      ),
    ),
  );
}

/// The `contextMenuBuilder` of a field that masks a secret: while [masked]
/// it offers Paste and Select all only, else the platform's own menu.
EditableTextContextMenuBuilder tomSecretsMaskedContextMenu({
  required bool masked,
}) => masked ? _maskedMenu : _fullMenu;

/// The context menu of a revealed field: the platform's own.
Widget _fullMenu(BuildContext context, EditableTextState state) =>
    AdaptiveTextSelectionToolbar.editableText(editableTextState: state);

/// The context menu of a masked field: Paste and Select all only.
Widget _maskedMenu(BuildContext context, EditableTextState state) =>
    AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: tomSecretsMaskedMenuItems(state.contextMenuButtonItems),
    );

/// The items of [items] a masked field offers: Paste and Select all.
@visibleForTesting
List<ContextMenuButtonItem> tomSecretsMaskedMenuItems(
  List<ContextMenuButtonItem> items,
) => [
  for (final item in items)
    if (item.type == ContextMenuButtonType.paste ||
        item.type == ContextMenuButtonType.selectAll)
      item,
];
