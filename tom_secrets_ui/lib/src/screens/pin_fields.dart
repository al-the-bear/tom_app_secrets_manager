// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The quick-unlock PIN (part-app, Unlocking; protocol.md 6.4): the form
/// that takes a PIN (at least 6 characters, letters allowed), the step the
/// gate shows after an unlock with the master password, and the dialog
/// Settings › Unlock sets and changes it with.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart' show TomSecretsSpacing;
import 'gate_screens.dart'
    show TomSecretsGateCard, tomSecretsDescribeAdminError;

/// The fewest characters of a PIN (the service checks it too).
const int tomSecretsPinMinLength = 6;

/// Why a PIN is not taken as a new PIN.
enum TomSecretsPinProblem {
  /// Shorter than [tomSecretsPinMinLength] characters.
  tooShort,

  /// Typed twice, differently.
  differ,
}

/// Why [pin] is not taken as a new PIN ([confirm]: typed again), or null.
TomSecretsPinProblem? tomSecretsPinProblem(String pin, {String? confirm}) {
  if (pin.runes.length < tomSecretsPinMinLength) {
    return TomSecretsPinProblem.tooShort;
  }
  if (confirm != null && confirm != pin) return TomSecretsPinProblem.differ;
  return null;
}

/// A PIN field, with a second one to type it again when [confirm].
class TomSecretsPinFields extends TomStatefulWidget {
  /// Fields keyed `<keyPrefix>` and `<keyPrefix>-confirm`; [onSubmit] gets
  /// a PIN that passed [tomSecretsPinProblem].
  TomSecretsPinFields({
    super.key,
    required this.keyPrefix,
    required this.onSubmit,
    this.confirm = true,
    this.again = false,
    this.busy = false,
  });

  /// The keys' prefix.
  final String keyPrefix;

  /// Called with the PIN.
  final ValueChanged<String> onSubmit;

  /// Whether the PIN is typed twice.
  final bool confirm;

  /// Whether the PIN is typed once more to unlock with it again (after a
  /// restart): the field is "Your PIN", the button "Unlock with the PIN
  /// again"; else "PIN" and "Save the PIN".
  final bool again;

  /// Whether a save runs.
  final bool busy;

  @override
  State<TomSecretsPinFields> createState() => _PinFieldsState();
}

class _PinFieldsState extends TomState<TomSecretsPinFields> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _pin = TextEditingController();
  final _again = TextEditingController();
  TomSecretsPinProblem? _problem;

  @override
  void dispose() {
    _pin.dispose();
    _again.dispose();
    super.dispose();
  }

  void _submit() {
    final problem = tomSecretsPinProblem(
      _pin.text,
      confirm: widget.confirm ? _again.text : null,
    );
    setState(() => _problem = problem);
    if (problem != null) return;
    final pin = _pin.text;
    _pin.clear();
    _again.clear();
    widget.onSubmit(pin);
  }

  /// The button's action, running [_submit].
  VoidCallback _submitAction() => widget.again
      ? _actions.trigger('pin.fields.unlockAgainButton', _submit)
      : _actions.trigger('pin.fields.saveButton', _submit);

  @override
  Widget buildContent(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: TomSecretsSpacing.s,
    children: [
      TomSecretsPasswordInput(
        tomId: widget.again ? 'pin.fields.yourPinField' : 'pin.fields.pinField',
        fieldKey: Key(widget.keyPrefix),
        controller: _pin,
        autofocus: true,
        onSubmitted: (_) => widget.confirm ? null : _submitAction()(),
      ),
      if (widget.confirm)
        TomSecretsPasswordInput(
          tomId: 'pin.fields.confirmField',
          fieldKey: Key('${widget.keyPrefix}-confirm'),
          controller: _again,
          onSubmitted: (_) => _submitAction()(),
        ),
      if (_problem case final problem?)
        Padding(
          padding: EdgeInsets.only(top: TomSecretsSpacing.s),
          child: TomSecretsErrorText(switch (problem) {
            TomSecretsPinProblem.tooShort => TomCtr.text(
              TomCtr.resolvePath(
                'pin.fields.tooShortMessage',
                widget.constructionScope,
              ),
              'text',
              {'min': tomSecretsPinMinLength},
            ),
            TomSecretsPinProblem.differ => TomCtr.text(
              TomCtr.resolvePath(
                'pin.fields.differMessage',
                widget.constructionScope,
              ),
              'text',
            ),
          }, textKey: Key('${widget.keyPrefix}-problem')),
        ),
      SizedBox(height: TomSecretsSpacing.m),
      if (widget.again)
        TomFilledButton(
          tomId: 'pin.fields.unlockAgainButton',
          key: Key('${widget.keyPrefix}-save'),
          onPressed: widget.busy ? null : _submitAction(),
        )
      else
        TomFilledButton(
          tomId: 'pin.fields.saveButton',
          key: Key('${widget.keyPrefix}-save'),
          onPressed: widget.busy ? null : _submitAction(),
        ),
    ],
  );
}

