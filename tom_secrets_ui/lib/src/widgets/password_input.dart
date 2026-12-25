// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A secret the user types (tsm_ux14): a master password, a passphrase, a
/// token, a PIN that is no PIN pad. Masked, with a reveal button ("Show" /
/// "Hide") that shows the text until it is pressed again; it is masked
/// again when the window loses focus, and a closed dialog or screen takes
/// the field with it. Masked, it takes a paste (the shortcut, the context
/// menu, the phone's long-press menu) and Select all, but gives nothing to
/// copy or cut ([TomSecretsMaskGuard], as the entry editor's fields).
/// Autocorrect and suggestions are off. A form asking for a new password
/// twice has two of them, each with its own button.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import 'actions.dart';
import 'protected_field.dart'
    show TomSecretsMaskGuard, tomSecretsMaskedContextMenu;

/// A masked text field for a secret the user types, with a reveal button.
class TomSecretsPasswordInput extends TomStatefulWidget {
  /// A field editing [controller]; [fieldKey] is the `TextField`'s key (the
  /// reveal button's is [revealKey], by default `<fieldKey>-reveal` for a
  /// string key). [tomId], when given, is the field's `Field` element: its
  /// label, hint and helper are read from it (where [decoration] does not
  /// carry them) and its grade applies. The other arguments are
  /// `TextField`'s.
  TomSecretsPasswordInput({
    super.key,
    this.tomId,
    this.fieldKey,
    this.revealKey,
    this.controller,
    this.focusNode,
    this.decoration = const InputDecoration(),
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.enabled,
    this.readOnly = false,
    this.keyboardType,
    this.textInputAction,
    this.inputFormatters,
    this.maxLength,
    this.style,
    this.autofillHints,
  });

  /// The field's `Field` element (`<section>.<name>Field`), or null for a
  /// field whose texts the caller passes in [decoration].
  final String? tomId;

  /// The `TextField`'s key.
  final Key? fieldKey;

  /// The reveal button's key; default `<fieldKey>-reveal`.
  final Key? revealKey;

  /// The text.
  final TextEditingController? controller;

  /// Its focus.
  final FocusNode? focusNode;

  /// Its label, hint, helper and error; the reveal button goes in front of
  /// its own suffix icon.
  final InputDecoration decoration;

  /// Told on every change.
  final ValueChanged<String>? onChanged;

  /// Told on Enter.
  final ValueChanged<String>? onSubmitted;

  /// Whether it takes the focus when shown.
  final bool autofocus;

  /// Whether it can be used.
  final bool? enabled;

  /// Whether it cannot be edited.
  final bool readOnly;

  /// The keyboard (a number pad for a PIN).
  final TextInputType? keyboardType;

  /// The keyboard's action button.
  final TextInputAction? textInputAction;

  /// Input formatters (digits only, a length).
  final List<TextInputFormatter>? inputFormatters;

  /// The longest text.
  final int? maxLength;

  /// Its text style.
  final TextStyle? style;

  /// Autofill hints (a new password, a one-time code).
  final Iterable<String>? autofillHints;

  @override
  State<TomSecretsPasswordInput> createState() => _PasswordInputState();
}

class _PasswordInputState extends TomState<TomSecretsPasswordInput>
    with WidgetsBindingObserver {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The window lost the focus (another app, the screen locked): masked.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _shown && mounted) {
      setState(() => _shown = false);
    }
  }

  Key? get _revealKey {
    if (widget.revealKey case final key?) return key;
    if (widget.fieldKey case ValueKey<String>(:final value)) {
      return Key('$value-reveal');
    }
    return null;
  }

  void _toggle() => setState(() => _shown = !_shown);

  @override
  Widget buildContent(BuildContext context) {
    final masked = !_shown;
    final own = widget.decoration.suffixIcon;
    final reveal = masked
        ? TomIconButton(
            tomId: 'passwordInput.showIconButton',
            key: _revealKey,
            icon: const Icon(Icons.visibility),
            onPressed: widget.enabled == false
                ? null
                : _actions.trigger('passwordInput.showIconButton', _toggle),
          )
        : TomIconButton(
            tomId: 'passwordInput.hideIconButton',
            key: _revealKey,
            icon: const Icon(Icons.visibility_off),
            onPressed: widget.enabled == false
                ? null
                : _actions.trigger('passwordInput.hideIconButton', _toggle),
          );
    final decoration = widget.decoration.copyWith(
      suffixIcon: own == null
          ? reveal
          : Row(mainAxisSize: MainAxisSize.min, children: [reveal, own]),
    );
    return TomSecretsMaskGuard(
      masked: masked,
      child: switch (widget.tomId) {
        final String id => TomTextField(
          tomId: id,
          key: widget.fieldKey,
          controller: widget.controller,
          focusNode: widget.focusNode,
          obscureText: masked,
          contextMenuBuilder: tomSecretsMaskedContextMenu(masked: masked),
          autocorrect: false,
          enableSuggestions: false,
          autofocus: widget.autofocus,
          enabled: widget.enabled ?? decoration.enabled,
          readOnly: widget.readOnly,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          inputFormatters: widget.inputFormatters,
          maxLength: widget.maxLength,
          style: widget.style,
          autofillHints: widget.autofillHints,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          decoration: decoration,
        ),
        null => TextField(
          key: widget.fieldKey,
          controller: widget.controller,
          focusNode: widget.focusNode,
          obscureText: masked,
          contextMenuBuilder: tomSecretsMaskedContextMenu(masked: masked),
          autocorrect: false,
          enableSuggestions: false,
          autofocus: widget.autofocus,
          enabled: widget.enabled,
          readOnly: widget.readOnly,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          inputFormatters: widget.inputFormatters,
          maxLength: widget.maxLength,
          style: widget.style,
          autofillHints: widget.autofillHints,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          decoration: decoration,
        ),
      },
    );
  }
}
