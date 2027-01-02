// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The entry editor (part-app, Screens › Entry editor, phase A): login, API
/// token and secure note; title, user name, the password with the generator,
/// URLs, TOTP with its countdown, custom fields (protected or not), tags,
/// expiry, attachments; "How clients name it"; the history with Restore.
/// Protected values are masked, revealed one at a time for a limited time and
/// copied through the protected clipboard. A confirmed change is saved
/// through the service.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_client/tom_secrets_client.dart'
    show TomSecretPathTarget, TomSecretReference;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/auto_type.dart';
import '../state/qr_reader.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/generator_dialog.dart';
import '../widgets/protected_field.dart';
import '../widgets/save_progress.dart';
import '../widgets/style.dart';
import '../widgets/totp_view.dart';
import '../widgets/waiting_save.dart';
import '../state/env_profile_draft.dart';
import 'attachment_viewer.dart';
import 'env_profile_section.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'overlay_editor.dart' show tomSecretsShowOverlayEditor;
import 'share_dialogs.dart' show tomSecretsShowShareDialog;
import 'typed_keys_section.dart';
import 'vault_browser.dart' show tomSecretsTypeNameId;
import '../widgets/selectable.dart' show tomSecretsCopyAction;

/// The fields the editor shows in their own places; every other non-reserved
/// string field is a custom field.
final Set<String> _ownFields = {
  KdbxKeyCommon.TITLE.key,
  KdbxKeyCommon.USER_NAME.key,
  KdbxKeyCommon.PASSWORD.key,
  KdbxKeyCommon.URL.key,
  KdbxKeyCommon.NOTES.key,
  for (final f in TomSecretsTotpFields.all) f.key,
};

/// Whether the editor leaves [field] alone: the product's own `tsm.*`
/// fields (the key and type have their own controls), passkeys and the
/// extra URLs (shown as URLs).
bool _hidden(String field) =>
    tomSecretsIsReservedName(field) ||
    tomSecretsIsPasskeyField(field) ||
    field.startsWith(TomSecretsEntryFields.extraUrlPrefix);

/// The derivation fields the editor's section edits.
const List<KdbxKey> _deriveFields = [
  TomSecretsDeriveFields.awsRoleArn,
  TomSecretsDeriveFields.awsExternalId,
  TomSecretsDeriveFields.awsDurationSeconds,
  TomSecretsDeriveFields.awsRegion,
  TomSecretsDeriveFields.githubAppId,
  TomSecretsDeriveFields.githubInstallationId,
  TomSecretsDeriveFields.githubRepositories,
  TomSecretsDeriveFields.githubPermissions,
  TomSecretsDeriveFields.source,
];

final RegExp _keyPattern = RegExp(r'^[a-z][a-z0-9_-]*(\.[a-z][a-z0-9_-]*)*$');

/// The editor of [ref].
class TomSecretsEntryEditor extends TomStatefulWidget {
  /// The editor of [ref]; [clipboard] clears what it copies.
  TomSecretsEntryEditor({
    super.key,
    required this.ref,
    required this.clipboard,
    this.generator,
  });

  /// The entry.
  final TomSecretsEntryRef ref;

  /// The protected clipboard.
  final TomProtectedClipboard clipboard;

  /// The password generator (default a secure one).
  final TomSecretsPasswordGenerator? generator;

  @override
  State<TomSecretsEntryEditor> createState() => _EntryEditorState();
}

final class _CustomField {
  _CustomField(String name, String value, this.protected)
    : name = TextEditingController(text: name),
      value = TextEditingController(text: value);

  final TextEditingController name;
  final TextEditingController value;
  bool protected;

  void dispose() {
    name.dispose();
    value.dispose();
  }
}

/// Why the key field is refused ([_EntryEditorState._checkKey]).
enum _KeyProblem { grammar, taken }

/// What the TOTP field's QR reading or parsing found wrong: a problem the
/// editor words, or the [detail] another package reported (data).
enum _OtpProblemKind { noPicture, noQrCode, qrEmpty, qrHolds, reported }

final class _OtpProblem {
  const _OtpProblem(this.kind, [this.detail]);

  final _OtpProblemKind kind;

  /// The reported message (`qrHolds`, `reported`).
  final String? detail;
}

/// The derivation section's last outcome: the App's key kept, a test that
/// worked (an AWS or GitHub credential valid until [until]), a test that
/// failed with [detail], or a message of the session or another package
/// ([report]).
enum _DeriveStatusKind { appKeyKept, works, failed, reported }

final class _DeriveStatus {
  const _DeriveStatus(
    this.kind, {
    this.detail,
    this.report,
    this.aws = false,
    this.until,
  });

  final _DeriveStatusKind kind;
  final String? detail;

  /// What was reported (`reported`): a text of the session, or a message
  /// of the service or another package (`tomSecretsLiteral`).
  final TomSecretsTextRef? report;
  final bool aws;
  final String? until;
}

