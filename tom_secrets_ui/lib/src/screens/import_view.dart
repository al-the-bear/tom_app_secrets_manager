// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Import screen (part-app, Screens › Import): pick the export
/// (1Password's 1PUX or CSV, Enpass's JSON or CSV, Bitwarden's JSON — a
/// password-protected one opened with its password —, a browser's CSV), or
/// another KDBX file (imported as a group or merged, opened with its own
/// password or key file). For an export: choose where each of the
/// source's vaults goes (a group of a vault, so several source vaults can go
/// to groups of one vault or to different vault files), preview the mapping
/// and what the format loses, run, read the report. Re-importing skips what
/// was imported already. Afterwards the app reminds the user that the export
/// holds every password in plaintext and offers to delete it. Exports are
/// made from a vault's or group's menu (`tomSecretsShowExportDialog`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_core_sync/tom_core_sync.dart' show TomMergeRefusedException;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/import_model.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/save_progress.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'new_vault_dialog.dart';

/// Opens the Import screen on its own route (the First run wizard's last
/// step offers it).
Future<void> tomSecretsShowImport(BuildContext context) =>
    Navigator.of(context).push(
      TomPageRoute<void>(
        scope: tomSecretsScopeOf(context),
        builder: (_) => Scaffold(
          appBar: AppBar(title: TomText(tomId: 'import.page.titleText')),
          body: TomSecretsImportView(),
        ),
      ),
    );

/// The outcomes in the order the report lists them.
const List<TomSecretsImportOutcome> _outcomes = [
  TomSecretsImportOutcome.added,
  TomSecretsImportOutcome.updated,
  TomSecretsImportOutcome.conflict,
  TomSecretsImportOutcome.unchanged,
  TomSecretsImportOutcome.notInExport,
  TomSecretsImportOutcome.leftOut,
  TomSecretsImportOutcome.notImported,
  TomSecretsImportOutcome.passkeyKept,
];

/// The Import screen.
class TomSecretsImportView extends TomStatefulWidget {
  /// The screen.
  TomSecretsImportView({super.key});

  @override
  State<TomSecretsImportView> createState() => _ImportState();
}

