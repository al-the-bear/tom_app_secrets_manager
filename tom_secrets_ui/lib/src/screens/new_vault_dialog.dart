// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Creating a further vault beside the primary (part-app; protocol.md 6.4
/// `vault.create`), from the vault browser, the Environments screen and the
/// Import screen: its name, its kind (and for a system vault the environment
/// it serves in, or every environment), where it lives (beside the primary by default, another
/// GitHub repository or a file), its keys (a master password given or
/// generated and kept in the primary, a key file: none, the primary's or a
/// new one) and its outer encryption (a key the repository already uses, or
/// a new one). The dialog then offers copies of the new key material and the
/// new emergency sheet (BP-37).
///
/// "Add an existing vault" (`vault.add`, `vault.candidates`) lists the vault
/// files beside the listed vaults and the vaults removed with their keys
/// kept, or takes a location typed in, and the keys of a vault whose keys
/// were not kept.
library;

import '../widgets/password_input.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show ScopeCapture;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/new_vault.dart';
import '../state/rotation.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/development_checks.dart';
import '../widgets/emergency_sheet_offer.dart';
import '../widgets/generator_dialog.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart' show TomSecretsActions;

/// Shows the New vault dialog, prefilled with [name], [kind] and
/// [environment]; answers what it created, or null when cancelled.
Future<TomSecretsVaultCreated?> tomSecretsShowNewVaultDialog(
  BuildContext context, {
  String? name,
  TomSecretsVaultKind kind = TomSecretsVaultKind.personal,
  String? environment,
}) => TomDialogs.showDialog<TomSecretsVaultCreated>(
  context: context,
  barrierDismissible: false,
  builder: (_) => TomSecretsNewVaultDialog(
    name: name,
    kind: kind,
    environment: environment,
  ),
);

/// The New vault dialog.
class TomSecretsNewVaultDialog extends TomStatefulWidget {
  /// The dialog, prefilled with [name], [kind] and [environment].
  TomSecretsNewVaultDialog({
    this.name,
    this.kind = TomSecretsVaultKind.personal,
    this.environment,
    super.key,
  });

  /// The name proposed, or null.
  final String? name;

  /// The kind proposed.
  final TomSecretsVaultKind kind;

  /// The environment proposed for a system vault, or null.
  final String? environment;

  @override
  State<TomSecretsNewVaultDialog> createState() => _NewVaultState();
}

