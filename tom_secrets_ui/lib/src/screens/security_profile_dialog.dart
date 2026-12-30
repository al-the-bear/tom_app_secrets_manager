// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Security profile…" (protocol.md 6.12): `production`, `dev-server` or
/// `dev-workstation` for a device, or for a server group whose members
/// take it (6.28); a development profile with the master password typed
/// again. Answers the profile and the password.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/style.dart';

/// The security profile dialog; pops `({String profile, String password})`.
class TomSecretsSecurityProfileDialog extends TomStatefulWidget {
  /// The dialog for [device] (a server group's id with [group]), [profile]
  /// chosen first.
  TomSecretsSecurityProfileDialog({
    required this.device,
    required this.profile,
    this.group = false,
    super.key,
  });

  /// The device, or the group with [group].
  final String device;

  /// The profile chosen first.
  final String profile;

  /// Whether [device] names a server group: its members take the profile.
  final bool group;

  @override
  State<TomSecretsSecurityProfileDialog> createState() => _State();
}

class _State extends TomState<TomSecretsSecurityProfileDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late String _chosen = widget.profile;
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: widget.group
        ? tomSecretsId('pairing.securityProfile.groupProfileDialog')
        : tomSecretsId('pairing.securityProfile.profileDialog'),
    params: {'device': widget.device, 'group': widget.device},
    key: const Key('tsm-security-profile'),
    content: SizedBox(
      width: 540,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.group) ...[
            TomText(
              tomId: 'pairing.securityProfile.groupText',
              params: {'group': widget.device},
            ),
            SizedBox(height: TomSecretsSpacing.s),
          ],
          RadioGroup<String>(
            groupValue: _chosen,
            onChanged: (v) => setState(() => _chosen = v ?? _chosen),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The profiles by their names (data), each with its
                // description.
                for (final (id, tomId) in [
                  (
                    'production',
                    tomSecretsId('pairing.securityProfile.productionRadio'),
                  ),
                  (
                    'dev-server',
                    tomSecretsId('pairing.securityProfile.devServerRadio'),
                  ),
                  (
                    'dev-workstation',
                    tomSecretsId('pairing.securityProfile.devWorkstationRadio'),
                  ),
                ])
                  TomRadioListTile<String>(
                    tomId: tomId,
                    params: {'profile': id},
                    key: Key('tsm-security-profile-$id'),
                    value: id,
                    dense: true,
                  ),
              ],
            ),
          ),
          if (_chosen != 'production') ...[
            SizedBox(height: TomSecretsSpacing.s),
            TomText(tomId: 'pairing.securityProfile.developmentText'),
            TomSecretsPasswordInput(
              tomId: 'pairing.securityProfile.passwordField',
              fieldKey: const Key('tsm-security-profile-password'),
              controller: _password,
            ),
          ],
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.of(context).pop(),
        ),
      ),
      TomFilledButton(
        tomId: 'pairing.securityProfile.setButton',
        key: const Key('tsm-security-profile-go'),
        onPressed: _actions.trigger(
          'pairing.securityProfile.setButton',
          () =>
              Navigator.of(context)
                  .pop((profile: _chosen, password: _password.text)),
        ),
      ),
    ],
  );
}
