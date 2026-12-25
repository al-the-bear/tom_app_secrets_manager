// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What the Android Autofill service's unlock shows once the vaults are
/// open (part-os-integration, DP-175): it looks the request's logins up,
/// hands them to the service as datasets and ends; with none it says so.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        tomSecretsRef,
        TomSecretsActions,
        TomSecretsSpacing,
        TomSecretsTextRef,
        tomSecretsChoosePasskeyVault,
        tomSecretsText,
        tomSecretsUiScope;

import 'mobile_autofill.dart';
import 'mobile_engine.dart';
import 'mobile_passkeys.dart';

/// The answer to the service's request, after the unlock.
class TomSecretsAutofillAnswer extends TomStatefulWidget {
  /// The answer from [engine]'s vaults to [platform]'s request, package
  /// matches checked with [links].
  TomSecretsAutofillAnswer({
    super.key,
    required this.engine,
    required this.platform,
    required this.links,
  });

  final TomSecretsMobileEngine engine;
  final TomSecretsAutofillUnlockPlatform platform;
  final TomSecretsAssetLinks links;

  @override
  State<TomSecretsAutofillAnswer> createState() => _AnswerState();
}

class _AnswerState extends TomState<TomSecretsAutofillAnswer> {
  TomSecretsTextRef? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_answer());
  }

  Future<void> _answer() async {
    final request = await widget.platform.request();
    final stores = widget.engine.autofillStores;
    final logins = stores == null
        ? const <TomSecretsAutofillLogin>[]
        : await widget.links.check(
            tomSecretsAutofillLogins(stores, request),
            request,
          );
    if (logins.isEmpty) {
      if (mounted) {
        setState(
          () => _message = tomSecretsRef(
            'autofill.answer.noLoginMessage',
            params: {'target': request.target},
          ),
        );
      }
      return;
    }
    await widget.platform.done(logins);
  }

  @override
  Widget buildContent(BuildContext context) => _message == null
      ? const Scaffold(body: Center(child: CircularProgressIndicator()))
      : TomSecretsAutofillMessage(
          message: _message!,
          onClose: widget.platform.cancel,
        );
}

/// **[C]** The answer to the passkey provider's request after the unlock
/// (DP-120): a sign-in signed, a new passkey made and kept in a vault, or
/// the passkeys a sign-in may use; a refusal is shown, Close ends it.
class TomSecretsPasskeyAnswer extends TomStatefulWidget {
  /// The answer from [engine]'s vaults to [platform]'s request.
  TomSecretsPasskeyAnswer({
    super.key,
    required this.engine,
    required this.platform,
    required this.answerer,
  });

  final TomSecretsMobileEngine engine;
  final TomSecretsPasskeyUnlockPlatform platform;
  final TomSecretsPasskeyAnswerer answerer;

  @override
  State<TomSecretsPasskeyAnswer> createState() => _PasskeyAnswerState();
}

class _PasskeyAnswerState extends TomState<TomSecretsPasskeyAnswer> {
  TomSecretsPasskeyRefusal? _refused;

  @override
  void initState() {
    super.initState();
    unawaited(_answer());
  }

  Future<void> _answer() async {
    final request = await widget.platform.request();
    final Map<String, Object?> answer;
    try {
      answer = await widget.answerer.respond(
        request,
        widget.engine.autofillStores,
        (passkey) => widget.engine.keepPasskey(
          passkey,
          choose: (vaults) async => mounted
              ? tomSecretsChoosePasskeyVault(
                  context,
                  rpId: passkey.relyingParty,
                  userName: passkey.userName,
                  vaults: vaults,
                  scope: tomSecretsUiScope,
                )
              : null,
        ),
      );
    } on TomSecretsPasskeyRefusal catch (refusal) {
      if (mounted) setState(() => _refused = refusal);
      return;
    }
    await widget.platform.done(answer);
  }

  @override
  Widget buildContent(BuildContext context) {
    final refused = _refused;
    return refused == null
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : TomSecretsAutofillMessage(
            message: refused.text,
            onClose: () => widget.platform.fail(refused),
          );
  }
}

/// A message of the service's unlock with Close (it ends without filling).
class TomSecretsAutofillMessage extends TomStatelessWidget {
  /// [message] (a text of this package, or a literal), [onClose] ends it.
  TomSecretsAutofillMessage({
    super.key,
    required this.message,
    required this.onClose,
  });

  /// The unlock started on a phone that is not set up: open the app first.
  TomSecretsAutofillMessage.notSetUp({super.key, required this.onClose})
    : message = tomSecretsRef('autofill.unlock.notSetUpMessage');

  final TomSecretsTextRef message;
  final Future<void> Function() onClose;

  @override
  Widget buildContent(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline_rounded, size: 40),
            SizedBox(height: TomSecretsSpacing.m),
            Text(
              tomSecretsText(message),
              key: const Key('tsm-autofill-message'),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: TomSecretsSpacing.l),
            TomFilledButton(
              tomId: 'autofill.message.closeButton',
              key: const Key('tsm-autofill-close'),
              onPressed: TomSecretsActions().trigger(
                'autofill.message.closeButton',
                onClose,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Cancel at the unlock of the Autofill service or of the passkey
/// provider: [onCancel] ends it without an answer.
class TomSecretsAutofillUnlockCancel extends TomStatelessWidget {
  /// The button; [onCancel] ends the unlock.
  TomSecretsAutofillUnlockCancel({super.key, required this.onCancel});

  final Future<void> Function() onCancel;

  @override
  Widget buildContent(BuildContext context) => TomTextButton(
    tomId: 'autofill.unlock.cancelButton',
    key: const Key('tsm-autofill-unlock-cancel'),
    onPressed: TomSecretsActions().trigger(
      'autofill.unlock.cancelButton',
      onCancel,
    ),
  );
}
