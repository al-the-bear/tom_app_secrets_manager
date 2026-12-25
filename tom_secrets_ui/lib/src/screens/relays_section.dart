// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** The relay settings on the Sharing screen (part-relay): the relays
/// this device knows in order of preference, each with the services it
/// offers, added by their id (`github:<owner>/<repo>`, `tsm:<url>`,
/// `wormhole:<url>`), moved, removed; the default relay for pairing; a
/// relay server's instance token, kept in the keychain through the service
/// (the approval link through the relay needs it in token mode). A shared
/// vault's mailbox relay is chosen in its row of Shared vaults.
library;

import '../widgets/password_input.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/relay_settings.dart';
import '../state/service_connection.dart';
import '../widgets/style.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../state/text_ref.dart';
import '../widgets/actions.dart';

/// The Relays section.
class TomSecretsRelaysSection extends TomStatefulWidget {
  /// The section.
  TomSecretsRelaysSection({super.key});

  @override
  State<TomSecretsRelaysSection> createState() => _RelaysState();
}

class _RelaysState extends TomState<TomSecretsRelaysSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsRelaySettings _settings;
  final _add = TextEditingController();

  /// The settings' refusal of a relay id, or the text of a token the
  /// service did not keep.
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _tokenError;
  Map<TomSecretsRelayId, bool> _tokens = const {};

  @override
  void initState() {
    super.initState();
    _settings = TomSecretsRelaySettings(
      context.read<TomSecretsHost>().preferences,
    )..addListener(_changed);
    unawaited(_loadTokens());
  }

  void _changed() {
    if (mounted) setState(() {});
    unawaited(_loadTokens());
  }

  /// Which relay servers have an instance token kept.
  Future<void> _loadTokens() async {
    final servers = [
      for (final r in _settings.relays)
        if (r.kind == TomSecretsRelayKind.server) r,
    ];
    try {
      final kept = await tomSecretsRelayTokensKept(
        context.read<TomSecretsServiceConnection>(),
        servers,
      );
      if (mounted) setState(() => _tokens = kept);
    } on Object {
      // The service is not reachable now; the rows say nothing of tokens.
    }
  }

  Future<void> _editToken(TomSecretsRelayId relay) async {
    final kept = _tokens[relay] ?? false;
    final token = await TomDialogs.showDialog<String>(
      context: context,
      builder: (context) => _TokenDialog(relay: relay, kept: kept),
    );
    if (token == null || !mounted) return;
    if (token.isEmpty && !kept) return;
    try {
      await tomSecretsKeepRelayToken(
        context.read<TomSecretsServiceConnection>(),
        relay,
        token,
      );
      setState(() {
        _error = null;
        _tokenError = null;
      });
    } on TomSecretsAdminException catch (e) {
      setState(() {
        _error = null;
        _tokenError = tomSecretsRef(
          'relays.tokenNotKeptMessage',
          params: {'message': e.message},
        );
      });
    }
    await _loadTokens();
  }

  @override
  void dispose() {
    _settings.removeListener(_changed);
    _add.dispose();
    super.dispose();
  }

  Future<void> _addRelay() async {
    setState(() {
      _error = null;
      _tokenError = null;
    });
    try {
      await _settings.add(_add.text);
      _add.clear();
    } on FormatException catch (e) {
      // The relay id parser words it (a runtime text, i18n.md § 9).
      setState(() => _error = tomSecretsLiteral(e.message));
    } on TomSecretsRelayListedError catch (e) {
      setState(() => _error = e.text);
    }
  }

  /// A service's name, read under the current scope (in [buildContent]).
  static String _service(TomSecretsRelayService s) => tomSecretsText(
    tomSecretsRef(switch (s) {
      TomSecretsRelayService.pairing => tomSecretsId('relays.pairingMessage'),
      TomSecretsRelayService.mailbox => tomSecretsId('relays.mailboxMessage'),
      TomSecretsRelayService.link => tomSecretsId('relays.linkMessage'),
    }),
  );

  /// A kind of relay in words, read under the current scope.
  static String _kind(TomSecretsRelayKind k) => tomSecretsText(
    tomSecretsRef(switch (k) {
      TomSecretsRelayKind.github => tomSecretsId('relays.githubMessage'),
      TomSecretsRelayKind.server => tomSecretsId('relays.serverMessage'),
      TomSecretsRelayKind.wormhole => tomSecretsId('relays.wormholeMessage'),
    }),
  );

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final relays = _settings.relays;
    final pairing = _settings.pairingRelay;
    return TomSecretsSection(
      key: const Key('tsm-relays'),
      title: TomCtr.text(
        TomCtr.resolvePath('relays.relaysSection', TomScope.current),
        'title',
      ),
      icon: Icons.hub_rounded,
      children: [
        TomText(tomId: 'relays.introText', style: theme.textTheme.bodySmall),
        SizedBox(height: TomSecretsSpacing.s),
        if (relays.isEmpty)
          TomText(tomId: 'relays.noneText', style: theme.textTheme.bodySmall),
        for (final (i, r) in relays.indexed)
          ListTile(
            key: Key('tsm-relay-${r.text}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              r.kind == TomSecretsRelayKind.github
                  ? Icons.cloud_outlined
                  : Icons.dns_outlined,
            ),
            title: Text(r.text),
            subtitle: TomText(
              tomId: 'relays.relayText',
              params: {
                'services': [for (final s in r.services) _service(s)],
                'kind': _kind(r.kind),
                'pairing': r == pairing,
                'server': r.kind == TomSecretsRelayKind.server,
                'token': _tokens[r] == true,
              },
            ),
            trailing: Wrap(
              children: [
                if (r.kind == TomSecretsRelayKind.server)
                  TomIconButton(
                    tomId: 'relays.tokenIconButton',
                    key: Key('tsm-relay-token-${r.text}'),
                    icon: Icon(
                      _tokens[r] == true
                          ? Icons.key_rounded
                          : Icons.key_off_rounded,
                    ),
                    onPressed: _actions.trigger(
                      'relays.tokenIconButton',
                      () => _editToken(r),
                    ),
                  ),
                if (r.services.contains(TomSecretsRelayService.pairing) &&
                    r != pairing)
                  TomIconButton(
                    tomId: 'relays.defaultIconButton',
                    key: Key('tsm-relay-default-${r.text}'),
                    icon: const Icon(Icons.star_border_rounded),
                    onPressed: _actions.trigger(
                      'relays.defaultIconButton',
                      () => _settings.setPairingRelay(r),
                    ),
                  ),
                if (r == pairing)
                  TomIconButton(
                    tomId: 'relays.noDefaultIconButton',
                    key: Key('tsm-relay-undefault-${r.text}'),
                    icon: const Icon(Icons.star_rounded),
                    onPressed: _actions.trigger(
                      'relays.noDefaultIconButton',
                      () => _settings.setPairingRelay(null),
                    ),
                  ),
                TomIconButton(
                  tomId: 'relays.upIconButton',
                  icon: const Icon(Icons.arrow_upward_rounded),
                  onPressed: i == 0
                      ? null
                      : _actions.trigger(
                          'relays.upIconButton',
                          () => _settings.move(r, -1),
                        ),
                ),
                TomIconButton(
                  tomId: 'relays.downIconButton',
                  icon: const Icon(Icons.arrow_downward_rounded),
                  onPressed: i == relays.length - 1
                      ? null
                      : _actions.trigger(
                          'relays.downIconButton',
                          () => _settings.move(r, 1),
                        ),
                ),
                TomIconButton(
                  tomId: 'relays.removeIconButton',
                  key: Key('tsm-relay-remove-${r.text}'),
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: _actions.trigger(
                    'relays.removeIconButton',
                    () => _settings.remove(r),
                  ),
                ),
              ],
            ),
          ),
        SizedBox(height: TomSecretsSpacing.s),
        Row(
          children: [
            Expanded(
              child: TomTextField(
                tomId: 'relays.relayField',
                params: {'server': tomSecretsWormholePublicServer},
                key: const Key('tsm-relay-add-text'),
                controller: _add,
                autocorrect: false,
                onSubmitted: (_) => unawaited(_addRelay()),
              ),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomFilledButton(
              tomId: 'relays.addButton',
              tonal: true,
              key: const Key('tsm-relay-add'),
              onPressed: _actions.trigger('relays.addButton', _addRelay),
            ),
          ],
        ),
        if (_error != null || _tokenError != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: TomSecretsErrorText(
              tomSecretsText((_error ?? _tokenError)!),
              textKey: const Key('tsm-relay-error'),
            ),
          ),
      ],
    );
  }
}

