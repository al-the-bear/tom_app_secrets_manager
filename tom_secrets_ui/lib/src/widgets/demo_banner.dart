// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The banner of the public demo vault: wherever one is open, the app says
/// that anything stored there is public, and offers "Reset the demo vault"
/// (store publishing, D8); on a desktop whose primary is the demo vault,
/// also "Leave the demo vault": back to the First run in one step.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../ports/service_host.dart';
import '../state/demo_vault.dart';
import '../state/service_choice.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart' show tomSecretsId;
import 'actions.dart';
import 'set_up_again.dart' show tomSecretsMoveSetupAside;

/// The open vaults of [session] that are demo vaults.
List<String> tomSecretsOpenDemoVaults(TomSecretsSession session) => [
  for (final v in session.vaults)
    if (tomSecretsIsDemoVault(v.location)) v.store,
];

/// Whether [session] holds a demo vault open.
bool tomSecretsShowsDemoVault(TomSecretsSession session) =>
    tomSecretsOpenDemoVaults(session).isNotEmpty;

/// Whether this machine may leave its demo vault here: the host moves a
/// setup aside ([TomSecretsHost.leaveDemo]), the primary is a demo vault,
/// and the service is this machine's (not a remote one).
bool tomSecretsMayLeaveDemo(BuildContext context) {
  if (context.read<TomSecretsHost>().leaveDemo == null) return false;
  final choice = context.read<TomSecretsServiceChoice?>();
  if (choice?.current.remoteId != null) return false;
  final session = context.watch<TomSecretsSession>();
  return tomSecretsIsDemoVault(session.vaults.firstOrNull?.location);
}

/// "Leave the demo vault": asks, stops the service (a service running on
/// its own too, which the question says), moves this machine's demo setup
/// aside ([TomSecretsHost.leaveDemo]) and attaches again, which finds the
/// machine not set up: the First run opens. The demo vault stays on GitHub.
Future<void> tomSecretsLeaveDemo(BuildContext context) async {
  final leave = context.read<TomSecretsHost>().leaveDemo;
  // The notices in the words of the screen it was asked from.
  final texts = tomSecretsInScopeOf(context, TomTexts.new);
  if (leave == null) return;
  final standalone =
      context.read<TomSecretsServiceChoice?>()?.current ==
      TomSecretsServiceKind.local;
  final sure = await TomDialogs.showDialog<bool>(
    context: context,
    builder: (context) {
      final actions = TomSecretsActions();
      return TomAlertDialog(
        tomId: 'demo.leaveDialog',
        content: TomText(
          tomId: 'demo.leaveText',
          params: {'standalone': standalone},
        ),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: actions.trigger(
              'common.cancelButton',
              () => Navigator.pop(context, false),
            ),
          ),
          TomFilledButton(
            tomId: 'demo.leaveConfirmButton',
            key: const Key('tsm-demo-leave-confirm'),
            onPressed: actions.trigger(
              'demo.leaveConfirmButton',
              () => Navigator.pop(context, true),
            ),
          ),
        ],
      );
    },
  );
  if (sure != true || !context.mounted) return;
  await tomSecretsMoveSetupAside(
    context,
    kind: 'demo-leave',
    move: leave,
    done: (aside) =>
        texts.text('demo.leftMessage.text', params: {'aside': aside}),
    failed: (error) =>
        texts.text('demo.notLeftMessage.text', params: {'error': error}),
  );
}

/// The [TomSecretsDemoBanner.hintId] of a phone, whose demo is left in
/// Settings › Set this device up again (the mobile shell).
final String tomSecretsPhoneDemoHintId = tomSecretsId(
  'shell.demo.phoneHintText',
);

/// "Demo vault: anything you store here is public." [hintId] says how to
/// leave it on this device; "Reset the demo vault" puts its demo entries
/// back, after asking.
class TomSecretsDemoBanner extends TomStatefulWidget {
  /// The banner, with the text [hintId] after the warning.
  TomSecretsDemoBanner({super.key, this.hintId});

  /// The id of the `Text` element (its `label`) that says how to leave the
  /// demo here, in the scope the banner is constructed in; or null.
  final String? hintId;

  @override
  State<TomSecretsDemoBanner> createState() => _DemoBannerState();
}

class _DemoBannerState extends TomState<TomSecretsDemoBanner> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  bool _resetting = false;

  Future<void> _reset() async {
    final session = context.read<TomSecretsSession>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'demo.resetDialog',
        content: TomText(tomId: 'demo.resetText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _actions.trigger(
              'common.cancelButton',
              () => Navigator.pop(context, false),
            ),
          ),
          TomFilledButton(
            tomId: 'demo.resetConfirmButton',
            key: const Key('tsm-demo-reset-confirm'),
            onPressed: _actions.trigger(
              'demo.resetConfirmButton',
              () => Navigator.pop(context, true),
            ),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _resetting = true);
    try {
      for (final store in tomSecretsOpenDemoVaults(session)) {
        await session.resetDemoVault(store);
      }
      tomShowNotice(
        messenger,
        kind: 'demo-reset',
        message: _texts.text('demo.resetDoneMessage.text'),
      );
    } on Object catch (e) {
      tomShowNotice(
        messenger,
        kind: 'demo-reset',
        message: _texts.text('demo.notResetMessage.text', params: {'error': e}),
      );
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hintId = widget.hintId;
    final hint = hintId == null
        ? null
        : TomCtr.text(TomCtr.resolvePath(hintId, TomScope.current), 'label');
    return MaterialBanner(
      key: const Key('tsm-demo-banner'),
      dividerColor: Colors.transparent,
      backgroundColor: scheme.errorContainer,
      leading: Icon(Icons.public_rounded, color: scheme.error),
      content: TomText(
        tomId: 'demo.warningText',
        params: {'hint': hint},
        style: TextStyle(color: scheme.onErrorContainer),
      ),
      actions: [
        TomTextButton(
          tomId: 'demo.resetButton',
          key: const Key('tsm-demo-reset'),
          onPressed: _resetting
              ? null
              : _actions.trigger('demo.resetButton', _reset),
        ),
        if (tomSecretsMayLeaveDemo(context))
          TomTextButton(
            tomId: 'demo.leaveButton',
            key: const Key('tsm-demo-leave'),
            onPressed: _resetting
                ? null
                : _actions.trigger(
                    'demo.leaveButton',
                    () => tomSecretsLeaveDemo(context),
                  ),
          ),
      ],
    );
  }
}