class _ImportState extends TomState<TomSecretsImportView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  String? _path;
  String? _fileName;
  List<TomSecretsImportFormat> _formats = const [];
  TomSecretsImportFormat? _format;
  // The name the Enpass vault gets in the source (data, as typed).
  final _vaultName = TextEditingController(text: 'Vault');
  TomSecretsImportSource? _source;
  TomSecretsTextRef? _error;
  final Map<String, String> _stores = {};
  final Map<String, TextEditingController> _groups = {};
  bool _archived = false;
  TomSecretsImportReport? _report;
  bool _running = false;
  bool _exportGone = false;
  final _exportPassword = TextEditingController();
  bool _needsPassword = false;
  // The KeePass import.
  final _kdbxPassword = TextEditingController();
  final _kdbxName = TextEditingController();
  Uint8List? _kdbxKeyFile;
  String? _kdbxKeyFileName;
  bool _kdbxMerge = false;
  String? _kdbxStore;
  TomSecretsTextRef? _kdbxResult;

  @override
  void dispose() {
    _vaultName.dispose();
    _exportPassword.dispose();
    _kdbxPassword.dispose();
    _kdbxName.dispose();
    for (final c in _groups.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick() async {
    final files = context.read<TomSecretsHost>().files;
    if (files == null) {
      setState(() => _error = tomSecretsRef('import.messages.noFilesMessage'));
      return;
    }
    final path = await files.choosePath(save: false);
    if (path == null || !mounted) return;
    final name = path.split(RegExp(r'[/\\]')).last;
    final formats = tomSecretsImportFormatsOf(name);
    TomSecretsImportFormat? guess;
    if (formats.length == 1) {
      guess = formats.single;
    } else {
      // The content tells several formats apart (a JSON of Bitwarden's or
      // Enpass's, a CSV of a browser's); the chips stay for the user.
      final bytes = await files.read(path);
      guess = tomSecretsGuessImportFormat(formats, bytes);
      bytes.fillRange(0, bytes.length, 0);
    }
    if (!mounted) return;
    final dot = name.lastIndexOf('.');
    setState(() {
      _path = path;
      _fileName = name;
      _formats = formats;
      _format = guess;
      _source = null;
      _report = null;
      _exportGone = false;
      _error = null;
      _needsPassword = false;
      _exportPassword.clear();
      _kdbxResult = null;
      _kdbxName.text = dot > 0 ? name.substring(0, dot) : name;
    });
    if (_format != null) await _read();
  }

  Future<void> _read() async {
    final files = context.read<TomSecretsHost>().files;
    final session = context.read<TomSecretsSession>();
    final path = _path;
    final format = _format;
    if (files == null || path == null || format == null) return;
    if (format.isKdbx) {
      // Opened at the import, with its own key.
      setState(() {
        _source = null;
        _report = null;
        _error = null;
      });
      return;
    }
    try {
      final bytes = await files.read(path);
      if (format == TomSecretsImportFormat.bitwardenJson &&
          tomSecretsBitwardenNeedsPassword(
            utf8.decode(bytes, allowMalformed: true),
          ) &&
          _exportPassword.text.isEmpty) {
        bytes.fillRange(0, bytes.length, 0);
        if (mounted) {
          setState(() {
            _needsPassword = true;
            _source = null;
            _error = null;
          });
        }
        return;
      }
      final TomSecretsImportSource source;
      try {
        source = await tomSecretsReadExport(
          format,
          bytes,
          vaultName: _vaultName.text.trim().isEmpty
              ? 'Vault'
              : _vaultName.text.trim(),
          password: _exportPassword.text,
        );
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
      final writable = [
        for (final v in session.vaults)
          if (session.readOnlyReason(v.store) == null) v.store,
      ];
      if (!mounted) return;
      setState(() {
        _source = source;
        _report = null;
        _error = writable.isEmpty
            ? tomSecretsRef('import.messages.noWritableVaultMessage')
            : null;
        for (final c in _groups.values) {
          c.dispose();
        }
        _groups.clear();
        _stores.clear();
        for (final v in source.vaults) {
          if (writable.isNotEmpty) _stores[v.id] = writable.first;
          _groups[v.id] = TextEditingController(
            text: '${source.displayName}/${v.name}',
          );
        }
      });
    } on TomSecretsImportFormatException catch (e) {
      _notThe(format, e.message);
    } on FormatException catch (e) {
      _notThe(format, e.message);
    }
  }

  /// Opens the KDBX file with its key and imports it as chosen.
  Future<void> _importKdbx() async {
    final files = context.read<TomSecretsHost>().files;
    final session = context.read<TomSecretsSession>();
    final path = _path;
    final store = _kdbxStore;
    if (files == null || path == null || store == null) return;
    setState(() {
      _running = true;
      _error = null;
      _kdbxResult = null;
    });
    try {
      final bytes = await files.read(path);
      final KdbxFile source;
      try {
        source = await tomSecretsReadForeignKdbx(
          bytes,
          tomSecretsVaultCredentials(
            password: _kdbxPassword.text.isEmpty ? null : _kdbxPassword.text,
            keyFile: _kdbxKeyFile,
          ),
        );
      } on KdbxInvalidKeyException {
        if (mounted) {
          setState(
            () => _error = tomSecretsRef(
              'import.messages.wrongKeyMessage',
              params: {'file': _fileName},
            ),
          );
        }
        return;
      } on Object catch (e) {
        if (mounted) {
          setState(
            () => _error = tomSecretsRef(
              'import.messages.notKdbxMessage',
              params: {'error': '$e'},
            ),
          );
        }
        return;
      }
      if (_kdbxMerge) {
        final r = await session.importKdbxMerged(source, store: store);
        _kdbxResult = r.isClean
            ? tomSecretsRef(
                'import.keepass.mergedCleanMessage',
                params: {'store': store},
              )
            : tomSecretsRef(
                'import.keepass.mergedMessage',
                params: {
                  'store': store,
                  'conflicts': r.conflicts.length,
                  'edits': r.editsAgainstDeletion.length,
                  'groups': r.keptGroups.length,
                },
              );
      } else {
        final r = await session.importKdbxAsGroup(
          source,
          store: store,
          name: _kdbxName.text.trim().isEmpty
              ? 'KeePass'
              : _kdbxName.text.trim(),
        );
        _kdbxResult = tomSecretsRef(
          'import.keepass.copiedMessage',
          params: {
            'entries': r.entries,
            'groups': r.groups,
            'store': store,
            'group': r.group,
          },
        );
      }
    } on TomMergeRefusedException {
      _error = tomSecretsRef(
        'import.messages.notACopyMessage',
        params: {'file': _fileName, 'store': store},
      );
    } on TomSecretsAdminException catch (e) {
      // The service's refusal, as `tomSecretsDescribeAdminError` says it
      // (a text reference, rendered with the error).
      _error = tomSecretsRef(
        'import.messages.notSavedMessage',
        params: {'reason': tomSecretsDescribeAdminError(e)},
      );
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _pickKeyFile() async {
    final files = context.read<TomSecretsHost>().files;
    if (files == null) return;
    final path = await files.choosePath(save: false);
    if (path == null) return;
    final bytes = await files.read(path);
    if (!mounted) return;
    setState(() {
      _kdbxKeyFile = bytes;
      _kdbxKeyFileName = path.split(RegExp(r'[/\\]')).last;
    });
  }

  void _notThe(TomSecretsImportFormat format, String why) {
    if (!mounted) return;
    // A protected export read with a wrong password is still the export.
    // The format's name (the state's text) and the importer's message
    // (data).
    setState(
      () => _error = _needsPassword
          ? tomSecretsRef(
              'import.messages.cannotOpenMessage',
              params: {'format': format.label, 'reason': why},
            )
          : tomSecretsRef(
              'import.messages.notTheFormatMessage',
              params: {'format': format.label, 'reason': why},
            ),
    );
  }

  /// The mapping menu's "Into a new vault…".
  static const String _newVault = '\u0000new';

  /// Creates a vault for the source vault [id] ([name] proposes its store
  /// name) and maps it there; its group starts at the root.
  Future<void> _intoNewVault(String id, String name) async {
    final proposed = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'^[-_]+|-+$'), '');
    final created = await tomSecretsShowNewVaultDialog(
      context,
      name: proposed.isEmpty ? null : proposed,
    );
    if (created == null || !mounted) return;
    setState(() {
      _stores[id] = created.store;
      _report = null;
      _error = null;
    });
  }

  Map<String, TomSecretsImportMapping> get _mappings => {
    for (final MapEntry(key: id, value: store) in _stores.entries)
      id: TomSecretsImportMapping(
        store,
        TomSecretsImportMapping.groupOf(_groups[id]!.text),
      ),
  };

  Future<void> _run({required bool dryRun}) async {
    final source = _source;
    if (source == null) return;
    final session = context.read<TomSecretsSession>();
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final report = await session.importExport(
        source,
        mappings: _mappings,
        includeArchived: _archived,
        dryRun: dryRun,
      );
      if (mounted) setState(() => _report = report);
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _report = null;
          _error = tomSecretsRef(
            'import.messages.notSavedMessage',
            params: {'reason': tomSecretsDescribeAdminError(e)},
          );
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _deleteExport() async {
    final files = context.read<TomSecretsHost>().files;
    final path = _path;
    if (files == null || path == null) return;
    final gone = await files.delete(path);
    if (mounted) setState(() => _exportGone = gone);
  }

  /// The `key` text of the element [id] under the current scope (call it in
  /// `buildContent`), with [params].
  static String _text(String id, String key, [Map<String, Object?>? params]) =>
      TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final session = context.watch<TomSecretsSession>();
    final source = _source;
    final report = _report;
    final error = _error;
    final writable = [
      for (final v in session.vaults)
        if (session.readOnlyReason(v.store) == null) v.store,
    ];
    return ListView(
      key: const Key('tsm-import'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 820,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TomSecretsSection(
                  title: _text(
                    tomSecretsId('import.export.exportSection'),
                    'title',
                  ),
                  icon: Icons.file_open_rounded,
                  children: [
                    TomText(tomId: 'import.export.formatsText'),
                    SizedBox(height: TomSecretsSpacing.s),
                    Row(
                      children: [
                        TomFilledButton(
                          tomId: 'import.export.chooseButton',
                          key: const Key('tsm-import-pick'),
                          tonal: true,
                          icon: const Icon(Icons.folder_open),
                          onPressed: _actions.trigger(
                            'import.export.chooseButton',
                            _pick,
                          ),
                        ),
                        SizedBox(width: TomSecretsSpacing.m),
                        if (_fileName != null)
                          Flexible(
                            // The file's name (data).
                            child: Text(
                              _fileName!,
                              overflow: TextOverflow.ellipsis,
                              style: tomSecretsMonospace(),
                            ),
                          ),
                      ],
                    ),
                    if (_formats.length > 1)
                      Wrap(
                        spacing: TomSecretsSpacing.s,
                        children: [
                          for (final f in _formats)
                            TomChoiceChip(
                              tomId: 'import.export.formatChip',
                              key: Key('tsm-import-format-${f.name}'),
                              // The format's name as the state words it.
                              params: {'format': tomSecretsText(f.label)},
                              selected: _format == f,
                              onSelected: (_) {
                                setState(() => _format = f);
                                unawaited(_read());
                              },
                            ),
                        ],
                      ),
                    if (_format?.asksVaultName ?? false)
                      TomTextField(
                        tomId: 'import.export.vaultNameField',
                        key: const Key('tsm-import-vault-name'),
                        controller: _vaultName,
                        decoration: const InputDecoration(isDense: true),
                        onSubmitted: (_) => unawaited(_read()),
                      ),
                    if (_needsPassword &&
                        _format == TomSecretsImportFormat.bitwardenJson)
                      Row(
                        children: [
                          Expanded(
                            child: TomSecretsPasswordInput(
                              tomId: 'import.export.passwordField',
                              fieldKey: const Key('tsm-import-export-password'),
                              controller: _exportPassword,
                              decoration: const InputDecoration(isDense: true),
                              onSubmitted: (_) => unawaited(_read()),
                            ),
                          ),
                          SizedBox(width: TomSecretsSpacing.s),
                          TomFilledButton(
                            tomId: 'import.export.openButton',
                            key: const Key('tsm-import-open'),
                            tonal: true,
                            onPressed: _actions.trigger(
                              'import.export.openButton',
                              _read,
                            ),
                          ),
                        ],
                      ),
                    if (error != null)
                      TomSecretsErrorText(
                        // Its parameters may be texts themselves (the
                        // format's name, the service's refusal).
                        tomSecretsText(error),
                        textKey: const Key('tsm-import-error'),
                      ),
                  ],
                ),
                if (source != null)
                  TomSecretsSection(
                    title: _text(
                      tomSecretsId('import.mapping.mappingSection'),
                      'title',
                    ),
                    icon: Icons.account_tree_rounded,
                    children: [
                      TomText(
                        tomId: 'import.mapping.sourceText',
                        params: {
                          // The export's name (data) and the format's name
                          // (the state's text).
                          'source': source.displayName,
                          'format': switch (_format) {
                            final f? => tomSecretsText(f.label),
                            null => null,
                          },
                          'vaults': source.vaults.length,
                          'items': source.vaults.fold<int>(
                            0,
                            (n, v) => n + v.items.length,
                          ),
                        },
                      ),
                      for (final v in source.vaults)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: TomSecretsSpacing.xs,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 180,
                                child: TomText(
                                  tomId: 'import.mapping.vaultText',
                                  params: {
                                    'vault': v.name,
                                    'count': v.items.length,
                                  },
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const Icon(Icons.arrow_forward, size: 16),
                              SizedBox(width: TomSecretsSpacing.s),
                              TomDropdownButton<String>(
                                itemHeight: kMinInteractiveDimension,
                                tomId: 'import.mapping.storeSelect',
                                key: Key('tsm-import-store-${v.id}'),
                                value: _stores[v.id],
                                isDense: true,
                                items: [
                                  for (final s in writable)
                                    // The vault's store name (data).
                                    DropdownMenuItem(value: s, child: Text(s)),
                                  TomDropdownMenuItem(
                                    tomId: 'import.mapping.newVaultOption',
                                    key: const Key('tsm-import-new-vault'),
                                    value: _newVault,
                                    child: TomText(
                                      tomId: 'import.mapping.newVaultOption',
                                    ),
                                  ),
                                ],
                                onChanged: (s) {
                                  if (s == _newVault) {
                                    unawaited(_intoNewVault(v.id, v.name));
                                    return;
                                  }
                                  setState(() {
                                    if (s != null) _stores[v.id] = s;
                                    _report = null;
                                  });
                                },
                              ),
                              SizedBox(width: TomSecretsSpacing.s),
                              Expanded(
                                child: TomTextField(
                                  tomId: 'import.mapping.groupField',
                                  key: Key('tsm-import-group-${v.id}'),
                                  controller: _groups[v.id],
                                  decoration: const InputDecoration(
                                    isDense: true,
                                  ),
                                  onChanged: (_) =>
                                      setState(() => _report = null),
                                ),
                              ),
                            ],
                          ),
                        ),
                      TomCheckboxListTile(
                        tomId: 'import.mapping.archivedCheckbox',
                        key: const Key('tsm-import-archived'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _archived,
                        onChanged: (v) => setState(() {
                          _archived = v == true;
                          _report = null;
                        }),
                      ),
                      Row(
                        children: [
                          TomOutlinedButton(
                            tomId: 'import.mapping.previewButton',
                            key: const Key('tsm-import-preview'),
                            onPressed: _running || _stores.isEmpty
                                ? null
                                : _actions.trigger(
                                    tomSecretsId(
                                      'import.mapping.previewButton',
                                    ),
                                    () => _run(dryRun: true),
                                  ),
                          ),
                          SizedBox(width: TomSecretsSpacing.s),
                          TomFilledButton(
                            tomId: 'import.mapping.importButton',
                            key: const Key('tsm-import-run'),
                            onPressed:
                                _running ||
                                    report == null ||
                                    !report.dryRun ||
                                    _stores.isEmpty
                                ? null
                                : _actions.trigger(
                                    tomSecretsId('import.mapping.importButton'),
                                    () => _run(dryRun: false),
                                  ),
                          ),
                          SizedBox(width: TomSecretsSpacing.m),
                          if (_running)
                            const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                      // A large vault's save, as it is sent.
                      const TomSecretsSaveProgressLine(),
                      if (source.notImported.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.only(top: TomSecretsSpacing.sm),
                          child: TomText(
                            tomId: 'import.mapping.notImportedText',
                            // What the importer names (data).
                            params: {
                              'items': [
                                for (final n in source.notImported)
                                  {'what': n.what, 'title': n.title},
                              ],
                            },
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                if (report != null) _reportCard(context, report),
                if (_format?.isKdbx ?? false) _keepassCard(context, writable),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _keepassCard(BuildContext context, List<String> writable) {
    final store = writable.contains(_kdbxStore)
        ? _kdbxStore
        : writable.firstOrNull;
    _kdbxStore = store;
    final result = _kdbxResult;
    return TomSecretsSection(
      key: const Key('tsm-import-kdbx'),
      title: _text(tomSecretsId('import.keepass.keepassSection'), 'title'),
      icon: Icons.key_rounded,
      children: [
        Row(
          children: [
            Expanded(
              child: TomSecretsPasswordInput(
                tomId: 'import.keepass.passwordField',
                fieldKey: const Key('tsm-import-kdbx-password'),
                controller: _kdbxPassword,
                decoration: const InputDecoration(isDense: true),
              ),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomOutlinedButton(
              tomId: 'import.keepass.keyFileButton',
              key: const Key('tsm-import-kdbx-keyfile'),
              // The chosen key file's name (data).
              params: {'keyFile': _kdbxKeyFileName},
              onPressed: _actions.trigger(
                'import.keepass.keyFileButton',
                _pickKeyFile,
              ),
            ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: TomSecretsSpacing.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TomChoiceChip(
              tomId: 'import.keepass.asGroupChip',
              key: const Key('tsm-import-kdbx-as-group'),
              selected: !_kdbxMerge,
              onSelected: (_) => setState(() => _kdbxMerge = false),
            ),
            TomChoiceChip(
              tomId: 'import.keepass.mergeChip',
              key: const Key('tsm-import-kdbx-merge'),
              selected: _kdbxMerge,
              onSelected: (_) => setState(() => _kdbxMerge = true),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomDropdownButton<String>(
              itemHeight: kMinInteractiveDimension,
              tomId: 'import.keepass.storeSelect',
              key: const Key('tsm-import-kdbx-store'),
              value: store,
              isDense: true,
              items: [
                for (final s in writable)
                  // The vault's store name (data).
                  DropdownMenuItem(value: s, child: Text(s)),
              ],
              onChanged: (s) => setState(() => _kdbxStore = s),
            ),
          ],
        ),
        if (!_kdbxMerge)
          TomTextField(
            tomId: 'import.keepass.groupField',
            key: const Key('tsm-import-kdbx-name'),
            controller: _kdbxName,
            decoration: const InputDecoration(isDense: true),
          ),
        if (_kdbxMerge)
          TomText(
            tomId: 'import.keepass.mergeText',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          TomText(
            tomId: 'import.keepass.asGroupText',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        SizedBox(height: TomSecretsSpacing.s),
        Row(
          children: [
            TomFilledButton(
              tomId: 'import.keepass.importButton',
              key: const Key('tsm-import-kdbx-run'),
              onPressed: _running || store == null
                  ? null
                  : _actions.trigger(
                      'import.keepass.importButton',
                      _importKdbx,
                    ),
            ),
            SizedBox(width: TomSecretsSpacing.m),
            if (_running)
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const TomSecretsSaveProgressLine(),
        if (result != null)
          Text(
            tomSecretsText(result),
            key: const Key('tsm-import-kdbx-result'),
          ),
      ],
    );
  }

  /// The chip text of [outcome] counted [n] times.
  static String _outcomeCount(TomSecretsImportOutcome outcome, int n) =>
      switch (outcome) {
        TomSecretsImportOutcome.added => TomTexts().count(
          'import.report.addedMessage',
          n,
        ),
        TomSecretsImportOutcome.updated => TomTexts().count(
          'import.report.updatedMessage',
          n,
        ),
        TomSecretsImportOutcome.conflict => TomTexts().count(
          'import.report.conflictMessage',
          n,
        ),
        TomSecretsImportOutcome.unchanged => TomTexts().count(
          'import.report.unchangedMessage',
          n,
        ),
        TomSecretsImportOutcome.notInExport => TomTexts().count(
          'import.report.notInExportMessage',
          n,
        ),
        TomSecretsImportOutcome.leftOut => TomTexts().count(
          'import.report.leftOutMessage',
          n,
        ),
        TomSecretsImportOutcome.notImported => TomTexts().count(
          'import.report.notImportedMessage',
          n,
        ),
        TomSecretsImportOutcome.passkeyKept => TomTexts().count(
          'import.report.passkeyKeptMessage',
          n,
        ),
      };

  /// How a line of the report names [outcome].
  static String _outcomeName(TomSecretsImportOutcome outcome) =>
      switch (outcome) {
        TomSecretsImportOutcome.added => _text(
          tomSecretsId('import.report.outcomes.addedText'),
          'label',
        ),
        TomSecretsImportOutcome.updated => _text(
          tomSecretsId('import.report.outcomes.updatedText'),
          'label',
        ),
        TomSecretsImportOutcome.conflict => _text(
          tomSecretsId('import.report.outcomes.conflictText'),
          'label',
        ),
        TomSecretsImportOutcome.unchanged => _text(
          tomSecretsId('import.report.outcomes.unchangedText'),
          'label',
        ),
        TomSecretsImportOutcome.notInExport => _text(
          tomSecretsId('import.report.outcomes.notInExportText'),
          'label',
        ),
        TomSecretsImportOutcome.leftOut => _text(
          tomSecretsId('import.report.outcomes.leftOutText'),
          'label',
        ),
        TomSecretsImportOutcome.notImported => _text(
          tomSecretsId('import.report.outcomes.notImportedText'),
          'label',
        ),
        TomSecretsImportOutcome.passkeyKept => _text(
          tomSecretsId('import.report.outcomes.passkeyKeptText'),
          'label',
        ),
      };

  Widget _reportCard(BuildContext context, TomSecretsImportReport report) {
    final theme = Theme.of(context);
    return TomSecretsSection(
      key: const Key('tsm-import-report'),
      title: report.dryRun
          ? _text(tomSecretsId('import.report.previewSection'), 'title')
          : _text(tomSecretsId('import.report.reportSection'), 'title'),
      icon: report.dryRun ? Icons.visibility_rounded : Icons.fact_check_rounded,
      children: [
        Wrap(
          spacing: TomSecretsSpacing.s,
          runSpacing: TomSecretsSpacing.s,
          children: [
            for (final outcome in _outcomes)
              if (report.count(outcome) > 0)
                TomSecretsChip(
                  _outcomeCount(outcome, report.count(outcome)),
                  key: Key('tsm-import-count-${outcome.name}'),
                  colour: switch (outcome) {
                    TomSecretsImportOutcome.added ||
                    TomSecretsImportOutcome.updated =>
                      theme.colorScheme.primary,
                    TomSecretsImportOutcome.conflict ||
                    TomSecretsImportOutcome.notImported =>
                      theme.colorScheme.error,
                    _ => theme.colorScheme.outline,
                  },
                ),
          ],
        ),
        if (report.lost.isNotEmpty) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'import.report.lostText',
            style: theme.textTheme.labelLarge,
          ),
          // What the importer says the format loses (data).
          for (final l in report.lost)
            TomText(tomId: 'import.report.lostLineText', params: {'line': l}),
        ],
        if (report.largestAttachments.isNotEmpty) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'import.report.attachmentsText',
            style: theme.textTheme.labelLarge,
          ),
          for (final a in report.largestAttachments.take(5))
            TomText(
              tomId: 'import.report.attachmentLineText',
              params: {
                'title': a.title,
                'name': a.name,
                'kib': (a.bytes / 1024).ceil(),
              },
            ),
        ],
        SizedBox(height: TomSecretsSpacing.s),
        TomExpansionTile(
          tomId: 'import.report.itemsTile',
          params: {'count': report.lines.length},
          // The theme's dense list tiles, as ExpansionTile took them.
          dense: true,
          tilePadding: EdgeInsets.zero,
          children: [
            for (final l in report.lines.take(500))
              TomListTile(
                tomId: 'import.report.lineTile',
                // The item's title, group and the importer's reason (data).
                params: {
                  'title': l.title.isEmpty ? null : l.title,
                  'outcome': _outcomeName(l.outcome),
                  'group': l.group,
                  'reason': l.reason,
                },
                dense: true,
              ),
          ],
        ),
        if (!report.dryRun) ...[
          const Divider(),
          // The importer's summary (data).
          Text(report.summary, key: const Key('tsm-import-summary')),
          SizedBox(height: TomSecretsSpacing.s),
          if (_exportGone)
            TomText(
              tomId: 'import.report.goneText',
              key: const Key('tsm-import-gone'),
            )
          else
            Row(
              children: [
                Expanded(
                  child: TomText(
                    tomId: 'import.report.plaintextText',
                    params: {'file': _fileName},
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
                TomFilledButton(
                  tomId: 'import.report.deleteButton',
                  key: const Key('tsm-import-delete'),
                  tonal: true,
                  onPressed: _actions.trigger(
                    'import.report.deleteButton',
                    _deleteExport,
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }
}
