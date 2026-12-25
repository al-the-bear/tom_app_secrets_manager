// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[C]** Single-entry exports in the app (part-sharing, BP-34): the
/// Share dialog, which writes chosen entries as one encrypted package (to
/// members' keys, under a passphrase, or to a classical key) and shows it as
/// armoured text, a QR code, a `.tsmshare` file or puts it into a shared
/// vault's inbox; and the Import a share dialog, which opens a pasted,
/// scanned or opened package (or one from the inbox), shows its entries and
/// imports them into a chosen group.
library;

import '../widgets/password_input.dart';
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
import '../state/shares.dart';
import '../state/text_ref.dart';
import '../widgets/qr_code.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'vault_browser.dart' show tomSecretsPickGroup, tomSecretsTypeName;
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/actions.dart';

/// Why reading, sending or importing a share failed, for people: a text of
/// the dialogs or the service's error as the app words it, else the message
/// the failing package wrote (a runtime text, i18n.md § 9).
TomSecretsTextRef _describe(Object e) => switch (e) {
  TomSecretsAdminException() => tomSecretsDescribeAdminError(e),
  TomSecretsAgeException(reason: TomSecretsAgeFailure.noMatch) => tomSecretsRef(
    'shareDialogs.problems.notForYouMessage',
  ),
  TomSecretsAgeException(:final message) => tomSecretsRef(
    'shareDialogs.problems.damagedMessage',
    params: {'message': message},
  ),
  TomSecretsShareException(:final message) => tomSecretsLiteral(message),
  StateError() => tomSecretsStateRefusal(e),
  _ => tomSecretsLiteral('$e'),
};

/// How a share is protected.
enum _Protection { members, passphrase, classical }

/// Shows the Share dialog for [refs] (desktop only, BP-32).
Future<void> tomSecretsShowShareDialog(
  BuildContext context,
  List<TomSecretsEntryRef> refs,
) => TomDialogs.showDialog<void>(
  context: context,
  builder: (_) => _ShareDialog(refs: refs),
);

class _ShareDialog extends TomStatefulWidget {
  _ShareDialog({required this.refs});

  final List<TomSecretsEntryRef> refs;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends TomState<_ShareDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  var _protection = _Protection.members;
  final Set<String> _chosen = {};
  String? _classical;
  final _passphrase = TextEditingController();
  bool _busy = false;
  TomSecretsTextRef? _error;
  Uint8List? _file;

  /// The same share without its signature, for the QR code when the signed
  /// one is too long for one, or null.
  Uint8List? _qrFile;
  List<TomSecretsAgeRecipient> _recipients = const [];
  List<String> _inboxVaults = const [];
  String? _sentTo;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  List<TomSecretsAgeRecipient> _selected(List<TomSecretsMember> members) =>
      switch (_protection) {
        _Protection.members => [
          for (final m in members)
            if (_chosen.contains(m.recipient.fingerprint)) m.recipient,
        ],
        _Protection.classical => [
          for (final m in members)
            if (m.recipient.fingerprint == _classical) m.recipient,
        ],
        _Protection.passphrase => const [],
      };

  Future<void> _make(List<TomSecretsMember> members) async {
    final session = context.read<TomSecretsSession>();
    final recipients = _selected(members);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await session.writeShare(
        widget.refs,
        recipients: _protection == _Protection.passphrase ? null : recipients,
        passphrase: _protection == _Protection.passphrase
            ? _passphrase.text
            : null,
      );
      // Why: a signature (ML-DSA-65 with its key) is longer than a QR code
      // holds; the code carries the share unsigned, which the receiver's
      // app says, for a share handed over in person.
      final qr = tomSecretsShareFitsQr(file)
          ? null
          : await session.writeShare(
              widget.refs,
              recipients: _protection == _Protection.passphrase
                  ? null
                  : recipients,
              passphrase: _protection == _Protection.passphrase
                  ? _passphrase.text
                  : null,
              signed: false,
            );
      final inbox = _protection == _Protection.members
          ? await session.inboxVaultsFor(recipients)
          : const <String>[];
      if (!mounted) return;
      setState(() {
        _file = file;
        _qrFile = qr != null && tomSecretsShareFitsQr(qr) ? qr : null;
        _recipients = recipients;
        _inboxVaults = inbox;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: text));
    tomShowNotice(
      messenger,
      kind: 'share-copied',
      message: _texts.text('shareDialogs.share.copiedMessage.text'),
    );
  }

