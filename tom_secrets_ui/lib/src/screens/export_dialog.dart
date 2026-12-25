// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Export dialog (part-password-manager, DP-40), from a vault's or a
/// group's menu in the vault browser: the vault or group written as
///
/// - **KDBX**, a copy under a new master password of its own (for KeePass
///   and every tool reading KDBX; encrypted);
/// - **CSV**, for other tools;
/// - **Bitwarden JSON**, so a move to Bitwarden keeps folders, item types
///   and custom fields.
///
/// CSV and Bitwarden JSON hold every password in plaintext: the dialog says
/// so before anything is written. The result names what the format does not
/// carry. The file is saved where the user chooses (the host's files).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// The export formats.
enum TomSecretsExportFormat {
  /// A KDBX copy under a new master password.
  kdbx('kdbx'),

  /// CSV for other tools.
  csv('csv'),

  /// Bitwarden's JSON export.
  bitwardenJson('json');

  const TomSecretsExportFormat(this.extension);

  /// The file name's extension.
  final String extension;

  /// Whether the file holds the passwords in plaintext.
  bool get plaintext => this != kdbx;
}

/// What an export wrote.
final class TomSecretsExportResult {
  /// [items] entries written, [lost] what the format does not carry.
  const TomSecretsExportResult(this.items, this.lost);

  /// How many entries the file holds.
  final int items;

  /// What it does not carry.
  final List<String> lost;
}

/// Writes [group] of [store] (default the whole vault) as [format] and
/// hands the bytes with [suggestedName] to [save]; KDBX under [password].
/// Answers what was written, or null when the user cancelled the save.
Future<TomSecretsExportResult?> tomSecretsExport(
  TomSecretsSession session, {
  required String store,
  KdbxUuid? group,
  required TomSecretsExportFormat format,
  String? password,
  required Future<bool> Function(String name, Uint8List bytes) save,
}) async {
  final vault = session.vaults.firstWhere((v) => v.store == store);
  final from = group == null ? null : session.groupOf(store, group);
  final base = from == null ? store : (from.name.get() ?? store);
  final Uint8List bytes;
  final TomSecretsExportResult result;
  switch (format) {
    case TomSecretsExportFormat.kdbx:
      bytes = await tomSecretsExportKdbx(
        vault.file,
        tomSecretsVaultCredentials(password: password),
        name: base,
        group: from,
      );
      result = TomSecretsExportResult(
        tomSecretsExportEntries(vault.file, group: from).length,
        const [],
      );
    case TomSecretsExportFormat.csv:
      final e = tomSecretsExportCsv(vault.file, group: from);
      bytes = Uint8List.fromList(utf8.encode(e.text));
      result = TomSecretsExportResult(e.items, e.lost);
    case TomSecretsExportFormat.bitwardenJson:
      final e = tomSecretsExportBitwardenJson(vault.file, group: from);
      bytes = Uint8List.fromList(utf8.encode(e.text));
      result = TomSecretsExportResult(e.items, e.lost);
  }
  final suffix = format == TomSecretsExportFormat.bitwardenJson
      ? '_bitwarden'
      : '';
  final saved = await save('$base$suffix.${format.extension}', bytes);
  bytes.fillRange(0, bytes.length, 0);
  return saved ? result : null;
}

/// Shows the Export dialog for [store] (or its [group]).
Future<void> tomSecretsShowExportDialog(
  BuildContext context, {
  required String store,
  KdbxUuid? group,
}) => TomDialogs.showDialog<void>(
  context: context,
  builder: (_) => _ExportDialog(store: store, group: group),
);

class _ExportDialog extends TomStatefulWidget {
  _ExportDialog({required this.store, this.group});

  final String store;
  final KdbxUuid? group;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends TomState<_ExportDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  TomSecretsExportFormat _format = TomSecretsExportFormat.kdbx;
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  TomSecretsTextRef? _error;
  TomSecretsExportResult? _result;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    final files = context.read<TomSecretsHost>().files;
    final session = context.read<TomSecretsSession>();
    if (files == null) {
      setState(() => _error = tomSecretsRef('export.noFilesMessage'));
      return;
    }
    if (_format == TomSecretsExportFormat.kdbx) {
      if (_password.text.length < 8) {
        setState(() => _error = tomSecretsRef('export.shortPasswordMessage'));
        return;
      }
      if (_password.text != _repeat.text) {
        setState(() => _error = tomSecretsRef('export.passwordsDifferMessage'));
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await tomSecretsExport(
        session,
        store: widget.store,
        group: widget.group,
        format: _format,
        password: _password.text,
        save: files.save,
      );
      if (mounted) setState(() => _result = result);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => _error = tomSecretsRef(
            'export.failedMessage',
            params: {'error': '$e'},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final session = context.watch<TomSecretsSession>();
    final group = widget.group == null
        ? null
        : session.groupOf(widget.store, widget.group!);
    final result = _result;
    final error = _error;
    return TomAlertDialog(
      tomId: 'export.exportDialog',
      params: {
        'store': widget.store,
        'isGroup': group != null,
        'group': group?.name.get(),
      },
      key: const Key('tsm-export'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TomSecretsSpacing.s,
          children: [
            Wrap(
              spacing: TomSecretsSpacing.s,
              children: [
                for (final f in TomSecretsExportFormat.values)
                  TomChoiceChip(
                    tomId: switch (f) {
                      TomSecretsExportFormat.kdbx => tomSecretsId(
                        'export.formats.kdbxChip',
                      ),
                      TomSecretsExportFormat.csv => tomSecretsId(
                        'export.formats.csvChip',
                      ),
                      TomSecretsExportFormat.bitwardenJson => tomSecretsId(
                        'export.formats.bitwardenJsonChip',
                      ),
                    },
                    key: Key('tsm-export-format-${f.name}'),
                    selected: _format == f,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() {
                            _format = f;
                            _result = null;
                            _error = null;
                          }),
                  ),
              ],
            ),
            SizedBox(height: TomSecretsSpacing.s),
            if (_format == TomSecretsExportFormat.kdbx) ...[
              TomText(tomId: 'export.kdbxText'),
              TomSecretsPasswordInput(
                tomId: 'export.passwordField',
                fieldKey: const Key('tsm-export-password'),
                controller: _password,
              ),
              TomSecretsPasswordInput(
                tomId: 'export.repeatField',
                fieldKey: const Key('tsm-export-repeat'),
                controller: _repeat,
              ),
            ] else
              Container(
                key: const Key('tsm-export-warning'),
                padding: EdgeInsets.all(TomSecretsSpacing.s),
                color: theme.colorScheme.errorContainer,
                child: TomText(
                  tomId: 'export.plaintextText',
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            if (error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.s),
                child: TomSecretsErrorText(
                  tomSecretsText(error),
                  textKey: const Key('tsm-export-error'),
                ),
              ),
            if (result != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.s),
                child: TomText(
                  tomId: 'export.resultText',
                  params: {
                    'count': result.items,
                    'lost': result.lost.isEmpty ? null : result.lost,
                  },
                  key: const Key('tsm-export-result'),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (result == null)
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _actions.trigger(
              'common.cancelButton',
              () => Navigator.of(context).pop(),
            ),
          )
        else
          TomTextButton(
            tomId: 'common.closeButton',
            onPressed: _actions.trigger(
              'common.closeButton',
              () => Navigator.of(context).pop(),
            ),
          ),
        if (result == null)
          TomFilledButton(
            tomId: 'export.runButton',
            key: const Key('tsm-export-run'),
            onPressed: _busy
                ? null
                : _actions.trigger('export.runButton', _export),
          ),
      ],
    );
  }
}