/// What a PIN does and does not survive, for the user, in English: the
/// wording of the element `pin.step.survivesMessage`, kept for the screens
/// not yet reading their texts from the resources (Settings › Unlock).
const String tomSecretsPinSurvives =
    'The PIN undoes an idle or screen lock. A restart (of the service; on a '
    'phone, of the app), "Lock completely", 5 wrong PINs and 7 days after '
    'the last unlock with the master password end it: then the master '
    'password is asked once, and the PIN again after it. The PIN is kept '
    'nowhere, not even on this device\'s disk.';

/// The PIN step the gate shows after an unlock with the master password
/// ([TomSecretsServiceConnection.pinStep]): a new PIN, or the PIN once
/// more after a restart.
class TomSecretsPinStepScreen extends TomStatefulWidget {
  /// The step.
  TomSecretsPinStepScreen({super.key});

  @override
  State<TomSecretsPinStepScreen> createState() => _PinStepState();
}

class _PinStepState extends TomState<TomSecretsPinStepScreen> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _busy = false;
  String? _error;

  Future<void> _save(String pin) async {
    final c = context.read<TomSecretsServiceConnection>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await c.setQuickPin(pin);
      c.askPin(null);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final rearm = c.pinStep == TomSecretsPinStep.rearm;
    return TomSecretsGateCard(
      titleId: rearm ? 'pin.step.yourPinText' : 'pin.step.choosePinText',
      children: [
        TomText(
          tomId: rearm ? 'pin.step.rearmText' : 'pin.step.chooseText',
          key: const Key('tsm-pin-step-text'),
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomSecretsPinFields(
          keyPrefix: 'tsm-pin-step',
          confirm: !rearm,
          again: rearm,
          busy: _busy,
          onSubmit: (pin) => unawaited(_save(pin)),
        ),
        if (_error != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: TomSecretsErrorText(
              _error!,
              textKey: const Key('tsm-pin-step-error'),
            ),
          ),
        TomTextButton(
          tomId: 'pin.step.notNowButton',
          key: const Key('tsm-pin-step-skip'),
          onPressed: _busy
              ? null
              : _actions.trigger('pin.step.notNowButton', () => c.askPin(null)),
        ),
      ],
    );
  }
}

/// Asks for a new PIN in a dialog (Settings › Unlock) and sets it; answers
/// whether it was set.
Future<bool> tomSecretsSetPinDialog(BuildContext context) async {
  final c = context.read<TomSecretsServiceConnection>();
  final set = await TomDialogs.showDialog<bool>(
    context: context,
    builder: (dialog) => _SetPinDialog(connection: c),
  );
  return set ?? false;
}

class _SetPinDialog extends TomStatefulWidget {
  _SetPinDialog({required this.connection});

  final TomSecretsServiceConnection connection;

  @override
  State<_SetPinDialog> createState() => _SetPinDialogState();
}

class _SetPinDialogState extends TomState<_SetPinDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _busy = false;
  String? _error;

  Future<void> _save(String pin) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.connection.setQuickPin(pin);
      if (mounted) Navigator.of(context).pop(true);
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'pin.setPin.setPinDialog',
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TomSecretsSpacing.s,
        children: [
          TomText(tomId: 'pin.setPin.lengthText'),
          TomSecretsPinFields(
            keyPrefix: 'tsm-pin-dialog',
            busy: _busy,
            onSubmit: (pin) => unawaited(_save(pin)),
          ),
          if (_error != null)
            Padding(
              padding: EdgeInsets.only(top: TomSecretsSpacing.s),
              child: TomSecretsErrorText(
                _error!,
                textKey: const Key('tsm-pin-dialog-error'),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _busy
            ? null
            : _actions.trigger(
                'common.cancelButton',
                () => Navigator.of(context).pop(false),
              ),
      ),
    ],
  );
}