  Future<void> _save(TomSecretsFiles files) async {
    final session = context.read<TomSecretsSession>();
    final title = session.view(widget.refs.first)?.title ?? 'share';
    final name = title.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    await files.save(
      '${name.isEmpty ? 'share' : name}$tomSecretsShareExtension',
      _file!,
    );
  }

  /// The relay server [store]'s shares go to, or null (its inbox folders).
  TomSecretsRelayId? _relayOf(String store) {
    final relay = context.read<TomSecretsSession>().mailboxRelayOf(store);
    return relay?.kind == TomSecretsRelayKind.server ? relay : null;
  }

  Future<void> _toInbox(String store) async {
    final session = context.read<TomSecretsSession>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.putIntoInbox(store, _recipients, _file!);
      if (mounted) setState(() => _sentTo = store);
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _ready(List<TomSecretsMember> members) => switch (_protection) {
    _Protection.members => _chosen.isNotEmpty,
    _Protection.passphrase => _passphrase.text.length >= 8,
    _Protection.classical => _classical != null,
  };

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final host = context.read<TomSecretsHost>();
    final members = session.members;
    final hybrid = [
      for (final m in members)
        if (m.recipient.isHybrid) m,
    ];
    final classical = [
      for (final m in members)
        if (!m.recipient.isHybrid) m,
    ];
    final n = widget.refs.length;
    final file = _file;
    return TomAlertDialog(
      tomId: 'shareDialogs.share.shareDialog',
      params: {'count': n},
      key: const Key('tsm-share-dialog'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: file == null
              ? _choose(hybrid, classical)
              : _result(file, host),
        ),
      ),
      actions: [
        if (file == null)
          TomTextButton(
            tomId: 'common.cancelButton',
            key: const Key('tsm-share-close'),
            onPressed: _actions.trigger(
              'common.cancelButton',
              () => Navigator.pop(context),
            ),
          )
        else
          TomTextButton(
            tomId: 'common.closeButton',
            key: const Key('tsm-share-close'),
            onPressed: _actions.trigger(
              'common.closeButton',
              () => Navigator.pop(context),
            ),
          ),
        if (file == null)
          TomFilledButton(
            tomId: 'shareDialogs.share.makeButton',
            key: const Key('tsm-share-make'),
            onPressed: _busy || !_ready(members)
                ? null
                : _actions.trigger(
                    'shareDialogs.share.makeButton',
                    () => _make(members),
                  ),
          ),
      ],
    );
  }

  Widget _choose(
    List<TomSecretsMember> hybrid,
    List<TomSecretsMember> classical,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(tomId: 'shareDialogs.share.introText'),
        SizedBox(height: TomSecretsSpacing.m),
        TomSegmentedButton<_Protection>(
          tomId: 'shareDialogs.share.protectionSelect',
          key: const Key('tsm-share-protection'),
          segments: [
            ButtonSegment(
              value: _Protection.members,
              label: TomText(tomId: 'shareDialogs.share.membersOption'),
              icon: const Icon(Icons.group_outlined),
            ),
            ButtonSegment(
              value: _Protection.passphrase,
              label: TomText(tomId: 'shareDialogs.share.passphraseOption'),
              icon: const Icon(Icons.password_rounded),
            ),
            ButtonSegment(
              value: _Protection.classical,
              label: TomText(tomId: 'shareDialogs.share.classicalOption'),
              icon: const Icon(Icons.key_outlined),
            ),
          ],
          selected: {_protection},
          onSelectionChanged: (s) => setState(() => _protection = s.single),
        ),
        SizedBox(height: TomSecretsSpacing.m),
        switch (_protection) {
          _Protection.members =>
            hybrid.isEmpty
                ? TomText(tomId: 'shareDialogs.share.noHybridText')
                : Column(
                    children: [
                      for (final m in hybrid)
                        TomCheckboxListTile(
                          tomId: 'shareDialogs.share.memberCheckbox',
                          params: {
                            'name': m.name,
                            'fingerprint': m.shortFingerprint,
                          },
                          key: Key(
                            'tsm-share-member-${m.recipient.fingerprint}',
                          ),
                          dense: true,
                          value: _chosen.contains(m.recipient.fingerprint),
                          onChanged: (on) => setState(
                            () => on == true
                                ? _chosen.add(m.recipient.fingerprint)
                                : _chosen.remove(m.recipient.fingerprint),
                          ),
                        ),
                    ],
                  ),
          _Protection.passphrase => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TomSecretsPasswordInput(
                tomId: 'shareDialogs.share.passphraseField',
                fieldKey: const Key('tsm-share-passphrase'),
                controller: _passphrase,
                onChanged: (_) => setState(() {}),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              TomText(
                tomId: 'shareDialogs.share.passphraseText',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          _Protection.classical => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TomText(
                tomId: 'shareDialogs.share.classicalWarningText',
                key: const Key('tsm-share-classical-warning'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
              if (classical.isEmpty)
                TomText(tomId: 'shareDialogs.share.noClassicalText')
              else
                RadioGroup<String>(
                  groupValue: _classical,
                  onChanged: (v) => setState(() => _classical = v),
                  child: Column(
                    children: [
                      for (final m in classical)
                        TomRadioListTile<String>(
                          tomId: 'shareDialogs.share.classicalRadio',
                          params: {
                            'name': m.name,
                            'fingerprint': m.shortFingerprint,
                          },
                          key: Key(
                            'tsm-share-classical-${m.recipient.fingerprint}',
                          ),
                          dense: true,
                          value: m.recipient.fingerprint,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        },
        if (_error != null) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(_error!),
            textKey: const Key('tsm-share-error'),
          ),
        ],
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _result(Uint8List file, TomSecretsHost host) {
    final theme = Theme.of(context);
    final text = tomSecretsAgeArmor(file);
    final qrFile = tomSecretsShareFitsQr(file) ? file : _qrFile;
    final fits = qrFile != null;
    final files = host.files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_protection == _Protection.passphrase)
          TomText(tomId: 'shareDialogs.share.underPassphraseText')
        else
          TomText(
            tomId: 'shareDialogs.share.forKeysText',
            params: {'count': _recipients.length},
          ),
        SizedBox(height: TomSecretsSpacing.s),
        Container(
          constraints: const BoxConstraints(maxHeight: 160),
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          color: theme.colorScheme.surfaceContainerHighest,
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              key: const Key('tsm-share-text'),
              style: tomSecretsMonospace(fontSize: 11),
            ),
          ),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            TomFilledButton(
              tomId: 'shareDialogs.share.copyButton',
              tonal: true,
              key: const Key('tsm-share-copy'),
              icon: const Icon(Icons.copy),
              onPressed: _actions.trigger(
                'shareDialogs.share.copyButton',
                () => _copy(text),
              ),
            ),
            if (files != null)
              TomOutlinedButton(
                tomId: 'shareDialogs.share.saveButton',
                key: const Key('tsm-share-save'),
                icon: const Icon(Icons.save_alt),
                onPressed: _actions.trigger(
                  'shareDialogs.share.saveButton',
                  () => _save(files),
                ),
              ),
            for (final store in _inboxVaults)
              TomOutlinedButton(
                tomId: 'shareDialogs.share.inboxButton',
                params: {'vault': store, 'relay': _relayOf(store)?.text},
                key: Key('tsm-share-inbox-$store'),
                icon: const Icon(Icons.move_to_inbox_outlined),
                onPressed: _busy || _sentTo != null
                    ? null
                    : _actions.trigger(
                        'shareDialogs.share.inboxButton',
                        () => _toInbox(store),
                      ),
              ),
          ],
        ),
        if (_sentTo != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: TomText(
              tomId: 'shareDialogs.share.sentText',
              params: {'vault': _sentTo, 'relay': _relayOf(_sentTo!) != null},
              key: const Key('tsm-share-sent'),
            ),
          ),
        SizedBox(height: TomSecretsSpacing.m),
        if (fits) ...[
          if (!identical(qrFile, file))
            TomText(
              tomId: 'shareDialogs.share.qrUnsignedText',
              key: const Key('tsm-share-qr-unsigned'),
              style: theme.textTheme.bodySmall,
            ),
          Center(
            child: TomSecretsQrCode(
              key: const Key('tsm-share-qr'),
              data: tomSecretsAgeArmor(qrFile),
              size: 320,
              lowErrorCorrection: true,
            ),
          ),
        ] else
          TomText(
            tomId: 'shareDialogs.share.noQrText',
            key: const Key('tsm-share-no-qr'),
            style: theme.textTheme.bodySmall,
          ),
        if (_error != null) TomSecretsErrorText(tomSecretsText(_error!)),
      ],
    );
  }
}

