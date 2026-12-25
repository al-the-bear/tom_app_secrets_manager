// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** The entry editor's sections for the typed certificate and PGP
/// key entries (part-app, part-structure, BP-33, DP-179): what the key says
/// (validity, key length, fingerprint, expiry), generating one (ECDSA P-384,
/// RSA 4096 where a tool needs RSA), taking a file, and copying the public
/// part (the certificate, its request for a CA, the public key) to hand on.
/// Rotating is generating again: the key there before stays in the entry's
/// history.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/password_input.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart' show TomSecretsActions;

String _day(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);

/// What went wrong, for the user: the service's refusal, the session's
/// text, or a message another package wrote (a literal runtime text).
TomSecretsTextRef _describe(Object e) => switch (e) {
  TomSecretsAdminException() => tomSecretsDescribeAdminError(e),
  TomSecretsCertificateException(:final message) => tomSecretsLiteral(message),
  TomSecretsPgpKeyException(:final message) => tomSecretsLiteral(message),
  FormatException() => tomSecretsRefusedText(e),
  StateError() => tomSecretsStateRefusal(e),
  _ => tomSecretsLiteral('$e'),
};

/// Copies the public [text] and says so with [message] (read when it is
/// shown).
Future<void> _copy(
  BuildContext context,
  String text,
  String Function() message,
) async {
  // Public material is no secret: the plain clipboard.
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  tomShowNotice(
    ScaffoldMessenger.maybeOf(context),
    kind: 'copied',
    message: message(),
  );
}

/// The key an entry holds already and a new one would replace.
enum _Replaced { certificate, pgpKey }

Future<bool> _confirmReplace(BuildContext context, _Replaced what) async =>
    await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => _ReplaceDialog(what: what),
    ) ??
    false;

/// Asks whether a new key replaces the entry's [what].
class _ReplaceDialog extends TomStatelessWidget {
  _ReplaceDialog({required this.what});

  final _Replaced what;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final certificate = what == _Replaced.certificate;
    void ok() => Navigator.pop(context, true);
    return TomAlertDialog(
      tomId: certificate
          ? tomSecretsId('typedKeys.certificate.replace.replaceDialog')
          : tomSecretsId('typedKeys.pgpKey.replace.replaceDialog'),
      key: const Key('tsm-typed-replace'),
      content: certificate
          ? TomText(tomId: 'typedKeys.certificate.replace.explanationText')
          : TomText(tomId: 'typedKeys.pgpKey.replace.explanationText'),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: actions.trigger(
            'common.cancelButton',
            () => Navigator.pop(context, false),
          ),
        ),
        certificate
            ? TomFilledButton(
                tomId: 'typedKeys.certificate.replace.replaceButton',
                key: const Key('tsm-typed-replace-ok'),
                onPressed: actions.trigger(
                  'typedKeys.certificate.replace.replaceButton',
                  ok,
                ),
              )
            : TomFilledButton(
                tomId: 'typedKeys.pgpKey.replace.replaceButton',
                key: const Key('tsm-typed-replace-ok'),
                onPressed: actions.trigger(
                  'typedKeys.pgpKey.replace.replaceButton',
                  ok,
                ),
              ),
      ],
    );
  }
}

/// A text field of [_FormDialog]: its widget key, its `Field` element
/// [id], its initial text.
typedef _Field = ({
  String key,
  String id,
  String initial,
  bool number,
  bool obscure,
});

_Field _field(
  String key,
  String id, {
  String initial = '',
  bool number = false,
  bool obscure = false,
}) => (key: key, id: id, initial: initial, number: number, obscure: obscure);

/// A dialog of text fields and an optional checkbox, owning its
/// controllers (disposed with the dialog, after its closing animation).
/// Answers the fields' texts and the checkbox, or null when cancelled.
/// [dialogId], the fields' ids, [okId] and the checkbox's id are elements
/// of the caller.
class _FormDialog extends TomStatefulWidget {
  _FormDialog({
    super.key,
    required this.dialogId,
    required this.fields,
    required this.okKey,
    required this.okId,
    this.check,
  });

  final String dialogId;
  final List<_Field> fields;
  final String okKey;
  final String okId;
  final ({String key, String id})? check;

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends TomState<_FormDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final List<TextEditingController> _texts = [
    for (final f in widget.fields) TextEditingController(text: f.initial),
  ];
  bool _checked = false;

