// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** "Save the passkey for … in": the vault a new passkey goes into
/// when no vault holds its site (tsm_ux1), on the desktop (a passkey the
/// macOS AutoFill provider made) and the phone (Credential Manager).
library;

import 'package:flutter/material.dart';
import 'style.dart' show TomSecretsSpacing;

/// Where a new passkey goes, as Settings says it (tsm_ux1).
const String tomSecretsNewPasskeyRule =
    'A new passkey goes into the vault that holds a login of its site. When '
    'no vault does and more than one may take it, the app asks which one '
    '(nothing is chosen for you); with one vault, it goes there.';

/// Asks which of [vaults] the passkey of [userName] at [rpId] goes into;
/// answers the vault, or null when the user cancels.
Future<String?> tomSecretsChoosePasskeyVault(
  BuildContext context, {
  required String rpId,
  required String? userName,
  required List<String> vaults,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _PasskeyVaultDialog(rpId: rpId, userName: userName, vaults: vaults),
);

class _PasskeyVaultDialog extends StatefulWidget {
  const _PasskeyVaultDialog({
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

class _PasskeyVaultDialogState extends State<_PasskeyVaultDialog> {
  String? _vault;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('tsm-passkey-vault-dialog'),
      title: Text('Save the passkey for ${widget.rpId}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${(widget.userName ?? '').isEmpty ? 'The passkey' : 'The passkey of ${widget.userName}'}'
              ' goes into a new login. No '
              'vault holds a login of this site yet: choose the vault.',
            ),
            const SizedBox(height: TomSecretsSpacing.s),
            RadioGroup<String>(
              groupValue: _vault,
              onChanged: (v) => setState(() => _vault = v),
              child: Column(
                children: [
                  for (final v in widget.vaults)
                    RadioListTile<String>(
                      key: Key('tsm-passkey-vault-$v'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(v),
                      value: v,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: const Key('tsm-passkey-vault-save'),
          onPressed: _vault == null
              ? null
              : () => Navigator.pop(context, _vault),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
