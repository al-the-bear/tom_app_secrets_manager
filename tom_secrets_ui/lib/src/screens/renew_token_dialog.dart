// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Renewing a vault repository's GitHub token from the Keys screen
/// (part-key-rotation §3): GitHub's new-token page opened filled in, the
/// pasted token checked and kept by the service (`token.set`), the result,
/// and the page where the old token is deleted.
library;

import '../widgets/password_input.dart';
import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../ports/desktop_ports.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../state/token_renewal.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart';

/// Shows the renewal of [repository]'s token (`owner/name`), **[D]** kept
/// in [realm] (null: the realm worked in); answers the result, or null when
/// cancelled.
Future<TomSecretsTokenRenewed?> tomSecretsShowRenewTokenDialog(
  BuildContext context,
  String repository, {
  String? device,
  String? realm,
}) => TomDialogs.showDialog<TomSecretsTokenRenewed>(
  context: context,
  barrierDismissible: false,
  builder: (_) => TomSecretsRenewTokenDialog(
    repository: repository,
    device: device ?? Platform.localHostname,
    realm: realm,
  ),
);

/// The renewal dialog of one repository's token.
class TomSecretsRenewTokenDialog extends TomStatefulWidget {
  /// The dialog for [repository] on [device].
  TomSecretsRenewTokenDialog({
    required this.repository,
    required this.device,
    this.realm,
    super.key,
  });

  /// **[D]** The realm the token is kept in, or null for the realm worked
  /// in.
  final String? realm;

  /// The repository (`owner/name`).
  final String repository;

  /// This machine's name, in the token's name and description.
  final String device;

  @override
  State<TomSecretsRenewTokenDialog> createState() => _RenewState();
}

class _RenewState extends TomState<TomSecretsRenewTokenDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _token = TextEditingController();
  int _days = 90;
  bool _opened = false;
  bool _running = false;

  /// Why the last check failed.
  TomSecretsTextRef? _error;

  /// A page could not be opened here (its address went to the clipboard).
  bool _notOpened = false;
  TomSecretsTokenRenewed? _done;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  // The new token's name and description, worded in the dialog's scope.
  late final TomTexts _texts = widget.constructionScope.runInScope(
    TomTexts.new,
  );

  Uri get _newTokenUrl => tomSecretsNewTokenUrl(
    repositories: [widget.repository],
    device: widget.device,
    expiresInDays: _days,
    texts: _texts,
  );

  Future<void> _open(Uri url) async {
    final open = context.read<TomSecretsHost>().openUrl;
    if (open == null || !await open(url)) {
      await Clipboard.setData(ClipboardData(text: '$url'));
      if (mounted) {
        setState(() {
          _error = null;
          _notOpened = true;
        });
      }
    }
    if (mounted) setState(() => _opened = true);
  }

  Future<void> _send() async {
    setState(() {
      _running = true;
      _error = null;
      _notOpened = false;
    });
    final c = context.read<TomSecretsServiceConnection>();
    try {
      final done = await tomSecretsRenewToken(
        c,
        repository: widget.repository,
        token: _token.text.trim(),
        realm: widget.realm,
      );
      _token.clear();
      await c.refreshStatus();
      if (mounted) setState(() => _done = done);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final done = _done;
    final theme = Theme.of(context);
    return TomAlertDialog(
      tomId: 'renewToken.renewDialog',
      params: {'repository': widget.repository},
      key: const Key('tsm-renew'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: done == null ? _form(theme) : _result(theme, done),
        ),
      ),
      actions: done == null
          ? [
              TomTextButton(
                tomId: 'common.cancelButton',
                onPressed: _running
                    ? null
                    : _actions.trigger(
                        'common.cancelButton',
                        () => Navigator.pop(context),
                      ),
              ),
              TomFilledButton(
                tomId: 'renewToken.form.sendButton',
                key: const Key('tsm-renew-send'),
                params: {'running': _running},
                onPressed: _running || _token.text.trim().isEmpty
                    ? null
                    : _actions.trigger('renewToken.form.sendButton', _send),
              ),
            ]
          : [
              TomFilledButton(
                tomId: 'renewToken.result.doneButton',
                key: const Key('tsm-renew-done'),
                onPressed: _actions.trigger(
                  'renewToken.result.doneButton',
                  () => Navigator.pop(context, done),
                ),
              ),
            ],
    );
  }

  Widget _form(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      TomText(tomId: 'renewToken.form.makeTokenText'),
      SizedBox(height: TomSecretsSpacing.s),
      Row(
        children: [
          Expanded(
            child: TomDropdownButtonFormField<int>(
              tomId: 'renewToken.form.expirySelect',
              key: const Key('tsm-renew-days'),
              value: _days,
              items: [
                for (final d in tomSecretsTokenExpiryDays)
                  TomDropdownMenuItem(
                    tomId: 'renewToken.form.daysOption',
                    params: {'days': d},
                    value: d,
                    child: TomText(
                      tomId: 'renewToken.form.daysOption',
                      params: {'days': d},
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _days = v!),
            ),
          ),
          SizedBox(width: TomSecretsSpacing.m),
          TomOutlinedButton(
            tomId: 'renewToken.form.openButton',
            key: const Key('tsm-renew-open'),
            icon: const Icon(Icons.open_in_new),
            onPressed: _actions.trigger(
              'renewToken.form.openButton',
              () => _open(_newTokenUrl),
            ),
          ),
        ],
      ),
      SizedBox(height: TomSecretsSpacing.s),
      TomText(
        tomId: 'renewToken.form.selectRepositoryText',
        params: {'name': widget.repository.split('/').last},
        style: theme.textTheme.bodySmall,
      ),
      SizedBox(height: TomSecretsSpacing.m),
      TomText(tomId: 'renewToken.form.pasteTokenText'),
      SizedBox(height: TomSecretsSpacing.s),
      TomSecretsPasswordInput(
        tomId: 'renewToken.form.tokenField',
        fieldKey: const Key('tsm-renew-token'),
        controller: _token,
        onChanged: (_) => setState(() {}),
        // GitHub's token prefix (data), until its page was opened.
        decoration: InputDecoration(
          helperText: _opened ? null : 'github_pat_…',
        ),
      ),
      if (_error != null || _notOpened) ...[
        SizedBox(height: TomSecretsSpacing.s),
        TomSecretsErrorText(
          tomSecretsText(
            _error ?? tomSecretsRef('renewToken.form.notOpenedMessage'),
          ),
          textKey: const Key('tsm-renew-error'),
        ),
      ],
    ],
  );

  Widget _result(ThemeData theme, TomSecretsTokenRenewed done) => Column(
    key: const Key('tsm-renew-result'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      // The state layer's description of the new token.
      Text(tomSecretsText(done.description)),
      SizedBox(height: TomSecretsSpacing.m),
      TomText(tomId: 'renewToken.result.deleteOldText'),
      Align(
        alignment: Alignment.centerLeft,
        child: TomTextButton(
          tomId: 'renewToken.result.tokenListButton',
          key: const Key('tsm-renew-delete-old'),
          icon: const Icon(Icons.open_in_new),
          onPressed: _actions.trigger(
            'renewToken.result.tokenListButton',
            () => _open(Uri.parse(tomSecretsTokenListPage)),
          ),
        ),
      ),
    ],
  );
}
