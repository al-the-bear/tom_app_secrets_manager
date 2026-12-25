// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Rotating a vault's keys by hand (part-key-rotation), from the Keys
/// screen: a new master password, a new, added or removed key file, and for
/// a `.tsmx` vault a new repository key and the outer cipher (DP-80). The
/// session writes the new keys into the primary, saves the vaults re-keyed
/// and cuts the repositories' history; the dialog then offers copies of the
/// new key file and repository key and the new emergency sheet (BP-37).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/rotation.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/emergency_sheet_offer.dart';
import '../widgets/generator_dialog.dart';
import '../widgets/password_input.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart';

/// Shows the rotation of [store]'s keys; answers what it did, or null when
/// cancelled.
Future<TomSecretsRotated?> tomSecretsShowRotateDialog(
  BuildContext context,
  String store,
) => TomDialogs.showDialog<TomSecretsRotated>(
  context: context,
  barrierDismissible: false,
  builder: (_) => TomSecretsRotateDialog(store: store),
);

/// The rotation dialog of one vault.
class TomSecretsRotateDialog extends TomStatefulWidget {
  /// The dialog for [store].
  TomSecretsRotateDialog({required this.store, super.key});

  /// The vault whose keys are rotated.
  final String store;

  @override
  State<TomSecretsRotateDialog> createState() => _RotateState();
}

