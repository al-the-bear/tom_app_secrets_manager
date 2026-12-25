// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The guide to a server machine's own GitHub token (protocol.md 6.14):
/// what to create (named `tsm-<host>`, exactly the repositories its layout
/// gives it, Contents read-only for a read-only server, an expiry), GitHub's
/// new fine-grained token page opened prefilled, the pasted token checked
/// by the service and kept in the server's key file, and what the check
/// found. Pairing › "This is a server", "Make it a server…", a server's
/// "Renew its token…" and the Keys screen open it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsServerTokenGuide;

import '../ports/desktop_ports.dart';
import '../state/server_token.dart';
import '../state/text_ref.dart';
import '../state/token_renewal.dart' show tomSecretsTokenExpiryDays;
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart' show TomSecretsSpacing;
import 'gate_screens.dart' show tomSecretsDescribeAdminError;

/// The token the dialog checked: the token itself (for a pairing's bundle)
/// and what the service found.
typedef TomSecretsServerTokenChosen = ({
  String token,
  bool allowWrite,
  TomSecretsServerTokenKept kept,
});

/// Opens the guide for the server [host], whose token must reach
/// [repositories] and only read when [readOnly]. [keep] checks a pasted
/// token (and writes it, unless the caller only checks): it throws
/// [TomSecretsAdminException] for a token the service refuses. Answers the
/// token chosen, or null when cancelled.
Future<TomSecretsServerTokenChosen?> showTomSecretsServerTokenDialog(
  BuildContext context, {
  required String host,
  required List<String> repositories,
  required bool readOnly,
  required Future<TomSecretsServerTokenKept> Function(
    String token,
    bool allowWrite,
  )
  keep,
}) => TomDialogs.showDialog<TomSecretsServerTokenChosen>(
  context: context,
  barrierDismissible: false,
  builder: (_) => TomSecretsServerTokenDialog(
    host: host,
    repositories: repositories,
    readOnly: readOnly,
    keep: keep,
  ),
);

/// The dialog of [showTomSecretsServerTokenDialog].
class TomSecretsServerTokenDialog extends TomStatefulWidget {
  /// The guide for [host].
  TomSecretsServerTokenDialog({
    super.key,
    required this.host,
    required this.repositories,
    required this.readOnly,
    required this.keep,
  });

  /// The server machine.
  final String host;

  /// The repositories the token must reach.
  final List<String> repositories;

  /// Whether the server is read-only.
  final bool readOnly;

  /// Checks (and keeps) a token.
  final Future<TomSecretsServerTokenKept> Function(
    String token,
    bool allowWrite,
  )
  keep;

  @override
  State<TomSecretsServerTokenDialog> createState() => _ServerTokenState();
}

