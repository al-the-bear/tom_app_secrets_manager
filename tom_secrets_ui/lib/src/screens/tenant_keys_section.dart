// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service on the Servers screen (protocol.md 6.33):
/// the clients on tsm servers this device is an admin of (named by its
/// server vaults, or added by address with the server's words compared),
/// and per client its keys (state, versions, grants per principal; create,
/// disable and enable, rotate, delete with the path typed again), its
/// trusts (OIDC with the issuer's discovery checked once, AWS; removed
/// with their grants) and the grants per principal and key.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../ports/desktop_ports.dart';
import '../state/new_vault.dart'
    show
        TomSecretsServerIdentity,
        tomSecretsNewVaultRefusal,
        tomSecretsServerAddress,
        tomSecretsServerIdentityAt;
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/tenant_keys.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;

/// The tenant key service's sections.
class TomSecretsTenantKeysSection extends TomStatefulWidget {
  /// The sections.
  TomSecretsTenantKeysSection({super.key});

  @override
  State<TomSecretsTenantKeysSection> createState() => _TenantKeysState();
}

class _TenantKeysState extends TomState<TomSecretsTenantKeysSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  late final TomSecretsTenantKeys _keys;
  String? _selected;
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _notice;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final host = context.read<TomSecretsHost>();
    final session = context.read<TomSecretsSession>();
    _keys = TomSecretsTenantKeys(
      connection: context.read<TomSecretsServiceConnection>(),
      preferences: host.preferences,
      vaultLocators: () => session.listedVaultServers,
      checkIssuer: host.oidcIssuerCheck,
    )..addListener(_changed);
    final first = _keys.clients.firstOrNull;
    if (first != null) unawaited(_select(first));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _keys
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  /// Runs [step], showing a refusal under the section.
  Future<bool> _run(Future<void> Function() step) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await step();
      return true;
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
      return false;
    } on TomSecretsOidcIssuerRefused catch (e) {
      if (mounted) {
        setState(
          () => _error = tomSecretsRef(
            'tenantKeys.trusts.issuerMessage',
            params: {'reason': e.code, 'detail': e.detail},
          ),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(TomSecretsTextRef notice) => setState(() => _notice = notice);

  Future<void> _select(TomSecretsTenantClient client) async {
    setState(() {
      _selected = client.id;
      _notice = null;
    });
    await _run(() => _keys.load(client));
  }

  Future<void> _addClient() async {
    final client = await TomDialogs.showDialog<TomSecretsTenantClient>(
      context: context,
      builder: (_) => _AddClientDialog(),
    );
    if (client == null) return;
    await _keys.add(client);
    await _select(client);
  }

  Future<void> _create(TomSecretsTenantClient client) async {
    final path = await TomDialogs.showDialog<String>(
      context: context,
      builder: (_) => _NewKeyDialog(),
    );
    if (path == null) return;
    if (await _run(() => _keys.create(client, path))) {
      _say(
        tomSecretsRef('tenantKeys.keys.createdMessage', params: {'key': path}),
      );
    }
  }

  Future<void> _disable(TomSecretsTenantClient client, String path) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'tenantKeys.keys.disableDialog',
        params: {'key': path},
        content: TomText(tomId: 'tenantKeys.keys.disableText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: () => Navigator.pop(context, false),
          ),
          TomFilledButton(
            tomId: 'tenantKeys.keys.disableConfirmButton',
            key: const Key('tsm-tenant-disable-confirm'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure != true) return;
    if (await _run(() => _keys.disable(client, path))) {
      _say(
        tomSecretsRef('tenantKeys.keys.disabledMessage', params: {'key': path}),
      );
    }
  }

  Future<void> _enable(TomSecretsTenantClient client, String path) async {
    if (await _run(() => _keys.enable(client, path))) {
      _say(
        tomSecretsRef('tenantKeys.keys.enabledMessage', params: {'key': path}),
      );
    }
  }

  Future<void> _rotate(TomSecretsTenantClient client, String path) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'tenantKeys.keys.rotateDialog',
        params: {'key': path},
        content: TomText(tomId: 'tenantKeys.keys.rotateText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: () => Navigator.pop(context, false),
          ),
          TomFilledButton(
            tomId: 'tenantKeys.keys.rotateConfirmButton',
            key: const Key('tsm-tenant-rotate-confirm'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure != true) return;
    if (await _run(() => _keys.rotate(client, path))) {
      _say(
        tomSecretsRef('tenantKeys.keys.rotatedMessage', params: {'key': path}),
      );
    }
  }

  Future<void> _delete(TomSecretsTenantClient client, String path) async {
    final confirm = await TomDialogs.showDialog<String>(
      context: context,
      builder: (_) => _DeleteKeyDialog(path: path),
    );
    if (confirm == null) return;
    if (await _run(() => _keys.delete(client, path, confirm))) {
      _say(
        tomSecretsRef('tenantKeys.keys.deletedMessage', params: {'key': path}),
      );
    }
  }

  Future<void> _grants(
    TomSecretsTenantClient client,
    TomSecretsTenantKey key,
    List<TomSecretsTenantTrust> trusts,
  ) async {
    final wanted = await TomDialogs.showDialog<Map<String, Set<String>>>(
      context: context,
      builder: (_) => _GrantsDialog(tenantKey: key, trusts: trusts),
    );
    if (wanted == null) return;
    if (await _run(() => _keys.setGrants(client, key.path, wanted))) {
      _say(
        tomSecretsRef(
          'tenantKeys.grants.savedMessage',
          params: {'key': key.path},
        ),
      );
    }
  }

  Future<void> _revoke(
    TomSecretsTenantClient client,
    String path,
    String principal,
  ) async {
    if (await _run(() => _keys.revokeGrant(client, path, principal))) {
      _say(
        tomSecretsRef(
          'tenantKeys.grants.revokedMessage',
          params: {'key': path, 'principal': principal},
        ),
      );
    }
  }

  Future<void> _addTrust(TomSecretsTenantClient client, String kind) async {
    final trust = await TomDialogs.showDialog<TomSecretsTenantTrust>(
      context: context,
      builder: (_) => _TrustDialog(kind: kind),
    );
    if (trust == null) return;
    if (await _run(() => _keys.setTrust(client, trust))) {
      _say(
        tomSecretsRef(
          'tenantKeys.trusts.addedMessage',
          params: {'trust': trust.id},
        ),
      );
    }
  }

  Future<void> _removeTrust(TomSecretsTenantClient client, String id) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'tenantKeys.trusts.removeDialog',
        params: {'trust': id},
        content: TomText(tomId: 'tenantKeys.trusts.removeText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: () => Navigator.pop(context, false),
          ),
          TomFilledButton(
            tomId: 'tenantKeys.trusts.removeConfirmButton',
            key: const Key('tsm-tenant-trust-remove-confirm'),
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (sure != true) return;
    if (await _run(() => _keys.removeTrust(client, id))) {
      _say(
        tomSecretsRef(
          'tenantKeys.trusts.removedMessage',
          params: {'trust': id},
        ),
      );
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final clients = _keys.clients;
    final selected =
        clients.where((c) => c.id == _selected).firstOrNull ??
        clients.firstOrNull;
    final list = selected == null ? null : _keys.listOf(selected);
    return Column(
      key: const Key('tsm-tenant-keys'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomSecretsSection(
          title: _texts.text('tenantKeys.clients.clientsSection.title'),
          icon: Icons.key_rounded,
          children: [
            TomText(
              tomId: 'tenantKeys.clients.introText',
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: TomSecretsSpacing.s),
            if (clients.isEmpty) TomText(tomId: 'tenantKeys.clients.noneText'),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.xs,
              children: [
                for (final c in clients)
                  ChoiceChip(
                    key: Key('tsm-tenant-client-${c.id}'),
                    // The client and its server (data).
                    label: Text('${c.client} · ${Uri.parse(c.address).host}'),
                    selected: c.id == selected?.id,
                    onSelected: (_) => unawaited(_select(c)),
                  ),
              ],
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Align(
              alignment: Alignment.centerLeft,
              child: TomFilledButton(
                tomId: 'tenantKeys.clients.addButton',
                tonal: true,
                key: const Key('tsm-tenant-client-add'),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'tenantKeys.clients.addButton',
                        _addClient,
                      ),
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
                child: TomSecretsErrorText(
                  tomSecretsText(error),
                  textKey: const Key('tsm-tenant-error'),
                ),
              ),
            if (_notice case final notice?)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
                child: Text(
                  tomSecretsText(notice),
                  key: const Key('tsm-tenant-notice'),
                ),
              ),
          ],
        ),
        if (selected != null) ...[
          _keysSection(selected, list, theme),
          if (list != null) _trustsSection(selected, list, theme),
        ],
      ],
    );
  }

  Widget _keysSection(
    TomSecretsTenantClient client,
    TomSecretsTenantKeyList? list,
    ThemeData theme,
  ) => TomSecretsSection(
    key: Key('tsm-tenant-detail-${client.id}'),
    title: _texts.text('tenantKeys.keys.keysSection.title'),
    // The client and its server's words (data).
    description: '${client.client} · ${client.address} · ${client.words}',
    icon: Icons.enhanced_encryption_rounded,
    trailing: Wrap(
      children: [
        TomIconButton(
          tomId: 'tenantKeys.keys.refreshIconButton',
          key: const Key('tsm-tenant-refresh'),
          icon: const Icon(Icons.refresh_rounded),
          onPressed: _busy
              ? null
              : _actions.trigger(
                  'tenantKeys.keys.refreshIconButton',
                  () => _select(client),
                ),
        ),
        if (!client.fromVaults)
          TomIconButton(
            tomId: 'tenantKeys.clients.forgetIconButton',
            key: const Key('tsm-tenant-client-forget'),
            icon: const Icon(Icons.link_off_rounded),
            onPressed: _actions.trigger(
              'tenantKeys.clients.forgetIconButton',
              () => _keys.forget(client),
            ),
          ),
      ],
    ),
    children: [
      if (list == null)
        if (_busy) const LinearProgressIndicator() else const SizedBox.shrink()
      else ...[
        if (list.keys.isEmpty) TomText(tomId: 'tenantKeys.keys.noneText'),
        for (final k in list.keys) _keyRow(client, k, list.trusts, theme),
        SizedBox(height: TomSecretsSpacing.s),
        Align(
          alignment: Alignment.centerLeft,
          child: TomFilledButton(
            tomId: 'tenantKeys.keys.createButton',
            key: const Key('tsm-tenant-key-create'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'tenantKeys.keys.createButton',
                    () => _create(client),
                  ),
          ),
        ),
      ],
    ],
  );

  Widget _keyRow(
    TomSecretsTenantClient client,
    TomSecretsTenantKey k,
    List<TomSecretsTenantTrust> trusts,
    ThemeData theme,
  ) {
    final usable = k.state == 'enabled';
    final deleted = k.state == 'deleted';
    return Card(
      key: Key('tsm-tenant-key-${k.path}'),
      margin: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xs),
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The key's path (data).
            SelectableText(
              k.path,
              style: tomSecretsMonospace().copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            TomText(
              tomId: 'tenantKeys.keys.stateText',
              key: Key('tsm-tenant-key-state-${k.path}'),
              params: {
                'state': k.state,
                'current': k.current ?? 0,
                'versions': k.versions.length,
              },
              style: theme.textTheme.bodySmall,
            ),
            if (k.grants.isEmpty)
              TomText(
                tomId: 'tenantKeys.grants.noneText',
                style: theme.textTheme.bodySmall,
              )
            else
              for (final MapEntry(key: principal, value: ops)
                  in k.grants.entries)
                Row(
                  children: [
                    Expanded(
                      child: TomText(
                        tomId: 'tenantKeys.grants.grantText',
                        key: Key('tsm-tenant-grant-${k.path}-$principal'),
                        params: {'principal': principal, 'ops': ops.join(', ')},
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (!deleted)
                      TomIconButton(
                        tomId: 'tenantKeys.grants.revokeIconButton',
                        key: Key(
                          'tsm-tenant-grant-revoke-${k.path}-$principal',
                        ),
                        icon: const Icon(Icons.remove_circle_outline_rounded),
                        onPressed: _busy
                            ? null
                            : _actions.trigger(
                                'tenantKeys.grants.revokeIconButton',
                                () => _revoke(client, k.path, principal),
                              ),
                      ),
                  ],
                ),
            if (!deleted) ...[
              SizedBox(height: TomSecretsSpacing.xs),
              Wrap(
                spacing: TomSecretsSpacing.s,
                runSpacing: TomSecretsSpacing.xs,
                children: [
                  TomOutlinedButton(
                    tomId: 'tenantKeys.grants.editButton',
                    key: Key('tsm-tenant-grants-${k.path}'),
                    onPressed: _busy || trusts.isEmpty
                        ? null
                        : _actions.trigger(
                            'tenantKeys.grants.editButton',
                            () => _grants(client, k, trusts),
                          ),
                  ),
                  if (usable)
                    TomOutlinedButton(
                      tomId: 'tenantKeys.keys.rotateButton',
                      key: Key('tsm-tenant-rotate-${k.path}'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'tenantKeys.keys.rotateButton',
                              () => _rotate(client, k.path),
                            ),
                    ),
                  if (usable)
                    TomOutlinedButton(
                      tomId: 'tenantKeys.keys.disableButton',
                      key: Key('tsm-tenant-disable-${k.path}'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'tenantKeys.keys.disableButton',
                              () => _disable(client, k.path),
                            ),
                    ),
                  if (k.state == 'disabled')
                    TomOutlinedButton(
                      tomId: 'tenantKeys.keys.enableButton',
                      key: Key('tsm-tenant-enable-${k.path}'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'tenantKeys.keys.enableButton',
                              () => _enable(client, k.path),
                            ),
                    ),
                  TomTextButton(
                    tomId: 'tenantKeys.keys.deleteButton',
                    key: Key('tsm-tenant-delete-${k.path}'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'tenantKeys.keys.deleteButton',
                            () => _delete(client, k.path),
                          ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _trustsSection(
    TomSecretsTenantClient client,
    TomSecretsTenantKeyList list,
    ThemeData theme,
  ) => TomSecretsSection(
    title: _texts.text('tenantKeys.trusts.trustsSection.title'),
    icon: Icons.verified_user_rounded,
    children: [
      TomText(
        tomId: 'tenantKeys.trusts.introText',
        style: theme.textTheme.bodySmall,
      ),
      SizedBox(height: TomSecretsSpacing.s),
      if (list.trusts.isEmpty) TomText(tomId: 'tenantKeys.trusts.noneText'),
      for (final t in list.trusts)
        Row(
          key: Key('tsm-tenant-trust-${t.id}'),
          children: [
            Expanded(
              child: TomText(
                tomId: 'tenantKeys.trusts.trustText',
                params: {
                  'id': t.id,
                  'oidc': t.kind == 'oidc',
                  'issuer': t.issuer ?? '',
                  'subject': t.subject ?? '',
                  'audience': t.audience ?? '',
                  'account': t.account ?? '',
                  'role': t.role ?? '',
                },
              ),
            ),
            TomIconButton(
              tomId: 'tenantKeys.trusts.removeIconButton',
              key: Key('tsm-tenant-trust-remove-${t.id}'),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _busy
                  ? null
                  : _actions.trigger(
                      'tenantKeys.trusts.removeIconButton',
                      () => _removeTrust(client, t.id),
                    ),
            ),
          ],
        ),
      SizedBox(height: TomSecretsSpacing.s),
      Wrap(
        spacing: TomSecretsSpacing.s,
        runSpacing: TomSecretsSpacing.xs,
        children: [
          TomFilledButton(
            tomId: 'tenantKeys.trusts.addOidcButton',
            tonal: true,
            key: const Key('tsm-tenant-trust-add-oidc'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'tenantKeys.trusts.addOidcButton',
                    () => _addTrust(client, 'oidc'),
                  ),
          ),
          TomFilledButton(
            tomId: 'tenantKeys.trusts.addAwsButton',
            tonal: true,
            key: const Key('tsm-tenant-trust-add-aws'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'tenantKeys.trusts.addAwsButton',
                    () => _addTrust(client, 'aws'),
                  ),
          ),
        ],
      ),
    ],
  );
}

/// "Add a client…": the server's address, the client, the server's words
/// read and compared.
class _AddClientDialog extends TomStatefulWidget {
  _AddClientDialog();

  @override
  State<_AddClientDialog> createState() => _AddClientDialogState();
}

class _AddClientDialogState extends TomState<_AddClientDialog> {
  final _address = TextEditingController();
  final _client = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _same = false;
  bool _reading = false;
  TomSecretsTextRef? _error;

  @override
  void dispose() {
    _address.dispose();
    _client.dispose();
    _serverKey.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
    _server = null;
    _same = false;
    _error = null;
  });

  Future<void> _read() async {
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _address.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  TomSecretsTenantClient? get _chosen {
    final address = tomSecretsServerAddress(_address.text);
    final client = _client.text.trim();
    final server = _server;
    if (address == null ||
        server == null ||
        !_same ||
        !tomSecretsTenantKeySegment.hasMatch(client)) {
      return null;
    }
    return TomSecretsTenantClient(
      address: address,
      client: client,
      identity: server.identity,
      words: server.words,
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final chosen = _chosen;
    final words = _server?.words;
    return TomAlertDialog(
      tomId: 'tenantKeys.addClient.addDialog',
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TomText(
                tomId: 'tenantKeys.addClient.introText',
                style: theme.textTheme.bodySmall,
              ),
              TomTextField(
                tomId: 'tenantKeys.addClient.addressField',
                key: const Key('tsm-tenant-add-address'),
                controller: _address,
                autocorrect: false,
                onChanged: (_) => _reset(),
              ),
              TomTextField(
                tomId: 'tenantKeys.addClient.clientField',
                key: const Key('tsm-tenant-add-client'),
                controller: _client,
                autocorrect: false,
                onChanged: (_) => setState(() {}),
              ),
              TomTextField(
                tomId: 'tenantKeys.addClient.keyField',
                key: const Key('tsm-tenant-add-key'),
                controller: _serverKey,
                autocorrect: false,
                onChanged: (_) => _reset(),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              Align(
                alignment: Alignment.centerLeft,
                child: TomOutlinedButton(
                  tomId: 'tenantKeys.addClient.readButton',
                  params: {'reading': _reading},
                  key: const Key('tsm-tenant-add-read'),
                  onPressed: _reading ? null : () => unawaited(_read()),
                ),
              ),
              if (words != null) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomText(
                  tomId: 'tenantKeys.addClient.wordsText',
                  style: theme.textTheme.bodySmall,
                ),
                // The server's words (data, computed here from its key).
                SelectableText(
                  words,
                  key: const Key('tsm-tenant-add-words'),
                  style: tomSecretsMonospace(),
                ),
                TomCheckboxListTile(
                  tomId: 'tenantKeys.addClient.sameWordsCheckbox',
                  key: const Key('tsm-tenant-add-same'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _same,
                  onChanged: (v) => setState(() => _same = v ?? false),
                ),
              ],
              if (_error case final error?)
                TomSecretsErrorText(
                  tomSecretsText(error),
                  textKey: const Key('tsm-tenant-add-error'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          tomId: 'tenantKeys.addClient.addButton',
          key: const Key('tsm-tenant-add-confirm'),
          onPressed: chosen == null
              ? null
              : () => Navigator.pop(context, chosen),
        ),
      ],
    );
  }
}

/// "New key…": its path `<realm>/<vault>/<key>`.
class _NewKeyDialog extends TomStatefulWidget {
  _NewKeyDialog();

  @override
  State<_NewKeyDialog> createState() => _NewKeyDialogState();
}

class _NewKeyDialogState extends TomState<_NewKeyDialog> {
  final _path = TextEditingController();

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final path = _path.text.trim();
    final valid = tomSecretsIsTenantKeyPath(path);
    return TomAlertDialog(
      tomId: 'tenantKeys.newKey.newDialog',
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(tomId: 'tenantKeys.newKey.introText'),
            TomTextField(
              tomId: 'tenantKeys.newKey.pathField',
              key: const Key('tsm-tenant-new-path'),
              controller: _path,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
            ),
            if (path.isNotEmpty && !valid)
              TomText(
                tomId: 'tenantKeys.newKey.pathText',
                key: const Key('tsm-tenant-new-path-invalid'),
              ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          tomId: 'tenantKeys.newKey.createButton',
          key: const Key('tsm-tenant-new-confirm'),
          onPressed: valid ? () => Navigator.pop(context, path) : null,
        ),
      ],
    );
  }
}

/// The deletion's confirmation: the path typed again.
class _DeleteKeyDialog extends TomStatefulWidget {
  _DeleteKeyDialog({required this.path});

  final String path;

  @override
  State<_DeleteKeyDialog> createState() => _DeleteKeyDialogState();
}

class _DeleteKeyDialogState extends TomState<_DeleteKeyDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final same = _typed.text.trim() == widget.path;
    return TomAlertDialog(
      tomId: 'tenantKeys.deleteKey.deleteDialog',
      params: {'key': widget.path},
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(
              tomId: 'tenantKeys.deleteKey.deleteText',
              params: {'key': widget.path},
            ),
            TomTextField(
              tomId: 'tenantKeys.deleteKey.confirmField',
              key: const Key('tsm-tenant-delete-typed'),
              controller: _typed,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          tomId: 'tenantKeys.deleteKey.deleteButton',
          key: const Key('tsm-tenant-delete-confirm'),
          onPressed: same
              ? () => Navigator.pop(context, _typed.text.trim())
              : null,
        ),
      ],
    );
  }
}

/// The grants on a key: per trust, the operations ticked.
class _GrantsDialog extends TomStatefulWidget {
  _GrantsDialog({required this.tenantKey, required this.trusts});

  final TomSecretsTenantKey tenantKey;
  final List<TomSecretsTenantTrust> trusts;

  @override
  State<_GrantsDialog> createState() => _GrantsDialogState();
}

class _GrantsDialogState extends TomState<_GrantsDialog> {
  late final Map<String, Set<String>> _ops = {
    for (final t in widget.trusts) t.id: {...?widget.tenantKey.grants[t.id]},
  };

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    return TomAlertDialog(
      tomId: 'tenantKeys.grants.grantsDialog',
      params: {'key': widget.tenantKey.path},
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomText(
                tomId: 'tenantKeys.grants.introText',
                style: theme.textTheme.bodySmall,
              ),
              for (final t in widget.trusts) ...[
                SizedBox(height: TomSecretsSpacing.s),
                // The principal (data).
                Text(t.id, style: theme.textTheme.titleSmall),
                Wrap(
                  spacing: TomSecretsSpacing.xs,
                  runSpacing: TomSecretsSpacing.xs,
                  children: [
                    for (final op in tomSecretsTenantKeyOps)
                      TomFilterChip(
                        tomId: switch (op) {
                          'encrypt' => tomSecretsId(
                            'tenantKeys.grants.encryptChip',
                          ),
                          'decrypt' => tomSecretsId(
                            'tenantKeys.grants.decryptChip',
                          ),
                          'read' => tomSecretsId('tenantKeys.grants.readChip'),
                          'rotate' => tomSecretsId(
                            'tenantKeys.grants.rotateChip',
                          ),
                          _ => tomSecretsId('tenantKeys.grants.importChip'),
                        },
                        key: Key('tsm-tenant-grant-${t.id}-$op'),
                        selected: _ops[t.id]!.contains(op),
                        onSelected: (on) => setState(
                          () =>
                              on ? _ops[t.id]!.add(op) : _ops[t.id]!.remove(op),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          tomId: 'tenantKeys.grants.saveButton',
          key: const Key('tsm-tenant-grants-save'),
          onPressed: () => Navigator.pop(context, _ops),
        ),
      ],
    );
  }
}

/// A new trust: OIDC (id, issuer, subject, audience) or AWS (id, account,
/// role).
class _TrustDialog extends TomStatefulWidget {
  _TrustDialog({required this.kind});

  final String kind;

  @override
  State<_TrustDialog> createState() => _TrustDialogState();
}

class _TrustDialogState extends TomState<_TrustDialog> {
  final _id = TextEditingController();
  final _a = TextEditingController();
  final _b = TextEditingController();
  final _c = TextEditingController();

  bool get _oidc => widget.kind == 'oidc';

  @override
  void dispose() {
    for (final c in [_id, _a, _b, _c]) {
      c.dispose();
    }
    super.dispose();
  }

  TomSecretsTenantTrust? get _trust {
    final id = _id.text.trim();
    final a = _a.text.trim();
    final b = _b.text.trim();
    final c = _c.text.trim();
    if (!tomSecretsTenantTrustId.hasMatch(id) || a.isEmpty || b.isEmpty) {
      return null;
    }
    if (_oidc) {
      if (c.isEmpty) return null;
      return TomSecretsTenantTrust(
        id: id,
        kind: 'oidc',
        issuer: a,
        subject: b,
        audience: c,
      );
    }
    return TomSecretsTenantTrust(id: id, kind: 'aws', account: a, role: b);
  }

  Widget _field(String id, String key, TextEditingController c) => TomTextField(
    tomId: id,
    key: Key(key),
    controller: c,
    autocorrect: false,
    onChanged: (_) => setState(() {}),
  );

  @override
  Widget buildContent(BuildContext context) {
    final trust = _trust;
    return TomAlertDialog(
      tomId: _oidc
          ? tomSecretsId('tenantKeys.oidcTrust.trustDialog')
          : tomSecretsId('tenantKeys.awsTrust.trustDialog'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _oidc
                ? [
                    TomText(tomId: 'tenantKeys.oidcTrust.introText'),
                    _field(
                      tomSecretsId('tenantKeys.oidcTrust.idField'),
                      'tsm-tenant-trust-id',
                      _id,
                    ),
                    _field(
                      tomSecretsId('tenantKeys.oidcTrust.issuerField'),
                      'tsm-tenant-trust-issuer',
                      _a,
                    ),
                    _field(
                      tomSecretsId('tenantKeys.oidcTrust.subjectField'),
                      'tsm-tenant-trust-subject',
                      _b,
                    ),
                    _field(
                      tomSecretsId('tenantKeys.oidcTrust.audienceField'),
                      'tsm-tenant-trust-audience',
                      _c,
                    ),
                  ]
                : [
                    TomText(tomId: 'tenantKeys.awsTrust.introText'),
                    _field(
                      tomSecretsId('tenantKeys.awsTrust.idField'),
                      'tsm-tenant-trust-id',
                      _id,
                    ),
                    _field(
                      tomSecretsId('tenantKeys.awsTrust.accountField'),
                      'tsm-tenant-trust-account',
                      _a,
                    ),
                    _field(
                      tomSecretsId('tenantKeys.awsTrust.roleField'),
                      'tsm-tenant-trust-role',
                      _b,
                    ),
                  ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          tomId: _oidc
              ? tomSecretsId('tenantKeys.oidcTrust.addButton')
              : tomSecretsId('tenantKeys.awsTrust.addButton'),
          key: const Key('tsm-tenant-trust-add-confirm'),
          onPressed: trust == null ? null : () => Navigator.pop(context, trust),
        ),
      ],
    );
  }
}