class _NewVaultState extends TomState<TomSecretsNewVaultDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _name = TextEditingController(text: widget.name ?? '');
  late final _environment = TextEditingController(
    text: widget.environment ?? '',
  );
  final _purpose = TextEditingController();
  final _repository = TextEditingController();
  final _folder = TextEditingController();
  final _token = TextEditingController();
  final _password = TextEditingController();
  // [D] On a tsm server.
  final _serverAddress = TextEditingController();
  final _client = TextEditingController();
  final _realm = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _wordsConfirmed = false;
  bool _reading = false;
  late TomSecretsVaultKind _kind = widget.kind;
  Set<TomSecretsDevelopmentRelaxation> _development =
      TomSecretsDevelopmentRelaxation.defaults;
  TomSecretsNewVaultPlace _place = TomSecretsNewVaultPlace.besidePrimary;
  bool _generate = true;
  TomSecretsNewKeyFile _keyFile = TomSecretsNewKeyFile.none;
  bool _outer = false;
  String? _repositoryKey;
  TomSecretsOuterCipher _cipher = TomSecretsOuterCipher.xchacha20Poly1305;
  // The keys the repository's vaults use, for the repository they were
  // read for.
  String? _knownFor;
  List<TomSecretsKnownRepositoryKey> _known = const [];
  bool _running = false;

  /// What went wrong: the service's refusal, the session's text, or a
  /// message of another package (a literal runtime text); or a text of the
  /// dialog ([_problem]).
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _problem;
  TomSecretsVaultCreated? _done;
  final Set<String> _saved = {};

  // "Add an existing vault".
  bool _existing = false;
  Future<({List<TomSecretsVaultCandidate> vaults, List<String> unreachable})>?
  _candidates;
  TomSecretsVaultCandidate? _picked;
  final _typed = TextEditingController();
  final _outerKey = TextEditingController();
  ({String name, Uint8List bytes})? _existingKeyFile;

  @override
  void dispose() {
    for (final c in [
      _name,
      _environment,
      _purpose,
      _repository,
      _folder,
      _token,
      _password,
      _typed,
      _outerKey,
      _serverAddress,
      _client,
      _realm,
      _serverKey,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  TomSecretsSession get _session => context.read<TomSecretsSession>();

  TomSecretsNewVaultSpec get _spec => TomSecretsNewVaultSpec(
    name: _name.text.trim(),
    kind: _kind,
    environment: _kind == TomSecretsVaultKind.system
        ? _environment.text.trim()
        : null,
    purpose: _purpose.text,
    development: _kind == TomSecretsVaultKind.development ? _development : null,
    place: _place,
    repository: _repository.text,
    folder: _folder.text,
    outer: _outer,
    repositoryKey: _outer ? _repositoryKey : null,
    cipher: _cipher,
    password: _generate ? null : _password.text,
    keyFile: _keyFile,
    githubToken: _place == TomSecretsNewVaultPlace.github ? _token.text : null,
    serverAddress: _serverAddress.text,
    client: _client.text,
    realm: _realm.text,
    serverIdentity: _wordsConfirmed ? _server?.identity : null,
  );

  /// The new vault's locator, or why it cannot be named yet: a text of the
  /// dialog ([problem]) or the refusal of the name or place ([refusal]: the
  /// state's text, or the locator's own message, a literal).
  ({String? location, TomSecretsTextRef? problem, TomSecretsTextRef? refusal})
  get _where {
    final primary = _session.vaults.firstOrNull;
    if (primary == null) {
      return (
        location: null,
        problem: tomSecretsRef('newVault.create.noPrimaryMessage'),
        refusal: null,
      );
    }
    if (_name.text.trim().isEmpty) {
      return (
        location: null,
        problem: tomSecretsRef('newVault.create.nameMissingMessage'),
        refusal: null,
      );
    }
    try {
      return (
        location: tomSecretsNewVaultLocation(_spec, primary.location),
        problem: null,
        refusal: null,
      );
    } on ArgumentError catch (e) {
      return (
        location: null,
        problem: null,
        refusal: tomSecretsNewVaultRefusal(e),
      );
    }
  }

  bool get _ready =>
      _where.location != null &&
      (_generate || _password.text.isNotEmpty) &&
      (_place != TomSecretsNewVaultPlace.tsmServer ||
          (_server != null && _wordsConfirmed));

  /// **[D]** Reads the tsm server's identity (or takes the key pasted) and
  /// shows its words for the user to compare.
  Future<void> _readServer() async {
    setState(() {
      _reading = true;
      _server = null;
      _wordsConfirmed = false;
      _error = null;
      _problem = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _serverAddress.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  /// Reads the keys the repository of [location] uses, once per repository.
  void _loadKnown(String location) {
    final repository = tomSecretsRepositoryOf(location);
    if (_knownFor == repository) return;
    _knownFor = repository;
    unawaited(
      _session.repositoryKeysAt(location).then((known) {
        if (!mounted || _knownFor != repository) return;
        setState(() {
          _known = known;
          if (!known.any((k) => k.key == _repositoryKey)) _repositoryKey = null;
        });
      }),
    );
  }

  Future<void> _create() async {
    setState(() {
      _running = true;
      _error = null;
      _problem = null;
    });
    try {
      final done = await _session.createVault(_spec);
      if (mounted) setState(() => _done = done);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsNewVaultRefusal(e));
    } on StateError catch (e) {
      if (mounted) setState(() => _error = tomSecretsStateRefusal(e));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// The location typed in: `github:…` and `file:…` as they are,
  /// `owner/repository/path.kdbx` as a `github:` vault, an absolute path
  /// as a `file:` one; null when it names none.
  static String? tomSecretsTypedLocation(String typed) {
    final t = typed.trim();
    if (t.isEmpty) return null;
    String? candidate;
    if (t.startsWith('github:') || t.startsWith('file:')) {
      candidate = t;
    } else if (t.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(t)) {
      candidate = 'file:$t';
    } else if (t.split('/').length >= 3) {
      candidate = 'github:$t';
    }
    if (candidate == null) return null;
    try {
      TomSecretsVaultLocator.parse(candidate);
      return candidate;
    } on Object {
      return null;
    }
  }

  /// The existing vault's location: the one picked, else the one typed.
  String? get _existingLocation =>
      _picked?.location ?? tomSecretsTypedLocation(_typed.text);

  bool get _keysKept =>
      _picked != null &&
      _picked!.keysKept &&
      _picked!.location == _existingLocation;

  bool get _existingReady =>
      _existingLocation != null &&
      _name.text.trim().isNotEmpty &&
      (_keysKept || _password.text.isNotEmpty || _existingKeyFile != null);

  Future<void> _add() async {
    final location = _existingLocation!;
    setState(() {
      _running = true;
      _error = null;
      _problem = null;
    });
    try {
      final kept = _keysKept;
      final name = _name.text.trim();
      await _session.addExistingVault(
        name,
        location,
        password: kept || _password.text.isEmpty ? null : _password.text,
        keyFile: kept ? null : _existingKeyFile?.bytes,
        outerKey: kept || _outerKey.text.trim().isEmpty
            ? null
            : _outerKey.text.trim(),
        githubToken: _token.text,
      );
      if (mounted) {
        Navigator.pop(
          context,
          TomSecretsVaultCreated(
            store: name,
            location: location,
            passwordGenerated: false,
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        final id = switch ((e.kind, e.details['reason'])) {
          ('denied', 'bad_password') => tomSecretsId(
            'newVault.existing.badKeysMessage',
          ),
          ('not_found', _) => tomSecretsId('newVault.existing.notFoundMessage'),
          ('malformed', 'keys') => tomSecretsId(
            'newVault.existing.noKeysKeptMessage',
          ),
          _ => null,
        };
        setState(() {
          if (id == null) {
            _error = tomSecretsDescribeAdminError(e);
          } else {
            _problem = tomSecretsRef(id, params: {'location': location});
          }
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// The error under the form (call it in [buildContent]): the service's
  /// message as it words it, else the dialog's text; null when none.
  String? get _errorText {
    final shown = _error ?? _problem;
    return shown == null ? null : tomSecretsText(shown);
  }

  /// The error under the form, when there is one.
  List<Widget> _errorRow() {
    final error = _errorText;
    return [
      if (error != null) ...[
        SizedBox(height: TomSecretsSpacing.s),
        // The service's refusal, the session's or the dialog's text, or a
        // message of another package (a literal).
        TomSecretsErrorText(error, textKey: const Key('tsm-newvault-error')),
      ],
    ];
  }

  Widget _existingForm(BuildContext context) {
    final scope = ScopeCapture();
    final theme = Theme.of(context);
    final candidates = _candidates ??= _session.vaultCandidates();
    final location = _existingLocation;
    final kept = _keysKept;
    void changed(String _) => setState(() {
      _error = null;
      _problem = null;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'newVault.existing.foundText',
          style: theme.textTheme.titleSmall,
        ),
        FutureBuilder(
          future: candidates,
          builder: scope.wrap2((
            BuildContext context,
            AsyncSnapshot<
              ({
                List<TomSecretsVaultCandidate> vaults,
                List<String> unreachable,
              })
            >
            snapshot,
          ) {
            if (snapshot.hasError) {
              return TomText(
                tomId: 'newVault.existing.listFailedText',
                key: const Key('tsm-newvault-candidates-error'),
                params: {'error': '${snapshot.error}'},
              );
            }
            final found = snapshot.data;
            if (found == null) {
              return Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.s),
                child: LinearProgressIndicator(),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (found.vaults.isEmpty)
                  TomText(
                    tomId: 'newVault.existing.noneFoundText',
                    key: const Key('tsm-newvault-candidates-none'),
                  ),
                RadioGroup<String>(
                  groupValue: _picked?.location,
                  onChanged: (v) => setState(() {
                    _picked = found.vaults
                        .where((c) => c.location == v)
                        .firstOrNull;
                    _typed.clear();
                    if (_picked != null) _name.text = _picked!.name;
                    _error = null;
                    _problem = null;
                  }),
                  child: Column(
                    children: [
                      for (final c in found.vaults)
                        TomRadioListTile<String>(
                          tomId: 'newVault.existing.candidateRadio',
                          key: Key('tsm-newvault-candidate-${c.location}'),
                          // The location is data.
                          params: {'location': c.location},
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: c.location,
                          subtitle: c.keysKept
                              ? TomText(
                                  tomId: 'newVault.existing.keptText',
                                  params: {'name': c.name},
                                )
                              : TomText(
                                  tomId: 'newVault.existing.needsKeysText',
                                ),
                        ),
                    ],
                  ),
                ),
                if (found.unreachable.isNotEmpty)
                  TomText(
                    tomId: 'newVault.existing.unreachableText',
                    params: {'locations': found.unreachable},
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
              ],
            );
          }),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'newVault.existing.locationField',
          key: const Key('tsm-newvault-existing-location'),
          controller: _typed,
          enabled: !_running,
          onChanged: (v) => setState(() {
            if (v.trim().isNotEmpty) _picked = null;
            _error = null;
            _problem = null;
          }),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'newVault.nameField',
          key: const Key('tsm-newvault-name'),
          controller: _name,
          enabled: !_running,
          onChanged: changed,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (kept)
          TomText(
            tomId: 'newVault.existing.keysKeptText',
            key: const Key('tsm-newvault-keys-kept'),
          )
        else ...[
          TomSecretsPasswordInput(
            tomId: 'newVault.existing.passwordField',
            fieldKey: const Key('tsm-newvault-existing-password'),
            controller: _password,
            enabled: !_running,
            onChanged: changed,
          ),
          Row(
            children: [
              Expanded(
                child: TomText(
                  tomId: 'newVault.existing.keyFileText',
                  // The file's name is data.
                  params: {'name': _existingKeyFile?.name},
                ),
              ),
              TomTextButton(
                tomId: 'newVault.existing.chooseKeyFileButton',
                key: const Key('tsm-newvault-existing-keyfile'),
                onPressed:
                    _running || context.read<TomSecretsHost>().files == null
                    ? null
                    : _actions.trigger(
                        'newVault.existing.chooseKeyFileButton',
                        () async {
                          final picked = await context
                              .read<TomSecretsHost>()
                              .files!
                              .pick();
                          if (picked != null && mounted) {
                            setState(() => _existingKeyFile = picked);
                          }
                        },
                      ),
              ),
            ],
          ),
          if (location != null && location.endsWith(tomSecretsOuterSuffix))
            TomTextField(
              tomId: 'newVault.existing.repositoryKeyField',
              key: const Key('tsm-newvault-existing-outer'),
              controller: _outerKey,
              enabled: !_running,
              onChanged: changed,
            ),
        ],
        if (location != null && location.startsWith('github:'))
          TomTextField(
            tomId: 'newVault.existing.tokenField',
            key: const Key('tsm-newvault-existing-token'),
            controller: _token,
            enabled: !_running,
          ),
        ..._errorRow(),
      ],
    );
  }

  Future<void> _saveCopy(String what, String name, Uint8List bytes) async {
    final files = context.read<TomSecretsHost>().files;
    if (files == null) return;
    if (await files.save(name, bytes) && mounted) {
      setState(() => _saved.add(what));
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final done = _done;
    return TomAlertDialog(
      tomId: 'newVault.newVaultDialog',
      params: {'store': done?.store},
      key: const Key('tsm-newvault'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: done != null
              ? _result(context, done)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TomSegmentedButton<bool>(
                      tomId: 'newVault.modeSelect',
                      key: const Key('tsm-newvault-mode'),
                      segments: [
                        ButtonSegment(
                          value: false,
                          label: TomText(tomId: 'newVault.createOption'),
                        ),
                        ButtonSegment(
                          value: true,
                          label: TomText(
                            tomId: 'newVault.existingOption',
                            key: const Key('tsm-newvault-mode-existing'),
                          ),
                        ),
                      ],
                      selected: {_existing},
                      onSelectionChanged: _running
                          ? null
                          : (v) => setState(() {
                              _existing = v.single;
                              _error = null;
                              _problem = null;
                            }),
                    ),
                    SizedBox(height: TomSecretsSpacing.m),
                    _existing ? _existingForm(context) : _form(context),
                  ],
                ),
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
              if (_existing)
                TomFilledButton(
                  tomId: 'newVault.existing.addButton',
                  params: {'running': _running},
                  key: const Key('tsm-newvault-add'),
                  onPressed: _running || !_existingReady
                      ? null
                      : _actions.trigger(
                          'newVault.existing.addButton',
                          () => unawaited(_add()),
                        ),
                )
              else
                TomFilledButton(
                  tomId: 'newVault.create.createButton',
                  params: {'running': _running},
                  key: const Key('tsm-newvault-create'),
                  onPressed: _running || !_ready
                      ? null
                      : _actions.trigger(
                          'newVault.create.createButton',
                          () => unawaited(_create()),
                        ),
                ),
            ]
          : [
              TomFilledButton(
                tomId: 'newVault.result.doneButton',
                key: const Key('tsm-newvault-done'),
                onPressed: _actions.trigger(
                  'newVault.result.doneButton',
                  () => Navigator.pop(context, done),
                ),
              ),
            ],
    );
  }

  Widget _form(BuildContext context) {
    final theme = Theme.of(context);
    final where = _where;
    final location = where.location;
    final problem = where.problem;
    if (_outer && location != null) _loadKnown(location);
    final environments = _session.resolution.config.stores.keys.toList()
      ..sort();
    void changed(String _) => setState(() {
      _error = null;
      _problem = null;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomTextField(
          tomId: 'newVault.nameField',
          key: const Key('tsm-newvault-name'),
          controller: _name,
          enabled: !_running,
          onChanged: changed,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomDropdownButtonFormField<TomSecretsVaultKind>(
          tomId: 'newVault.create.kindSelect',
          key: const Key('tsm-newvault-kind'),
          value: _kind,
          items: [
            TomDropdownMenuItem(
              tomId: 'newVault.create.kinds.personalOption',
              value: TomSecretsVaultKind.personal,
              child: TomText(tomId: 'newVault.create.kinds.personalOption'),
            ),
            TomDropdownMenuItem(
              tomId: 'newVault.create.kinds.systemOption',
              value: TomSecretsVaultKind.system,
              child: TomText(tomId: 'newVault.create.kinds.systemOption'),
            ),
            TomDropdownMenuItem(
              tomId: 'newVault.create.kinds.developmentOption',
              value: TomSecretsVaultKind.development,
              child: TomText(tomId: 'newVault.create.kinds.developmentOption'),
            ),
            TomDropdownMenuItem(
              tomId: 'newVault.create.kinds.sharedOption',
              value: TomSecretsVaultKind.shared,
              enabled: false,
              child: TomText(tomId: 'newVault.create.kinds.sharedOption'),
            ),
          ],
          onChanged: _running
              ? null
              : (k) => setState(() => _kind = k ?? _kind),
        ),
        if (_kind == TomSecretsVaultKind.development) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'newVault.create.relaxedChecksText',
            style: theme.textTheme.titleSmall,
          ),
          TomSecretsDevelopmentChecks(
            key: const Key('tsm-newvault-dev-checks'),
            value: _development,
            onChanged: _running
                ? null
                : (v) => setState(() => _development = v),
          ),
        ],
        if (_kind == TomSecretsVaultKind.system) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomTextField(
            tomId: 'newVault.create.environmentField',
            // The environment names are data.
            params: {'environments': environments},
            key: const Key('tsm-newvault-env'),
            controller: _environment,
            enabled: !_running,
            onChanged: changed,
          ),
        ],
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'newVault.create.purposeField',
          key: const Key('tsm-newvault-purpose'),
          controller: _purpose,
          enabled: !_running,
        ),
        SizedBox(height: TomSecretsSpacing.l),
        TomText(
          tomId: 'newVault.create.whereText',
          style: theme.textTheme.titleSmall,
        ),
        RadioGroup<TomSecretsNewVaultPlace>(
          groupValue: _place,
          onChanged: (p) {
            if (!_running && p != null) setState(() => _place = p);
          },
          child: Column(
            children: [
              TomRadioListTile(
                tomId: 'newVault.create.besidePrimaryRadio',
                key: const Key('tsm-newvault-place-beside'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.besidePrimary,
              ),
              TomRadioListTile(
                tomId: 'newVault.create.githubRadio',
                key: const Key('tsm-newvault-place-github'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.github,
              ),
              TomRadioListTile(
                tomId: 'newVault.create.fileRadio',
                key: const Key('tsm-newvault-place-file'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.file,
              ),
              TomRadioListTile(
                tomId: 'newVault.create.tsmServerRadio',
                key: const Key('tsm-newvault-place-tsm'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewVaultPlace.tsmServer,
              ),
            ],
          ),
        ),
        if (_place == TomSecretsNewVaultPlace.tsmServer)
          TomSecretsServerFields(
            address: _serverAddress,
            client: _client,
            realm: _realm,
            serverKey: _serverKey,
            server: _server,
            confirmed: _wordsConfirmed,
            enabled: !_running,
            reading: _reading,
            onChanged: () => setState(() {
              _server = null;
              _wordsConfirmed = false;
              _error = null;
              _problem = null;
            }),
            onNameChanged: () => setState(() {
              _error = null;
              _problem = null;
            }),
            onRead: _readServer,
            onConfirmed: (v) => setState(() => _wordsConfirmed = v),
          ),
        if (_place == TomSecretsNewVaultPlace.github) ...[
          TomTextField(
            tomId: 'newVault.create.repositoryField',
            key: const Key('tsm-newvault-repo'),
            controller: _repository,
            enabled: !_running,
            onChanged: changed,
          ),
          TomSecretsPasswordInput(
            tomId: 'newVault.create.tokenField',
            fieldKey: const Key('tsm-newvault-token'),
            controller: _token,
            enabled: !_running,
          ),
        ],
        if (_place != TomSecretsNewVaultPlace.besidePrimary)
          TomTextField(
            tomId: _place == TomSecretsNewVaultPlace.file
                ? tomSecretsId('newVault.create.fileFolderField')
                : _place == TomSecretsNewVaultPlace.tsmServer
                ? tomSecretsId('newVault.create.realmFolderField')
                : tomSecretsId('newVault.create.repositoryFolderField'),
            key: const Key('tsm-newvault-folder'),
            controller: _folder,
            enabled: !_running,
            onChanged: changed,
          ),
        SizedBox(height: TomSecretsSpacing.s),
        Text(
          // The location is data; a refusal the state's text or the
          // locator's own message (a literal).
          location ??
              switch (problem ?? where.refusal) {
                final why? => tomSecretsText(why),
                null => '',
              },
          key: const Key('tsm-newvault-location'),
          style: location == null
              ? TextStyle(color: theme.colorScheme.error)
              : tomSecretsMonospace(),
        ),
        SizedBox(height: TomSecretsSpacing.l),
        TomText(
          tomId: 'newVault.create.keysText',
          style: theme.textTheme.titleSmall,
        ),
        TomSwitchListTile(
          tomId: 'newVault.create.generateSwitch',
          key: const Key('tsm-newvault-generate'),
          contentPadding: EdgeInsets.zero,
          value: _generate,
          onChanged: _running ? null : (v) => setState(() => _generate = v),
        ),
        if (!_generate)
          TomSecretsPasswordInput(
            tomId: 'newVault.create.passwordField',
            fieldKey: const Key('tsm-newvault-password'),
            controller: _password,
            enabled: !_running,
            onChanged: changed,
            decoration: InputDecoration(
              suffixIcon: TomIconButton(
                tomId: 'newVault.create.generateIconButton',
                icon: const Icon(Icons.casino_outlined),
                onPressed: _actions.trigger(
                  'newVault.create.generateIconButton',
                  () async {
                    final generated = await tomSecretsShowGenerator(context);
                    if (generated != null) {
                      setState(() => _password.text = generated);
                    }
                  },
                ),
              ),
            ),
          ),
        SizedBox(height: TomSecretsSpacing.s),
        TomText(
          tomId: 'newVault.create.keyFileText',
          style: theme.textTheme.bodyMedium,
        ),
        RadioGroup<TomSecretsNewKeyFile>(
          groupValue: _keyFile,
          onChanged: (v) {
            if (!_running && v != null) setState(() => _keyFile = v);
          },
          child: Column(
            children: [
              TomRadioListTile(
                tomId: 'newVault.create.noKeyFileRadio',
                key: const Key('tsm-newvault-keyfile-none'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewKeyFile.none,
              ),
              TomRadioListTile(
                tomId: 'newVault.create.primaryKeyFileRadio',
                key: const Key('tsm-newvault-keyfile-primary'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewKeyFile.primary,
              ),
              TomRadioListTile(
                tomId: 'newVault.create.newKeyFileRadio',
                key: const Key('tsm-newvault-keyfile-new'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsNewKeyFile.generate,
              ),
            ],
          ),
        ),
        TomSwitchListTile(
          tomId: 'newVault.create.outerSwitch',
          key: const Key('tsm-newvault-outer'),
          contentPadding: EdgeInsets.zero,
          value: _outer,
          onChanged: _running ? null : (v) => setState(() => _outer = v),
        ),
        if (_outer) ...[
          RadioGroup<String?>(
            groupValue: _repositoryKey,
            onChanged: (v) {
              if (!_running) setState(() => _repositoryKey = v);
            },
            child: Column(
              children: [
                TomRadioListTile<String?>(
                  tomId: 'newVault.create.newRepositoryKeyRadio',
                  key: const Key('tsm-newvault-repokey-new'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: null,
                ),
                for (final k in _known)
                  TomRadioListTile<String?>(
                    tomId: 'newVault.create.knownKeyRadio',
                    // The vaults' names and the key id are data.
                    params: {'vaults': k.vaults, 'keyId': k.keyId},
                    key: Key('tsm-newvault-repokey-${k.keyId}'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: k.key,
                  ),
              ],
            ),
          ),
          TomDropdownButtonFormField<TomSecretsOuterCipher>(
            tomId: 'newVault.create.cipherSelect',
            key: const Key('tsm-newvault-cipher'),
            value: _cipher,
            items: [
              TomDropdownMenuItem(
                tomId: 'newVault.create.ciphers.xchachaOption',
                value: TomSecretsOuterCipher.xchacha20Poly1305,
                child: TomText(tomId: 'newVault.create.ciphers.xchachaOption'),
              ),
              TomDropdownMenuItem(
                tomId: 'newVault.create.ciphers.aesOption',
                value: TomSecretsOuterCipher.aes256Gcm,
                child: TomText(tomId: 'newVault.create.ciphers.aesOption'),
              ),
            ],
            onChanged: _running
                ? null
                : (v) => setState(() => _cipher = v ?? _cipher),
          ),
        ],
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'newVault.create.explanationText',
          style: theme.textTheme.bodySmall,
        ),
        ..._errorRow(),
      ],
    );
  }

  Widget _result(BuildContext context, TomSecretsVaultCreated done) {
    final theme = Theme.of(context);
    final files = context.read<TomSecretsHost>().files;
    final keyFile = done.keyFile;
    final repositoryKey = done.repositoryKey;
    return Column(
      key: const Key('tsm-newvault-result'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'newVault.result.locationText',
          params: {'store': done.store, 'location': done.location},
        ),
        if (done.passwordGenerated)
          TomText(tomId: 'newVault.result.passwordGeneratedText'),
        if (keyFile != null || repositoryKey != null) ...[
          SizedBox(height: TomSecretsSpacing.m),
          TomText(
            tomId: 'newVault.result.keepCopyText',
            style: theme.textTheme.bodySmall,
          ),
          if (files != null && keyFile != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TomTextButton(
                tomId: 'newVault.result.saveKeyFileButton',
                key: const Key('tsm-newvault-save-keyfile'),
                icon: Icon(
                  _saved.contains('keyFile') ? Icons.check : Icons.save_alt,
                ),
                onPressed: _actions.trigger(
                  'newVault.result.saveKeyFileButton',
                  () => unawaited(
                    _saveCopy('keyFile', '${done.store}.keyx', keyFile),
                  ),
                ),
              ),
            ),
          if (files != null && repositoryKey != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TomTextButton(
                tomId: 'newVault.result.saveRepositoryKeyButton',
                key: const Key('tsm-newvault-save-repokey'),
                icon: Icon(
                  _saved.contains('repositoryKey')
                      ? Icons.check
                      : Icons.save_alt,
                ),
                onPressed: _actions.trigger(
                  'newVault.result.saveRepositoryKeyButton',
                  () => unawaited(
                    _saveCopy(
                      'repositoryKey',
                      '${done.store}.repository-key.txt',
                      Uint8List.fromList(utf8.encode('$repositoryKey\n')),
                    ),
                  ),
                ),
              ),
            ),
        ],
        SizedBox(height: TomSecretsSpacing.m),
        // BP-37: the sheet lists every vault and its key material.
        TomText(
          tomId: 'newVault.result.emergencySheetText',
          style: theme.textTheme.bodySmall,
        ),
        TomSecretsEmergencySheetOffer(sheet: _session.emergencySheet),
      ],
    );
  }
}

/// **[D]** The fields of a vault on a tsm server (protocol.md 6.16), in the
/// New vault dialog and the Move dialog: the server's address, the client
/// and the realm, the server key when it is reached through a tunnel, the
/// button that reads the server's identity, its words, and the check that
/// they are the words the server's owner gave.
class TomSecretsServerFields extends TomStatelessWidget {
  /// The fields over the controllers given; [server] the identity read,
  /// [confirmed] whether its words were confirmed.
  TomSecretsServerFields({
    super.key,
    required this.address,
    required this.client,
    required this.realm,
    required this.serverKey,
    required this.server,
    required this.confirmed,
    required this.enabled,
    required this.reading,
    required this.onChanged,
    required this.onNameChanged,
    required this.onRead,
    required this.onConfirmed,
    this.showRealm = true,
  });

  /// The server's address.
  final TextEditingController address;

  /// The client.
  final TextEditingController client;

  /// The realm.
  final TextEditingController realm;

  /// The server key pasted (a tunnel).
  final TextEditingController serverKey;

  /// The identity read, or null.
  final TomSecretsServerIdentity? server;

  /// Whether its words were confirmed.
  final bool confirmed;

  /// Whether the fields take input.
  final bool enabled;

  /// Whether the identity is being read.
  final bool reading;

  /// The address or the key changed (the identity is read again).
  final VoidCallback onChanged;

  /// The client or the realm changed.
  final VoidCallback onNameChanged;

  /// Read the identity.
  final Future<void> Function() onRead;

  /// The words confirmed or not.
  final ValueChanged<bool> onConfirmed;

  /// Whether the client and realm fields are shown.
  final bool showRealm;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions(TomScope.current);
    final theme = Theme.of(context);
    final words = server?.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomTextField(
          tomId: 'newVault.server.addressField',
          key: const Key('tsm-server-address'),
          controller: address,
          enabled: enabled,
          onChanged: (_) => onChanged(),
        ),
        if (showRealm)
          Row(
            children: [
              Expanded(
                child: TomTextField(
                  tomId: 'newVault.server.clientField',
                  key: const Key('tsm-server-client'),
                  controller: client,
                  enabled: enabled,
                  onChanged: (_) => onNameChanged(),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                child: TomTextField(
                  tomId: 'newVault.server.realmField',
                  key: const Key('tsm-server-realm'),
                  controller: realm,
                  enabled: enabled,
                  onChanged: (_) => onNameChanged(),
                ),
              ),
            ],
          ),
        TomTextField(
          tomId: 'newVault.server.keyField',
          key: const Key('tsm-server-key'),
          controller: serverKey,
          enabled: enabled,
          onChanged: (_) => onChanged(),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Align(
          alignment: Alignment.centerLeft,
          child: TomOutlinedButton(
            tomId: 'newVault.server.readButton',
            params: {'reading': reading},
            key: const Key('tsm-server-read'),
            onPressed: !enabled || reading
                ? null
                : actions.trigger(
                    'newVault.server.readButton',
                    () => unawaited(onRead()),
                  ),
          ),
        ),
        if (words != null) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'newVault.server.wordsText',
            style: theme.textTheme.bodySmall,
          ),
          // The server's words (data, computed here from its key).
          SelectableText(
            words,
            key: const Key('tsm-server-words'),
            style: tomSecretsMonospace(),
          ),
          TomCheckboxListTile(
            tomId: 'newVault.server.sameWordsCheckbox',
            key: const Key('tsm-server-words-same'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: confirmed,
            onChanged: enabled ? (v) => onConfirmed(v ?? false) : null,
          ),
        ],
      ],
    );
  }
}
