// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Clients › Release keys (protocol.md 6.31): the release keys this
/// approver can read (of its server groups and of hosts outside a group),
/// registered from the pipeline's public half (pasted, or read from its
/// file) with the program patterns and an expiry, removed; and the release
/// statements of the last 90 days, those published from this device and
/// those the hosts took (their audit).
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../ports/desktop_ports.dart';
import '../state/clients.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;

/// The release keys tab.
class TomSecretsReleaseKeysView extends TomStatefulWidget {
  /// The tab.
  TomSecretsReleaseKeysView({super.key});

  @override
  State<TomSecretsReleaseKeysView> createState() => _ReleaseKeysState();
}

class _ReleaseKeysState extends TomState<TomSecretsReleaseKeysView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  TomSecretsReleaseKeyList? _list;
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _notice;
  bool _busy = false;

  TomSecretsClientsApi get _api =>
      TomSecretsClientsApi(context.read<TomSecretsServiceConnection>());

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() => _run(() async {
    final list = await _api.releaseKeys();
    if (mounted) setState(() => _list = list);
  });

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
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final added = await TomDialogs.showDialog<_NewReleaseKey>(
      context: context,
      builder: (_) => _AddReleaseKeyDialog(),
    );
    if (added == null) return;
    if (await _run(
      () => _api.addReleaseKey(
        added.target,
        keyId: added.keyId,
        key: added.key,
        programs: added.programs,
        expires: added.expires,
      ),
    )) {
      setState(
        () => _notice = tomSecretsRef(
          'releaseKeys.keys.addedMessage',
          params: {'keyId': added.keyId, 'target': '${added.target}'},
        ),
      );
      await _load();
    }
  }

  Future<void> _remove(TomSecretsReleaseKeyRow key) async {
    if (await _run(() => _api.removeReleaseKey(key.target, key.keyId))) {
      setState(
        () => _notice = tomSecretsRef(
          'releaseKeys.keys.removedMessage',
          params: {'keyId': key.keyId, 'target': '${key.target}'},
        ),
      );
      await _load();
    }
  }

  String _date(DateTime? t) =>
      t == null ? '—' : t.toLocal().toIso8601String().substring(0, 16);

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final list = _list;
    return ListView(
      key: const Key('tsm-release-keys'),
      padding: EdgeInsets.all(TomSecretsSpacing.l),
      children: [
        TomText(tomId: 'releaseKeys.introText'),
        SizedBox(height: TomSecretsSpacing.m),
        Row(
          children: [
            Expanded(
              child: Text(
                _texts.text('releaseKeys.keys.keysSection.title'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            TomIconButton(
              tomId: 'releaseKeys.keys.refreshIconButton',
              key: const Key('tsm-release-keys-refresh'),
              icon: const Icon(Icons.refresh),
              onPressed: _busy
                  ? null
                  : _actions.trigger(
                      'releaseKeys.keys.refreshIconButton',
                      _load,
                    ),
            ),
            TomFilledButton(
              tomId: 'releaseKeys.keys.addButton',
              key: const Key('tsm-release-keys-add'),
              icon: const Icon(Icons.add, size: 18),
              onPressed: _busy
                  ? null
                  : _actions.trigger('releaseKeys.keys.addButton', _add),
            ),
          ],
        ),
        if (list != null && list.keys.isEmpty)
          TomText(tomId: 'releaseKeys.keys.noneText'),
        for (final k in list?.keys ?? const <TomSecretsReleaseKeyRow>[])
          ListTile(
            key: Key('tsm-release-key-${k.keyId}-${k.target}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              k.target.isGroup ? Icons.dns_outlined : Icons.computer,
            ),
            title: TomText(
              tomId: 'releaseKeys.keys.keyText',
              params: {
                'keyId': k.keyId.substring(
                  0,
                  k.keyId.length < 12 ? k.keyId.length : 12,
                ),
                'target': '${k.target}',
              },
            ),
            subtitle: TomText(
              tomId: 'releaseKeys.keys.scopeText',
              params: {
                'programs': k.programs,
                'expires': k.expires == null ? null : _date(k.expires),
                'addedBy': k.addedBy,
              },
            ),
            trailing: TomIconButton(
              tomId: 'releaseKeys.keys.removeIconButton',
              key: Key('tsm-release-key-remove-${k.keyId}-${k.target}'),
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy
                  ? null
                  : _actions.trigger(
                      'releaseKeys.keys.removeIconButton',
                      () => _remove(k),
                    ),
            ),
          ),
        if (_notice case final notice?)
          Text(
            tomSecretsText(notice, _texts),
            key: const Key('tsm-release-keys-notice'),
          ),
        if (_error case final error?)
          TomSecretsErrorText(tomSecretsText(error, _texts)),
        SizedBox(height: TomSecretsSpacing.l),
        Text(
          _texts.text('releaseKeys.published.publishedSection.title'),
          style: theme.textTheme.titleMedium,
        ),
        if (list != null && list.published.isEmpty)
          TomText(tomId: 'releaseKeys.published.noneText'),
        for (final r in list?.published ?? const <TomSecretsReleaseRow>[])
          TomText(
            tomId: 'releaseKeys.published.publishedText',
            key: Key('tsm-release-published-${r.release}'),
            params: {
              'release': r.release,
              'version': r.version,
              'program': r.program,
              'target': r.target,
              'time': _date(r.time),
            },
          ),
        SizedBox(height: TomSecretsSpacing.l),
        Text(
          _texts.text('releaseKeys.taken.takenSection.title'),
          style: theme.textTheme.titleMedium,
        ),
        if (list != null && list.taken.isEmpty)
          TomText(tomId: 'releaseKeys.taken.noneText'),
        for (final r in list?.taken ?? const <TomSecretsReleaseRow>[])
          TomText(
            tomId: 'releaseKeys.taken.takenText',
            key: Key('tsm-release-taken-${r.host}-${r.release}'),
            params: {
              'host': r.host,
              'release': r.release,
              'program': r.program,
              'time': _date(r.time),
            },
          ),
      ],
    );
  }
}

/// A release key as the dialog read it.
typedef _NewReleaseKey = ({
  TomSecretsReleaseTarget target,
  String keyId,
  Map<String, Object?> key,
  List<String> programs,
  DateTime? expires,
});

/// The public half `{keyId, key}` of [text] (what `tsm release keygen
/// --public` writes), or null.
({String keyId, Map<String, Object?> key})? tomSecretsReadReleasePublicHalf(
  String text,
) {
  try {
    final json = jsonDecode(text);
    if (json is! Map) return null;
    final keyId = json['keyId'];
    final key = json['key'];
    if (keyId is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(keyId) ||
        key is! Map ||
        key['ed25519'] is! String ||
        key['mlDsa65'] is! String) {
      return null;
    }
    return (keyId: keyId, key: key.cast<String, Object?>());
  } on FormatException {
    return null;
  }
}

class _AddReleaseKeyDialog extends TomStatefulWidget {
  _AddReleaseKeyDialog();

  @override
  State<_AddReleaseKeyDialog> createState() => _AddReleaseKeyState();
}

class _AddReleaseKeyState extends TomState<_AddReleaseKeyDialog> {
  final _target = TextEditingController();
  final _public = TextEditingController();
  final _programs = TextEditingController();
  final _days = TextEditingController(text: '365');

  @override
  void dispose() {
    _target.dispose();
    _public.dispose();
    _programs.dispose();
    _days.dispose();
    super.dispose();
  }

  /// The public half read from its file (`tsm release keygen --public`).
  Future<void> _readFile() async {
    final picked = await context.read<TomSecretsHost>().files?.pick();
    if (picked == null) return;
    setState(
      () => _public.text = utf8.decode(picked.bytes, allowMalformed: true),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final target = TomSecretsReleaseTarget.parse(_target.text);
    final public = tomSecretsReadReleasePublicHalf(_public.text);
    final programs = [
      for (final p in _programs.text.split(','))
        if (p.trim().isNotEmpty) p.trim(),
    ];
    final days = int.tryParse(_days.text.trim());
    final valid =
        target != null &&
        public != null &&
        programs.isNotEmpty &&
        (_days.text.trim().isEmpty || (days != null && days > 0));
    return TomAlertDialog(
      tomId: 'releaseKeys.add.addDialog',
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(tomId: 'releaseKeys.add.introText'),
            TomTextField(
              tomId: 'releaseKeys.add.targetField',
              key: const Key('tsm-release-add-target'),
              controller: _target,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
            ),
            TomTextField(
              tomId: 'releaseKeys.add.publicField',
              key: const Key('tsm-release-add-public'),
              controller: _public,
              autocorrect: false,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TomTextButton(
                tomId: 'releaseKeys.add.fileButton',
                key: const Key('tsm-release-add-file'),
                icon: const Icon(Icons.file_open_outlined, size: 18),
                onPressed: _readFile,
              ),
            ),
            if (_public.text.trim().isNotEmpty && public == null)
              TomText(
                tomId: 'releaseKeys.add.publicText',
                key: const Key('tsm-release-add-public-invalid'),
              ),
            TomTextField(
              tomId: 'releaseKeys.add.programsField',
              key: const Key('tsm-release-add-programs'),
              controller: _programs,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
            ),
            TomTextField(
              tomId: 'releaseKeys.add.daysField',
              key: const Key('tsm-release-add-days'),
              controller: _days,
              keyboardType: TextInputType.number,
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
          tomId: 'releaseKeys.add.addButton',
          key: const Key('tsm-release-add-confirm'),
          onPressed: valid
              ? () => Navigator.pop(context, (
                  target: target,
                  keyId: public.keyId,
                  key: public.key,
                  programs: programs,
                  expires: days == null
                      ? null
                      : DateTime.now().toUtc().add(Duration(days: days)),
                ))
              : null,
        ),
      ],
    );
  }
}
