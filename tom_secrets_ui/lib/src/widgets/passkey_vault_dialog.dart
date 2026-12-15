// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** "Save the passkey for … in": the vault a new passkey goes into
/// when no vault holds its site (tsm_ux1), on the desktop (a passkey the
/// macOS AutoFill provider made) and the phone (Credential Manager).
library;

import 'package:flutter/material.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import 'actions.dart';
import 'style.dart' show TomSecretsSpacing;

/// Where a new passkey goes, as Settings says it (tsm_ux1).
// The phone's Settings still read it (tsm_i18n10).
const String tomSecretsNewPasskeyRule =
    'A new passkey goes into the vault that holds a login of its site. When '
    'no vault does and more than one may take it, the app asks which one '
    '(nothing is chosen for you); with one vault, it goes there.';

/// Asks which of [vaults] the passkey of [userName] at [rpId] goes into;
/// answers the vault, or null when the user cancels.
///
/// The dialog reads the section `passkeyVault` under [scope], by default
/// the scope of the Tom widget above [context] (`tomSecretsScopeOf`); a
/// caller outside `tom_secrets_ui`'s screens passes the scope it mounts
/// the package under.
Future<String?> tomSecretsChoosePasskeyVault(
  BuildContext context, {
  required String rpId,
  required String? userName,
  required List<String> vaults,
  TomScope? scope,
}) {
  final at = scope ?? tomSecretsScopeOf(context);
  return showDialog<String>(
    context: context,
    builder: (_) => at.runInScope(
      () => _PasskeyVaultDialog(rpId: rpId, userName: userName, vaults: vaults),
    ),
  );
}

class _PasskeyVaultDialog extends TomStatefulWidget {
  _PasskeyVaultDialog({
    required this.rpId,
    required this.userName,
    required this.vaults,
  });

  final String rpId;
  final String? userName;
  final List<String> vaults;

  @override
  State<_PasskeyVaultDialog> createState() => _PasskeyVaultDialogState();
}

class _PasskeyVaultDialogState extends TomState<_PasskeyVaultDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  String? _vault;

  @override
  Widget buildContent(BuildContext context) {
    final userName = widget.userName;
    return TomAlertDialog(
      tomId: 'passkeyVault.saveDialog',
      params: {'site': widget.rpId},
      key: const Key('tsm-passkey-vault-dialog'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(
              tomId: 'passkeyVault.introText',
              params: {'userName': (userName ?? '').isEmpty ? null : userName},
            ),
            SizedBox(height: TomSecretsSpacing.s),
            RadioGroup<String>(
              groupValue: _vault,
              onChanged: (v) => setState(() => _vault = v),
              child: Column(
                children: [
                  // The vaults' names are data: no text of the resources.
                  for (final v in widget.vaults)
                    tomSecretsGraded(
                      context,
                      'passkeyVault.vaultRadio',
                      () => RadioListTile<String>(
                        key: Key('tsm-passkey-vault-$v'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(v),
                        value: v,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'passkeyVault.notNowButton',
          onPressed: _actions.trigger(
            'passkeyVault.notNowButton',
            () => Navigator.pop(context),
          ),
        ),
        TomFilledButton(
          tomId: 'common.saveButton',
          key: const Key('tsm-passkey-vault-save'),
          onPressed: _vault == null
              ? null
              : _actions.trigger(
                  'common.saveButton',
                  () => Navigator.pop(context, _vault),
                ),
        ),
      ],
    );
  }
}