  @override
  void dispose() {
    for (final t in _texts) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final check = widget.check;
    return TomAlertDialog(
      tomId: widget.dialogId,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.fields.length; i++)
              // A passphrase is typed masked, with its reveal button.
              if (widget.fields[i].obscure)
                TomSecretsPasswordInput(
                  tomId: widget.fields[i].id,
                  fieldKey: Key(widget.fields[i].key),
                  controller: _texts[i],
                )
              else
                TomTextField(
                  tomId: widget.fields[i].id,
                  key: Key(widget.fields[i].key),
                  controller: _texts[i],
                  keyboardType: widget.fields[i].number
                      ? TextInputType.number
                      : null,
                ),
            if (check != null)
              TomCheckboxListTile(
                tomId: check.id,
                key: Key(check.key),
                value: _checked,
                contentPadding: EdgeInsets.zero,
                onChanged: (v) => setState(() => _checked = v ?? false),
              ),
          ],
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
        TomFilledButton(
          tomId: widget.okId,
          key: Key(widget.okKey),
          onPressed: _actions.trigger(
            widget.okId,
            () => Navigator.pop(context, (
              values: [for (final t in _texts) t.text.trim()],
              checked: _checked,
            )),
          ),
        ),
      ],
    );
  }
}

typedef _FormAnswer = ({List<String> values, bool checked});

Future<String?> _askPassphrase(BuildContext context) async {
  final answer = await TomDialogs.showDialog<_FormAnswer>(
    context: context,
    builder: (context) => _FormDialog(
      dialogId: tomSecretsId('typedKeys.passphrase.passphraseDialog'),
      fields: [
        _field(
          'tsm-typed-passphrase',
          tomSecretsId('typedKeys.passphrase.passphraseField'),
          obscure: true,
        ),
      ],
      okKey: 'tsm-typed-passphrase-ok',
      okId: tomSecretsId('common.okButton'),
    ),
  );
  return answer?.values.single;
}

/// The certificate section of the entry editor.
class TomSecretsCertificateSection extends TomStatefulWidget {
  /// The section of the entry [entryRef].
  TomSecretsCertificateSection({
    super.key,
    required this.entryRef,
    required this.readOnly,
    this.onWritten,
  });

  /// The entry.
  final TomSecretsEntryRef entryRef;

  /// Whether its vault is read-only here.
  final bool readOnly;

  /// Called after a key was written into the entry (its type, Password and
  /// Expires changed), so the editor takes them over.
  final VoidCallback? onWritten;

  @override
  State<TomSecretsCertificateSection> createState() =>
      _CertificateSectionState();
}

