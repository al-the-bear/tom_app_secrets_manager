// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The control-location dialog (protocol.md 6.14): where a server's key
/// file, waiting requests and audit go, laid out as L1–L4 with their
/// trade-offs (security.md), the recommended one marked (L2 for several
/// instances of one application, else L1). The repository is one of the
/// vault repositories, another one, or one created on GitHub with a pasted
/// token (private, Actions off). Pairing › "This is a server", "Make it a
/// server…" and a server's "Move its control files…" open it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/control_location.dart';
import '../state/text_ref.dart';
import 'actions.dart';
import 'password_input.dart';
import 'style.dart';

/// Opens the dialog for the server [device]; [repositories] are the vault
/// repositories (`owner/name`) offered first, [current] the place it has
/// now (shown, never offered again), [creator] makes a new repository.
/// Answers the choice, or null when it was cancelled.
Future<TomSecretsControlChoice?> showTomSecretsControlLocationDialog(
  BuildContext context, {
  required String device,
  required List<String> repositories,
  String? current,
  TomSecretsRepositoryCreator? creator,
}) => TomDialogs.showDialog<TomSecretsControlChoice>(
  context: context,
  builder: (_) => TomSecretsControlLocationDialog(
    device: device,
    repositories: repositories,
    current: current,
    creator: creator,
  ),
);

/// The dialog of [showTomSecretsControlLocationDialog].
class TomSecretsControlLocationDialog extends TomStatefulWidget {
  /// The dialog for [device].
  TomSecretsControlLocationDialog({
    super.key,
    required this.device,
    required this.repositories,
    this.current,
    this.creator,
  });

  /// The server.
  final String device;

  /// The vault repositories offered.
  final List<String> repositories;

  /// Its control location now, or null.
  final String? current;

  /// What creates a repository on GitHub.
  final TomSecretsRepositoryCreator? creator;

  @override
  State<TomSecretsControlLocationDialog> createState() =>
      _ControlLocationDialogState();
}

/// The value of the repository list's last entry: another repository.
const _another = '';

