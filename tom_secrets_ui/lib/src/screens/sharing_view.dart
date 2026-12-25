// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Sharing screen (part-sharing, part-app, BP-32; desktop only): the
/// user's member key — a hybrid `age` key (X25519 + ML-KEM-768, DP-177),
/// made the first time the screen opens — shown as text, QR code and
/// fingerprint, copied or saved as a file; and the directory of members,
/// the public keys received from other people, added by pasting, opening a
/// file or scanning a QR code, with the date each fingerprint was compared;
/// the shared vaults, and the relay settings (part-relay).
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
import '../widgets/actions.dart';
import '../widgets/qr_code.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'share_dialogs.dart';
import 'relays_section.dart';
import 'shared_vaults_view.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// What a date is shown as on this screen.
String _day(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);

/// Why an action failed, for people: the service's error as the app words
/// it, else the message the failing package wrote (a runtime text, i18n.md
/// § 9).
TomSecretsTextRef _describe(Object e) => switch (e) {
  TomSecretsAdminException() => tomSecretsDescribeAdminError(e),
  TomSecretsMemberKeyException(:final message) => tomSecretsLiteral(message),
  TomSecretsRotationException(:final message) => tomSecretsLiteral(message),
  StateError() => tomSecretsStateRefusal(e),
  _ => tomSecretsLiteral('$e'),
};

/// The Sharing screen.
class TomSecretsSharingView extends TomStatefulWidget {
  /// The screen.
  TomSecretsSharingView({super.key});

  @override
  State<TomSecretsSharingView> createState() => _SharingState();
}