class _RotateState extends TomState<TomSecretsRotateDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _password = TextEditingController();
  bool _newPassword = false;
  TomSecretsKeyFileChange _keyFile = TomSecretsKeyFileChange.keep;
  bool _newRepositoryKey = false;
  TomSecretsOuterCipher? _cipher;
  bool _running = false;

  /// Why the rotation or move failed: the service's refusal, or the
  /// session's message (a literal, § 9).
  TomSecretsTextRef? _error;
  TomSecretsRotated? _done;

  // Adding or removing the outer encryption (`vault.move`): the mode
  // (`add` / `remove`), the keys the repository's other vaults use, the one
  // chosen (null: a new key), the cipher, and what it did.
  String? _outerMode;
  List<TomSecretsKnownRepositoryKey> _known = const [];
  String? _outerKey;
  TomSecretsOuterCipher _outerCipher = TomSecretsOuterCipher.xchacha20Poly1305;
  TomSecretsOuterMoved? _moved;
  final Set<String> _saved = {};

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  TomSecretsSession get _session => context.read<TomSecretsSession>();

  String get _location {
    final session = _session;
    final open = [
      ...session.vaults,
      ...session.editOnly,
    ].where((v) => v.store == widget.store).firstOrNull;
    if (open != null) return open.location;
    return session.unserved
            .where((u) => u.store == widget.store)
            .firstOrNull
            ?.location ??
        '';
  }

  bool get _isPrimary => _session.vaults.firstOrNull?.store == widget.store;

  TomSecretsKeyChanges get _rotation => TomSecretsKeyChanges(
    password: _newPassword ? _password.text : null,
    keyFile: _keyFile,
    newRepositoryKey: _newRepositoryKey,
    cipher: _cipher,
  );

  bool get _ready =>
      !_rotation.isEmpty && (!_newPassword || _password.text.isNotEmpty);

  Future<void> _rotate() async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final done = await _session.rotateKeys(widget.store, _rotation);
      if (mounted) setState(() => _done = done);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsArgumentRefusal(e));
    } on StateError catch (e) {
      if (mounted) setState(() => _error = tomSecretsStateRefusal(e));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _startOuter(String mode) async {
    final known = mode == 'add'
        ? await _session.repositoryKeysFor(widget.store)
        : const <TomSecretsKnownRepositoryKey>[];
    if (!mounted) return;
    setState(() {
      _outerMode = mode;
      _known = known;
      _outerKey = null;
      _error = null;
    });
  }

  Future<void> _moveOuter() async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final moved = await _session.moveOuter(
        widget.store,
        add: _outerMode == 'add',
        outerKey: _outerKey,
        cipher: _outerCipher,
      );
      if (mounted) setState(() => _moved = moved);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsArgumentRefusal(e));
    } on StateError catch (e) {
      if (mounted) setState(() => _error = tomSecretsStateRefusal(e));
    } finally {
      if (mounted) setState(() => _running = false);
    }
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
    final moved = _moved;
    if (moved != null || _outerMode != null) {
      final add = _outerMode == 'add';
      return TomAlertDialog(
        tomId: add
            ? tomSecretsId('rotate.outer.addDialog')
            : tomSecretsId('rotate.outer.removeDialog'),
        params: {'store': widget.store},
        key: const Key('tsm-rotate'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: moved == null
                ? _outerForm(context)
                : _movedResult(context, moved),
          ),
        ),
        actions: moved == null
            ? [
                TomTextButton(
                  tomId: 'rotate.outer.backButton',
                  onPressed: _running
                      ? null
                      : _actions.trigger(
                          'rotate.outer.backButton',
                          () => setState(() => _outerMode = null),
                        ),
                ),
                if (add)
                  TomFilledButton(
                    tomId: 'rotate.outer.addButton',
                    key: const Key('tsm-outer-go'),
                    params: {'running': _running},
                    onPressed: _running
                        ? null
                        : _actions.trigger(
                            'rotate.outer.addButton',
                            _moveOuter,
                          ),
                  )
                else
                  TomFilledButton(
                    tomId: 'rotate.outer.removeButton',
                    key: const Key('tsm-outer-go'),
                    params: {'running': _running},
                    onPressed: _running
                        ? null
                        : _actions.trigger(
                            'rotate.outer.removeButton',
                            _moveOuter,
                          ),
                  ),
              ]
            : [
                TomFilledButton(
                  tomId: 'rotate.result.doneButton',
                  key: const Key('tsm-rotate-done'),
                  onPressed: _actions.trigger(
                    'rotate.result.doneButton',
                    () => Navigator.pop(context),
                  ),
                ),
              ],
      );
    }
    return TomAlertDialog(
      tomId: 'rotate.keys.rotateDialog',
      params: {'store': widget.store},
      key: const Key('tsm-rotate'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: done == null ? _form(context) : _result(context, done),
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
              TomFilledButton(
                tomId: 'rotate.keys.rotateButton',
                key: const Key('tsm-rotate-go'),
                params: {'running': _running},
                onPressed: _running || !_ready
                    ? null
                    : _actions.trigger('rotate.keys.rotateButton', _rotate),
              ),
            ]
          : [
              TomFilledButton(
                tomId: 'rotate.result.doneButton',
                key: const Key('tsm-rotate-done'),
                onPressed: _actions.trigger(
                  'rotate.result.doneButton',
                  () => Navigator.pop(context, done),
                ),
              ),
            ],
    );
  }

  Widget _form(BuildContext context) {
    final theme = Theme.of(context);
    final outer = _location.endsWith(tomSecretsOuterSuffix);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The vault's location (data).
        Text(_location, style: theme.textTheme.bodySmall),
        SizedBox(height: TomSecretsSpacing.s),
        TomSwitchListTile(
          tomId: 'rotate.keys.newPasswordSwitch',
          key: const Key('tsm-rotate-password-on'),
          contentPadding: EdgeInsets.zero,
          value: _newPassword,
          onChanged: _running ? null : (v) => setState(() => _newPassword = v),
        ),
        if (_newPassword)
          TomSecretsPasswordInput(
            tomId: 'rotate.keys.passwordField',
            fieldKey: const Key('tsm-rotate-password'),
            controller: _password,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TomIconButton(
                    tomId: 'rotate.keys.generateIconButton',
                    key: const Key('tsm-rotate-generate'),
                    icon: const Icon(Icons.casino_outlined),
                    onPressed: _actions.trigger(
                      'rotate.keys.generateIconButton',
                      () async {
                        final generated = await tomSecretsShowGenerator(
                          context,
                        );
                        if (generated != null) {
                          setState(() => _password.text = generated);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'rotate.keys.keyFileText',
          style: theme.textTheme.titleSmall,
        ),
        RadioGroup<TomSecretsKeyFileChange>(
          groupValue: _keyFile,
          onChanged: (v) {
            if (!_running && v != null) setState(() => _keyFile = v);
          },
          child: Column(
            children: [
              TomRadioListTile<TomSecretsKeyFileChange>(
                tomId: 'rotate.keys.keepKeyFileRadio',
                key: const Key('tsm-rotate-keyfile-keep'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsKeyFileChange.keep,
              ),
              TomRadioListTile<TomSecretsKeyFileChange>(
                tomId: 'rotate.keys.renewKeyFileRadio',
                key: const Key('tsm-rotate-keyfile-renew'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsKeyFileChange.renew,
              ),
              TomRadioListTile<TomSecretsKeyFileChange>(
                tomId: 'rotate.keys.removeKeyFileRadio',
                key: const Key('tsm-rotate-keyfile-remove'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: TomSecretsKeyFileChange.remove,
              ),
            ],
          ),
        ),
        if (outer) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSwitchListTile(
            tomId: 'rotate.keys.newRepositoryKeySwitch',
            key: const Key('tsm-rotate-repokey'),
            contentPadding: EdgeInsets.zero,
            value: _newRepositoryKey,
            onChanged: _running
                ? null
                : (v) => setState(() => _newRepositoryKey = v),
          ),
          TomDropdownButtonFormField<TomSecretsOuterCipher?>(
            tomId: 'rotate.keys.cipherSelect',
            key: const Key('tsm-rotate-cipher'),
            value: _cipher,
            items: [
              TomDropdownMenuItem<TomSecretsOuterCipher?>(
                tomId: 'rotate.keys.keepCipherOption',
                child: TomText(tomId: 'rotate.keys.keepCipherOption'),
              ),
              TomDropdownMenuItem<TomSecretsOuterCipher?>(
                tomId: 'rotate.ciphers.xchachaOption',
                value: TomSecretsOuterCipher.xchacha20Poly1305,
                child: TomText(tomId: 'rotate.ciphers.xchachaOption'),
              ),
              TomDropdownMenuItem<TomSecretsOuterCipher?>(
                tomId: 'rotate.ciphers.aesOption',
                value: TomSecretsOuterCipher.aes256Gcm,
                child: TomText(tomId: 'rotate.ciphers.aesOption'),
              ),
            ],
            onChanged: _running ? null : (v) => setState(() => _cipher = v),
          ),
        ],
        const Divider(height: 24),
        Row(
          children: [
            Expanded(
              child: outer
                  ? TomText(tomId: 'rotate.keys.outerOnText')
                  : TomText(tomId: 'rotate.keys.outerOffText'),
            ),
            if (outer)
              TomTextButton(
                tomId: 'rotate.keys.removeOuterButton',
                key: const Key('tsm-rotate-outer-remove'),
                onPressed: _running || _session.vault(widget.store) == null
                    ? null
                    : _actions.trigger(
                        'rotate.keys.removeOuterButton',
                        () => _startOuter('remove'),
                      ),
              )
            else
              TomTextButton(
                tomId: 'rotate.keys.addOuterButton',
                key: const Key('tsm-rotate-outer-add'),
                onPressed: _running || _session.vault(widget.store) == null
                    ? null
                    : _actions.trigger(
                        'rotate.keys.addOuterButton',
                        () => _startOuter('add'),
                      ),
              ),
          ],
        ),
        if (_session.vault(widget.store) == null)
          TomText(
            tomId: 'rotate.keys.notServedText',
            style: theme.textTheme.bodySmall,
          ),
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'rotate.keys.explanationText',
          params: {'primary': _isPrimary},
          style: theme.textTheme.bodySmall,
        ),
        if (_error != null) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(_error!),
            textKey: const Key('tsm-rotate-error'),
          ),
        ],
      ],
    );
  }

  Widget _outerForm(BuildContext context) {
    final theme = Theme.of(context);
    final add = _outerMode == 'add';
    final location = _location;
    final to = add
        ? '$location$tomSecretsOuterSuffix'
        : location.substring(0, location.length - tomSecretsOuterSuffix.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'rotate.outer.movesText',
          params: {'from': location, 'to': to},
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (add) ...[
          TomText(
            tomId: 'rotate.outer.repositoryKeyText',
            style: theme.textTheme.titleSmall,
          ),
          RadioGroup<String?>(
            groupValue: _outerKey,
            onChanged: (v) {
              if (!_running) setState(() => _outerKey = v);
            },
            child: Column(
              children: [
                TomRadioListTile<String?>(
                  tomId: 'rotate.outer.newKeyRadio',
                  key: const Key('tsm-outer-key-new'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: null,
                ),
                for (final k in _known)
                  TomRadioListTile<String?>(
                    tomId: 'rotate.outer.knownKeyRadio',
                    params: {'vaults': k.vaults, 'keyId': k.keyId},
                    key: Key('tsm-outer-key-${k.keyId}'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: k.key,
                  ),
              ],
            ),
          ),
          TomDropdownButtonFormField<TomSecretsOuterCipher>(
            tomId: 'rotate.outer.cipherSelect',
            key: const Key('tsm-outer-cipher'),
            value: _outerCipher,
            items: [
              TomDropdownMenuItem(
                tomId: 'rotate.ciphers.xchachaOption',
                value: TomSecretsOuterCipher.xchacha20Poly1305,
                child: TomText(tomId: 'rotate.ciphers.xchachaOption'),
              ),
              TomDropdownMenuItem(
                tomId: 'rotate.ciphers.aesOption',
                value: TomSecretsOuterCipher.aes256Gcm,
                child: TomText(tomId: 'rotate.ciphers.aesOption'),
              ),
            ],
            onChanged: _running
                ? null
                : (v) => setState(() => _outerCipher = v!),
          ),
        ] else
          TomText(tomId: 'rotate.outer.plainWarningText'),
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'rotate.outer.explanationText',
          params: {'add': add, 'primary': _isPrimary},
          style: theme.textTheme.bodySmall,
        ),
        if (_error != null) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(_error!),
            textKey: const Key('tsm-rotate-error'),
          ),
        ],
      ],
    );
  }

  Widget _movedResult(BuildContext context, TomSecretsOuterMoved moved) {
    final theme = Theme.of(context);
    final files = context.read<TomSecretsHost>().files;
    final key = moved.repositoryKey;
    return Column(
      key: const Key('tsm-outer-result'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'rotate.moved.atText',
          params: {'store': moved.store, 'to': moved.to},
        ),
        if (moved.reusedKeyId != null)
          TomText(
            tomId: 'rotate.moved.reusedKeyText',
            params: {'keyId': moved.reusedKeyId},
          ),
        if (moved.compacted.isNotEmpty)
          TomText(
            tomId: 'rotate.result.historyCutText',
            params: {'repositories': moved.compacted},
          ),
        for (final MapEntry(key: repo, :value) in moved.compactFailures.entries)
          TomText(
            tomId: 'rotate.result.notCutText',
            // The reason is a message of the service (data).
            params: {'repository': repo, 'reason': value},
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (key != null && files != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TomTextButton(
              tomId: 'rotate.result.saveRepositoryKeyButton',
              key: const Key('tsm-outer-save-repokey'),
              icon: Icon(
                _saved.contains('repositoryKey') ? Icons.check : Icons.save_alt,
              ),
              onPressed: _actions.trigger(
                'rotate.result.saveRepositoryKeyButton',
                () => _saveCopy(
                  'repositoryKey',
                  '${moved.store}.repository-key.txt',
                  Uint8List.fromList(utf8.encode('$key\n')),
                ),
              ),
            ),
          ),
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'rotate.moved.replaceSheetText',
          style: theme.textTheme.bodySmall,
        ),
        TomSecretsEmergencySheetOffer(sheet: _session.emergencySheet),
      ],
    );
  }

  Widget _result(BuildContext context, TomSecretsRotated done) {
    final theme = Theme.of(context);
    final files = context.read<TomSecretsHost>().files;
    final keyFile = done.keyFile;
    final repositoryKey = done.repositoryKey;
    return Column(
      key: const Key('tsm-rotate-result'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'rotate.result.rekeyedText',
          params: {'stores': done.rekeyed},
        ),
        if (done.compacted.isNotEmpty)
          TomText(
            tomId: 'rotate.result.historyCutText',
            params: {'repositories': done.compacted},
          ),
        for (final MapEntry(:key, :value) in done.compactFailures.entries)
          TomText(
            tomId: 'rotate.result.notCutText',
            // The reason is a message of the service (data).
            params: {'repository': key, 'reason': value},
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (keyFile != null || repositoryKey != null) ...[
          SizedBox(height: TomSecretsSpacing.m),
          TomText(
            tomId: 'rotate.result.keepCopyText',
            style: theme.textTheme.bodySmall,
          ),
          if (files != null && keyFile != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TomTextButton(
                tomId: 'rotate.result.saveKeyFileButton',
                key: const Key('tsm-rotate-save-keyfile'),
                icon: Icon(
                  _saved.contains('keyFile') ? Icons.check : Icons.save_alt,
                ),
                onPressed: _actions.trigger(
                  'rotate.result.saveKeyFileButton',
                  () => _saveCopy('keyFile', '${done.store}.keyx', keyFile),
                ),
              ),
            ),
          if (files != null && repositoryKey != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TomTextButton(
                tomId: 'rotate.result.saveRepositoryKeyButton',
                key: const Key('tsm-rotate-save-repokey'),
                icon: Icon(
                  _saved.contains('repositoryKey')
                      ? Icons.check
                      : Icons.save_alt,
                ),
                onPressed: _actions.trigger(
                  'rotate.result.saveRepositoryKeyButton',
                  () => _saveCopy(
                    'repositoryKey',
                    '${done.store}.repository-key.txt',
                    Uint8List.fromList(utf8.encode('$repositoryKey\n')),
                  ),
                ),
              ),
            ),
        ],
        if (done.primaryRekeyed && (keyFile != null || repositoryKey != null))
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: TomText(
              tomId: 'rotate.result.otherDevicesText',
              style: theme.textTheme.bodySmall,
            ),
          ),
        SizedBox(height: TomSecretsSpacing.m),
        // BP-37: the sheet as the keys are now; the old one is outdated.
        TomText(
          tomId: 'rotate.result.replaceSheetText',
          style: theme.textTheme.bodySmall,
        ),
        TomSecretsEmergencySheetOffer(sheet: _session.emergencySheet),
      ],
    );
  }
}