class _ControlLocationDialogState
    extends TomState<TomSecretsControlLocationDialog> {
  late final TomSecretsActions _actions = TomSecretsActions();
  var _several = false;
  TomSecretsServerLayout? _layout;
  late String _repository = widget.repositories.firstOrNull ?? _another;
  final _typed = TextEditingController();
  final _folder = TextEditingController();
  final _token = TextEditingController();
  var _create = false;
  var _busy = false;
  String? _problem;

  TomSecretsServerLayout get _recommended =>
      tomSecretsRecommendedLayout(severalInstances: _several);

  TomSecretsServerLayout get _chosen => _layout ?? _recommended;

  bool get _anotherRepository => _repository == _another;

  @override
  void dispose() {
    _typed.dispose();
    _folder.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      var slug = _anotherRepository ? _typed.text.trim() : _repository;
      final token = _token.text.trim();
      if (_anotherRepository && _create) {
        final [owner, name] = _ownerAndName(slug);
        slug = await (widget.creator ?? TomSecretsRepositoryCreator()).create(
          owner: owner,
          name: name,
          token: token,
        );
      }
      final control = tomSecretsControlLocationIn(slug, folder: _folder.text);
      if (control == widget.current) {
        setState(() => _problem = 'same');
        return;
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        TomSecretsControlChoice(
          layout: _chosen,
          control: control,
          token: _anotherRepository && token.isNotEmpty ? token : null,
        ),
      );
    } on TomSecretsLocatorException {
      setState(() => _problem = 'repository');
    } on TomSecretsRepositoryCreateException catch (e) {
      setState(() => _problem = 'create:${e.status} ${e.message}');
    } on Object catch (e) {
      setState(() => _problem = 'create:$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static List<String> _ownerAndName(String slug) {
    final parts = slug.split('/');
    if (parts.length != 2 || parts.any((p) => p.isEmpty)) {
      throw TomSecretsLocatorException('owner/name');
    }
    return parts;
  }

  Widget _layoutTile(TomSecretsServerLayout layout) {
    final id = switch (layout) {
      TomSecretsServerLayout.perServer => tomSecretsId(
        'controlLocation.perServerRadio',
      ),
      TomSecretsServerLayout.perType => tomSecretsId(
        'controlLocation.perTypeRadio',
      ),
      TomSecretsServerLayout.separateControl => tomSecretsId(
        'controlLocation.separateControlRadio',
      ),
      TomSecretsServerLayout.allServers => tomSecretsId(
        'controlLocation.allServersRadio',
      ),
      TomSecretsServerLayout.besidePrimary => throw StateError('not offered'),
    };
    return TomRadioListTile<TomSecretsServerLayout>(
      tomId: id,
      params: {'recommended': layout == _recommended},
      key: Key('tsm-control-layout-${layout.wireName}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      value: layout,
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final problem = _problem;
    return TomAlertDialog(
      tomId: 'controlLocation.controlDialog',
      params: {'device': widget.device},
      key: const Key('tsm-control-location'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomText(
                tomId: 'controlLocation.explanationText',
                params: {'device': widget.device},
              ),
              if (widget.current case final current?)
                TomText(
                  tomId: 'controlLocation.currentText',
                  params: {'control': current},
                  key: const Key('tsm-control-current'),
                  style: theme.textTheme.bodySmall,
                ),
              TomCheckboxListTile(
                tomId: 'controlLocation.severalCheckbox',
                key: const Key('tsm-control-several'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _several,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _several = v ?? false),
              ),
              RadioGroup<TomSecretsServerLayout>(
                groupValue: _chosen,
                onChanged: (l) => setState(() => _layout = l),
                child: Column(
                  children: [
                    for (final l in TomSecretsServerLayout.offered)
                      _layoutTile(l),
                  ],
                ),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              TomDropdownButton<String>(
                tomId: 'controlLocation.repositorySelect',
                key: const Key('tsm-control-repository'),
                value: _repository,
                isExpanded: true,
                items: [
                  for (final r in widget.repositories)
                    TomDropdownMenuItem(
                      tomId: 'controlLocation.repositoryOption',
                      key: Key('tsm-control-repository-$r'),
                      value: r,
                      child: TomText(
                        tomId: 'controlLocation.repositoryOption',
                        params: {'repository': r},
                      ),
                    ),
                  TomDropdownMenuItem(
                    tomId: 'controlLocation.anotherOption',
                    key: const Key('tsm-control-repository-another'),
                    value: _another,
                    child: TomText(tomId: 'controlLocation.anotherOption'),
                  ),
                ],
                onChanged: _busy
                    ? null
                    : (r) => setState(() => _repository = r ?? _another),
              ),
              if (_anotherRepository) ...[
                TomTextField(
                  tomId: 'controlLocation.repositoryField',
                  key: const Key('tsm-control-repository-field'),
                  controller: _typed,
                  enabled: !_busy,
                ),
                TomCheckboxListTile(
                  tomId: 'controlLocation.createCheckbox',
                  key: const Key('tsm-control-create'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _create,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _create = v ?? false),
                ),
                TomSecretsPasswordInput(
                  tomId: 'controlLocation.tokenField',
                  fieldKey: const Key('tsm-control-token'),
                  controller: _token,
                  enabled: !_busy,
                ),
                TomText(
                  tomId: 'controlLocation.tokenText',
                  params: {'create': _create},
                  style: theme.textTheme.bodySmall,
                ),
              ],
              TomTextField(
                tomId: 'controlLocation.folderField',
                key: const Key('tsm-control-folder'),
                controller: _folder,
                enabled: !_busy,
              ),
              if (problem != null)
                TomText(
                  tomId: 'controlLocation.problemText',
                  params: {
                    'badRepository': problem == 'repository',
                    'same': problem == 'same',
                    'detail': problem.startsWith('create:')
                        ? problem.substring('create:'.length)
                        : null,
                  },
                  key: const Key('tsm-control-problem'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.of(context).pop(),
          ),
        ),
        TomFilledButton(
          tomId: 'controlLocation.chooseButton',
          key: const Key('tsm-control-choose'),
          onPressed: _busy
              ? null
              : _actions.trigger(
                  'controlLocation.chooseButton',
                  () => unawaited(_choose()),
                ),
        ),
      ],
    );
  }
}