class _SharingState extends TomState<TomSecretsSharingView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final TextEditingController _name = TextEditingController();
  bool _creating = false;
  bool _signing = false;

  /// The message above the sections: a text of the screen, or why an
  /// action failed ([_failure], as [_describe] words it).
  TomSecretsTextRef? _message;
  TomSecretsTextRef? _failure;

  void _say(TomSecretsTextRef message) => setState(() {
    _message = message;
    _failure = null;
  });

  void _fail(Object e) => setState(() {
    _message = null;
    _failure = _describe(e);
  });

  void _clear() {
    _message = null;
    _failure = null;
  }

  @override
  void initState() {
    super.initState();
    _name.text = context.read<TomSecretsSession>().memberName;
    // The member key is made the first time the user opens Sharing.
    WidgetsBinding.instance.addPostFrameCallback((_) => _createIfMissing());
  }

  /// Records the signing key of a member key made before shares were
  /// signed, so the published key names it.
  Future<void> _ensureSigningKey() async {
    final session = context.read<TomSecretsSession>();
    if (_signing ||
        session.memberKeyEntry == null ||
        session.memberSigningKeyId != null) {
      return;
    }
    _signing = true;
    try {
      await session.ensureMemberSigningKey();
    } on Object catch (e) {
      if (mounted) {
        _say(
          tomSecretsRef(
            'sharing.problems.signingFailedMessage',
            params: {'error': tomSecretsText(_describe(e), _texts)},
          ),
        );
      }
    } finally {
      _signing = false;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _createIfMissing() async {
    final session = context.read<TomSecretsSession>();
    if (!mounted ||
        _creating ||
        session.memberKeyEntry != null ||
        session.sharingReadOnlyReason != null) {
      return;
    }
    setState(() {
      _creating = true;
      _clear();
    });
    try {
      await session.createMemberKey(name: _name.text);
    } on Object catch (e) {
      if (mounted) {
        _say(
          tomSecretsRef(
            'sharing.problems.createFailedMessage',
            params: {'error': tomSecretsText(_describe(e), _texts)},
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _saveName() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await context.read<TomSecretsSession>().setMemberName(_name.text);
      tomShowNotice(
        messenger,
        kind: 'member-name',
        message: _texts.text('sharing.memberKey.nameSavedMessage.text'),
      );
    } on Object catch (e) {
      if (mounted) _fail(e);
    }
  }

  Future<void> _copy(String card) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: card));
    tomShowNotice(
      messenger,
      kind: 'copied',
      message: _texts.text('sharing.memberKey.copiedMessage.text'),
    );
  }

  Future<void> _saveFile(String card) async {
    final files = context.read<TomSecretsHost>().files;
    if (files == null) return;
    final name = context.read<TomSecretsSession>().memberName;
    await files.save(
      tomSecretsMemberKeyFileName(name),
      Uint8List.fromList(utf8.encode(card)),
    );
  }

  Future<void> _check(TomSecretsMember member) async {
    final same = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'sharing.compare.compareDialog',
          params: {'name': member.name},
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(tomId: 'sharing.compare.explanationText'),
                SizedBox(height: TomSecretsSpacing.m),
                // The fingerprint (data).
                SelectableText(
                  member.shortFingerprint,
                  key: const Key('tsm-check-fingerprint'),
                  style: tomSecretsFingerprintStyle(context),
                ),
              ],
            ),
          ),
          actions: [
            TomTextButton(
              tomId: 'sharing.compare.differentButton',
              onPressed: actions.trigger(
                'sharing.compare.differentButton',
                () => Navigator.pop(context, false),
              ),
            ),
            TomFilledButton(
              tomId: 'sharing.compare.sameButton',
              key: const Key('tsm-check-same'),
              onPressed: actions.trigger(
                'sharing.compare.sameButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (same == null || !mounted) return;
    if (!same) {
      _say(
        tomSecretsRef(
          'sharing.problems.fingerprintsDifferMessage',
          params: {'name': member.name},
        ),
      );
      return;
    }
    await _run(
      () => context.read<TomSecretsSession>().markMemberChecked(member),
    );
  }

  Future<void> _remove(TomSecretsMember member) async {
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'sharing.removeMember.removeDialog',
          params: {'name': member.name},
          content: TomText(tomId: 'sharing.removeMember.explanationText'),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(context, false),
              ),
            ),
            TomFilledButton(
              tomId: 'sharing.removeMember.removeButton',
              key: const Key('tsm-remove-member-go'),
              onPressed: actions.trigger(
                'sharing.removeMember.removeButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await _run(() => context.read<TomSecretsSession>().removeMember(member));
  }

  Future<void> _add() async {
    final added = await TomDialogs.showDialog<int>(
      context: context,
      builder: (_) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(
            value: context.read<TomSecretsSession>(),
          ),
          Provider.value(value: context.read<TomSecretsHost>()),
        ],
        child: _AddMemberDialog(),
      ),
    );
    if (added != null && added > 0 && mounted) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'member-added',
        message: _texts.count('sharing.members.addedMessage', added),
      );
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(_clear);
    try {
      await f();
    } on Object catch (e) {
      if (mounted) _fail(e);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final shown = _failure ?? _message;
    final message = shown == null ? null : tomSecretsText(shown);
    return ListView(
      key: const Key('tsm-sharing'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 820,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (message != null)
                  Padding(
                    padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
                    child: TomSecretsErrorText(
                      message,
                      textKey: const Key('tsm-sharing-error'),
                    ),
                  ),
                _keySection(context, session),
                TomSecretsSharesSection(),
                _membersSection(context, session),
                TomSecretsSharedVaultsSection(),
                TomSecretsRelaysSection(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _keySection(BuildContext context, TomSecretsSession session) {
    final theme = Theme.of(context);
    final key = session.memberKeyRecipient;
    final readOnly = session.sharingReadOnlyReason;
    final files = context.read<TomSecretsHost>().files;
    final title = TomCtr.text(
      TomCtr.resolvePath(
        'sharing.memberKey.memberKeySection',
        TomScope.current,
      ),
      'title',
    );
    if (key == null) {
      return TomSecretsSection(
        title: title,
        icon: Icons.badge_rounded,
        children: [
          if (_creating)
            Row(
              key: Key('tsm-member-key-creating'),
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: TomSecretsSpacing.s),
                TomText(tomId: 'sharing.memberKey.makingText'),
              ],
            )
          else if (readOnly != null)
            TomText(
              tomId: 'sharing.memberKey.readOnlyText',
              // Why the primary vault is read-only, as the session words it.
              params: {'reason': tomSecretsText(readOnly)},
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: TomFilledButton(
                tomId: 'sharing.memberKey.makeButton',
                key: const Key('tsm-member-key-create'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _actions.trigger(
                  'sharing.memberKey.makeButton',
                  _createIfMissing,
                ),
              ),
            ),
        ],
      );
    }
    final created = session.memberKeyCreated;
    final card = session.memberCard;
    final fingerprint = session.memberCardFingerprint;
    if (card == null || fingerprint == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureSigningKey());
      return TomSecretsSection(
        title: title,
        icon: Icons.badge_rounded,
        children: [
          Row(
            key: Key('tsm-member-key-signing'),
            children: [
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TomText(tomId: 'sharing.memberKey.readingText'),
            ],
          ),
        ],
      );
    }
    final saveName = _actions.trigger(
      'sharing.memberKey.saveNameIconButton',
      _saveName,
    );
    return TomSecretsSection(
      title: title,
      icon: Icons.badge_rounded,
      children: [
        TomText(
          tomId: 'sharing.memberKey.explanationText',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomSecretsQrCode(
              key: const Key('tsm-member-key-qr'),
              data: card,
              size: 300,
            ),
            SizedBox(width: TomSecretsSpacing.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TomText(
                    tomId: 'sharing.memberKey.fingerprintText',
                    style: theme.textTheme.labelMedium,
                  ),
                  // The fingerprint (data).
                  SelectableText(
                    fingerprint,
                    key: const Key('tsm-member-key-fingerprint'),
                    style: tomSecretsFingerprintStyle(context),
                  ),
                  if (created != null)
                    TomText(
                      tomId: 'sharing.memberKey.madeText',
                      params: {'date': _day(created)},
                      style: theme.textTheme.bodySmall,
                    ),
                  SizedBox(height: TomSecretsSpacing.m),
                  TomTextField(
                    tomId: 'sharing.memberKey.nameField',
                    key: const Key('tsm-member-name'),
                    controller: _name,
                    readOnly: readOnly != null,
                    decoration: InputDecoration(
                      suffixIcon: readOnly != null
                          ? null
                          : TomIconButton(
                              tomId: 'sharing.memberKey.saveNameIconButton',
                              key: const Key('tsm-member-name-save'),
                              icon: const Icon(Icons.check_rounded),
                              onPressed: saveName,
                            ),
                    ),
                    onSubmitted: readOnly != null ? null : (_) => saveName(),
                  ),
                  SizedBox(height: TomSecretsSpacing.m),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TomFilledButton(
                        tomId: 'sharing.memberKey.copyButton',
                        tonal: true,
                        key: const Key('tsm-member-key-copy'),
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: _actions.trigger(
                          'sharing.memberKey.copyButton',
                          () => _copy(card),
                        ),
                      ),
                      if (files != null)
                        TomFilledButton(
                          tomId: 'sharing.memberKey.saveFileButton',
                          tonal: true,
                          key: const Key('tsm-member-key-save'),
                          icon: const Icon(Icons.save_alt_rounded),
                          onPressed: _actions.trigger(
                            'sharing.memberKey.saveFileButton',
                            () => _saveFile(card),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.m),
        Container(
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          decoration: BoxDecoration(
            border: Border.all(color: theme.dividerColor),
            borderRadius: BorderRadius.circular(6),
          ),
          constraints: const BoxConstraints(maxHeight: 120),
          child: SingleChildScrollView(
            // The public member key (data).
            child: SelectableText(
              card,
              key: const Key('tsm-member-key-text'),
              style: tomSecretsMonospace(fontSize: 11),
            ),
          ),
        ),
        SizedBox(height: TomSecretsSpacing.m),
        _rotation(context, session),
      ],
    );
  }

  /// The member key's rotation: start it, or its migration period and its
  /// finish (part-key-rotation).
  Widget _rotation(BuildContext context, TomSecretsSession session) {
    final theme = Theme.of(context);
    final record = session.memberKeyRotation;
    final readOnly = session.sharingReadOnlyReason;
    if (record == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TomOutlinedButton(
          tomId: 'sharing.rotation.rotateButton',
          key: const Key('tsm-member-key-rotate'),
          icon: const Icon(Icons.autorenew_rounded),
          onPressed: readOnly == null
              ? _actions.trigger('sharing.rotation.rotateButton', _rotate)
              : null,
        ),
      );
    }
    final due = record.isDueAt(DateTime.now());
    return Column(
      key: const Key('tsm-member-key-rotation'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TomText(
          tomId: 'sharing.rotation.rotatingText',
          params: {
            'started': _day(record.started),
            'due': due,
            'endsAt': _day(record.endsAt),
            // The vaults still to write (data).
            'pending': record.pending,
          },
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: 8,
          children: [
            TomFilledButton(
              tomId: 'sharing.rotation.finishButton',
              tonal: true,
              key: const Key('tsm-member-key-finish'),
              onPressed: readOnly == null && due
                  ? _actions.trigger(
                      'sharing.rotation.finishButton',
                      () => _finish(false),
                    )
                  : null,
            ),
            TomTextButton(
              tomId: 'sharing.rotation.finishNowButton',
              key: const Key('tsm-member-key-finish-now'),
              onPressed: readOnly == null && !due
                  ? _actions.trigger(
                      'sharing.rotation.finishNowButton',
                      () => _finish(true),
                    )
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _rotate() async {
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'sharing.rotate.rotateDialog',
          content: SizedBox(
            width: 460,
            child: TomText(tomId: 'sharing.rotate.explanationText'),
          ),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(context, false),
              ),
            ),
            TomFilledButton(
              tomId: 'sharing.rotate.rotateButton',
              key: const Key('tsm-member-key-rotate-go'),
              onPressed: actions.trigger(
                'sharing.rotate.rotateButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await _run(
      () => context.read<TomSecretsSession>().startMemberKeyRotation(),
    );
  }

  Future<void> _finish(bool early) async {
    final session = context.read<TomSecretsSession>();
    if (early) {
      final go = await TomDialogs.showDialog<bool>(
        context: context,
        builder: (context) {
          final actions = TomSecretsActions();
          return TomAlertDialog(
            tomId: 'sharing.finishNow.finishNowDialog',
            content: TomText(tomId: 'sharing.finishNow.explanationText'),
            actions: [
              TomTextButton(
                tomId: 'common.cancelButton',
                onPressed: actions.trigger(
                  'common.cancelButton',
                  () => Navigator.pop(context, false),
                ),
              ),
              TomFilledButton(
                tomId: 'sharing.finishNow.finishNowButton',
                key: const Key('tsm-member-key-finish-now-go'),
                onPressed: actions.trigger(
                  'sharing.finishNow.finishNowButton',
                  () => Navigator.pop(context, true),
                ),
              ),
            ],
          );
        },
      );
      if (go != true || !mounted) return;
    }
    await _run(() async {
      final left = await session.finishMemberKeyRotation(early: early);
      if (left.isNotEmpty && mounted) {
        _say(
          tomSecretsRef(
            'sharing.problems.notFinishedMessage',
            // The vaults not written (data).
            params: {'stores': left},
          ),
        );
      }
    });
  }

  Widget _membersSection(BuildContext context, TomSecretsSession session) {
    final theme = Theme.of(context);
    final members = session.members;
    final readOnly = session.sharingReadOnlyReason;
    return TomSecretsSection(
      title: TomCtr.text(
        TomCtr.resolvePath('sharing.members.membersSection', TomScope.current),
        'title',
      ),
      icon: Icons.group_rounded,
      trailing: TomFilledButton(
        tomId: 'sharing.members.addButton',
        key: const Key('tsm-member-add'),
        icon: const Icon(Icons.person_add_alt_rounded),
        onPressed: readOnly == null
            ? _actions.trigger('sharing.members.addButton', _add)
            : null,
      ),
      children: [
        if (members.isEmpty)
          TomText(
            tomId: 'sharing.members.noneText',
            style: theme.textTheme.bodySmall,
          ),
        for (final m in members)
          ListTile(
            key: Key('tsm-member-${m.recipient.fingerprint}'),
            contentPadding: EdgeInsets.zero,
            leading: TomSecretsAvatar(
              colour: tomSecretsTypeColour(TomSecretsEntryType.member),
              icon: tomSecretsTypeIcon(TomSecretsEntryType.member),
            ),
            // The member's name (data).
            title: Text(m.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(
                  tomId: 'sharing.members.stateText',
                  params: {
                    'fingerprint': m.shortFingerprint,
                    'checked': m.checked == null ? null : _day(m.checked!),
                  },
                ),
                if (m.signingKey == null)
                  TomText(
                    tomId: 'sharing.members.unsignedText',
                    key: Key('tsm-member-unsigned-${m.recipient.fingerprint}'),
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
                if (!m.canJoinSharedVaults)
                  TomText(
                    tomId: 'sharing.members.classicalText',
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
              ],
            ),
            trailing: Wrap(
              spacing: TomSecretsSpacing.s,
              children: [
                if (m.checked == null && readOnly == null)
                  TomTextButton(
                    tomId: 'sharing.members.compareButton',
                    key: Key('tsm-member-check-${m.recipient.fingerprint}'),
                    onPressed: _actions.trigger(
                      'sharing.members.compareButton',
                      () => _check(m),
                    ),
                  ),
                if (readOnly == null)
                  TomIconButton(
                    tomId: 'sharing.members.removeIconButton',
                    key: Key('tsm-member-remove-${m.recipient.fingerprint}'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: _actions.trigger(
                      'sharing.members.removeIconButton',
                      () => _remove(m),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The text style of a fingerprint people compare.
TextStyle tomSecretsFingerprintStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleMedium!.copyWith(
      fontFamily: tomSecretsMonospace().fontFamily,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.2,
    );

/// Adds the public keys of a pasted text, a file or a QR code; answers how
/// many were added.
class _AddMemberDialog extends TomStatefulWidget {
  _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberState();
}

class _AddMemberState extends TomState<_AddMemberDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final TextEditingController _name = TextEditingController();
  final TextEditingController _text = TextEditingController();
  List<TomSecretsReceivedMemberCard> _keys = const [];

  /// What went wrong: a text of the dialog, or the message of the key
  /// reader or of the failure ([_failure], data).
  TomSecretsTextRef? _problem;
  TomSecretsTextRef? _failure;
  bool _checked = false;
  bool _adding = false;

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  void _read() {
    final text = _text.text;
    if (text.trim().isEmpty) {
      setState(() {
        _keys = const [];
        _problem = null;
        _failure = null;
      });
      return;
    }
    try {
      final keys = tomSecretsReadMemberCards(text);
      setState(() {
        _keys = keys;
        _problem = null;
        _failure = null;
        if (keys.length == 1 && _name.text.trim().isEmpty) {
          _name.text = keys.single.name ?? '';
        }
      });
    } on TomSecretsMemberKeyException catch (e) {
      setState(() {
        _keys = const [];
        _problem = null;
        _failure = tomSecretsLiteral(e.message);
      });
    }
  }

  Future<void> _open(TomSecretsFiles files) async {
    final picked = await files.pick();
    if (picked == null) return;
    try {
      _text.text = utf8.decode(picked.bytes);
    } on FormatException {
      setState(() {
        _problem = tomSecretsRef(
          'sharing.addMember.notTextMessage',
          params: {'name': picked.name},
        );
        _failure = null;
      });
      return;
    }
    _read();
  }

  Future<void> _scan(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(
      context,
      title: TomCtr.text(
        TomCtr.resolvePath(
          'sharing.addMember.scanTitleText',
          widget.constructionScope,
        ),
        'label',
      ),
    );
    if (text == null) return;
    _text.text = text;
    _read();
  }

  Future<void> _add() async {
    final session = context.read<TomSecretsSession>();
    setState(() {
      _adding = true;
      _problem = null;
      _failure = null;
    });
    var added = 0;
    try {
      for (final (i, k) in _keys.indexed) {
        final typed = _name.text.trim();
        final name = _keys.length == 1
            ? typed
            // A typed name is numbered as it is (data).
            : (k.name ??
                  (typed.isEmpty
                      ? _texts.text(
                          'sharing.addMember.numberedNameMessage.text',
                          params: {'number': i + 1},
                        )
                      : '$typed ${i + 1}'));
        await session.addMember(
          name,
          k.recipient,
          signingKey: k.signingKey,
          checked: _checked ? DateTime.now() : null,
        );
        added++;
      }
      if (mounted) Navigator.pop(context, added);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _adding = false;
          if (added == 0) {
            _problem = null;
            _failure = _describe(e);
          } else {
            _problem = tomSecretsRef(
              'sharing.addMember.partlyAddedMessage',
              params: {
                'count': added,
                'error': tomSecretsText(_describe(e), _texts),
              },
            );
            _failure = null;
          }
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final host = context.read<TomSecretsHost>();
    final theme = Theme.of(context);
    final single = _keys.length == 1 ? _keys.single.recipient : null;
    final singleSigning = _keys.length == 1 ? _keys.single.signingKey : null;
    final canAdd =
        !_adding &&
        _keys.isNotEmpty &&
        (_keys.length > 1 || _name.text.trim().isNotEmpty);
    final shown = _failure ?? _problem;
    final problem = shown == null ? null : tomSecretsText(shown);
    return TomAlertDialog(
      tomId: 'sharing.addMember.addMemberDialog',
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomTextField(
                tomId: 'sharing.addMember.keyField',
                key: const Key('tsm-add-member-key'),
                controller: _text,
                minLines: 3,
                maxLines: 6,
                style: tomSecretsMonospace(fontSize: 11),
                decoration: const InputDecoration(alignLabelWithHint: true),
                onChanged: (_) => _read(),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: 8,
                children: [
                  if (host.files != null)
                    TomOutlinedButton(
                      tomId: 'sharing.addMember.openFileButton',
                      key: const Key('tsm-add-member-open'),
                      icon: const Icon(Icons.folder_open_rounded),
                      onPressed: _actions.trigger(
                        'sharing.addMember.openFileButton',
                        () => _open(host.files!),
                      ),
                    ),
                  if (host.scanner != null)
                    TomOutlinedButton(
                      tomId: 'sharing.addMember.scanButton',
                      key: const Key('tsm-add-member-scan'),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      onPressed: _actions.trigger(
                        'sharing.addMember.scanButton',
                        () => _scan(host.scanner!),
                      ),
                    ),
                ],
              ),
              SizedBox(height: TomSecretsSpacing.s),
              if (_keys.length > 1)
                Text(
                  TomTexts().count(
                    'sharing.addMember.severalMessage',
                    _keys.length,
                  ),
                  key: const Key('tsm-add-member-several'),
                ),
              TomTextField(
                tomId: _keys.length > 1
                    ? tomSecretsId('sharing.addMember.defaultNameField')
                    : tomSecretsId('sharing.addMember.nameField'),
                key: const Key('tsm-add-member-name'),
                controller: _name,
                decoration: const InputDecoration(),
                onChanged: (_) => setState(() {}),
              ),
              if (single != null) ...[
                SizedBox(height: TomSecretsSpacing.m),
                TomText(
                  tomId: 'sharing.addMember.fingerprintText',
                  style: theme.textTheme.labelMedium,
                ),
                // The fingerprint (data).
                SelectableText(
                  singleSigning == null
                      ? single.shortFingerprint
                      : tomSecretsShortFingerprint(
                          tomSecretsMemberCardFingerprint(
                            single,
                            singleSigning,
                          ),
                        ),
                  key: const Key('tsm-add-member-fingerprint'),
                  style: tomSecretsFingerprintStyle(context),
                ),
                if (singleSigning == null)
                  TomText(
                    tomId: 'sharing.addMember.unsignedText',
                    key: const Key('tsm-add-member-unsigned'),
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
                if (!single.isHybrid)
                  TomText(
                    tomId: 'sharing.addMember.classicalText',
                    key: const Key('tsm-add-member-classical'),
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
              ],
              if (_keys.isNotEmpty)
                TomCheckboxListTile(
                  tomId: 'sharing.addMember.comparedCheckbox',
                  key: const Key('tsm-add-member-checked'),
                  contentPadding: EdgeInsets.zero,
                  value: _checked,
                  onChanged: (v) => setState(() => _checked = v ?? false),
                ),
              if (problem != null)
                TomSecretsErrorText(
                  problem,
                  textKey: const Key('tsm-add-member-problem'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _adding
              ? null
              : _actions.trigger(
                  'common.cancelButton',
                  () => Navigator.pop(context, 0),
                ),
        ),
        TomFilledButton(
          tomId: 'sharing.addMember.addButton',
          key: const Key('tsm-add-member-go'),
          onPressed: canAdd
              ? _actions.trigger('sharing.addMember.addButton', _add)
              : null,
        ),
      ],
    );
  }
}