/// Shows the Import a share dialog: for the inbox [package], or for a share
/// pasted, opened from a file or scanned. Answers how many entries it
/// imported (null: none).
Future<int?> tomSecretsShowImportShareDialog(
  BuildContext context, {
  TomSecretsInboxPackage? package,
}) => TomDialogs.showDialog<int>(
  context: context,
  builder: (_) => _ImportShareDialog(package: package),
);

/// The text a pasted share begins with (data: the format's armour line).
const _armour = '-----BEGIN AGE ENCRYPTED FILE-----';

class _ImportShareDialog extends TomStatefulWidget {
  _ImportShareDialog({this.package});

  final TomSecretsInboxPackage? package;

  @override
  State<_ImportShareDialog> createState() => _ImportShareDialogState();
}

class _ImportShareDialogState extends TomState<_ImportShareDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _text = TextEditingController();
  final _passphrase = TextEditingController();
  Uint8List? _bytes;
  TomSecretsShare? _share;
  bool _busy = false;
  TomSecretsTextRef? _error;

  /// Whether the pasted text was no share (said in [buildContent]).
  bool _notAShare = false;

  @override
  void initState() {
    super.initState();
    final p = widget.package;
    if (p != null) {
      _bytes = p.bytes;
      _share = p.share;
      // Why it does not open, as the session words it.
      _error = p.problem;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  bool get _needsPassphrase =>
      _bytes != null && _share == null && tomSecretsAgeIsPassphrase(_bytes!);

  void _take(Uint8List bytes) {
    setState(() {
      _bytes = bytes;
      _share = null;
      _error = null;
      _notAShare = false;
    });
    if (!tomSecretsAgeIsPassphrase(bytes)) unawaited(_read());
  }

  void _takeText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (!tomSecretsLooksLikeShare(trimmed)) {
      setState(() {
        _error = null;
        _notAShare = true;
      });
      return;
    }
    _take(Uint8List.fromList(utf8.encode(trimmed)));
  }

  Future<void> _open(TomSecretsFiles files) async {
    final picked = await files.pick();
    if (picked != null) _take(picked.bytes);
  }

  Future<void> _scan(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(
      context,
      title: TomCtr.text(
        TomCtr.resolvePath(
          'shareDialogs.importShare.scanMessage',
          widget.constructionScope,
        ),
        'text',
      ),
    );
    if (text != null) _takeText(text);
  }

  Future<void> _read() async {
    final session = context.read<TomSecretsSession>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final share = await session.readShare(
        _bytes!,
        passphrase: _needsPassphrase ? _passphrase.text : null,
      );
      if (mounted) setState(() => _share = share);
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final session = context.read<TomSecretsSession>();
    final share = _share!;
    final target = await tomSecretsPickGroup(
      context,
      tomId: 'shareDialogs.importIntoDialog',
    );
    if (target == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final p = widget.package;
      final refs = p == null
          ? await session.importShare(share, target.store, target.group)
          : await session.acceptInboxPackage(p, target.store, target.group);
      if (mounted) Navigator.pop(context, refs.length);
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decline() async {
    final session = context.read<TomSecretsSession>();
    setState(() => _busy = true);
    try {
      await session.declineInboxPackage(widget.package!);
      if (mounted) Navigator.pop(context);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _describe(e);
        });
      }
    }
  }

  /// The `Text` element saying who sent a share of [trust], from its
  /// signature checked against the user's record of the member it names.
  static String _senderId(TomSecretsShareTrust trust) => switch (trust) {
    TomSecretsShareTrust.verified => tomSecretsId(
      'shareDialogs.importShare.verifiedText',
    ),
    TomSecretsShareTrust.forwarded => tomSecretsId(
      'shareDialogs.importShare.forwardedText',
    ),
    TomSecretsShareTrust.unsigned => tomSecretsId(
      'shareDialogs.importShare.unsignedText',
    ),
    TomSecretsShareTrust.noSigningKeyOnRecord => tomSecretsId(
      'shareDialogs.importShare.noSigningKeyText',
    ),
    TomSecretsShareTrust.wrongSigningKey => tomSecretsId(
      'shareDialogs.importShare.wrongSigningKeyText',
    ),
    TomSecretsShareTrust.badSignature => tomSecretsId(
      'shareDialogs.importShare.badSignatureText',
    ),
    TomSecretsShareTrust.unknownSender => tomSecretsId(
      'shareDialogs.importShare.unknownSenderText',
    ),
    TomSecretsShareTrust.anonymous => tomSecretsId(
      'shareDialogs.importShare.anonymousText',
    ),
  };

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final host = context.read<TomSecretsHost>();
    final theme = Theme.of(context);
    final share = _share;
    final inbox = widget.package;
    final trust = share == null ? null : session.shareTrust(share).trust;
    final refused = trust != null && tomSecretsShareRefused(trust);
    final trusted =
        trust == TomSecretsShareTrust.verified ||
        trust == TomSecretsShareTrust.forwarded;
    final from = share?.from;
    final member = share == null ? null : session.shareTrust(share).member;
    return TomAlertDialog(
      tomId: 'shareDialogs.importShare.importDialog',
      params: {'title': inbox == null ? null : tomSecretsText(inbox.title)},
      key: const Key('tsm-import-share-dialog'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (inbox == null && _bytes == null) ...[
                TomText(tomId: 'shareDialogs.importShare.pasteText'),
                SizedBox(height: TomSecretsSpacing.s),
                // A hint and no label: the armour line is data, no Tom
                // text field draws a field without a label.
                tomSecretsGraded(
                  'shareDialogs.importShare.shareField',
                  context,
                  () => TextField(
                    key: const Key('tsm-import-share-text'),
                    controller: _text,
                    minLines: 4,
                    maxLines: 8,
                    style: tomSecretsMonospace(fontSize: 11),
                    decoration: const InputDecoration(
                      hintText: _armour,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                SizedBox(height: TomSecretsSpacing.s),
                Wrap(
                  spacing: 8,
                  children: [
                    TomFilledButton(
                      tomId: 'shareDialogs.importShare.readButton',
                      tonal: true,
                      key: const Key('tsm-import-share-paste'),
                      onPressed: _actions.trigger(
                        'shareDialogs.importShare.readButton',
                        () => _takeText(_text.text),
                      ),
                    ),
                    if (host.files != null)
                      TomOutlinedButton(
                        tomId: 'shareDialogs.importShare.openFileButton',
                        key: const Key('tsm-import-share-open'),
                        icon: const Icon(Icons.folder_open),
                        onPressed: _actions.trigger(
                          'shareDialogs.importShare.openFileButton',
                          () => _open(host.files!),
                        ),
                      ),
                    if (host.scanner != null)
                      TomOutlinedButton(
                        tomId: 'shareDialogs.importShare.scanButton',
                        key: const Key('tsm-import-share-scan'),
                        icon: const Icon(Icons.qr_code_scanner),
                        onPressed: _actions.trigger(
                          'shareDialogs.importShare.scanButton',
                          () => _scan(host.scanner!),
                        ),
                      ),
                  ],
                ),
              ],
              if (_needsPassphrase) ...[
                TomText(tomId: 'shareDialogs.importShare.passphraseText'),
                // No label: the line above says what to type.
                tomSecretsGraded(
                  'shareDialogs.importShare.passphraseField',
                  context,
                  () => TomSecretsPasswordInput(
                    fieldKey: const Key('tsm-import-share-passphrase'),
                    controller: _passphrase,
                    autofocus: true,
                    onSubmitted: (_) => unawaited(_read()),
                  ),
                ),
                SizedBox(height: TomSecretsSpacing.s),
                TomFilledButton(
                  tomId: 'shareDialogs.importShare.openButton',
                  tonal: true,
                  key: const Key('tsm-import-share-unlock'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'shareDialogs.importShare.openButton',
                          _read,
                        ),
                ),
              ],
              if (share != null && trust != null) ...[
                TomText(
                  tomId: _senderId(trust),
                  params: {
                    'name': member?.name ?? from?.name ?? '',
                    'claimed': from?.name,
                  },
                  key: const Key('tsm-import-share-from'),
                  style: refused || !trusted
                      ? TextStyle(
                          color: refused
                              ? theme.colorScheme.error
                              : theme.colorScheme.tertiary,
                        )
                      : null,
                ),
                SizedBox(height: TomSecretsSpacing.s),
                for (final e in share.entries)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.description_outlined),
                    title: e.title.isEmpty
                        ? TomText(tomId: 'shareDialogs.importShare.noTitleText')
                        : Text(e.title),
                    subtitle: TomText(
                      tomId: 'shareDialogs.importShare.entryText',
                      params: {
                        'type': tomSecretsTypeName(e.type),
                        'attachments': e.attachments.isEmpty
                            ? null
                            : e.attachments.length,
                      },
                    ),
                  ),
              ],
              if (_error != null || _notAShare) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomSecretsErrorText(
                  (_error == null ? null : tomSecretsText(_error!)) ??
                      TomCtr.text(
                        TomCtr.resolvePath(
                          'shareDialogs.importShare.notAShareMessage',
                          TomScope.current,
                        ),
                        'text',
                        {'armour': _armour},
                      ),
                  textKey: const Key('tsm-import-share-error'),
                ),
              ],
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
      actions: [
        if (inbox != null)
          TomTextButton(
            tomId: 'shareDialogs.importShare.declineButton',
            key: const Key('tsm-import-share-decline'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'shareDialogs.importShare.declineButton',
                    _decline,
                  ),
          ),
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.pop(context),
          ),
        ),
        TomFilledButton(
          tomId: 'shareDialogs.importShare.importButton',
          key: const Key('tsm-import-share-go'),
          onPressed: share == null || refused || _busy
              ? null
              : _actions.trigger(
                  'shareDialogs.importShare.importButton',
                  _import,
                ),
        ),
      ],
    );
  }
}