class _CertificateSectionState extends TomState<TomSecretsCertificateSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// The section's notices, read under its scope when they are shown.
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  bool _busy = false;
  TomSecretsTextRef? _error;
  String? _csr;

  Future<void> _generate() async {
    final session = context.read<TomSecretsSession>();
    final entry = session.entryOf(widget.entryRef);
    if (entry == null) return;
    if (tomSecretsCertificateOf(entry) != null &&
        !await _confirmReplace(context, _Replaced.certificate)) {
      return;
    }
    if (!mounted) return;
    final answer = await TomDialogs.showDialog<_FormAnswer>(
      context: context,
      builder: (context) => _FormDialog(
        key: const Key('tsm-cert-generate-dialog'),
        dialogId: tomSecretsId('typedKeys.certificate.generate.generateDialog'),
        fields: [
          _field(
            'tsm-cert-name',
            tomSecretsId('typedKeys.certificate.generate.commonNameField'),
            initial: entry.label ?? '',
          ),
          _field(
            'tsm-cert-sans',
            tomSecretsId('typedKeys.certificate.generate.otherNamesField'),
          ),
          _field(
            'tsm-cert-days',
            tomSecretsId('typedKeys.certificate.generate.daysField'),
            initial: '365',
            number: true,
          ),
        ],
        okKey: 'tsm-cert-generate-go',
        okId: tomSecretsId('typedKeys.certificate.generate.generateButton'),
        check: (
          key: 'tsm-cert-rsa',
          id: tomSecretsId('typedKeys.certificate.generate.rsaCheckbox'),
        ),
      ),
    );
    if (answer == null) return;
    final commonName = answer.values[0];
    final others = [
      for (final s in answer.values[1].split(','))
        if (s.trim().isNotEmpty) s.trim(),
    ];
    final valid = int.tryParse(answer.values[2]) ?? 365;
    final rsa = answer.checked;
    if (commonName.isEmpty || !mounted) return;
    await _run(() async {
      final generated = await session.generateCertificate(
        widget.entryRef,
        commonName: commonName,
        subjectAlternativeNames: others.isEmpty
            ? const []
            : [commonName, ...others],
        days: valid < 1 ? 365 : valid,
        algorithm: rsa
            ? TomSecretsCertificateAlgorithm.rsa
            : TomSecretsCertificateAlgorithm.ecdsaP384,
      );
      if (mounted) setState(() => _csr = generated.csrPem);
    });
  }

  Future<void> _pick(TomSecretsFiles files) async {
    final session = context.read<TomSecretsSession>();
    final entry = session.entryOf(widget.entryRef);
    if (entry == null) return;
    if (tomSecretsCertificateOf(entry) != null &&
        !await _confirmReplace(context, _Replaced.certificate)) {
      return;
    }
    final picked = await files.pick();
    if (picked == null || !mounted) return;
    String? passphrase;
    if (tomSecretsIsPkcs12(picked.bytes) ||
        utf8
            .decode(picked.bytes, allowMalformed: true)
            .contains('ENCRYPTED PRIVATE KEY')) {
      passphrase = await _askPassphrase(context);
      if (passphrase == null || !mounted) return;
    }
    await _run(
      () => session.setCertificateFile(
        widget.entryRef,
        picked.bytes,
        passphrase: passphrase == null || passphrase.isEmpty
            ? null
            : passphrase,
      ),
    );
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      widget.onWritten?.call();
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final theme = Theme.of(context);
    final entry = session.entryOf(widget.entryRef);
    final info = entry == null ? null : tomSecretsCertificateOf(entry);
    final bundle =
        entry?.getBinary(const KdbxKey(tomSecretsPkcs12Attachment)) != null;
    final certificate = entry
        ?.getBinary(const KdbxKey(tomSecretsCertificateAttachment))
        ?.value;
    final files = context.read<TomSecretsHost>().files;
    final soon =
        info != null &&
        info.notAfter.difference(DateTime.now().toUtc()).inDays < 30;
    return TomSecretsSection(
      key: const Key('tsm-cert-section'),
      title: TomCtr.text(
        TomCtr.resolvePath(
          'typedKeys.certificate.certificateSection',
          TomScope.current,
        ),
        'title',
      ),
      icon: Icons.verified_rounded,
      children: [
        if (info == null && !bundle)
          TomText(
            tomId: 'typedKeys.certificate.noneText',
            key: const Key('tsm-cert-none'),
          ),
        if (bundle)
          TomText(
            tomId: 'typedKeys.certificate.bundleText',
            key: const Key('tsm-cert-bundle'),
            style: theme.textTheme.bodySmall,
          ),
        if (info != null) ...[
          TomText(
            tomId: 'typedKeys.certificate.summaryText',
            key: const Key('tsm-cert-summary'),
            params: {
              'subject': info.subject,
              'keyDescription': info.keyDescription,
              'selfSigned': info.selfSigned,
              'issuer': info.issuer,
              'privateKey': info.hasPrivateKey,
            },
          ),
          TomText(
            tomId: 'typedKeys.certificate.validityText',
            key: const Key('tsm-cert-validity'),
            params: {
              'from': _day(info.notBefore),
              'until': _day(info.notAfter),
            },
            style: soon ? TextStyle(color: theme.colorScheme.error) : null,
          ),
          if (info.subjectAlternativeNames.isNotEmpty)
            TomText(
              tomId: 'typedKeys.certificate.namesText',
              params: {'names': info.subjectAlternativeNames},
            ),
          if (info.shortness case final why?)
            TomText(
              tomId: 'typedKeys.certificate.shortText',
              key: const Key('tsm-cert-short'),
              params: {'why': why},
              style: TextStyle(color: theme.colorScheme.error),
            ),
          SelectableText(
            info.sha256Fingerprint,
            key: const Key('tsm-cert-fingerprint'),
            style: theme.textTheme.bodySmall?.merge(tomSecretsMonospace()),
          ),
        ],
        Wrap(
          spacing: 8,
          runSpacing: TomSecretsSpacing.s,
          children: [
            if (!widget.readOnly)
              TomFilledButton(
                tomId: 'typedKeys.certificate.generateButton',
                key: const Key('tsm-cert-generate'),
                tonal: true,
                icon: const Icon(Icons.auto_awesome_rounded),
                params: {'replaces': info != null},
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'typedKeys.certificate.generateButton',
                        _generate,
                      ),
              ),
            if (!widget.readOnly && files != null)
              TomOutlinedButton(
                tomId: 'typedKeys.certificate.fileButton',
                key: const Key('tsm-cert-file'),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'typedKeys.certificate.fileButton',
                        () => _pick(files),
                      ),
              ),
            if (certificate != null)
              TomOutlinedButton(
                tomId: 'typedKeys.certificate.copyButton',
                key: const Key('tsm-cert-copy'),
                icon: const Icon(Icons.copy_rounded),
                onPressed: _actions.trigger(
                  'typedKeys.certificate.copyButton',
                  () => _copy(
                    context,
                    utf8.decode(certificate),
                    () => _texts.text(
                      'typedKeys.certificate.certificateCopiedMessage.text',
                    ),
                  ),
                ),
              ),
            if (_csr != null)
              TomOutlinedButton(
                tomId: 'typedKeys.certificate.copyRequestButton',
                key: const Key('tsm-cert-copy-csr'),
                icon: const Icon(Icons.copy_rounded),
                onPressed: _actions.trigger(
                  'typedKeys.certificate.copyRequestButton',
                  () => _copy(
                    context,
                    _csr!,
                    () => _texts.text(
                      'typedKeys.certificate.requestCopiedMessage.text',
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(key: Key('tsm-cert-busy')),
        if (_error != null)
          TomSecretsErrorText(
            tomSecretsText(_error!),
            textKey: const Key('tsm-cert-error'),
          ),
      ],
    );
  }
}

/// The PGP key section of the entry editor.
class TomSecretsPgpKeySection extends TomStatefulWidget {
  /// The section of the entry [entryRef].
  TomSecretsPgpKeySection({
    super.key,
    required this.entryRef,
    required this.readOnly,
    this.onWritten,
  });

  /// The entry.
  final TomSecretsEntryRef entryRef;

  /// Whether its vault is read-only here.
  final bool readOnly;

  /// Called after a key was written into the entry (its type, Password and
  /// Expires changed), so the editor takes them over.
  final VoidCallback? onWritten;

  @override
  State<TomSecretsPgpKeySection> createState() => _PgpKeySectionState();
}

class _PgpKeySectionState extends TomState<TomSecretsPgpKeySection> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// The section's notices, read under its scope when they are shown.
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  bool _busy = false;
  TomSecretsTextRef? _error;

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      widget.onWritten?.call();
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _hasKey(KdbxEntry entry) =>
      entry.getBinary(const KdbxKey(tomSecretsPgpPrivateAttachment)) != null ||
      entry.getBinary(const KdbxKey(tomSecretsPgpPublicAttachment)) != null;

  Future<void> _generate() async {
    final session = context.read<TomSecretsSession>();
    final entry = session.entryOf(widget.entryRef);
    if (entry == null) return;
    if (_hasKey(entry) && !await _confirmReplace(context, _Replaced.pgpKey)) {
      return;
    }
    if (!mounted) return;
    final user = entry.getString(KdbxKeyCommon.USER_NAME)?.getText() ?? '';
    final answer = await TomDialogs.showDialog<_FormAnswer>(
      context: context,
      builder: (context) => _FormDialog(
        key: const Key('tsm-pgp-generate-dialog'),
        dialogId: tomSecretsId('typedKeys.pgpKey.generate.generateDialog'),
        fields: [
          _field(
            'tsm-pgp-user-id',
            tomSecretsId('typedKeys.pgpKey.generate.userIdField'),
            initial: user.contains('@') ? '${entry.label ?? ''} <$user>' : '',
          ),
          _field(
            'tsm-pgp-years',
            tomSecretsId('typedKeys.pgpKey.generate.yearsField'),
            initial: '2',
            number: true,
          ),
        ],
        okKey: 'tsm-pgp-generate-go',
        okId: tomSecretsId('typedKeys.pgpKey.generate.generateButton'),
        check: (
          key: 'tsm-pgp-rsa',
          id: tomSecretsId('typedKeys.pgpKey.generate.rsaCheckbox'),
        ),
      ),
    );
    if (answer == null) return;
    final userId = answer.values[0];
    final y = int.tryParse(answer.values[1]) ?? 2;
    final rsa = answer.checked;
    if (userId.isEmpty || !mounted) return;
    await _run(
      () => session.generatePgpKey(
        widget.entryRef,
        userId: userId,
        algorithm: rsa
            ? TomSecretsPgpKeyAlgorithm.rsa
            : TomSecretsPgpKeyAlgorithm.ecdsaP384,
        expiresAfter: y <= 0 ? null : Duration(days: 365 * y),
      ),
    );
  }

  Future<void> _pick(TomSecretsFiles files) async {
    final session = context.read<TomSecretsSession>();
    final entry = session.entryOf(widget.entryRef);
    if (entry == null) return;
    if (_hasKey(entry) && !await _confirmReplace(context, _Replaced.pgpKey)) {
      return;
    }
    final picked = await files.pick();
    if (picked == null || !mounted) return;
    String? passphrase;
    if (utf8
        .decode(picked.bytes, allowMalformed: true)
        .contains('PRIVATE KEY BLOCK')) {
      passphrase = await _askPassphrase(context);
      if (passphrase == null || !mounted) return;
    }
    await _run(
      () => session.setPgpKeyFile(
        widget.entryRef,
        Uint8List.fromList(picked.bytes),
        passphrase: passphrase == null || passphrase.isEmpty
            ? null
            : passphrase,
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final theme = Theme.of(context);
    final entry = session.entryOf(widget.entryRef);
    final info = entry == null ? null : tomSecretsPgpKeyOf(entry);
    final public = entry
        ?.getBinary(const KdbxKey(tomSecretsPgpPublicAttachment))
        ?.value;
    final files = context.read<TomSecretsHost>().files;
    String grouped(String hex) => [
      for (var i = 0; i < hex.length; i += 4)
        hex.substring(i, i + 4 > hex.length ? hex.length : i + 4),
    ].join(' ');
    return TomSecretsSection(
      key: const Key('tsm-pgp-section'),
      title: TomCtr.text(
        TomCtr.resolvePath('typedKeys.pgpKey.pgpKeySection', TomScope.current),
        'title',
      ),
      icon: Icons.key_rounded,
      children: [
        if (entry != null && !_hasKey(entry))
          TomText(
            tomId: 'typedKeys.pgpKey.noneText',
            key: const Key('tsm-pgp-none'),
          )
        else if (info == null)
          TomText(
            tomId: 'typedKeys.pgpKey.unreadableText',
            style: theme.textTheme.bodySmall,
          ),
        if (info != null) ...[
          TomText(
            tomId: 'typedKeys.pgpKey.summaryText',
            key: const Key('tsm-pgp-summary'),
            params: {
              'userIds': info.userIds,
              'keyDescription': info.keyDescription,
              'secret': info.isPrivate,
            },
          ),
          TomText(
            tomId: 'typedKeys.pgpKey.validityText',
            key: const Key('tsm-pgp-validity'),
            params: {
              'made': _day(info.created),
              'expires': info.expires == null ? null : _day(info.expires!),
            },
          ),
          if (info.shortness case final why?)
            TomText(
              tomId: 'typedKeys.pgpKey.shortText',
              key: const Key('tsm-pgp-short'),
              params: {'why': why},
              style: TextStyle(color: theme.colorScheme.error),
            ),
          SelectableText(
            grouped(info.fingerprint),
            key: const Key('tsm-pgp-fingerprint'),
            style: theme.textTheme.bodySmall?.merge(tomSecretsMonospace()),
          ),
        ],
        Wrap(
          spacing: 8,
          runSpacing: TomSecretsSpacing.s,
          children: [
            if (!widget.readOnly)
              TomFilledButton(
                tomId: 'typedKeys.pgpKey.generateButton',
                key: const Key('tsm-pgp-generate'),
                tonal: true,
                icon: const Icon(Icons.auto_awesome_rounded),
                params: {'replaces': info != null},
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'typedKeys.pgpKey.generateButton',
                        _generate,
                      ),
              ),
            if (!widget.readOnly && files != null)
              TomOutlinedButton(
                tomId: 'typedKeys.pgpKey.fileButton',
                key: const Key('tsm-pgp-file'),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'typedKeys.pgpKey.fileButton',
                        () => _pick(files),
                      ),
              ),
            if (public != null)
              TomOutlinedButton(
                tomId: 'typedKeys.pgpKey.copyButton',
                key: const Key('tsm-pgp-copy'),
                icon: const Icon(Icons.copy_rounded),
                onPressed: _actions.trigger(
                  'typedKeys.pgpKey.copyButton',
                  () => _copy(
                    context,
                    utf8.decode(public),
                    () => _texts.text(
                      'typedKeys.pgpKey.publicKeyCopiedMessage.text',
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(key: Key('tsm-pgp-busy')),
        if (_error != null)
          TomSecretsErrorText(
            tomSecretsText(_error!),
            textKey: const Key('tsm-pgp-error'),
          ),
      ],
    );
  }
}
