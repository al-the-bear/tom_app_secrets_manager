// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The screens' output can be selected and copied (tsm_ux15):
/// [tomSecretsSelectableApp] puts every route of an app (screens and
/// dialogs) in one `SelectionArea`, so text is selected with the mouse
/// (press and drag, double-click) or a long press and copied with
/// Cmd/Ctrl+C or the context menu; buttons, switches and list rows keep
/// working. [TomSecretsNoSelect] keeps a secret out of every selection (a
/// protected field, a revealed value, a one-time code). [TomSecretsCopyBlock]
/// with a [TomSecretsCopyButton] copies a block's lines as text ("Copy
/// details"), [TomSecretsErrorText] an error message.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import 'actions.dart' show tomSecretsGraded, tomSecretsInScopeOf;
import 'style.dart' show TomSecretsSpacing;

/// The `builder` of a `MaterialApp`: every route in one selection area.
Widget tomSecretsSelectableApp(BuildContext context, Widget? child) =>
    _SelectableFrame(child: child ?? const SizedBox.shrink());

/// A `SelectionArea` above the navigator, with an overlay of its own for
/// its handles and context menu (the navigator's overlay is below it).
class _SelectableFrame extends StatefulWidget {
  const _SelectableFrame({required this.child});

  final Widget child;

  @override
  State<_SelectableFrame> createState() => _SelectableFrameState();
}

class _SelectableFrameState extends State<_SelectableFrame> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => SelectionArea(child: widget.child),
  );

  @override
  void didUpdateWidget(_SelectableFrame old) {
    super.didUpdateWidget(old);
    if (old.child != widget.child) _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// Keeps [child] out of every selection and every [TomSecretsCopyBlock]:
/// a secret is copied only through its own Copy button, which clears the
/// clipboard.
class TomSecretsNoSelect extends StatelessWidget {
  /// [child] never selected.
  const TomSecretsNoSelect({super.key, required this.child});

  /// The secret.
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SelectionContainer.disabled(child: child);
}

/// The lines of text below [root] (each `Text` and `SelectableText` a
/// line, in order), without what [TomSecretsNoSelect] keeps out, what is
/// offstage, and the buttons' labels.
String tomSecretsCollectText(Element root) {
  final lines = <String>[];
  void walk(Element e) {
    final w = e.widget;
    // Secrets and the actions (their labels are no lines of the block).
    if (w is TomSecretsNoSelect ||
        w is TomSecretsCopyButton ||
        w is ButtonStyleButton ||
        w is IconButton ||
        w is PopupMenuButton) {
      return;
    }
    if (w is Offstage && w.offstage) return;
    if (w is Visibility && !w.visible) return;
    if (w is Tooltip) {
      // Its message is no line of the block; its child is.
      e.visitChildElements(walk);
      return;
    }
    final text = switch (w) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      SelectableText(:final data?) => data,
      SelectableText(:final textSpan?) => textSpan.toPlainText(),
      _ => null,
    };
    if (text != null) {
      if (text.trim().isNotEmpty) lines.add(text.trim());
      return;
    }
    e.visitChildElements(walk);
  }

  root.visitChildElements(walk);
  return lines.join('\n');
}

/// A block whose lines a [TomSecretsCopyButton] inside it copies.
class TomSecretsCopyBlock extends StatefulWidget {
  /// [child] as a block.
  const TomSecretsCopyBlock({super.key, required this.child});

  /// The block.
  final Widget child;

  @override
  State<TomSecretsCopyBlock> createState() => _CopyBlockState();
}

class _CopyBlockState extends State<TomSecretsCopyBlock> {
  /// The block's lines now.
  String get text => tomSecretsCollectText(context as Element);

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Copies the lines of the [TomSecretsCopyBlock] around it ("Copy
/// details"), or [text] when given, and says so.
///
/// Its texts are read under the scope of the nearest Tom widget above it
/// (`tomSecretsScopeOf`): the tooltip, without [tooltip], is the element
/// `selectable.copyDetailsIconButton`, the notice
/// `selectable.copiedMessage`.
class TomSecretsCopyButton extends StatelessWidget {
  /// A button with [tooltip] (a text the caller read; default the element
  /// `selectable.copyDetailsIconButton`); [text] instead of the block's
  /// lines.
  const TomSecretsCopyButton({super.key, this.tooltip, this.text});

  /// What the button says, or null for "Copy details".
  final String? tooltip;

  /// The text to copy; null: the block's lines.
  final String? text;

  /// Copies [value] and tells the user, in the words of the scope of the
  /// Tom widget above [context].
  static Future<void> copy(BuildContext context, String value) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final texts = tomSecretsInScopeOf(context, TomTexts.new);
    await Clipboard.setData(ClipboardData(text: value));
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(texts.text('selectable.copiedMessage.text')),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => tomSecretsInScopeOf(
    context,
    () => tooltip == null
        ? tomSecretsGraded(
            'selectable.copyDetailsIconButton',
            context,
            () => _button(
              context,
              TomCtr.text(
                TomCtr.resolvePath(
                  'selectable.copyDetailsIconButton',
                  TomScope.current,
                ),
                'tooltip',
              ),
            ),
          )
        : _button(context, tooltip!),
  );

  Widget _button(BuildContext context, String tooltip) => IconButton(
    tooltip: tooltip,
    iconSize: 18,
    visualDensity: VisualDensity.compact,
    icon: const Icon(Icons.content_copy_outlined),
    onPressed: () {
      final value =
          text ??
          context.findAncestorStateOfType<_CopyBlockState>()?.text ??
          '';
      if (value.isEmpty) return;
      copy(context, value);
    },
  );
}

/// An error message in the error colour with a Copy button beside it (the
/// element `selectable.copyMessageIconButton`, read under the scope of the
/// Tom widget above it).
class TomSecretsErrorText extends StatelessWidget {
  /// [message] shown; [textKey] the text's key.
  const TomSecretsErrorText(this.message, {super.key, this.textKey});

  /// The error.
  final String message;

  /// The text's key (tests find it by it).
  final Key? textKey;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Text(
          message,
          key: textKey,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
      SizedBox(width: TomSecretsSpacing.xs),
      tomSecretsInScopeOf(
        context,
        () => tomSecretsGraded(
          'selectable.copyMessageIconButton',
          context,
          () => TomSecretsCopyButton(
            tooltip: TomCtr.text(
              TomCtr.resolvePath(
                'selectable.copyMessageIconButton',
                TomScope.current,
              ),
              'tooltip',
            ),
            text: message,
          ),
        ),
      ),
    ],
  );
}

/// The "Copy" action of an error notice: copies [message]; its label is the
/// element `selectable.copyButton` under the scope of [texts] (the
/// component that shows the notice).
SnackBarAction tomSecretsCopyAction(String message, TomTexts texts) =>
    TomSnackBarAction(
      tomId: 'selectable.copyButton',
      scope: texts.scope,
      onPressed: () => Clipboard.setData(ClipboardData(text: message)),
    );
