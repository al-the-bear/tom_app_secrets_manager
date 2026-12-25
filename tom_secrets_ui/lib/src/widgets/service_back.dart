// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The way back from a start-up gate to the service choice (tsm_ux4): on
/// the connection, claim and unlock screens, "Use the app's own service"
/// (with "stop remembering" when the remembered choice led there) and "Use
/// another service…". Nothing where the app has no choice of service (the
/// phone).
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../state/service_choice.dart';
import '../state/text_ref.dart';
import 'actions.dart';
import 'style.dart' show TomSecretsSpacing;

/// "Use the app's own service" and "Use another service…" under a start-up
/// gate.
class TomSecretsServiceBackActions extends TomStatefulWidget {
  /// The actions.
  TomSecretsServiceBackActions({super.key});

  @override
  State<TomSecretsServiceBackActions> createState() =>
      _ServiceBackActionsState();
}

class _ServiceBackActionsState extends TomState<TomSecretsServiceBackActions> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  // Stop remembering the choice that led here (offered, on by default).
  bool _forget = true;
  bool _busy = false;

  Future<void> _run(Future<void> Function() step) async {
    setState(() => _busy = true);
    try {
      await step();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final choice = context.watch<TomSecretsServiceChoice?>();
    if (choice == null) return const SizedBox.shrink();
    final own = choice.ownKind;
    final offerOwn = own != null && choice.current != own;
    final remembered = choice.usingRemembered;
    return Column(
      key: const Key('tsm-gate-back'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: TomSecretsSpacing.m),
        const Divider(),
        if (offerOwn) ...[
          TomOutlinedButton(
            tomId: 'serviceBack.useOwnButton',
            key: const Key('tsm-gate-use-own'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'serviceBack.useOwnButton',
                    () => _run(
                      () => choice.useOwn(
                        forgetRemembered: remembered && _forget,
                      ),
                    ),
                  ),
          ),
          if (remembered)
            TomCheckboxListTile(
              tomId: 'serviceBack.forgetRememberedCheckbox',
              params: {
                'service': tomSecretsText(choice.nameOf(choice.current)),
              },
              key: const Key('tsm-gate-forget-remembered'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _forget,
              onChanged: (v) => setState(() => _forget = v ?? true),
            ),
        ],
        TomTextButton(
          tomId: 'serviceBack.otherServiceButton',
          key: const Key('tsm-gate-other-service'),
          onPressed: _busy
              ? null
              : _actions.trigger(
                  'serviceBack.otherServiceButton',
                  () => _run(choice.back),
                ),
        ),
      ],
    );
  }
}