/// The instance token's dialog; it owns its text field's controller, so the
/// field outlives the dialog's closing animation. Answers the token, ''
/// to remove it, or null.
class _TokenDialog extends TomStatefulWidget {
  _TokenDialog({required this.relay, required this.kept});

  final TomSecretsRelayId relay;
  final bool kept;

  @override
  State<_TokenDialog> createState() => _TokenDialogState();
}

class _TokenDialogState extends TomState<_TokenDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'relays.token.tokenDialog',
    params: {'relay': widget.relay.text},
    content: SizedBox(
      width: 420,
      child: TomSecretsPasswordInput(
        tomId: 'relays.token.tokenField',
        fieldKey: const Key('tsm-relay-token-text'),
        controller: _text,
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.pop(context),
        ),
      ),
      if (widget.kept)
        TomTextButton(
          tomId: 'relays.token.removeButton',
          key: const Key('tsm-relay-token-remove'),
          onPressed: _actions.trigger(
            'relays.token.removeButton',
            () => Navigator.pop(context, ''),
          ),
        ),
      TomFilledButton(
        tomId: 'relays.token.keepButton',
        key: const Key('tsm-relay-token-keep'),
        onPressed: _actions.trigger(
          'relays.token.keepButton',
          () => Navigator.pop(context, _text.text.trim()),
        ),
      ),
    ],
  );
}
