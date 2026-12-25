// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The control-location dialog (protocol.md 6.14): where a server's key
/// file, waiting requests and audit go, laid out as L1–L4 with their
/// trade-offs (security.md), the recommended one marked (L2 for several
/// instances of one application, else L1). The repository is one of the
/// vault repositories, another one, or one created on GitHub (private,
/// Actions off): through the device's GitHub App sign-in where the App is
/// installed on the account with Administration: write (with a hint where
/// it is not), else with a pasted token. Pairing › "This is a server",
/// "Make it a server…" and a server's "Move its control files…" open it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/control_location.dart';
import '../state/text_ref.dart';
import 'actions.dart';
import 'password_input.dart';
import 'style.dart';

/// Opens the dialog for the server [device]; [repositories] are the vault
/// repositories (`owner/name`) offered first, [current] the place it has
/// now (shown, never offered again), [creator] makes a new repository with
/// a pasted token, [appRepositories] through the GitHub App sign-in.
/// Answers the choice, or null when it was cancelled.
Future<TomSecretsControlChoice?> showTomSecretsControlLocationDialog(
  BuildContext context, {
  required String device,
  required List<String> repositories,
  String? current,
  TomSecretsRepositoryCreator? creator,
  TomSecretsAppRepositories? appRepositories,
}) => TomDialogs.showDialog<TomSecretsControlChoice>(
  context: context,
  builder: (_) => TomSecretsControlLocationDialog(
    device: device,
    repositories: repositories,
    current: current,
    creator: creator,
    appRepositories: appRepositories,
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
    this.appRepositories,
  });

  /// The server.
  final String device;

  /// The vault repositories offered.
  final List<String> repositories;

  /// Its control location now, or null.
  final String? current;

  /// What creates a repository on GitHub with a pasted token.
  final TomSecretsRepositoryCreator? creator;

  /// What creates one through the GitHub App sign-in.
  final TomSecretsAppRepositories? appRepositories;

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

  /// The accounts the App is installed on, once asked (null: not yet).
  List<TomSecretsAppTarget>? _targets;

  /// The user's choice to create it with the pasted token instead.
  var _withToken = false;

  bool get _signedIn => widget.appRepositories?.signedIn ?? false;

  /// The typed repository's owner, or null.
  String? get _owner {
    final parts = _typed.text.trim().split('/');
    return parts.length == 2 && parts.first.isNotEmpty ? parts.first : null;
  }

  /// The installation on the typed owner, or null.
  TomSecretsAppTarget? get _target => _targets
      ?.where((t) => t.owner.toLowerCase() == _owner?.toLowerCase())
      .firstOrNull;

  /// Whether it is created through the sign-in.
  bool get _viaSignIn =>
      _anotherRepository &&
      _create &&
      !_withToken &&
      (_target?.canCreate ?? false);

  Future<void> _loadTargets() async {
    final app = widget.appRepositories;
    if (app == null || !_signedIn || _targets != null) return;
    final targets = await app.targets();
    if (mounted) setState(() => _targets = targets);
  }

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
      final viaSignIn = _viaSignIn;
      final token = viaSignIn ? '' : _token.text.trim();
      if (viaSignIn) {
        final [owner, name] = _ownerAndName(slug);
        // The service creates it with the App's user token; the approvers
        // reach it through the App, so no token is kept for it.
        slug = await widget.appRepositories!.create(owner: owner, name: name);
      } else if (_anotherRepository && _create) {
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
    } on TomSecretsAdminException catch (e) {
      setState(() => _problem = 'create:${e.message}');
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
                  onChanged: (_) => setState(() {}),
                ),
                TomCheckboxListTile(
                  tomId: 'controlLocation.createCheckbox',
                  key: const Key('tsm-control-create'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _create,
                  onChanged: _busy
                      ? null
                      : (v) {
                          setState(() => _create = v ?? false);
                          if (_create) unawaited(_loadTargets());
                        },
                ),
                if (_create && _signedIn) ...[
                  TomCheckboxListTile(
                    tomId: 'controlLocation.signInCreateCheckbox',
                    key: const Key('tsm-control-sign-in'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _viaSignIn,
                    onChanged: _busy || !(_target?.canCreate ?? false)
                        ? null
                        : (v) => setState(() => _withToken = !(v ?? false)),
                  ),
                  TomText(
                    tomId: 'controlLocation.signInText',
                    key: const Key('tsm-control-sign-in-hint'),
                    params: {
                      'state': _targets == null
                          ? 'loading'
                          : _owner == null
                          ? 'owner'
                          : _target == null
                          ? 'notInstalled'
                          : _target!.canCreate
                          ? 'ready'
                          : 'permission',
                      'owner': _owner,
                      'settingsUrl': _target?.settingsUrl,
                    },
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (!_viaSignIn) ...[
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
