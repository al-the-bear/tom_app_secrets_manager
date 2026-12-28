// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The admin-breach warning of a server setup (protocol.md 6.11): what
/// anyone with root or administrator rights on the server reads, what stays
/// safe, what limits the damage, stronger when the setup weakens it
/// further; for a measured key release (a Nitro enclave) the reduced
/// warning, the values its grants give. Acknowledged with a checkbox, never
/// by default. Shown by the
/// Pairing screen at "This is a server", "Make it a server…", "Change…"
/// (when vaults are added) and "Security profile…".
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart';

import 'actions.dart';
import 'style.dart' show TomSecretsSpacing;

/// Shows [warning] and answers its acknowledgement by [by] (the record's
/// `adminRisk`), or null when the user cancels. [levelKnown] false: the
/// server has not reported its protection level yet (the warning then
/// assumes [warning]'s).
Future<Map<String, Object?>?> tomSecretsAcknowledgeAdminRisk(
  BuildContext context, {
  required TomSecretsAdminRiskWarning warning,
  required String by,
  bool levelKnown = true,
  TomScope? scope,
}) async {
  final at = scope ?? tomSecretsScopeOf(context);
  final accepted = await showDialog<bool>(
    context: context,
    builder: (_) => at.runInScope(
      () => TomSecretsAdminRiskDialog(warning: warning, levelKnown: levelKnown),
    ),
  );
  if (accepted != true) return null;
  return warning.acknowledgement(by: by, at: DateTime.now());
}

/// The dialog of [tomSecretsAcknowledgeAdminRisk]: Continue stays off until
/// the checkbox is ticked.
class TomSecretsAdminRiskDialog extends TomStatefulWidget {
  /// The dialog for [warning].
  TomSecretsAdminRiskDialog({
    required this.warning,
    this.levelKnown = true,
    super.key,
  });

  /// The warning shown.
  final TomSecretsAdminRiskWarning warning;

  /// Whether the server reported its protection level.
  final bool levelKnown;

  @override
  State<TomSecretsAdminRiskDialog> createState() =>
      _TomSecretsAdminRiskDialogState();
}

class _TomSecretsAdminRiskDialogState
    extends TomState<TomSecretsAdminRiskDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _accepted = false;

  @override
  Widget buildContent(BuildContext context) {
    final w = widget.warning;
    final theme = Theme.of(context);
    return TomAlertDialog(
      tomId: 'adminRisk.riskDialog',
      params: {'host': w.host},
      key: const Key('tsm-admin-risk'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TomText(
                tomId: 'adminRisk.introText',
                params: {
                  'host': w.host,
                  'measured': w.measured,
                  'confidential': w.confidential,
                },
              ),
              SizedBox(height: TomSecretsSpacing.xs),
              if (w.vaults.isEmpty)
                TomText(tomId: 'adminRisk.noVaultText')
              else
                for (final v in w.vaults)
                  // The vault's name is data.
                  Text('• $v', key: Key('tsm-admin-risk-vault-$v')),
              SizedBox(height: TomSecretsSpacing.s),
              TomText(
                tomId: 'adminRisk.levelText',
                params: {
                  'host': w.host,
                  'known': widget.levelKnown,
                  'level': w.protection.id,
                },
              ),
              SizedBox(height: TomSecretsSpacing.s),
              TomText(
                tomId: 'adminRisk.safeText',
                params: {
                  'measured': w.measured,
                  'confidential': w.confidential,
                },
              ),
              SizedBox(height: TomSecretsSpacing.xs),
              TomText(tomId: 'adminRisk.helpsText'),
              SizedBox(height: TomSecretsSpacing.xs),
              TomText(
                tomId: 'adminRisk.measuredText',
                params: {
                  'measured': w.measured,
                  'confidential': w.confidential,
                },
              ),
              if (w.strong) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomText(
                  tomId: 'adminRisk.strongText',
                  key: const Key('tsm-admin-risk-strong'),
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final weakening in w.weakenings)
                  TomText(
                    tomId: 'adminRisk.weakeningText',
                    key: Key('tsm-admin-risk-${weakening.id}'),
                    params: {'kind': weakening.id},
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
              ],
              SizedBox(height: TomSecretsSpacing.s),
              TomCheckboxListTile(
                tomId: 'adminRisk.acceptCheckbox',
                params: {
                  'host': w.host,
                  'measured': w.measured,
                  'confidential': w.confidential,
                },
                key: const Key('tsm-admin-risk-accept'),
                value: _accepted,
                onChanged: (on) => setState(() => _accepted = on ?? false),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          key: const Key('tsm-admin-risk-cancel'),
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.pop(context, false),
          ),
        ),
        TomFilledButton(
          tomId: 'adminRisk.continueButton',
          key: const Key('tsm-admin-risk-continue'),
          onPressed: !_accepted
              ? null
              : _actions.trigger(
                  'adminRisk.continueButton',
                  () => Navigator.pop(context, true),
                ),
        ),
      ],
    );
  }
}
