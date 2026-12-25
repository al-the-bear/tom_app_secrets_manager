// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Sign in with GitHub" (part-key-rotation §3, DP-83, DP-155), on the Keys
/// screen: where this device's GitHub App sign-in stands (`github.app`),
/// naming the App once (its client id, kept in the primary vault so every
/// device learns it), the device flow's code with the page to enter it on,
/// signing out, and the choice of a pasted token instead, with what each
/// means for cutting off a lost device. The service owns and renews the
/// tokens; the app never sees one.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../ports/desktop_ports.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// GitHub's page for registering a new GitHub App.
final Uri tomSecretsNewGitHubAppUrl = Uri.parse(
  'https://github.com/settings/apps/new',
);

/// What the section last reported under its buttons.
enum _Note {
  signedIn,
  signedOut,
  denied,
  expired,
  deviceFlowDisabled,
  badClientId,
  notFinished,
  addressCopied,
}

/// The section of the Keys screen.
class TomSecretsGitHubSignInSection extends TomStatefulWidget {
  /// The section.
  TomSecretsGitHubSignInSection({super.key});

  @override
  State<TomSecretsGitHubSignInSection> createState() => _SignInState();
}

class _SignInState extends TomState<TomSecretsGitHubSignInSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  Map<String, Object?>? _app;
  Map<String, Object?>? _code;
  _Note? _note;

  /// The login [_note] names (signed in), or null.
  Object? _noteLogin;
  TomSecretsTextRef? _error;
  bool _busy = false;
  final _clientId = TextEditingController();
  StreamSubscription<Map<String, Object?>>? _events;

  TomSecretsServiceConnection get _c =>
      context.read<TomSecretsServiceConnection>();

  @override
  void initState() {
    super.initState();
    _events = _c.events.listen((e) {
      if (e['op'] != 'github_sign_in') return;
      final outcome = e['outcome'];
      setState(() {
        _code = null;
        _noteLogin = e['login'];
        _note = switch (outcome) {
          'signed_in' => _Note.signedIn,
          'signed_out' => _Note.signedOut,
          'denied' => _Note.denied,
          'expired' => _Note.expired,
          'device_flow_disabled' => _Note.deviceFlowDisabled,
          'bad_client_id' => _Note.badClientId,
          _ => _Note.notFinished,
        };
      });
      unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    _clientId.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final app = await _c.request('github.app');
      if (mounted) setState(() => _app = app);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _run(Future<void> Function() body) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await body();
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(Uri url) async {
    final open = context.read<TomSecretsHost>().openUrl;
    if (open == null || !await open(url)) {
      await Clipboard.setData(ClipboardData(text: '$url'));
      if (mounted) {
        setState(() => _note = _Note.addressCopied);
      }
    }
  }

  Future<void> _configure() => _run(() async {
    await _c.request('github.app.configure', {
      'clientId': _clientId.text.trim(),
    });
    _clientId.clear();
    await _load();
  });

  Future<void> _signIn() => _run(() async {
    final code = await _c.request('github.signIn');
    if (!mounted) return;
    setState(() {
      _code = code;
      _note = null;
    });
    await Clipboard.setData(ClipboardData(text: '${code['userCode']}'));
    await _open(Uri.parse('${code['verificationUri']}'));
  });

  Future<void> _signOut() => _run(() async {
    await _c.request('github.signOut');
    await _load();
  });

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final app = _app;
    final state = app?['state'] as String?;
    final small = theme.textTheme.bodySmall;
    String? date(Object? iso) => iso is String ? iso.substring(0, 10) : null;
    final section = TomCtr.resolvePath(
      'gitHubSignIn.signInSection',
      widget.constructionScope,
    );
    return TomSecretsSection(
      key: const Key('tsm-github-sign-in'),
      title: TomCtr.text(section, 'title'),
      icon: Icons.login_rounded,
      children: [
        if (app == null && _error == null)
          const LinearProgressIndicator()
        else if (state == 'not_configured') ...[
          TomText(tomId: 'gitHubSignIn.registerText', style: small),
          Row(
            children: [
              Expanded(
                child: TomTextField(
                  tomId: 'gitHubSignIn.clientIdField',
                  key: const Key('tsm-github-client-id'),
                  controller: _clientId,
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TomTextButton(
                tomId: 'gitHubSignIn.registerButton',
                onPressed: _actions.trigger(
                  'gitHubSignIn.registerButton',
                  () => _open(tomSecretsNewGitHubAppUrl),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TomFilledButton(
                tomId: 'gitHubSignIn.saveButton',
                key: const Key('tsm-github-configure'),
                onPressed: _busy
                    ? null
                    : _actions.trigger('gitHubSignIn.saveButton', _configure),
              ),
            ],
          ),
        ] else ...[
          TomText(
            tomId: switch (state) {
              'signed_in' => tomSecretsId('gitHubSignIn.signedInText'),
              'sign_in_again' => tomSecretsId('gitHubSignIn.signInAgainText'),
              'pending' => tomSecretsId('gitHubSignIn.pendingText'),
              _ => tomSecretsId('gitHubSignIn.notSignedInText'),
            },
            params: {
              'login': app?['login'],
              'until': date(app?['refreshExpiresAt']),
            },
            key: const Key('tsm-github-state'),
          ),
          if (_code case final code?)
            Card(
              key: const Key('tsm-github-code'),
              child: Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TomText(tomId: 'gitHubSignIn.enterCodeText', style: small),
                    SelectableText(
                      '${code['userCode']}',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontFamily: tomSecretsMonospace().fontFamily,
                      ),
                    ),
                    TomText(
                      tomId: 'gitHubSignIn.codePageText',
                      params: {'page': '${code['verificationUri']}'},
                      style: small,
                    ),
                  ],
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              if (state != 'signed_in')
                TomFilledButton(
                  tomId: state == 'sign_in_again'
                      ? tomSecretsId('gitHubSignIn.signInAgainButton')
                      : tomSecretsId('gitHubSignIn.signInButton'),
                  key: const Key('tsm-github-sign-in-button'),
                  icon: const Icon(Icons.login_rounded),
                  onPressed: _busy
                      ? null
                      : state == 'sign_in_again'
                      ? _actions.trigger(
                          'gitHubSignIn.signInAgainButton',
                          _signIn,
                        )
                      : _actions.trigger('gitHubSignIn.signInButton', _signIn),
                ),
              if (state == 'signed_in' || state == 'sign_in_again')
                TomOutlinedButton(
                  tomId: 'gitHubSignIn.useTokenButton',
                  key: const Key('tsm-github-sign-out'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'gitHubSignIn.useTokenButton',
                          _signOut,
                        ),
                ),
            ],
          ),
          TomText(tomId: 'gitHubSignIn.cutOffText', style: small),
        ],
        if (_note case final note?)
          TomText(
            tomId: switch (note) {
              _Note.signedIn => tomSecretsId('gitHubSignIn.signedInNoteText'),
              _Note.signedOut => tomSecretsId('gitHubSignIn.signedOutNoteText'),
              _Note.denied => tomSecretsId('gitHubSignIn.deniedNoteText'),
              _Note.expired => tomSecretsId('gitHubSignIn.expiredNoteText'),
              _Note.deviceFlowDisabled => tomSecretsId(
                'gitHubSignIn.deviceFlowDisabledNoteText',
              ),
              _Note.badClientId => tomSecretsId(
                'gitHubSignIn.badClientIdNoteText',
              ),
              _Note.notFinished => tomSecretsId(
                'gitHubSignIn.notFinishedNoteText',
              ),
              _Note.addressCopied => tomSecretsId(
                'gitHubSignIn.addressCopiedNoteText',
              ),
            },
            params: {'login': _noteLogin},
            key: const Key('tsm-github-message'),
          ),
        if (_error != null)
          TomSecretsErrorText(
            tomSecretsText(_error!),
            textKey: const Key('tsm-github-error'),
          ),
      ],
    );
  }
}