class _ServerTokenState extends TomState<TomSecretsServerTokenDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _token = TextEditingController();
  int _days = 366;
  bool _running = false;
  bool _askWrite = false;
  TomSecretsTextRef? _error;
  bool _notOpened = false;
  TomSecretsServerTokenChosen? _done;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  TomSecretsServerTokenGuide get _guide => TomSecretsServerTokenGuide(
    host: widget.host,
    repositories: widget.repositories,
    readOnly: widget.readOnly,
    expiresInDays: _days,
  );

  Future<void> _open() async {
    final url = _guide.newTokenPage;
    final open = context.read<TomSecretsHost>().openUrl;
    if (open == null || !await open(url)) {
      await Clipboard.setData(ClipboardData(text: '$url'));
      if (mounted) setState(() => _notOpened = true);
    }
  }

  Future<void> _check({bool allowWrite = false}) async {
    final token = _token.text.trim();
    setState(() {
      _running = true;
      _error = null;
      _askWrite = false;
    });
    try {
      final kept = await widget.keep(token, allowWrite);
      _token.clear();
      if (mounted) {
        setState(
          () => _done = (token: token, allowWrite: allowWrite, kept: kept),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _askWrite = e.details['problem'] == 'token_writes';
        _error =
            tomSecretsServerTokenProblem(e) ?? tomSecretsDescribeAdminError(e);
      });
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final done = _done;
    return TomAlertDialog(
      tomId: 'serverToken.tokenDialog',
      params: {'device': widget.host},
      key: const Key('tsm-server-token'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: done == null ? _form(context) : _result(context, done.kept),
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
              if (_askWrite)
                TomOutlinedButton(
                  tomId: 'serverToken.form.useAnywayButton',
                  key: const Key('tsm-server-token-anyway'),
                  onPressed: _running
                      ? null
                      : _actions.trigger(
                          'serverToken.form.useAnywayButton',
                          () => unawaited(_check(allowWrite: true)),
                        ),
                ),
              TomFilledButton(
                tomId: 'serverToken.form.checkButton',
                key: const Key('tsm-server-token-check'),
                params: {'running': _running},
                onPressed: _running || _token.text.trim().isEmpty
                    ? null
                    : _actions.trigger(
                        'serverToken.form.checkButton',
                        () => unawaited(_check()),
                      ),
              ),
            ]
          : [
              TomFilledButton(
                tomId: 'serverToken.result.doneButton',
                key: const Key('tsm-server-token-done'),
                onPressed: _actions.trigger(
                  'serverToken.result.doneButton',
                  () => Navigator.pop(context, done),
                ),
              ),
            ],
    );
  }

  Widget _form(BuildContext context) {
    final theme = Theme.of(context);
    final guide = _guide;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'serverToken.form.whyText',
          params: {'device': widget.host, 'name': guide.name},
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomText(
          tomId: 'serverToken.form.repositoriesText',
          params: {'repositories': widget.repositories},
          key: const Key('tsm-server-token-repositories'),
        ),
        TomText(
          tomId: 'serverToken.form.permissionsText',
          params: {'readOnly': widget.readOnly},
          key: const Key('tsm-server-token-permissions'),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomDropdownButtonFormField<int>(
          tomId: 'serverToken.form.expirySelect',
          key: const Key('tsm-server-token-days'),
          value: _days,
          items: [
            for (final d in tomSecretsTokenExpiryDays)
              TomDropdownMenuItem(
                tomId: 'serverToken.form.daysOption',
                params: {'days': d},
                value: d,
                child: TomText(
                  tomId: 'serverToken.form.daysOption',
                  params: {'days': d},
                ),
              ),
          ],
          onChanged: _running
              ? null
              : (d) => setState(() => _days = d ?? _days),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TomOutlinedButton(
            tomId: 'serverToken.form.openButton',
            key: const Key('tsm-server-token-open'),
            onPressed: _actions.trigger(
              'serverToken.form.openButton',
              () => unawaited(_open()),
            ),
          ),
        ),
        TomText(
          tomId: 'serverToken.form.onGitHubText',
          params: {
            'name': guide.name,
            'owner': guide.owner,
            'repositories': widget.repositories,
            'readOnly': widget.readOnly,
          },
          style: theme.textTheme.bodySmall,
        ),
        if (_notOpened)
          TomText(
            tomId: 'serverToken.form.copiedText',
            key: const Key('tsm-server-token-copied'),
            style: theme.textTheme.bodySmall,
          ),
        SizedBox(height: TomSecretsSpacing.s),
        TomSecretsPasswordInput(
          tomId: 'serverToken.form.tokenField',
          fieldKey: const Key('tsm-server-token-field'),
          controller: _token,
          enabled: !_running,
          onChanged: (_) => setState(() {}),
        ),
        if (_error case final error?)
          TomSecretsErrorText(
            tomSecretsText(error),
            key: const Key('tsm-server-token-error'),
          ),
        if (_askWrite)
          TomText(
            tomId: 'serverToken.form.useAnywayText',
            key: const Key('tsm-server-token-ask-write'),
          ),
      ],
    );
  }

  Widget _result(BuildContext context, TomSecretsServerTokenKept kept) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'serverToken.result.reachText',
          key: const Key('tsm-server-token-reach'),
          params: {
            'name': _guide.name,
            'repositories': kept.repositories,
            'readOnly': kept.readOnly,
            'until': kept.expires?.toLocal().toIso8601String().substring(0, 10),
            'kept': kept.version != null,
          },
        ),
        if (kept.beyond.isNotEmpty)
          TomText(
            tomId: 'serverToken.result.beyondText',
            key: const Key('tsm-server-token-beyond'),
            params: {'repositories': kept.beyond},
            style: TextStyle(color: theme.colorScheme.tertiary),
          ),
        if (widget.readOnly && !kept.readOnly)
          TomText(
            tomId: 'serverToken.result.writesText',
            key: const Key('tsm-server-token-writes'),
            style: TextStyle(color: theme.colorScheme.tertiary),
          ),
      ],
    );
  }
}