class _EntryEditorState extends TomState<TomSecretsEntryEditor> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// The editor's notices, read under its scope when they are shown.
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final _title = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _notes = TextEditingController();
  final _otp = TextEditingController();
  final _key = TextEditingController();
  final _tags = TextEditingController();
  final List<TextEditingController> _urls = [];
  final List<_CustomField> _custom = [];
  final TomSecretsRevealController _reveal = TomSecretsRevealController();
  TomSecretsEntryType _type = TomSecretsEntryType.login;
  bool _expires = false;
  bool _breachExcluded = false;
  // Auto-type (the KDBX AutoType element).
  bool _autoTypeOn = true;
  final _autoTypeSequence = TextEditingController();
  final List<(TextEditingController, TextEditingController)> _windows = [];
  DateTime? _expiry;
  bool _dirty = false;

  /// **[D]** The entry's fields as the form was loaded from them
  /// ([_fieldsOf]): a field the form leaves as it was but that another part
  /// of the app changed meanwhile keeps that change at the save.
  Map<String, String> _base = const {};
  bool _saving = false;
  _KeyProblem? _keyError;
  _OtpProblem? _otpError;
  bool _keyBusy = false;
  TomSecretsTextRef? _sshError;
  // Derived credentials (protocol.md 5.2): the source's kind, its fields.
  TomSecretsDerivationKind? _deriveKind;
  final Map<KdbxKey, TextEditingController> _derive = {
    for (final k in _deriveFields) k: TextEditingController(),
  };
  bool _serveSource = false;
  _DeriveStatus? _deriveStatus;
  bool _deriveBusy = false;
  // A system secret's maximum age in days (`tsm.maxAgeDays`, tsm_vuln28);
  // empty: the vault's.
  final _maxAge = TextEditingController();

  /// **[D]** The environment profile an `env-profile` entry defines
  /// (protocol.md 5.9), and the text [_save] made of it for [_apply].
  TomSecretsEnvProfileDraft _profile = TomSecretsEnvProfileDraft();
  String? _profileText;

  TomSecretsSession get _session => context.read<TomSecretsSession>();

  @override
  void initState() {
    super.initState();
    _load();
    for (final c in [
      _title,
      _user,
      _password,
      _notes,
      _otp,
      _key,
      _tags,
      _maxAge,
      ..._derive.values,
    ]) {
      c.addListener(_touched);
    }
  }

  void _touched() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  void _load() {
    final entry = context.read<TomSecretsSession>().entryOf(widget.ref);
    if (entry == null) return;
    String text(KdbxKey key) => entry.getString(key)?.getText() ?? '';
    _title.text = entry.label ?? '';
    _user.text = text(KdbxKeyCommon.USER_NAME);
    _password.text = text(KdbxKeyCommon.PASSWORD);
    _notes.text = text(KdbxKeyCommon.NOTES);
    _otp.text = TomSecretsTotp.fromEntry(entry)?.toUri() ?? '';
    _key.text = text(TomSecretsEntryFields.key);
    _tags.text = tomSecretsTagsOf(entry).join(', ');
    _type = TomSecretsEntryType.of(text(TomSecretsEntryFields.type));
    _expires = entry.times.expires.get() == true;
    _breachExcluded = tomSecretsBreachCheckExcluded(entry);
    final autoType = entry.autoType;
    _autoTypeOn = autoType.enabled;
    _autoTypeSequence.text = autoType.defaultSequence ?? '';
    for (final (w, q) in _windows) {
      w.dispose();
      q.dispose();
    }
    _windows
      ..clear()
      ..addAll([
        for (final a in autoType.associations)
          (
            TextEditingController(text: a.window),
            TextEditingController(text: a.sequence),
          ),
      ]);
    _expiry = entry.times.expiryTime.get();
    for (final c in _urls) {
      c.dispose();
    }
    _urls
      ..clear()
      ..add(TextEditingController(text: text(KdbxKeyCommon.URL)))
      ..addAll([
        for (final MapEntry(:key, :value) in entry.stringEntries)
          if (key.key.startsWith(TomSecretsEntryFields.extraUrlPrefix))
            TextEditingController(text: value?.getText() ?? ''),
      ]);
    for (final f in _custom) {
      f.dispose();
    }
    _custom
      ..clear()
      ..addAll([
        for (final MapEntry(:key, :value) in entry.stringEntries)
          if (!_ownFields.contains(key.key) && !_hidden(key.key))
            _CustomField(
              key.key,
              value?.getText() ?? '',
              value is ProtectedValue,
            ),
      ]);
    for (final c in [
      ..._urls,
      ..._custom.expand((f) => [f.name, f.value]),
    ]) {
      c.addListener(_touched);
    }
    final mark = text(TomSecretsDeriveFields.kind);
    _deriveKind = TomSecretsDerivationSource.isSource(entry)
        ? switch (mark) {
            'github' => TomSecretsDerivationKind.github,
            'aws' => TomSecretsDerivationKind.aws,
            _ =>
              entry.getString(TomSecretsDeriveFields.githubAppId) != null
                  ? TomSecretsDerivationKind.github
                  : TomSecretsDerivationKind.aws,
          }
        : null;
    for (final MapEntry(:key, :value) in _derive.entries) {
      value.text = text(key);
    }
    _serveSource = TomSecretsDerivationSource.allowsServingSource(entry);
    _deriveStatus = null;
    _maxAge.text = text(tomSecretsMaxAgeField);
    _profile.dispose();
    _profile = TomSecretsEnvProfileDraft.fromText(text(tomSecretsProfileField));
    _profileText = null;
    _base = _fieldsOf(entry);
    _dirty = false;
    _keyError = null;
    _otpError = null;
  }

  /// The fields the editor writes, as text: every string field
  /// (`s:<name>`), the tags and the expiry.
  static Map<String, String> _fieldsOf(KdbxEntry entry) => {
    for (final MapEntry(:key, :value) in entry.stringEntries)
      's:${key.key}': value?.getText() ?? '',
    'tags': entry.tags.get() ?? '',
    'expires': '${entry.times.expires.get() == true}',
    'expiryTime': entry.times.expiryTime.get()?.toIso8601String() ?? '',
  };

  /// [_apply] that keeps what another part of the app changed meanwhile (a
  /// field set from the overlay editor, a tag added, a session call): each
  /// field the form leaves as it was loaded but that is not so in [entry]
  /// any more is put back as [entry] had it. A field the form changed is
  /// the form's.
  void _applyKeepingMeanwhile(KdbxEntry entry, TomSecretsTotp? totp) {
    final meanwhile = _fieldsOf(entry);
    final protectedNow = {
      for (final MapEntry(:key, :value) in entry.stringEntries)
        key.key: value is ProtectedValue,
    };
    final expiryNow = entry.times.expiryTime.get();
    _apply(entry, totp);
    final written = _fieldsOf(entry);
    for (final field in {..._base.keys, ...meanwhile.keys, ...written.keys}) {
      // An absent string field reads as an empty one (the form writes ''
      // for a field the entry did not have).
      final base = _base[field] ?? '';
      final now = meanwhile[field] ?? '';
      // Nobody else changed it, or the form did: the form's value stands.
      if (now == base || (written[field] ?? '') != base) continue;
      if (field.startsWith('s:')) {
        final key = KdbxKey(field.substring(2));
        if (!meanwhile.containsKey(field)) {
          entry.removeString(key);
        } else {
          entry.setString(
            key,
            protectedNow[key.key] == true
                ? ProtectedValue.fromString(now)
                : PlainValue(now),
          );
        }
      } else if (field == 'tags') {
        entry.tags.set(now);
      } else if (field == 'expires') {
        entry.times.expires.set(now == 'true');
      } else if (field == 'expiryTime' && expiryNow != null) {
        entry.times.expiryTime.set(expiryNow);
      }
    }
  }

  /// The key's problem, or null: its grammar, and no other entry of the
  /// store outside the overlays carrying it (BP-20).
  _KeyProblem? _checkKey(String key) {
    if (key.isEmpty) return null;
    if (!_keyPattern.hasMatch(key)) return _KeyProblem.grammar;
    final taken = _session.index.any(
      (e) =>
          e.ref.store == widget.ref.store &&
          e.ref != widget.ref &&
          e.key == key,
    );
    return taken ? _KeyProblem.taken : null;
  }

  /// The field's TOTP: an otpauth:// URI, a one-account
  /// otpauth-migration:// export, a base32 or a hex secret
  /// ([TomSecretsTotp.parse]); saved as the URI and base32 (DP-38).
  TomSecretsTotp? _parseOtp(String text) => TomSecretsTotp.parse(text);

  /// The TOTP secret read from its QR code with the phone's camera (an
  /// `otpauth://` URI, as the service's setup page shows it).
  Future<void> _scanOtp(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(
      context,
      title: TomCtr.text(
        TomCtr.resolvePath(
          'entry.totp.scanTitleText',
          widget.constructionScope,
        ),
        'label',
      ),
    );
    _takeQrText(text);
  }

  /// The TOTP secret read from a QR code in [image] (desktop: an image
  /// file, the clipboard's picture, a capture of the screen); [image] null
  /// means the user cancelled, [missing] what to say when there is none
  /// (null: nothing).
  Future<void> _readQr(
    Future<TomSecretsQrImage?> Function() image, {
    _OtpProblem? missing,
  }) async {
    String? text;
    try {
      final picked = await image();
      if (picked == null) {
        if (missing != null && mounted) {
          setState(() => _otpError = missing);
        }
        return;
      }
      text = await tomSecretsReadQr(picked);
    } on TomSecretsQrException catch (e) {
      if (mounted) {
        setState(
          () => _otpError = _OtpProblem(_OtpProblemKind.reported, e.message),
        );
      }
      return;
    }
    if (text == null) {
      if (mounted) {
        setState(() => _otpError = const _OtpProblem(_OtpProblemKind.noQrCode));
      }
      return;
    }
    _takeQrText(text);
  }

  /// Puts the text of a QR code into the field when it is a TOTP: an
  /// export of one Google Authenticator account is written as its
  /// otpauth:// URI.
  void _takeQrText(String? text) {
    if (text == null || !mounted) return;
    _OtpProblem? problem;
    TomSecretsTotp? totp;
    try {
      totp = _parseOtp(text);
      if (totp == null) problem = const _OtpProblem(_OtpProblemKind.qrEmpty);
    } on FormatException catch (e) {
      problem = _OtpProblem(_OtpProblemKind.qrHolds, e.message);
    }
    final t = text.trim();
    setState(() {
      _otpError = problem;
      if (totp != null) {
        _otp.text = t.toLowerCase().startsWith('otpauth://') ? t : totp.toUri();
        _dirty = true;
      }
    });
  }

  Future<TomSecretsQrImage?> _qrFromFile(TomSecretsFiles files) async {
    final file = await files.pick();
    if (file == null) return null;
    return TomSecretsQrImage.encoded(file.bytes);
  }

  /// "Read a QR code…": an image file, the clipboard's picture, the screen
  /// (built in [buildContent], whose scope its menu button keeps).
  Widget _readQrMenu(TomSecretsQrSources sources, TomSecretsFiles? files) {
    final scope = ScopeCapture();
    return MenuAnchor(
      menuChildren: [
        if (files != null)
          TomMenuItemButton(
            tomId: 'entry.totp.qrFileMenuItem',
            key: const Key('tsm-otp-qr-file'),
            leadingIcon: const Icon(Icons.image_outlined),
            onPressed: _actions.trigger(
              'entry.totp.qrFileMenuItem',
              () => _readQr(() => _qrFromFile(files)),
            ),
          ),
        TomMenuItemButton(
          tomId: 'entry.totp.qrClipboardMenuItem',
          key: const Key('tsm-otp-qr-clipboard'),
          leadingIcon: const Icon(Icons.content_paste_rounded),
          onPressed: _actions.trigger(
            'entry.totp.qrClipboardMenuItem',
            () => _readQr(
              sources.clipboardImage,
              missing: const _OtpProblem(_OtpProblemKind.noPicture),
            ),
          ),
        ),
        if (sources.canCaptureScreen)
          TomMenuItemButton(
            tomId: 'entry.totp.qrScreenMenuItem',
            key: const Key('tsm-otp-qr-screen'),
            leadingIcon: const Icon(Icons.screenshot_monitor_rounded),
            onPressed: _actions.trigger(
              'entry.totp.qrScreenMenuItem',
              () => _readQr(sources.captureScreen),
            ),
          ),
      ],
      builder: scope.wrap3(
        (BuildContext context, MenuController controller, Widget? _) =>
            TomTextButton(
              tomId: 'entry.totp.readQrButton',
              key: const Key('tsm-otp-read-qr'),
              icon: const Icon(Icons.qr_code_2_rounded),
              onPressed: _actions.trigger(
                'entry.totp.readQrButton',
                () =>
                    controller.isOpen ? controller.close() : controller.open(),
              ),
            ),
      ),
    );
  }

  Future<void> _save() async {
    if (_session.entryReadOnlyReason(widget.ref) != null) return;
    final keyError = _checkKey(_key.text.trim());
    TomSecretsTotp? totp;
    _OtpProblem? otpError;
    try {
      totp = _parseOtp(_otp.text);
    } on FormatException catch (e) {
      otpError = _OtpProblem(_OtpProblemKind.reported, e.message);
    }
    setState(() {
      _keyError = keyError;
      _otpError = otpError;
    });
    if (keyError != null || otpError != null) return;
    if (_type == TomSecretsEntryType.envProfile) {
      // The profile's rows checked, then written through core, which
      // refuses what does not read (protocol.md 5.9).
      try {
        _profileText = _profile.toText();
      } on TomSecretsResolveException catch (e) {
        setState(() => _profile.unreadable = e.message);
        return;
      }
      if (_profileText == null) {
        setState(() {});
        return;
      }
    }
    // [D] A configuration entry holds no secret (protocol.md 5.13): its
    // password, one-time code, protected fields and attachments first go.
    if (_type == TomSecretsEntryType.config && _configHoldsSecret()) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'entry-saved',
        message: _texts.text('entry.config.secretMessage.text'),
      );
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final outcome = await _session.updateEntry(
        widget.ref,
        (entry) => _applyKeepingMeanwhile(entry, totp),
      );
      _load();
      tomShowNotice(
        messenger,
        kind: 'entry-saved',
        message: outcome == TomSecretsSaveOutcome.waiting
            ? tomSecretsText(
                tomSecretsWaitingSaveMessage(
                  _session.connection.stores[widget.ref.store]?.state,
                ),
                _texts,
              )
            : _texts.text('entry.actions.savedMessage.text'),
      );
    } on TomSecretsAdminException catch (e) {
      _tellError(messenger, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// **[D]** Whether the edits would leave a secret in a configuration
  /// entry: a password or one-time code, a protected custom field with a
  /// value, an attachment.
  bool _configHoldsSecret() =>
      _password.text.isNotEmpty ||
      _otp.text.trim().isNotEmpty ||
      _custom.any((f) => f.protected && f.value.text.isNotEmpty) ||
      (_session.entryOf(widget.ref)?.binaryEntries.isNotEmpty ?? false);

  void _apply(KdbxEntry entry, TomSecretsTotp? totp) {
    entry.modify(() {
      entry.label = _title.text;
      entry.setString(KdbxKeyCommon.USER_NAME, PlainValue(_user.text));
      entry.setString(
        KdbxKeyCommon.PASSWORD,
        ProtectedValue.fromString(_password.text),
      );
      entry.setString(KdbxKeyCommon.NOTES, PlainValue(_notes.text));
      final urls = _urls.map((c) => c.text.trim()).toList();
      entry.setString(
        KdbxKeyCommon.URL,
        PlainValue(urls.isEmpty ? '' : urls.first),
      );
      for (final MapEntry(:key) in entry.stringEntries.toList()) {
        if (key.key.startsWith(TomSecretsEntryFields.extraUrlPrefix)) {
          entry.removeString(key);
        }
      }
      final extra = urls.skip(1).where((u) => u.isNotEmpty).toList();
      for (var i = 0; i < extra.length; i++) {
        entry.setString(
          KdbxKey(
            i == 0
                ? TomSecretsEntryFields.extraUrlPrefix
                : '${TomSecretsEntryFields.extraUrlPrefix}_$i',
          ),
          PlainValue(extra[i]),
        );
      }
      final key = _key.text.trim();
      if (key.isEmpty) {
        entry.removeString(TomSecretsEntryFields.key);
      } else {
        entry.setString(TomSecretsEntryFields.key, PlainValue(key));
      }
      if (_breachExcluded) {
        entry.setString(tomSecretsBreachCheckField, PlainValue('off'));
      } else {
        entry.removeString(tomSecretsBreachCheckField);
      }
      _applyDerive(entry);
      if (tomSecretsMaxAgeDaysOf(_maxAge.text) case final days?) {
        entry.setString(tomSecretsMaxAgeField, PlainValue('$days'));
      } else {
        entry.removeString(tomSecretsMaxAgeField);
      }
      if (_type == TomSecretsEntryType.envProfile && _profileText != null) {
        entry.setString(tomSecretsProfileField, PlainValue(_profileText!));
      }
      if (_type == TomSecretsEntryType.login) {
        entry.removeString(TomSecretsEntryFields.type);
      } else {
        entry.setString(TomSecretsEntryFields.type, PlainValue(_type.wireName));
      }
      final keep = <String>{};
      for (final f in _custom) {
        final name = f.name.text.trim();
        if (name.isEmpty || _ownFields.contains(name) || _hidden(name)) {
          continue;
        }
        keep.add(name);
        entry.setString(
          KdbxKey(name),
          f.protected
              ? ProtectedValue.fromString(f.value.text)
              : PlainValue(f.value.text),
        );
      }
      for (final MapEntry(:key) in entry.stringEntries.toList()) {
        if (!_ownFields.contains(key.key) &&
            !_hidden(key.key) &&
            !keep.contains(key.key)) {
          entry.removeString(key);
        }
      }
      for (final k in TomSecretsTotpFields.all) {
        entry.removeString(k);
      }
      totp?.writeTo(entry);
      entry.tags.set(
        _tags.text
            .split(RegExp(r'[,;]'))
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty)
            .join(';'),
      );
      entry.times.expires.set(_expires && _expiry != null);
      if (_expires && _expiry != null) entry.times.expiryTime.set(_expiry);
      final sequence = _autoTypeSequence.text.trim();
      final autoType = KdbxAutoTypeSettings(
        enabled: _autoTypeOn,
        defaultSequence: sequence.isEmpty ? null : sequence,
        associations: [
          for (final (w, q) in _windows)
            if (w.text.trim().isNotEmpty)
              KdbxAutoTypeAssociation(w.text.trim(), q.text.trim()),
        ],
      );
      if (entry.autoType != autoType) entry.autoType = autoType;
    });
  }

  Future<void> _restore(KdbxEntry version) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await _session.updateEntry(widget.ref, (entry) {
        entry.modify(() {
          for (final MapEntry(:key) in entry.stringEntries.toList()) {
            entry.removeString(key);
          }
          for (final MapEntry(:key, :value) in version.stringEntries) {
            entry.setString(key, value);
          }
          entry.tags.set(version.tags.get());
        });
      });
      _load();
      tomShowNotice(
        messenger,
        kind: 'entry-saved',
        message: _texts.text('entry.history.restoredMessage.text'),
      );
    } on TomSecretsAdminException catch (e) {
      _tellError(messenger, e);
    }
  }

  /// Shows the refused save [e] as a notice the user can copy (tsm_ux15).
  void _tellError(
    ScaffoldMessengerState? messenger,
    TomSecretsAdminException e,
  ) {
    final message = tomSecretsText(tomSecretsDescribeAdminError(e), _texts);
    tomShowNotice(
      messenger,
      kind: 'entry-saved',
      message: message,
      action: tomSecretsCopyAction(message, _texts),
    );
  }

  /// **[D]** Attaches a file a program requested (protocol.md 5.11) under
  /// the field's name [name], so the request counts it set.
  Future<void> _attachRequested(String name) async {
    final files = context.read<TomSecretsHost>().files;
    final picked = await files?.pick();
    if (picked == null) return;
    await _session.updateEntry(widget.ref, (entry) {
      entry.removeBinary(KdbxKey(name));
      entry.createBinary(isProtected: true, name: name, bytes: picked.bytes);
    });
    if (mounted) setState(() {});
  }

  Future<void> _addAttachment() async {
    final files = context.read<TomSecretsHost>().files;
    final picked = await files?.pick();
    if (picked == null) return;
    await _session.updateEntry(
      widget.ref,
      (entry) => entry.createBinary(
        isProtected: false,
        name: picked.name,
        bytes: picked.bytes,
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _maxAge.dispose();
    _profile.dispose();
    for (final c in _derive.values) {
      c.dispose();
    }
    _autoTypeSequence.dispose();
    for (final (w, q) in _windows) {
      w.dispose();
      q.dispose();
    }
    for (final c in [
      _title,
      _user,
      _password,
      _notes,
      _otp,
      _key,
      _tags,
      ..._urls,
    ]) {
      c.dispose();
    }
    for (final f in _custom) {
      f.dispose();
    }
    _reveal.dispose();
    super.dispose();
  }

  /// Generates a key into the entry ([algorithm], DP-179), or takes a key
  /// file the user picks; a key already there is replaced after asking (the
  /// old one stays in the entry's history).
  Future<void> _setKey({TomSecretsSshKeyAlgorithm? algorithm}) async {
    final entry = _session.entryOf(widget.ref);
    if (entry != null && tomSecretsSshKeyOf(entry) != null) {
      final replace = await TomDialogs.showDialog<bool>(
        context: context,
        builder: (context) => TomAlertDialog(
          tomId: 'entry.sshKey.replaceDialog',
          key: const Key('tsm-ssh-replace'),
          content: TomText(tomId: 'entry.sshKey.replaceText'),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: _actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(context, false),
              ),
            ),
            TomFilledButton(
              tomId: 'entry.sshKey.replaceButton',
              key: const Key('tsm-ssh-replace-ok'),
              onPressed: _actions.trigger(
                'entry.sshKey.replaceButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        ),
      );
      if (replace != true) return;
    }
    if (!mounted) return;
    final files = context.read<TomSecretsHost>().files;
    setState(() {
      _keyBusy = true;
      _sshError = null;
    });
    try {
      if (algorithm != null) {
        await _session.generateSshKey(widget.ref, algorithm: algorithm);
      } else {
        final picked = await files?.pick();
        if (picked == null) return;
        await _session.setSshKeyFile(widget.ref, picked.name, picked.bytes);
      }
      _type = TomSecretsEntryType.sshKey;
    } on FormatException catch (e) {
      if (mounted) setState(() => _sshError = tomSecretsRefusedText(e));
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _sshError = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _keyBusy = false);
    }
  }

  /// Whether the ssh-agent serves the key (and why not), and the switch
  /// that confirms each of its signatures (KeeAgent's "require
  /// confirmation", which KeePassXC reads too).
  List<Widget> _agentLines(
    BuildContext context,
    KdbxEntry entry,
    bool readOnly,
  ) {
    final theme = Theme.of(context);
    final agent = tomSecretsSshAgentStateOf(entry);
    final served = agent.state == TomSecretsSshAgentServing.served;
    final vaultConfirms = _session.sshConfirmOf(widget.ref.store);
    return [
      TomText(
        tomId: tomSecretsSshAgentStateId(agent.state),
        key: const Key('tsm-ssh-agent-state'),
        style: served
            ? theme.textTheme.bodySmall
            : theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
      ),
      TomCheckboxListTile(
        tomId: 'entry.sshKey.confirmCheckbox',
        key: const Key('tsm-ssh-confirm'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        value: agent.confirm || vaultConfirms,
        onChanged: readOnly || vaultConfirms || _keyBusy
            ? null
            : (v) async {
                setState(() => _keyBusy = true);
                try {
                  await _session.setSshKeyConfirm(widget.ref, v == true);
                } on TomSecretsAdminException catch (e) {
                  if (mounted) {
                    setState(() => _sshError = tomSecretsDescribeAdminError(e));
                  }
                } finally {
                  if (mounted) setState(() => _keyBusy = false);
                }
              },
        subtitle: vaultConfirms
            ? TomText(tomId: 'entry.sshKey.vaultConfirmsText')
            : null,
      ),
    ];
  }

  /// Whether the entry is a note or a typed key: no user name, no URLs.
  bool get _typedKey => switch (_type) {
    TomSecretsEntryType.note ||
    TomSecretsEntryType.sshKey ||
    TomSecretsEntryType.certificate ||
    TomSecretsEntryType.pgpKey => true,
    _ => false,
  };

  /// Takes over what writing a certificate or PGP key changed in the saved
  /// entry (its type, the passphrase in Password, Expires), so a later save
  /// of the form keeps it.
  void _takeTypedKey() {
    final entry = _session.entryOf(widget.ref);
    if (entry == null || !mounted) return;
    final dirty = _dirty;
    setState(() {
      _type = TomSecretsEntryType.of(
        entry.getString(TomSecretsEntryFields.type)?.getText(),
      );
      _password.text = entry.getString(KdbxKeyCommon.PASSWORD)?.getText() ?? '';
      _expires = entry.times.expires.get() == true;
      _expiry = entry.times.expiryTime.get();
      _dirty = dirty;
    });
    // What the form took over is the base of those fields now.
    final now = _fieldsOf(entry);
    final base = {..._base};
    for (final field in [
      's:${TomSecretsEntryFields.type.key}',
      's:${KdbxKeyCommon.PASSWORD.key}',
      'expires',
      'expiryTime',
    ]) {
      final value = now[field];
      if (value == null) {
        base.remove(field);
      } else {
        base[field] = value;
      }
    }
    _base = base;
  }

  Widget _sshSection(BuildContext context, KdbxEntry entry, bool readOnly) {
    final theme = Theme.of(context);
    final key = tomSecretsSshKeyOf(entry);
    final info = key?.info;
    final publicKey = info?.publicKey;
    final canPick = context.read<TomSecretsHost>().files != null;
    return _section(
      TomCtr.resolvePath('entry.sshKey.keySection', TomScope.current),
      Icons.terminal_rounded,
      [
        if (key == null)
          TomText(
            tomId: 'entry.sshKey.noKeyText',
            key: const Key('tsm-ssh-none'),
          )
        else ...[
          TomText(
            tomId: 'entry.sshKey.summaryText',
            key: const Key('tsm-ssh-summary'),
            params: {
              'keyType': info!.keyType,
              'bits': info.bits,
              'attachment': key.name,
              'encrypted': info.encrypted,
            },
          ),
          if (info.fingerprint != null)
            SelectableText(
              info.fingerprint!,
              key: const Key('tsm-ssh-fingerprint'),
              style: theme.textTheme.bodySmall?.merge(tomSecretsMonospace()),
            ),
          if (publicKey != null)
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    publicKey,
                    key: const Key('tsm-ssh-public'),
                    maxLines: 3,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: tomSecretsMonospace().fontFamily,
                    ),
                  ),
                ),
                TomIconButton(
                  tomId: 'entry.sshKey.copyPublicKeyIconButton',
                  key: const Key('tsm-ssh-copy-public'),
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: _actions.trigger(
                    'entry.sshKey.copyPublicKeyIconButton',
                    () async {
                      // The public key is no secret: the plain clipboard.
                      await Clipboard.setData(ClipboardData(text: publicKey));
                      if (!context.mounted) return;
                      tomShowNotice(
                        ScaffoldMessenger.maybeOf(context),
                        kind: 'copied',
                        message: _texts.text(
                          'entry.sshKey.publicKeyCopiedMessage.text',
                        ),
                      );
                    },
                  ),
                ),
              ],
            )
          else
            TomText(
              tomId: 'entry.sshKey.publicKeyHiddenText',
              style: theme.textTheme.bodySmall,
            ),
        ],
        if (key != null) ..._agentLines(context, entry, readOnly),
        if (!readOnly)
          Wrap(
            spacing: 8,
            runSpacing: TomSecretsSpacing.s,
            children: [
              TomFilledButton(
                tomId: 'entry.sshKey.generateButton',
                key: const Key('tsm-ssh-generate'),
                tonal: true,
                icon: const Icon(Icons.auto_awesome_rounded),
                onPressed: _keyBusy
                    ? null
                    : _actions.trigger(
                        'entry.sshKey.generateButton',
                        () => _setKey(
                          algorithm: TomSecretsSshKeyAlgorithm.ed25519,
                        ),
                      ),
              ),
              TomOutlinedButton(
                tomId: 'entry.sshKey.generateRsaButton',
                key: const Key('tsm-ssh-generate-rsa'),
                onPressed: _keyBusy
                    ? null
                    : _actions.trigger(
                        'entry.sshKey.generateRsaButton',
                        () => _setKey(algorithm: TomSecretsSshKeyAlgorithm.rsa),
                      ),
              ),
              if (canPick)
                TomOutlinedButton(
                  tomId: 'entry.sshKey.keyFileButton',
                  key: const Key('tsm-ssh-file'),
                  onPressed: _keyBusy
                      ? null
                      : _actions.trigger('entry.sshKey.keyFileButton', _setKey),
                ),
            ],
          ),
        if (_keyBusy) const LinearProgressIndicator(key: Key('tsm-ssh-busy')),
        if (_sshError != null)
          Text(
            tomSecretsText(_sshError!),
            key: const Key('tsm-ssh-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }

  /// Auto-type (part-password-manager): on or off, the entry's sequence
  /// (KeePass's syntax; empty: its group's, else the default), the window
  /// associations, and typing it into the window behind the app.
  Widget _autoTypeSection(bool readOnly) {
    final quick = context.watch<TomSecretsQuickAccess>();
    final support = quick.support;
    final outcome = quick.lastOutcome;
    void touched() {
      if (!_dirty) setState(() => _dirty = true);
    }

    return _section(
      TomCtr.resolvePath('entry.autoType.autoTypeSection', TomScope.current),
      Icons.keyboard_rounded,
      [
        TomCheckboxListTile(
          tomId: 'entry.autoType.autoTypeCheckbox',
          key: const Key('tsm-auto-type-on'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _autoTypeOn,
          onChanged: readOnly
              ? null
              : (on) => setState(() {
                  _autoTypeOn = on == true;
                  _dirty = true;
                }),
        ),
        TomTextField(
          tomId: 'entry.autoType.sequenceField',
          key: const Key('tsm-auto-type-sequence'),
          controller: _autoTypeSequence,
          readOnly: readOnly,
          onChanged: (_) => touched(),
          decoration: const InputDecoration(
            // The default sequence itself (data: KeePass's syntax).
            hintText: tomSecretsDefaultAutoTypeSequence,
            helperMaxLines: 10,
          ),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomText(
          tomId: 'entry.autoType.windowsText',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final (i, (window, sequence)) in _windows.indexed)
          Row(
            children: [
              Expanded(
                child: TomTextField(
                  tomId: 'entry.autoType.windowTitleField',
                  key: Key('tsm-auto-type-window-$i'),
                  controller: window,
                  readOnly: readOnly,
                  onChanged: (_) => touched(),
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                child: TomTextField(
                  tomId: 'entry.autoType.windowSequenceField',
                  key: Key('tsm-auto-type-window-sequence-$i'),
                  controller: sequence,
                  readOnly: readOnly,
                  onChanged: (_) => touched(),
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              TomIconButton(
                tomId: 'entry.autoType.removeWindowIconButton',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: readOnly
                    ? null
                    : _actions.trigger(
                        'entry.autoType.removeWindowIconButton',
                        () => setState(() {
                          final (w, q) = _windows.removeAt(i);
                          w.dispose();
                          q.dispose();
                          _dirty = true;
                        }),
                      ),
              ),
            ],
          ),
        Wrap(
          spacing: 8,
          runSpacing: TomSecretsSpacing.s,
          children: [
            TomTextButton(
              tomId: 'entry.autoType.addWindowButton',
              key: const Key('tsm-auto-type-window-add'),
              icon: const Icon(Icons.add),
              onPressed: readOnly
                  ? null
                  : _actions.trigger(
                      'entry.autoType.addWindowButton',
                      () => setState(() {
                        _windows.add((
                          TextEditingController(),
                          TextEditingController(),
                        ));
                        _dirty = true;
                      }),
                    ),
            ),
            TomOutlinedButton(
              tomId: 'entry.autoType.typeNowButton',
              key: const Key('tsm-auto-type-now'),
              icon: const Icon(Icons.keyboard),
              onPressed: support.available && !_dirty
                  ? _actions.trigger(
                      'entry.autoType.typeNowButton',
                      () => quick.typeFromEditor(widget.ref),
                    )
                  : null,
            ),
          ],
        ),
        if (!support.available && support.reason != null)
          Text(
            tomSecretsText(support.reason!),
            key: const Key('tsm-auto-type-unavailable'),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (_dirty)
          TomText(
            tomId: 'entry.autoType.saveFirstText',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (outcome != null &&
            outcome.result != TomSecretsAutoTypeResult.typed &&
            outcome.message != null)
          Text(
            tomSecretsText(outcome.message!),
            key: const Key('tsm-auto-type-outcome'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  /// Writes the derivation fields: a source's mark and fields on an API
  /// token, the source a login's password is derived from; every other
  /// `tsm.derive.*` field removed.
  void _applyDerive(KdbxEntry entry) {
    for (final MapEntry(:key) in entry.stringEntries.toList()) {
      if (key.key == TomSecretsDeriveFields.kind.key ||
          key.key.startsWith(TomSecretsDeriveFields.prefix)) {
        entry.removeString(key);
      }
    }
    void put(KdbxKey key) {
      final v = _derive[key]!.text.trim();
      if (v.isNotEmpty) entry.setString(key, PlainValue(v));
    }

    if (_type == TomSecretsEntryType.login) {
      put(TomSecretsDeriveFields.source);
      return;
    }
    final kind = _deriveKind;
    if (_type != TomSecretsEntryType.apiToken || kind == null) return;
    entry.setString(TomSecretsDeriveFields.kind, PlainValue(kind.wireName));
    for (final key in _deriveFields) {
      if (key == TomSecretsDeriveFields.source) continue;
      final aws = key.key.startsWith('${TomSecretsDeriveFields.prefix}aws.');
      if (aws == (kind == TomSecretsDerivationKind.aws)) put(key);
    }
    if (_serveSource) {
      entry.setString(
        TomSecretsDeriveFields.serveSource,
        PlainValue('allowed'),
      );
    }
  }

  /// Takes the GitHub App's private key from a file the user picks.
  Future<void> _pickAppKey() async {
    final files = context.read<TomSecretsHost>().files;
    final picked = await files?.pick();
    if (picked == null) return;
    setState(() => _deriveBusy = true);
    try {
      await _session.setGitHubAppKey(widget.ref, picked.bytes);
      if (mounted) {
        setState(
          () =>
              _deriveStatus = const _DeriveStatus(_DeriveStatusKind.appKeyKept),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(
          () => _deriveStatus = _DeriveStatus(
            _DeriveStatusKind.reported,
            report: tomSecretsRefusedText(e),
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(
          () => _deriveStatus = _DeriveStatus(
            _DeriveStatusKind.reported,
            report: tomSecretsDescribeAdminError(e),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _deriveBusy = false);
    }
  }

  /// Saves pending changes, then makes a credential through the service and
  /// says its kind and expiry (never the credential).
  Future<void> _testDerive() async {
    if (_dirty) await _save();
    if (!mounted) return;
    setState(() {
      _deriveBusy = true;
      _deriveStatus = null;
    });
    try {
      final r = await _session.testDerivation(widget.ref);
      if (mounted) {
        setState(
          () => _deriveStatus = _DeriveStatus(
            _DeriveStatusKind.works,
            aws: r.kind == 'aws',
            until: _dateTimeOf(r.expires),
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(
          () => _deriveStatus = _DeriveStatus(
            _DeriveStatusKind.failed,
            detail: e.message,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _deriveBusy = false);
    }
  }

  /// The section "Maximum age" of a system vault's entry (tsm_vuln28): the
  /// days its secret may go unchanged, and when it was changed.
  Widget _maxAgeSection(KdbxEntry entry, bool readOnly) {
    final changed = tomSecretsSecretChanged(entry);
    final age = _session.secretAgeOf(widget.ref);
    return _section(
      TomCtr.resolvePath('entry.maxAge.maxAgeSection', TomScope.current),
      Icons.hourglass_bottom_rounded,
      [
        TomText(
          tomId: 'entry.maxAge.ageText',
          params: {
            'changed': changed == null ? null : _dateOf(changed),
            'due': age == null ? null : _dateOf(age.due),
            'maxAgeDays': age?.maxAgeDays,
          },
        ),
        TomTextField(
          tomId: 'entry.maxAge.maxAgeField',
          key: const Key('tsm-entry-max-age'),
          controller: _maxAge,
          readOnly: readOnly,
          keyboardType: TextInputType.number,
        ),
      ],
    );
  }

  /// The section "Derive short-lived credentials" (protocol.md 5.2): an API
  /// token as an AWS or GitHub App source, with the test button; on a login
  /// the source its password is derived from.
  Widget _deriveSection(KdbxEntry entry, bool readOnly) {
    final section = TomCtr.resolvePath(
      'entry.derive.deriveSection',
      TomScope.current,
    );
    if (_type == TomSecretsEntryType.login) {
      return _section(section, Icons.timer_outlined, [
        TomText(tomId: 'entry.derive.loginSourceText'),
        TomTextField(
          tomId: 'entry.derive.sourceField',
          key: Key('tsm-derive-${TomSecretsDeriveFields.source.key}'),
          controller: _derive[TomSecretsDeriveFields.source],
          readOnly: readOnly,
        ),
      ]);
    }
    final kind = _deriveKind;
    final hasPem =
        entry.getBinary(const KdbxKey(TomSecretsDeriveFields.githubPem)) !=
        null;
    return _section(section, Icons.timer_outlined, [
      TomText(tomId: 'entry.derive.apiTokenText'),
      TomDropdownButton<TomSecretsDerivationKind?>(
        tomId: 'entry.derive.kindSelect',
        key: const Key('tsm-derive-kind'),
        isExpanded: true,
        value: kind,
        onChanged: readOnly
            ? null
            : (k) => setState(() {
                _deriveKind = k;
                _dirty = true;
              }),
        items: [
          TomDropdownMenuItem(
            value: null,
            child: TomText(tomId: 'entry.derive.offOption'),
          ),
          TomDropdownMenuItem(
            value: TomSecretsDerivationKind.aws,
            child: TomText(tomId: 'entry.derive.awsOption'),
          ),
          TomDropdownMenuItem(
            value: TomSecretsDerivationKind.github,
            child: TomText(tomId: 'entry.derive.gitHubOption'),
          ),
        ],
      ),
      if (kind == TomSecretsDerivationKind.aws) ...[
        TomText(tomId: 'entry.derive.awsKeysText'),
        TomTextField(
          tomId: 'entry.derive.roleArnField',
          key: Key('tsm-derive-${TomSecretsDeriveFields.awsRoleArn.key}'),
          controller: _derive[TomSecretsDeriveFields.awsRoleArn],
          readOnly: readOnly,
        ),
        TomTextField(
          tomId: 'entry.derive.externalIdField',
          key: Key('tsm-derive-${TomSecretsDeriveFields.awsExternalId.key}'),
          controller: _derive[TomSecretsDeriveFields.awsExternalId],
          readOnly: readOnly,
        ),
        TomTextField(
          tomId: 'entry.derive.lifetimeField',
          key: Key(
            'tsm-derive-${TomSecretsDeriveFields.awsDurationSeconds.key}',
          ),
          controller: _derive[TomSecretsDeriveFields.awsDurationSeconds],
          readOnly: readOnly,
        ),
        TomTextField(
          tomId: 'entry.derive.regionField',
          key: Key('tsm-derive-${TomSecretsDeriveFields.awsRegion.key}'),
          controller: _derive[TomSecretsDeriveFields.awsRegion],
          readOnly: readOnly,
        ),
      ],
      if (kind == TomSecretsDerivationKind.github) ...[
        TomTextField(
          tomId: 'entry.derive.appIdField',
          key: Key('tsm-derive-${TomSecretsDeriveFields.githubAppId.key}'),
          controller: _derive[TomSecretsDeriveFields.githubAppId],
          readOnly: readOnly,
        ),
        TomTextField(
          tomId: 'entry.derive.installationIdField',
          key: Key(
            'tsm-derive-${TomSecretsDeriveFields.githubInstallationId.key}',
          ),
          controller: _derive[TomSecretsDeriveFields.githubInstallationId],
          readOnly: readOnly,
        ),
        TomTextField(
          tomId: 'entry.derive.repositoriesField',
          key: Key(
            'tsm-derive-${TomSecretsDeriveFields.githubRepositories.key}',
          ),
          controller: _derive[TomSecretsDeriveFields.githubRepositories],
          readOnly: readOnly,
        ),
        TomTextField(
          tomId: 'entry.derive.permissionsField',
          key: Key(
            'tsm-derive-${TomSecretsDeriveFields.githubPermissions.key}',
          ),
          controller: _derive[TomSecretsDeriveFields.githubPermissions],
          readOnly: readOnly,
        ),
        Row(
          children: [
            Icon(
              hasPem ? Icons.check_circle_outline : Icons.error_outline,
              size: 18,
            ),
            SizedBox(width: TomSecretsSpacing.s),
            Expanded(
              child: hasPem
                  ? TomText(tomId: 'entry.derive.appKeyKeptText')
                  : TomText(tomId: 'entry.derive.appKeyMissingText'),
            ),
            TomTextButton(
              tomId: 'entry.derive.appKeyButton',
              key: const Key('tsm-derive-pem'),
              onPressed: readOnly || _deriveBusy
                  ? null
                  : _actions.trigger('entry.derive.appKeyButton', _pickAppKey),
            ),
          ],
        ),
      ],
      if (kind != null) ...[
        TomCheckboxListTile(
          tomId: 'entry.derive.serveSourceCheckbox',
          key: const Key('tsm-derive-serve-source'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _serveSource,
          onChanged: readOnly
              ? null
              : (on) => setState(() {
                  _serveSource = on == true;
                  _dirty = true;
                }),
        ),
        Row(
          children: [
            TomFilledButton(
              tomId: 'entry.derive.testButton',
              key: const Key('tsm-derive-test'),
              tonal: true,
              onPressed: readOnly || _deriveBusy
                  ? null
                  : _actions.trigger('entry.derive.testButton', _testDerive),
            ),
            SizedBox(width: TomSecretsSpacing.m),
            if (_deriveStatus case final status?)
              Expanded(
                child: switch (status.kind) {
                  _DeriveStatusKind.appKeyKept => TomText(
                    tomId: 'entry.derive.appKeyTakenText',
                    key: const Key('tsm-derive-status'),
                  ),
                  _DeriveStatusKind.works => TomText(
                    tomId: 'entry.derive.worksText',
                    key: const Key('tsm-derive-status'),
                    params: {'aws': status.aws, 'until': status.until},
                  ),
                  _DeriveStatusKind.failed => TomText(
                    tomId: 'entry.derive.failedText',
                    key: const Key('tsm-derive-status'),
                    params: {'message': status.detail},
                  ),
                  _DeriveStatusKind.reported => Text(
                    status.report == null ? '' : tomSecretsText(status.report!),
                    key: const Key('tsm-derive-status'),
                  ),
                },
              ),
          ],
        ),
      ],
    ]);
  }

  /// A section of the editor: its title is the `title` of the `Section`
  /// element at [sectionPath] (resolved where it is built), or the text
  /// [key] of another element there (a shared field name).
  Widget _section(
    String? sectionPath,
    IconData icon,
    List<Widget> children, {
    String key = 'title',
  }) => TomSecretsSection(
    title: TomCtr.text(sectionPath, key),
    icon: icon,
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) SizedBox(height: TomSecretsSpacing.s),
        children[i],
      ],
    ],
  );

  Widget _requestedBanner(
    KdbxEntry entry,
    TomSecretsEntryRequest request,
    bool readOnly,
  ) {
    final states = tomSecretsRequestedFieldStates(entry, request.fields);
    final theme = Theme.of(context);
    return Card(
      key: const Key('tsm-entry-requested'),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(
              tomId: 'entry.requested.byText',
              params: {
                'program':
                    request.client ??
                    request.program.split(RegExp(r'[\\/]')).last,
                'purpose': request.purpose,
              },
              style: theme.textTheme.titleSmall,
            ),
            for (final f in request.fields)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
                child: Row(
                  key: Key('tsm-entry-requested-${f.name}'),
                  children: [
                    Icon(
                      states[f.name] == true
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 16,
                    ),
                    SizedBox(width: TomSecretsSpacing.xs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // The field's name or label and hint: data of the
                          // program that asked.
                          Text(f.label ?? f.name),
                          if (f.hint case final hint?)
                            Text(hint, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                    if (f.kind == TomSecretsRequestedFieldKind.file &&
                        !readOnly)
                      TomTextButton(
                        tomId: 'entry.requested.attachButton',
                        key: Key('tsm-entry-requested-attach-${f.name}'),
                        onPressed: _actions.trigger(
                          'entry.requested.attachButton',
                          () => _attachRequested(f.name),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final texts = TomTexts();
    final session = context.watch<TomSecretsSession>();
    final host = context.read<TomSecretsHost>();
    final entry = session.entryOf(widget.ref);
    final view = session.view(widget.ref);
    if (entry == null || view == null) {
      return Center(child: TomText(tomId: 'entry.header.goneText'));
    }
    // The product's own entry, or an entry of a read-only vault.
    final readOnly = session.entryReadOnlyReason(widget.ref);
    final changed = session.changedElsewhere == widget.ref;
    final totp = TomSecretsTotp.fromEntry(entry);
    final pathReference = TomSecretReference.format(
      TomSecretReference(
        target: TomSecretPathTarget(widget.ref.store, [
          ...view.groups,
          view.title.isEmpty
              ? _texts.text('entry.references.untitledMessage.text')
              : view.title,
        ]),
      ),
    );
    final key = view.key;
    final keyField = TomCtr.resolvePath(
      'entry.references.keyField',
      TomScope.current,
    );
    final save = _actions.trigger(
      tomSecretsId('entry.shortcuts.saveAction'),
      _save,
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): save,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
      },
      child: ListView(
        key: const Key('tsm-entry-editor'),
        padding: EdgeInsets.all(TomSecretsSpacing.l),
        children: [
          if (readOnly != null)
            MaterialBanner(
              key: const Key('tsm-read-only'),
              content: Text(tomSecretsText(readOnly)),
              actions: const [SizedBox.shrink()],
            ),
          if (changed)
            MaterialBanner(
              key: const Key('tsm-changed-elsewhere'),
              content: TomText(tomId: 'entry.header.changedElsewhereText'),
              actions: [
                TomTextButton(
                  tomId: 'entry.header.discardEditsButton',
                  onPressed: _actions.trigger(
                    'entry.header.discardEditsButton',
                    () => setState(_load),
                  ),
                ),
              ],
            ),
          if (view.hasConflict)
            MaterialBanner(
              content: TomText(tomId: 'entry.header.conflictText'),
              actions: const [SizedBox.shrink()],
            ),
          // [D] An entry a program asked the user to fill (protocol.md
          // 5.11): who asked, why, and each field; a file is attached here.
          if (TomSecretsEntryRequest.of(entry) case final request?)
            _requestedBanner(entry, request, readOnly != null),
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            // On a narrow pane the type goes under the title instead of
            // squeezing it (tsm_ux6).
            child: LayoutBuilder(
              builder: scope.wrap2((
                BuildContext context,
                BoxConstraints constraints,
              ) {
                // Under the title the type takes the pane's width, a long
                // type name cut there rather than overflowing (tsm_ux6).
                Widget typeSelect({required bool expanded}) =>
                    TomDropdownButton<TomSecretsEntryType>(
                      tomId: 'entry.header.typeSelect',
                      key: const Key('tsm-entry-type'),
                      isExpanded: expanded,
                      value: _type,
                      items: [
                        for (final t in const [
                          TomSecretsEntryType.login,
                          TomSecretsEntryType.apiToken,
                          TomSecretsEntryType.note,
                          TomSecretsEntryType.sshKey,
                          TomSecretsEntryType.certificate,
                          TomSecretsEntryType.pgpKey,
                          TomSecretsEntryType.envProfile,
                          TomSecretsEntryType.config,
                        ])
                          TomDropdownMenuItem(
                            value: t,
                            child: TomText(tomId: tomSecretsTypeNameId(t)),
                          ),
                      ],
                      onChanged: readOnly != null
                          ? null
                          : (t) => setState(() {
                              _type = t ?? _type;
                              _dirty = true;
                            }),
                    );
                final title = Row(
                  children: [
                    TomSecretsTypeAvatar(_type, size: 40),
                    SizedBox(width: TomSecretsSpacing.m),
                    Expanded(
                      child: TomTextField(
                        tomId: 'entry.header.titleField',
                        key: const Key('tsm-field-title'),
                        controller: _title,
                        readOnly: readOnly != null,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (context.read<TomSecretsHost>().sendsShares &&
                        !view.isProduct) ...[
                      SizedBox(width: TomSecretsSpacing.xs),
                      TomIconButton(
                        tomId: 'entry.header.shareIconButton',
                        key: const Key('tsm-entry-share'),
                        icon: const Icon(Icons.ios_share_rounded),
                        onPressed: _actions.trigger(
                          'entry.header.shareIconButton',
                          () =>
                              tomSecretsShowShareDialog(context, [widget.ref]),
                        ),
                      ),
                    ],
                  ],
                );
                if (constraints.maxWidth < 460) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: TomSecretsSpacing.s,
                    children: [title, typeSelect(expanded: true)],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: title),
                    SizedBox(width: TomSecretsSpacing.m),
                    typeSelect(expanded: false),
                  ],
                );
              }),
            ),
          ),
          if (_type == TomSecretsEntryType.sshKey)
            _sshSection(context, entry, readOnly != null),
          if (_type == TomSecretsEntryType.certificate)
            TomSecretsCertificateSection(
              entryRef: widget.ref,
              readOnly: readOnly != null,
              onWritten: _takeTypedKey,
            ),
          if (_type == TomSecretsEntryType.envProfile)
            TomSecretsEnvProfileSection(
              entryRef: widget.ref,
              draft: _profile,
              readOnly: readOnly != null,
              unsaved: _dirty,
              onEdited: () => setState(() => _dirty = true),
            ),
          if (_type == TomSecretsEntryType.pgpKey)
            TomSecretsPgpKeySection(
              entryRef: widget.ref,
              readOnly: readOnly != null,
              onWritten: _takeTypedKey,
            ),
          if (_type == TomSecretsEntryType.config)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TomText(
                tomId: 'entry.config.noteText',
                key: const Key('tsm-entry-config-note'),
              ),
            ),
          if (_type != TomSecretsEntryType.config || _password.text.isNotEmpty)
            _section(
              switch (_type) {
                TomSecretsEntryType.apiToken => TomCtr.resolvePath(
                  'entry.fields.tokenSection',
                  TomScope.current,
                ),
                TomSecretsEntryType.note => TomCtr.resolvePath(
                  'entry.fields.secretSection',
                  TomScope.current,
                ),
                TomSecretsEntryType.sshKey ||
                TomSecretsEntryType.certificate ||
                TomSecretsEntryType.pgpKey => TomCtr.resolvePath(
                  'entry.fields.passphraseSection',
                  TomScope.current,
                ),
                _ => TomCtr.resolvePath(
                  'entry.fields.signInSection',
                  TomScope.current,
                ),
              },
              Icons.password_rounded,
              [
                if (!_typedKey)
                  TomTextField(
                    tomId: 'entry.fields.userNameField',
                    key: const Key('tsm-field-user'),
                    controller: _user,
                    readOnly: readOnly != null,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.person_outline_rounded,
                        size: 18,
                      ),
                    ),
                  ),
                TomSecretsProtectedField(
                  name: 'password',
                  label: switch (_type) {
                    TomSecretsEntryType.apiToken => TomCtr.text(
                      TomCtr.resolvePath(
                        'entry.fields.tokenField',
                        TomScope.current,
                      ),
                      'label',
                    ),
                    TomSecretsEntryType.sshKey ||
                    TomSecretsEntryType.certificate => TomCtr.text(
                      TomCtr.resolvePath(
                        'entry.fields.keyPassphraseField',
                        TomScope.current,
                      ),
                      'label',
                    ),
                    TomSecretsEntryType.pgpKey => TomCtr.text(
                      TomCtr.resolvePath(
                        'entry.fields.pgpPassphraseField',
                        TomScope.current,
                      ),
                      'label',
                    ),
                    _ => TomCtr.text(
                      TomCtr.resolvePath(
                        'common.fields.passwordText',
                        TomScope.current,
                      ),
                      'label',
                    ),
                  },
                  controller: _password,
                  reveal: _reveal,
                  clipboard: widget.clipboard,
                  readOnly: readOnly != null,
                  onCopied: () => tomShowNotice(
                    ScaffoldMessenger.maybeOf(context),
                    kind: 'copied',
                    message: _texts.text('entry.fields.copiedMessage.text'),
                  ),
                  extra: readOnly != null
                      ? null
                      : TomIconButton(
                          tomId: 'entry.fields.generateIconButton',
                          key: const Key('tsm-generate'),
                          icon: const Icon(Icons.casino_outlined),
                          onPressed: _actions.trigger(
                            'entry.fields.generateIconButton',
                            () async {
                              final generated = await tomSecretsShowGenerator(
                                context,
                                generator: widget.generator,
                              );
                              if (generated != null) _password.text = generated;
                            },
                          ),
                        ),
                ),
              ],
            ),
          if (!_typedKey)
            _section(
              TomCtr.resolvePath('entry.urls.urlsSection', TomScope.current),
              Icons.link_rounded,
              [
                for (var i = 0; i < _urls.length; i++)
                  if (i == 0)
                    TomTextField(
                      tomId: 'entry.urls.urlField',
                      key: Key('tsm-field-url-$i'),
                      controller: _urls[i],
                      readOnly: readOnly != null,
                    )
                  else
                    TomTextField(
                      tomId: 'entry.urls.moreUrlField',
                      key: Key('tsm-field-url-$i'),
                      params: {'number': i + 1},
                      controller: _urls[i],
                      readOnly: readOnly != null,
                    ),
                if (readOnly == null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TomTextButton(
                      tomId: 'entry.urls.addUrlButton',
                      key: const Key('tsm-add-url'),
                      icon: const Icon(Icons.add),
                      onPressed: _actions.trigger(
                        'entry.urls.addUrlButton',
                        () => setState(() {
                          _urls.add(
                            TextEditingController()..addListener(_touched),
                          );
                        }),
                      ),
                    ),
                  ),
              ],
            ),
          if (_type != TomSecretsEntryType.config || _otp.text.isNotEmpty)
            _section(
              TomCtr.resolvePath('entry.totp.totpSection', TomScope.current),
              Icons.timer_rounded,
              [
                if (totp != null)
                  TomSecretsTotpView(totp: totp, clipboard: widget.clipboard),
                TomText(tomId: 'entry.totp.formatsText'),
                TomSecretsProtectedField(
                  name: 'otp',
                  label: TomCtr.text(
                    TomCtr.resolvePath(
                      'entry.totp.secretField',
                      TomScope.current,
                    ),
                    'label',
                  ),
                  controller: _otp,
                  reveal: _reveal,
                  clipboard: widget.clipboard,
                  readOnly: readOnly != null,
                ),
                if (host.scanner != null && readOnly == null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TomTextButton(
                      tomId: 'entry.totp.scanButton',
                      key: const Key('tsm-otp-scan'),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      onPressed: _actions.trigger(
                        'entry.totp.scanButton',
                        () => _scanOtp(host.scanner!),
                      ),
                    ),
                  ),
                if (host.qrSources != null && readOnly == null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _readQrMenu(host.qrSources!, host.files),
                  ),
                if (_otpError case final problem?)
                  _otpProblem(context, problem),
              ],
            ),
          _section(
            TomCtr.resolvePath('common.fields.notesText', TomScope.current),
            Icons.notes_rounded,
            key: 'label',
            [
              // A hint and no label: no Tom text field draws one, so the
              // shared field name is read as the hint.
              tomSecretsGraded(
                'entry.fields.notesField',
                context,
                () => TextField(
                  key: const Key('tsm-field-notes'),
                  controller: _notes,
                  readOnly: readOnly != null,
                  minLines: 2,
                  maxLines: 8,
                  decoration: InputDecoration(
                    hintText: TomCtr.text(
                      TomCtr.resolvePath(
                        'common.fields.notesText',
                        TomScope.current,
                      ),
                      'label',
                    ),
                  ),
                ),
              ),
            ],
          ),
          _section(
            TomCtr.resolvePath('entry.custom.customSection', TomScope.current),
            Icons.tune_rounded,
            [
              for (final f in _custom)
                Row(
                  children: [
                    SizedBox(
                      width: 160,
                      child: TomTextField(
                        tomId: 'entry.custom.nameField',
                        controller: f.name,
                        readOnly: readOnly != null,
                      ),
                    ),
                    SizedBox(width: TomSecretsSpacing.s),
                    Expanded(
                      child: f.protected
                          ? TomSecretsProtectedField(
                              name: 'custom-${_custom.indexOf(f)}',
                              label: TomCtr.text(
                                TomCtr.resolvePath(
                                  tomSecretsId(
                                    'entry.custom.protectedValueField',
                                  ),
                                  TomScope.current,
                                ),
                                'label',
                              ),
                              controller: f.value,
                              reveal: _reveal,
                              clipboard: widget.clipboard,
                              readOnly: readOnly != null,
                            )
                          : TomTextField(
                              tomId: 'entry.custom.valueField',
                              controller: f.value,
                              readOnly: readOnly != null,
                            ),
                    ),
                    if (f.protected)
                      TomIconButton(
                        tomId: 'entry.custom.unprotectIconButton',
                        icon: const Icon(Icons.lock),
                        onPressed: readOnly != null
                            ? null
                            : _actions.trigger(
                                tomSecretsId(
                                  'entry.custom.unprotectIconButton',
                                ),
                                () => setState(() {
                                  f.protected = false;
                                  _dirty = true;
                                }),
                              ),
                      )
                    else if (_type != TomSecretsEntryType.config)
                      TomIconButton(
                        tomId: 'entry.custom.protectIconButton',
                        icon: const Icon(Icons.lock_open),
                        onPressed: readOnly != null
                            ? null
                            : _actions.trigger(
                                tomSecretsId('entry.custom.protectIconButton'),
                                () => setState(() {
                                  f.protected = true;
                                  _dirty = true;
                                }),
                              ),
                      ),
                    TomIconButton(
                      tomId: 'entry.custom.removeIconButton',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: readOnly != null
                          ? null
                          : _actions.trigger(
                              'entry.custom.removeIconButton',
                              () => setState(() {
                                _custom.remove(f);
                                f.dispose();
                                _dirty = true;
                              }),
                            ),
                    ),
                  ],
                ),
              if (readOnly == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TomTextButton(
                    tomId: 'entry.custom.addFieldButton',
                    key: const Key('tsm-add-field'),
                    icon: const Icon(Icons.add),
                    onPressed: _actions.trigger(
                      'entry.custom.addFieldButton',
                      () => setState(() {
                        final f = _CustomField('', '', false);
                        f.name.addListener(_touched);
                        f.value.addListener(_touched);
                        _custom.add(f);
                        _dirty = true;
                      }),
                    ),
                  ),
                ),
            ],
          ),
          _section(
            TomCtr.resolvePath(
              'entry.tagsAndExpiry.tagsSection',
              TomScope.current,
            ),
            Icons.sell_rounded,
            [
              if (tomSecretsTagsOf(entry).isNotEmpty)
                Wrap(
                  spacing: TomSecretsSpacing.s,
                  runSpacing: TomSecretsSpacing.s,
                  children: [
                    for (final tag in tomSecretsTagsOf(entry))
                      TomSecretsChip(tag, colour: tomSecretsTagColour(tag)),
                  ],
                ),
              TomTextField(
                tomId: 'entry.tagsAndExpiry.tagsField',
                key: const Key('tsm-field-tags'),
                controller: _tags,
                readOnly: readOnly != null,
              ),
              Row(
                children: [
                  TomCheckbox(
                    tomId: 'entry.tagsAndExpiry.expiresCheckbox',
                    key: const Key('tsm-expires'),
                    value: _expires,
                    onChanged: readOnly != null
                        ? null
                        : (on) => setState(() {
                            _expires = on == true;
                            _expiry ??= DateTime.now().add(
                              const Duration(days: 90),
                            );
                            _dirty = true;
                          }),
                  ),
                  TomText(tomId: 'entry.tagsAndExpiry.expiresText'),
                  SizedBox(width: TomSecretsSpacing.m),
                  if (_expires && _expiry != null)
                    TomTextButton(
                      tomId: 'entry.tagsAndExpiry.expiryButton',
                      key: const Key('tsm-expiry'),
                      // The date itself (data).
                      params: {'date': _dateOf(_expiry!)},
                      onPressed: readOnly != null
                          ? null
                          : _actions.trigger(
                              'entry.tagsAndExpiry.expiryButton',
                              () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _expiry!.toLocal(),
                                  firstDate: DateTime(2000),
                                  lastDate: DateTime(2200),
                                );
                                if (picked != null) {
                                  setState(() {
                                    _expiry = picked.toUtc();
                                    _dirty = true;
                                  });
                                }
                              },
                            ),
                    ),
                ],
              ),
              if (_type == TomSecretsEntryType.login)
                TomCheckboxListTile(
                  tomId: 'entry.tagsAndExpiry.breachCheckCheckbox',
                  key: const Key('tsm-breach-check'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: !_breachExcluded,
                  onChanged: readOnly != null
                      ? null
                      : (on) => setState(() {
                          _breachExcluded = on != true;
                          _dirty = true;
                        }),
                ),
            ],
          ),
          _section(
            TomCtr.resolvePath(
              'entry.attachments.attachmentsSection',
              TomScope.current,
            ),
            Icons.attach_file_rounded,
            [
              for (final MapEntry(key: name, value: binary)
                  in entry.binaryEntries)
                TomListTile(
                  tomId: 'entry.attachments.attachmentTile',
                  // The attachment's name (data).
                  params: {'name': name.key},
                  dense: true,
                  leading: Icon(switch (tomSecretsAttachmentKindOf(
                    name.key,
                    binary.value,
                  )) {
                    TomSecretsAttachmentKind.image => Icons.image_outlined,
                    TomSecretsAttachmentKind.text => Icons.description_outlined,
                    TomSecretsAttachmentKind.other => Icons.attach_file,
                  }),
                  subtitle: Text(
                    texts.count(
                      'entry.attachments.sizeMessage',
                      binary.value.length,
                    ),
                  ),
                  // Shown from memory: viewing writes no file.
                  onTap: _actions.trigger(
                    'entry.attachments.attachmentTile',
                    () => showTomSecretsAttachment(
                      context,
                      name.key,
                      binary.value,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tomSecretsAttachmentKindOf(name.key, binary.value) !=
                          TomSecretsAttachmentKind.other)
                        TomIconButton(
                          tomId: 'entry.attachments.showIconButton',
                          key: Key('tsm-attachment-view-${name.key}'),
                          icon: const Icon(Icons.visibility_outlined),
                          onPressed: _actions.trigger(
                            'entry.attachments.showIconButton',
                            () => showTomSecretsAttachment(
                              context,
                              name.key,
                              binary.value,
                            ),
                          ),
                        ),
                      if (host.files != null)
                        if (host.attachmentsShare)
                          TomIconButton(
                            tomId: 'entry.attachments.shareIconButton',
                            key: Key('tsm-attachment-save-${name.key}'),
                            icon: const Icon(Icons.ios_share_rounded),
                            onPressed: _actions.trigger(
                              'entry.attachments.shareIconButton',
                              () => host.files!.save(name.key, binary.value),
                            ),
                          )
                        else
                          TomIconButton(
                            tomId: 'entry.attachments.saveAsIconButton',
                            key: Key('tsm-attachment-save-${name.key}'),
                            icon: const Icon(Icons.download),
                            onPressed: _actions.trigger(
                              'entry.attachments.saveAsIconButton',
                              () => host.files!.save(name.key, binary.value),
                            ),
                          ),
                      if (readOnly == null)
                        TomIconButton(
                          tomId: 'entry.attachments.removeIconButton',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: _actions.trigger(
                            'entry.attachments.removeIconButton',
                            () => _session.updateEntry(
                              widget.ref,
                              (e) => e.removeBinary(name),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (readOnly == null &&
                  host.files != null &&
                  _type != TomSecretsEntryType.config)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TomTextButton(
                    tomId: 'entry.attachments.attachButton',
                    key: const Key('tsm-attachment-add'),
                    icon: const Icon(Icons.attach_file),
                    onPressed: _actions.trigger(
                      'entry.attachments.attachButton',
                      _addAttachment,
                    ),
                  ),
                ),
            ],
          ),
          _section(
            TomCtr.resolvePath(
              'entry.references.referencesSection',
              TomScope.current,
            ),
            Icons.integration_instructions_rounded,
            [
              _ReferenceRow(
                reference: pathReference,
                copyKey: const Key('tsm-copy-path-ref'),
              ),
              TomTextField(
                tomId: 'entry.references.keyField',
                key: const Key('tsm-field-key'),
                controller: _key,
                readOnly: readOnly != null,
                decoration: InputDecoration(
                  errorText: switch (_keyError) {
                    null => null,
                    _KeyProblem.grammar => TomCtr.text(
                      keyField,
                      'error.grammar',
                    ),
                    _KeyProblem.taken => TomCtr.text(keyField, 'error.taken'),
                  },
                  suffixIcon: key == null
                      ? null
                      : TomIconButton(
                          tomId: 'entry.references.copyKeyIconButton',
                          key: const Key('tsm-copy-key-ref'),
                          icon: const Icon(Icons.copy),
                          onPressed: _actions.trigger(
                            'entry.references.copyKeyIconButton',
                            () => Clipboard.setData(ClipboardData(text: key)),
                          ),
                        ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      texts.count(
                        'entry.references.overlaysMessage',
                        view.overlays,
                      ),
                    ),
                  ),
                  TomTextButton(
                    tomId: 'entry.references.overlaysButton',
                    key: const Key('tsm-open-overlays'),
                    icon: const Icon(Icons.layers_rounded, size: 18),
                    onPressed: view.isProduct
                        ? null
                        : _actions.trigger(
                            'entry.references.overlaysButton',
                            () => tomSecretsShowOverlayEditor(
                              context,
                              widget.ref,
                              clipboard: widget.clipboard,
                            ),
                          ),
                  ),
                ],
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.ms),
            child: Row(
              children: [
                TomFilledButton(
                  tomId: 'entry.actions.saveButton',
                  key: const Key('tsm-save-entry'),
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save),
                  onPressed: readOnly != null || !_dirty || _saving
                      ? null
                      : _actions.trigger('entry.actions.saveButton', _save),
                ),
                SizedBox(width: TomSecretsSpacing.s),
                if (_dirty)
                  TomTextButton(
                    tomId: 'entry.actions.discardButton',
                    onPressed: _actions.trigger(
                      'entry.actions.discardButton',
                      () => setState(_load),
                    ),
                  ),
              ],
            ),
          ),
          // A large vault's save (attachments), as it is sent.
          const TomSecretsSaveProgressLine(),
          _section(
            TomCtr.resolvePath(
              'entry.history.historySection',
              TomScope.current,
            ),
            Icons.history_rounded,
            [
              if (entry.history.isEmpty)
                TomText(tomId: 'entry.history.noVersionsText'),
              for (final version in entry.history.reversed)
                // A version's title and time (data).
                ListTile(
                  dense: true,
                  title: Text(version.label ?? ''),
                  subtitle: Text(
                    _dateTimeOf(version.times.lastModificationTime.get()),
                  ),
                  trailing: readOnly != null
                      ? null
                      : TomTextButton(
                          tomId: 'entry.history.restoreButton',
                          onPressed: _actions.trigger(
                            'entry.history.restoreButton',
                            () => _restore(version),
                          ),
                        ),
                ),
            ],
          ),
          if (_type == TomSecretsEntryType.apiToken ||
              _type == TomSecretsEntryType.login)
            _deriveSection(entry, readOnly != null),
          if (_session.kindOf(widget.ref.store)
              case TomSecretsVaultKind.system ||
                  TomSecretsVaultKind.development)
            _maxAgeSection(entry, readOnly != null),
          // Auto-type is the desktop's: a phone types into no other window.
          if (!host.handheld &&
              (_type == TomSecretsEntryType.login ||
                  _type == TomSecretsEntryType.apiToken))
            _autoTypeSection(readOnly != null),
        ],
      ),
    );
  }

  /// The TOTP field's [problem], in words (a reported message as it came).
  Widget _otpProblem(BuildContext context, _OtpProblem problem) {
    const key = Key('tsm-otp-error');
    final style = TextStyle(color: Theme.of(context).colorScheme.error);
    return switch (problem.kind) {
      _OtpProblemKind.noPicture => TomText(
        tomId: 'entry.totp.noPictureText',
        key: key,
        style: style,
      ),
      _OtpProblemKind.noQrCode => TomText(
        tomId: 'entry.totp.noQrCodeText',
        key: key,
        style: style,
      ),
      _OtpProblemKind.qrEmpty => TomText(
        tomId: 'entry.totp.qrEmptyText',
        key: key,
        style: style,
      ),
      _OtpProblemKind.qrHolds => TomText(
        tomId: 'entry.totp.qrHoldsText',
        key: key,
        style: style,
        params: {'message': problem.detail},
      ),
      _OtpProblemKind.reported => Text(
        problem.detail ?? '',
        key: key,
        style: style,
      ),
    };
  }

  static String _dateOf(DateTime d) {
    final l = d.toLocal();
    return '${l.year}-${_two(l.month)}-${_two(l.day)}';
  }

  static String _dateTimeOf(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    return '${_dateOf(l)} ${_two(l.hour)}:${_two(l.minute)}';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}

/// The path reference of the entry, with its copy button.
class _ReferenceRow extends TomStatelessWidget {
  _ReferenceRow({required this.reference, required this.copyKey});

  final String reference;
  final Key copyKey;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    return Row(
      children: [
        SizedBox(width: 60, child: TomText(tomId: 'entry.references.pathText')),
        Expanded(
          child: SelectableText(reference, style: tomSecretsMonospace()),
        ),
        TomIconButton(
          tomId: 'entry.references.copyPathIconButton',
          key: copyKey,
          icon: const Icon(Icons.copy),
          onPressed: actions.trigger(
            'entry.references.copyPathIconButton',
            () => Clipboard.setData(ClipboardData(text: reference)),
          ),
        ),
      ],
    );
  }
}

/// The `Text` element saying whether the ssh-agent serves a key, and why
/// not (`entryEditor.sshKey.agentState.<state>Text`).
String tomSecretsSshAgentStateId(TomSecretsSshAgentServing state) =>
    switch (state) {
      TomSecretsSshAgentServing.served => tomSecretsId(
        'entry.sshKey.agentState.servedText',
      ),
      TomSecretsSshAgentServing.notSshKey => tomSecretsId(
        'entry.sshKey.agentState.notSshKeyText',
      ),
      TomSecretsSshAgentServing.noKey => tomSecretsId(
        'entry.sshKey.agentState.noKeyText',
      ),
      TomSecretsSshAgentServing.notAllowed => tomSecretsId(
        'entry.sshKey.agentState.notAllowedText',
      ),
      TomSecretsSshAgentServing.notAdded => tomSecretsId(
        'entry.sshKey.agentState.notAddedText',
      ),
      TomSecretsSshAgentServing.keyFileOutside => tomSecretsId(
        'entry.sshKey.agentState.keyFileOutsideText',
      ),
      TomSecretsSshAgentServing.unsupported => tomSecretsId(
        'entry.sshKey.agentState.unsupportedText',
      ),
      TomSecretsSshAgentServing.passphraseMissing => tomSecretsId(
        'entry.sshKey.agentState.passphraseMissingText',
      ),
    };