/// **[C]** The Shares section (part-sharing): "Import a share…" and the
/// packages in the user's inbox folders ("1 entry from Bob"), each opened
/// in the Import a share dialog. On the desktop's Sharing screen and the
/// phone's Shares page.
class TomSecretsSharesSection extends TomStatelessWidget {
  /// The section.
  TomSecretsSharesSection({super.key});

  Future<void> _import(
    BuildContext context,
    TomTexts texts, [
    TomSecretsInboxPackage? package,
  ]) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final n = await tomSecretsShowImportShareDialog(context, package: package);
    if (n == null) return;
    tomShowNotice(
      messenger,
      kind: 'share-imported',
      message: texts.count('shareDialogs.shares.importedMessage', n),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final inbox = session.inbox;
    final actions = TomSecretsActions();
    // The notices' texts, read under this section's scope.
    final texts = TomTexts();
    return TomSecretsSection(
      key: const Key('tsm-shares'),
      title: TomCtr.text(
        TomCtr.resolvePath('shareDialogs.sharesSection', TomScope.current),
        'title',
        {'count': inbox.isEmpty ? null : inbox.length},
      ),
      icon: Icons.move_to_inbox_outlined,
      trailing: TomTextButton(
        tomId: 'shareDialogs.shares.importButton',
        key: const Key('tsm-import-share'),
        icon: const Icon(Icons.download_rounded),
        onPressed: actions.trigger(
          'shareDialogs.shares.importButton',
          () => _import(context, texts),
        ),
      ),
      children: [
        if (inbox.isEmpty)
          TomText(
            tomId: 'shareDialogs.shares.emptyText',
            params: {'sends': context.read<TomSecretsHost>().sendsShares},
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          for (final p in inbox)
            ListTile(
              key: Key('tsm-inbox-${p.name}'),
              dense: true,
              leading: Icon(
                p.problem != null ||
                        (p.trust != null && tomSecretsShareRefused(p.trust!))
                    ? Icons.error_outline
                    : p.passphrase
                    ? Icons.password_rounded
                    : Icons.mail_outline,
              ),
              title: Text(tomSecretsText(p.title)),
              subtitle: TomText(
                tomId: 'shareDialogs.shares.packageText',
                params: {
                  'vault': p.store,
                  'day': p.day?.toIso8601String().substring(0, 10),
                  'passphrase': p.passphrase,
                  'problem': p.problem == null
                      ? null
                      : tomSecretsText(p.problem!),
                },
              ),
              trailing: TomTextButton(
                tomId: 'shareDialogs.shares.openButton',
                key: Key('tsm-inbox-open-${p.name}'),
                onPressed: actions.trigger(
                  'shareDialogs.shares.openButton',
                  () => _import(context, texts, p),
                ),
              ),
            ),
      ],
    );
  }
}
