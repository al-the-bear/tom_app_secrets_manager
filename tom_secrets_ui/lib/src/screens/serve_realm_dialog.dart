// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** "Serve through a tsm server…", a realm's menu (protocol.md
/// 6.20): the GitHub repositories of the realm's primary adopted by a tsm
/// server this device is a client admin of, and the steps after it.
///
/// - **Adopt**: a repository of the realm (`candidates`) registered with
///   a server (`serverRealm.adopt`) with a fine-grained token the server
///   keeps; nothing is copied.
/// - **Each device's state**: through the server, directly on GitHub, or
///   not reported yet, from the device records (`serverRealm.adopted`);
///   "parallel access" while any device may still write the repository
///   directly, with what the server then does not guard.
/// - **This device** uses the server or reaches it directly again
///   (`serverRealm.useServer`).
/// - **Server only** (`serverRealm.serverOnly`): the devices whose own
///   GitHub access the user revokes on GitHub are listed afterwards.
/// - **Move to another storage kind** (`serverRealm.migrate`): what is
///   left behind is stated first (`dryRun`), then moved.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'realms_view.dart' show tomSecretsRealmServers;

/// Opens "Serve through a tsm server…" for the realm [realm].
Future<void> tomSecretsServeRealmDialog(BuildContext context, String realm) =>
    TomDialogs.showDialog<void>(
      context: context,
      builder: (_) => TomSecretsServeRealmDialog(realm: realm),
    );

/// The dialog of "Serve through a tsm server…" for [realm].
class TomSecretsServeRealmDialog extends TomStatefulWidget {
  /// The dialog of the realm [realm].
  TomSecretsServeRealmDialog({super.key, required this.realm});

  /// The device realm whose primary's repositories are served.
  final String realm;

  @override
  State<TomSecretsServeRealmDialog> createState() => _ServeRealmState();
}

/// A repository's migration in the dialog: its target, the loss stated.
final class _Migration {
  String storage = 'local';
  final TextEditingController repository = TextEditingController();
  final TextEditingController token = TextEditingController();
  Map<String, Object?>? loss;

  void dispose() {
    repository.dispose();
    token.dispose();
  }
}

