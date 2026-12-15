// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// An entry's TOTP code with its countdown (part-app, Screens › Entry
/// editor).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'actions.dart';
import 'style.dart';
import 'selectable.dart' show TomSecretsNoSelect;

/// The current code of [totp] and the seconds left in its period, updated
/// every second; the code is copied through the protected clipboard. Its
/// texts are the section `totpView` under the scope it is constructed in.
class TomSecretsTotpView extends TomStatefulWidget {
  /// The view of [totp].
  TomSecretsTotpView({
    super.key,
    required this.totp,
    required this.clipboard,
    this.clock = DateTime.now,
  });

  /// The TOTP.
  final TomSecretsTotp totp;

  /// The clipboard that clears itself.
  final TomProtectedClipboard clipboard;

  /// The time (a test passes its own).
  final DateTime Function() clock;

  @override
  State<TomSecretsTotpView> createState() => _TomSecretsTotpViewState();
}

class _TomSecretsTotpViewState extends TomState<TomSecretsTotpView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final now = widget.clock();
    final period = widget.totp.period;
    final left = period - (now.millisecondsSinceEpoch ~/ 1000) % period;
    final code = widget.totp.code(now);
    final shown = code.length == 6
        ? '${code.substring(0, 3)} ${code.substring(3)}'
        : code;
    return Row(
      children: [
        // The code never joins a selection (tsm_ux15): its Copy button.
        TomSecretsNoSelect(
          child: Text(
            shown,
            key: const Key('tsm-totp-code'),
            style: tomSecretsMonospace(fontSize: 20),
          ),
        ),
        SizedBox(width: TomSecretsSpacing.m),
        SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(
            key: const Key('tsm-totp-countdown'),
            value: left / period,
            strokeWidth: 3,
          ),
        ),
        SizedBox(width: TomSecretsSpacing.s),
        TomText(tomId: 'totpView.secondsText', params: {'seconds': left}),
        TomIconButton(
          tomId: 'totpView.copyIconButton',
          key: const Key('tsm-totp-copy'),
          icon: const Icon(Icons.copy),
          onPressed: _actions.trigger(
            'totpView.copyIconButton',
            () => unawaited(widget.clipboard.copy(code)),
          ),
        ),
      ],
    );
  }
}