class _ServeRealmState extends TomState<TomSecretsServeRealmDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TextEditingController _serverRealm = TextEditingController();
  final TextEditingController _token = TextEditingController();
  final Map<String, _Migration> _migrations = {};

  List<Map<String, Object?>> _adopted = const [];
  List<String> _candidates = const [];
  bool _loaded = false;
  bool _busy = false;
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _done;
  String? _repository;
  ({String address, String client})? _server;

  /// The devices to revoke on GitHub after "Server only", by repository.
  final Map<String, List<Map<String, Object?>>> _revoke = {};

  /// The repository whose "Server only" waits for its confirmation.
  String? _confirmServerOnly;

  TomSecretsServiceConnection get _c =>
      context.read<TomSecretsServiceConnection>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _serverRealm.dispose();
    _token.dispose();
    for (final m in _migrations.values) {
      m.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final answer = await _c.request('serverRealm.adopted', {
        'realm': widget.realm,
      });
      if (!mounted) return;
      setState(() {
        _adopted = [
          for (final a in (answer['adopted'] as List? ?? const []))
            (a as Map).cast<String, Object?>(),
        ];
        _candidates = [
          for (final c in (answer['candidates'] as List? ?? const [])) '$c',
        ];
        _repository ??= _candidates.firstOrNull;
        if (_repository != null && !_candidates.contains(_repository)) {
          _repository = _candidates.firstOrNull;
        }
        _loaded = true;
      });
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = tomSecretsDescribeAdminError(e);
        _loaded = true;
      });
    }
  }

  /// Runs [step], then reads the adopted realms again; a refusal is shown.
  Future<void> _run(Future<TomSecretsTextRef?> Function() step) async {
    setState(() {
      _busy = true;
      _error = null;
      _done = null;
    });
    try {
      final done = await step();
      if (!mounted) return;
      _done = done;
      await _load();
    } on TomSecretsAdminException catch (e) {
      if (mounted) _error = tomSecretsDescribeAdminError(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _adopt() => _run(() async {
    final server = _server!;
    final repository = _repository!;
    final id = _serverRealm.text.trim().isEmpty
        ? _defaultServerRealm(repository)
        : _serverRealm.text.trim();
    await _c.request('serverRealm.adopt', {
      'server': server.address,
      'client': server.client,
      'realm': id,
      'repository': repository,
      'token': _token.text.trim(),
      'deviceRealm': widget.realm,
    });
    _token.clear();
    _serverRealm.clear();
    return tomSecretsRef(
      'realms.serve.adoptedMessage',
      params: {
        'repository': repository,
        'server': _host(server.address),
        'client': server.client,
        'realm': id,
      },
    );
  });

  Future<void> _useServer(String repository, bool on) => _run(() async {
    await _c.request('serverRealm.useServer', {
      'realm': widget.realm,
      'repository': repository,
      'on': on,
    });
    return null;
  });

  Future<void> _serverOnly(String repository, bool on) => _run(() async {
    final answer = await _c.request('serverRealm.serverOnly', {
      'realm': widget.realm,
      'repository': repository,
      'on': on,
    });
    _confirmServerOnly = null;
    if (on) {
      _revoke[repository] = [
        for (final d in (answer['revoke'] as List? ?? const []))
          (d as Map).cast<String, Object?>(),
      ];
    } else {
      _revoke.remove(repository);
    }
    return null;
  });

  Map<String, Object?> _migrateArgs(Map<String, Object?> a, _Migration m) => {
    'server': a['server'],
    'client': a['client'],
    'realm': a['realm'],
    'storage': m.storage,
    if (m.storage == 'github') ...{
      'repository': m.repository.text.trim(),
      'token': m.token.text.trim(),
    },
    'deviceRealm': widget.realm,
  };

  Future<void> _checkLoss(Map<String, Object?> a, _Migration m) => _run(
    () async {
      final answer = await _c.request('serverRealm.migrate', {
        ..._migrateArgs(a, m),
        'dryRun': true,
      });
      final migration = (answer['migration'] as Map?)?.cast<String, Object?>();
      m.loss = (migration?['loss'] as Map?)?.cast<String, Object?>() ?? {};
      return null;
    },
  );

  Future<void> _migrate(Map<String, Object?> a, _Migration m) => _run(() async {
    await _c.request('serverRealm.migrate', _migrateArgs(a, m));
    final to = m.storage;
    final repository = m.repository.text.trim();
    _migrations.remove('${a['repository']}')?.dispose();
    return tomSecretsRef(
      'realms.serve.migratedMessage',
      params: {'to': to, 'repository': repository},
    );
  });

  static String _host(Object? address) =>
      Uri.tryParse('$address')?.host ?? '$address';

  /// The server realm id a repository is adopted as by default: its name,
  /// lower case, other characters as `-`.
  static String _defaultServerRealm(String repository) {
    final name = repository
        .split('/')
        .last
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9-]'), '-');
    final trimmed = name.replaceAll(RegExp('^-+|-+\$'), '');
    final id = trimmed.length < 3 ? '$trimmed-realm' : trimmed;
    return id.length > 32 ? id.substring(0, 32) : id;
  }

  bool get _adoptReady =>
      _server != null &&
      _repository != null &&
      _token.text.trim().isNotEmpty &&
      (_serverRealm.text.trim().isEmpty ||
          RegExp(r'^[a-z0-9][a-z0-9-]{2,31}$')
              .hasMatch(_serverRealm.text.trim()));

  Widget _gap() => SizedBox(height: TomSecretsSpacing.s);

  Widget _adoptedCard(Map<String, Object?> a) {
    final repository = '${a['repository']}';
    final serverOnly = a['serverOnly'] == true;
    final viaServer = a['viaServer'] == true;
    final parallel = a['parallelAccess'] == true;
    final params = {
      'repository': repository,
      'server': _host(a['server']),
      'client': a['client'],
      'realm': a['realm'],
    };
    final revoke = _revoke[repository];
    final migration = _migrations[repository];
    final key = repository.replaceAll('/', '-');
    return Card(
      key: Key('tsm-serve-realm-$key'),
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(
              tomId: 'realms.serve.adoptedText',
              params: params,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            _gap(),
            if (serverOnly)
              TomText(
                tomId: 'realms.serve.serverOnlyText',
                key: Key('tsm-serve-server-only-$key'),
              )
            else if (parallel)
              TomText(
                tomId: 'realms.serve.parallelText',
                key: Key('tsm-serve-parallel-$key'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            _gap(),
            for (final d in (a['devices'] as List? ?? const []))
              TomText(
                tomId: 'realms.serve.deviceStateText',
                key: Key('tsm-serve-device-$key-${(d as Map)['device']}'),
                params: {
                  'device': d['device'],
                  'self': d['self'] == true,
                  'state': d['state'],
                },
              ),
            if (revoke != null) ...[
              _gap(),
              TomText(
                tomId: 'realms.serve.revokeText',
                key: Key('tsm-serve-revoke-$key'),
              ),
              for (final d in revoke)
                TomText(
                  tomId: 'realms.serve.revokeDeviceText',
                  key: Key('tsm-serve-revoke-$key-${d['device']}'),
                  params: {
                    'device': d['device'],
                    'auth': d['githubAuth'] ?? '',
                    'expires': '${d['githubTokenExpires'] ?? ''}'
                        .split('T')
                        .first,
                  },
                ),
            ],
            if (_confirmServerOnly == repository) ...[
              _gap(),
              TomText(tomId: 'realms.serve.serverOnlyConfirmText'),
              _gap(),
              Wrap(
                spacing: TomSecretsSpacing.s,
                children: [
                  TomTextButton(
                    tomId: 'common.cancelButton',
                    onPressed: _busy
                        ? null
                        : () => setState(() => _confirmServerOnly = null),
                  ),
                  TomFilledButton(
                    tomId: 'realms.serve.serverOnlyGoButton',
                    key: Key('tsm-serve-server-only-go-$key'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'realms.serve.serverOnlyGoButton',
                            () => _serverOnly(repository, true),
                          ),
                  ),
                ],
              ),
            ],
            _gap(),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.s,
              children: [
                if (!serverOnly && !viaServer)
                  TomFilledButton(
                    tomId: 'realms.serve.useServerButton',
                    key: Key('tsm-serve-use-$key'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'realms.serve.useServerButton',
                            () => _useServer(repository, true),
                          ),
                  ),
                if (!serverOnly && viaServer)
                  TomOutlinedButton(
                    tomId: 'realms.serve.directButton',
                    key: Key('tsm-serve-direct-$key'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'realms.serve.directButton',
                            () => _useServer(repository, false),
                          ),
                  ),
                if (!serverOnly && viaServer)
                  TomOutlinedButton(
                    tomId: 'realms.serve.serverOnlyButton',
                    key: Key('tsm-serve-server-only-$key-button'),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _confirmServerOnly = repository),
                  ),
                if (serverOnly)
                  TomOutlinedButton(
                    tomId: 'realms.serve.parallelAgainButton',
                    key: Key('tsm-serve-parallel-again-$key'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'realms.serve.parallelAgainButton',
                            () => _serverOnly(repository, false),
                          ),
                  ),
                if (migration == null)
                  TomOutlinedButton(
                    tomId: 'realms.serve.migrateButton',
                    key: Key('tsm-serve-migrate-$key'),
                    onPressed: _busy
                        ? null
                        : () => setState(
                            () => _migrations[repository] = _Migration(),
                          ),
                  ),
              ],
            ),
            if (migration != null) ..._migrationFields(a, migration, key),
          ],
        ),
      ),
    );
  }

  List<Widget> _migrationFields(
    Map<String, Object?> a,
    _Migration m,
    String key,
  ) {
    final loss = m.loss;
    final ready =
        m.storage == 'local' ||
        (m.repository.text.trim().contains('/') &&
            m.token.text.trim().isNotEmpty);
    return [
      _gap(),
      TomText(tomId: 'realms.serve.migrateText'),
      Wrap(
        spacing: TomSecretsSpacing.s,
        children: [
          for (final (storage, id) in [
            ('local', tomSecretsId('realms.add.storageServerChip')),
            ('github', tomSecretsId('realms.add.storageGitHubChip')),
          ])
            TomChoiceChip(
              tomId: id,
              key: Key('tsm-serve-migrate-$key-$storage'),
              selected: m.storage == storage,
              onSelected: _busy
                  ? null
                  : (_) => setState(() {
                      m
                        ..storage = storage
                        ..loss = null;
                    }),
            ),
        ],
      ),
      if (m.storage == 'github') ...[
        _gap(),
        TomTextField(
          tomId: 'realms.add.repositoryField',
          key: Key('tsm-serve-migrate-$key-repository'),
          controller: m.repository,
          enabled: !_busy,
          onChanged: (_) => setState(() => m.loss = null),
        ),
        _gap(),
        TomSecretsPasswordInput(
          tomId: tomSecretsId('realms.serve.tokenField'),
          fieldKey: Key('tsm-serve-migrate-$key-token'),
          controller: m.token,
          enabled: !_busy,
          onChanged: (_) => setState(() => m.loss = null),
        ),
      ],
      if (loss != null) ...[
        _gap(),
        TomText(
          tomId: 'realms.serve.lossText',
          key: Key('tsm-serve-loss-$key'),
          params: {
            'storage': loss['storage'] ?? '',
            'commits': loss['commits'] ?? '',
            'counted': loss['commits'] != null,
            'versions': loss['versions'] ?? 0,
          },
        ),
      ],
      _gap(),
      Wrap(
        spacing: TomSecretsSpacing.s,
        children: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _busy
                ? null
                : () => setState(
                    () => _migrations.remove('${a['repository']}')?.dispose(),
                  ),
          ),
          if (loss == null)
            TomFilledButton(
              tomId: 'realms.serve.lossButton',
              key: Key('tsm-serve-loss-check-$key'),
              onPressed: _busy || !ready
                  ? null
                  : _actions.trigger(
                      'realms.serve.lossButton',
                      () => _checkLoss(a, m),
                    ),
            )
          else
            TomFilledButton(
              tomId: 'realms.serve.migrateGoButton',
              key: Key('tsm-serve-migrate-go-$key'),
              onPressed: _busy || !ready
                  ? null
                  : _actions.trigger(
                      'realms.serve.migrateGoButton',
                      () => _migrate(a, m),
                    ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _adoptFields(List<({String address, String client})> servers) {
    if (_candidates.isEmpty) return const [];
    if (servers.isEmpty) {
      return [
        _gap(),
        TomText(
          tomId: 'realms.serve.noServerText',
          key: const Key('tsm-serve-no-server'),
        ),
      ];
    }
    return [
      _gap(),
      TomText(tomId: 'realms.serve.adoptText'),
      _gap(),
      Wrap(
        spacing: TomSecretsSpacing.s,
        runSpacing: TomSecretsSpacing.s,
        children: [
          for (final repository in _candidates)
            TomChoiceChip(
              tomId: 'realms.serve.repositoryChip',
              params: {'repository': repository},
              key: Key(
                'tsm-serve-repository-${repository.replaceAll('/', '-')}',
              ),
              selected: _repository == repository,
              onSelected: _busy
                  ? null
                  : (_) => setState(() => _repository = repository),
            ),
        ],
      ),
      _gap(),
      Wrap(
        spacing: TomSecretsSpacing.s,
        runSpacing: TomSecretsSpacing.s,
        children: [
          for (final server in servers)
            TomChoiceChip(
              tomId: 'realms.add.onServerChip',
              params: {
                'server': _host(server.address),
                'client': server.client,
              },
              key: Key('tsm-serve-server-${server.client}'),
              selected: _server == server,
              onSelected: _busy
                  ? null
                  : (_) => setState(() => _server = server),
            ),
        ],
      ),
      _gap(),
      TomTextField(
        tomId: 'realms.serve.serverRealmField',
        key: const Key('tsm-serve-server-realm'),
        controller: _serverRealm,
        enabled: !_busy,
        onChanged: (_) => setState(() {}),
      ),
      _gap(),
      TomSecretsPasswordInput(
        tomId: tomSecretsId('realms.serve.tokenField'),
        fieldKey: const Key('tsm-serve-token'),
        controller: _token,
        enabled: !_busy,
        onChanged: (_) => setState(() {}),
      ),
      _gap(),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TomFilledButton(
          tomId: 'realms.serve.adoptButton',
          key: const Key('tsm-serve-adopt'),
          onPressed: _busy || !_adoptReady
              ? null
              : _actions.trigger('realms.serve.adoptButton', _adopt),
        ),
      ),
    ];
  }

  @override
  Widget buildContent(BuildContext context) {
    final servers = tomSecretsRealmServers(
      context.watch<TomSecretsServiceConnection>().realms,
    );
    if (_server == null && servers.isNotEmpty) _server = servers.first;
    final done = _done;
    return TomAlertDialog(
      tomId: 'realms.serve.serveDialog',
      params: {'name': widget.realm},
      key: const Key('tsm-serve-realm'),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomText(tomId: 'realms.serve.explanationText'),
              if (!_loaded) ...[
                _gap(),
                const Center(child: CircularProgressIndicator()),
              ],
              for (final a in _adopted) ...[_gap(), _adoptedCard(a)],
              if (_loaded && _adopted.isEmpty && _candidates.isEmpty) ...[
                _gap(),
                TomText(
                  tomId: 'realms.serve.nothingText',
                  key: const Key('tsm-serve-nothing'),
                ),
              ],
              ..._adoptFields(servers),
              if (done != null) ...[
                _gap(),
                Text(tomSecretsText(done), key: const Key('tsm-serve-done')),
              ],
              if (_error != null) ...[
                _gap(),
                TomSecretsErrorText(
                  tomSecretsText(_error!),
                  textKey: const Key('tsm-serve-error'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.closeButton',
          key: const Key('tsm-serve-close'),
          onPressed: _actions.trigger(
            'common.closeButton',
            () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}
