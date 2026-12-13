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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/session_state.dart';
import '../widgets/qr_code.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'share_dialogs.dart';
import 'relays_section.dart';
import 'shared_vaults_view.dart';

/// What a date is shown as on this screen.
String _day(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);

/// Why an action failed, for people.
String _describe(Object e) => switch (e) {
  TomSecretsAdminException() => tomSecretsDescribeAdminError(e),
  TomSecretsMemberKeyException(:final message) => message,
  TomSecretsRotationException(:final message) => message,
  StateError(:final message) => message,
  _ => '$e',
};

/// The Sharing screen.
class TomSecretsSharingView extends StatefulWidget {
  /// The screen.
  const TomSecretsSharingView({super.key});

  @override
  State<TomSecretsSharingView> createState() => _SharingState();
}

class _SharingState extends State<TomSecretsSharingView> {
  final TextEditingController _name = TextEditingController();
  bool _creating = false;
  bool _signing = false;
  String? _error;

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
        setState(
          () => _error =
              'The signing key of your member key could not be recorded: '
              '${_describe(e)}',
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
      _error = null;
    });
    try {
      await session.createMemberKey(name: _name.text);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => _error = 'Your member key could not be made: ${_describe(e)}',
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
      tomShowNotice(messenger, kind: 'member-name', message: 'Name saved.');
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    }
  }

  Future<void> _copy(String card) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: card));
    tomShowNotice(
      messenger,
      kind: 'copied',
      message: 'Your public member key is on the clipboard.',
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
    final same = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Compare with ${member.name}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Read this fingerprint to them by phone or in person, or let '
                'them read theirs to you. It must be the same, character for '
                'character, before you trust the key.',
              ),
              const SizedBox(height: TomSecretsSpacing.m),
              SelectableText(
                member.shortFingerprint,
                key: const Key('tsm-check-fingerprint'),
                style: tomSecretsFingerprintStyle(context),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not the same'),
          ),
          FilledButton(
            key: const Key('tsm-check-same'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('The same'),
          ),
        ],
      ),
    );
    if (same == null || !mounted) return;
    if (!same) {
      setState(
        () => _error =
            'The fingerprints of ${member.name} differ: do not use this key. '
            'Ask them to send it again, another way.',
      );
      return;
    }
    await _run(
      () => context.read<TomSecretsSession>().markMemberChecked(member),
    );
  }

  Future<void> _remove(TomSecretsMember member) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${member.name}?'),
        content: const Text(
          'The key goes to the recycle bin of your primary vault. Shared '
          'vaults are not changed by this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-remove-member-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await _run(() => context.read<TomSecretsSession>().removeMember(member));
  }

  Future<void> _add() async {
    final added = await showDialog<int>(
      context: context,
      builder: (_) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(
            value: context.read<TomSecretsSession>(),
          ),
          Provider.value(value: context.read<TomSecretsHost>()),
        ],
        child: const _AddMemberDialog(),
      ),
    );
    if (added != null && added > 0 && mounted) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'member-added',
        message: added == 1 ? 'Member added.' : '$added members added.',
      );
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _error = null);
    try {
      await f();
    } on Object catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    return ListView(
      key: const Key('tsm-sharing'),
      padding: const EdgeInsets.all(12),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 820,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _error!,
                      key: const Key('tsm-sharing-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                _keySection(context, session),
                const TomSecretsSharesSection(),
                _membersSection(context, session),
                const TomSecretsSharedVaultsSection(),
                const TomSecretsRelaysSection(),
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
    if (key == null) {
      return TomSecretsSection(
        title: 'Your member key',
        icon: Icons.badge_rounded,
        children: [
          if (_creating)
            const Row(
              key: Key('tsm-member-key-creating'),
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: TomSecretsSpacing.s),
                Text('Making your member key…'),
              ],
            )
          else if (readOnly != null)
            Text(
              'Your member key is made in your primary vault, which is '
              '$readOnly.',
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const Key('tsm-member-key-create'),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Make my member key'),
                onPressed: _createIfMissing,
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
      return const TomSecretsSection(
        title: 'Your member key',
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
              Text('Reading your member key…'),
            ],
          ),
        ],
      );
    }
    return TomSecretsSection(
      title: 'Your member key',
      icon: Icons.badge_rounded,
      children: [
        Text(
          'Give this public key to the people you share vaults or entries '
          'with: as a file, pasted into a message, or as the QR code. They '
          'compare its fingerprint with you before they trust it. It is a '
          'hybrid key (X25519 + ML-KEM-768), safe against a future quantum '
          'computer, and works with the age command line from v1.3.0 on. '
          'It names the key your shares are signed with, and the '
          'fingerprint covers both. The private key stays in your primary '
          'vault and reaches your other devices by pairing.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: TomSecretsSpacing.m),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomSecretsQrCode(
              key: const Key('tsm-member-key-qr'),
              data: card,
              size: 300,
            ),
            const SizedBox(width: TomSecretsSpacing.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Fingerprint', style: theme.textTheme.labelMedium),
                  SelectableText(
                    fingerprint,
                    key: const Key('tsm-member-key-fingerprint'),
                    style: tomSecretsFingerprintStyle(context),
                  ),
                  if (created != null)
                    Text(
                      'Made ${_day(created)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: TomSecretsSpacing.m),
                  TextField(
                    key: const Key('tsm-member-name'),
                    controller: _name,
                    readOnly: readOnly != null,
                    decoration: InputDecoration(
                      labelText: 'Your name',
                      helperText: 'Written into the key file',
                      suffixIcon: readOnly != null
                          ? null
                          : IconButton(
                              key: const Key('tsm-member-name-save'),
                              tooltip: 'Save the name',
                              icon: const Icon(Icons.check_rounded),
                              onPressed: _saveName,
                            ),
                    ),
                    onSubmitted: readOnly != null ? null : (_) => _saveName(),
                  ),
                  const SizedBox(height: TomSecretsSpacing.m),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        key: const Key('tsm-member-key-copy'),
                        icon: const Icon(Icons.copy_rounded),
                        label: const Text('Copy'),
                        onPressed: () => _copy(card),
                      ),
                      if (files != null)
                        FilledButton.tonalIcon(
                          key: const Key('tsm-member-key-save'),
                          icon: const Icon(Icons.save_alt_rounded),
                          label: const Text('Save as file…'),
                          onPressed: () => _saveFile(card),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: TomSecretsSpacing.m),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            border: Border.all(color: theme.dividerColor),
            borderRadius: BorderRadius.circular(6),
          ),
          constraints: const BoxConstraints(maxHeight: 120),
          child: SingleChildScrollView(
            child: SelectableText(
              card,
              key: const Key('tsm-member-key-text'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        const SizedBox(height: TomSecretsSpacing.m),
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
        child: OutlinedButton.icon(
          key: const Key('tsm-member-key-rotate'),
          icon: const Icon(Icons.autorenew_rounded),
          label: const Text('Rotate my member key…'),
          onPressed: readOnly == null ? _rotate : null,
        ),
      );
    }
    final due = record.isDueAt(DateTime.now());
    return Column(
      key: const Key('tsm-member-key-rotation'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Your member key is rotating since ${_day(record.started)}: the key '
          'above is the new one; give it to your members, who compare its '
          'fingerprint. Your shared vaults open with the old and the new key '
          'until the rotation finishes'
          '${due ? ' — its migration period is over.' : ', at the earliest on ${_day(record.endsAt)}.'}'
          '${record.pending.isEmpty ? '' : ' Still to write: ${record.pending.join(', ')}.'}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonal(
              key: const Key('tsm-member-key-finish'),
              onPressed: readOnly == null && due ? () => _finish(false) : null,
              child: const Text('Finish'),
            ),
            TextButton(
              key: const Key('tsm-member-key-finish-now'),
              onPressed: readOnly == null && !due ? () => _finish(true) : null,
              child: const Text('Finish now'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _rotate() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rotate your member key?'),
        content: const SizedBox(
          width: 460,
          child: Text(
            'A new member key is made beside the old one. Your shared vaults '
            'are written for both, so nothing stops working while your '
            'members take up the new key: give it to them as you gave the '
            'old one, and they compare its fingerprint. After 14 days, or '
            'when you finish, the old key is removed.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-member-key-rotate-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Rotate'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await _run(
      () => context.read<TomSecretsSession>().startMemberKeyRotation(),
    );
  }

  Future<void> _finish(bool early) async {
    final session = context.read<TomSecretsSession>();
    if (early) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Finish the rotation now?'),
          content: const Text(
            'Your old member key is removed at once. A member who has not '
            'taken up your new key yet can no longer reach you through it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('tsm-member-key-finish-now-go'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Finish now'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    await _run(() async {
      final left = await session.finishMemberKeyRotation(early: early);
      if (left.isNotEmpty && mounted) {
        setState(
          () => _error =
              'Not finished: ${left.join(', ')} could not be written now; '
              'the old key stays until they are.',
        );
      }
    });
  }

  Widget _membersSection(BuildContext context, TomSecretsSession session) {
    final theme = Theme.of(context);
    final members = session.members;
    final readOnly = session.sharingReadOnlyReason;
    return TomSecretsSection(
      title: 'Members',
      icon: Icons.group_rounded,
      trailing: FilledButton.icon(
        key: const Key('tsm-member-add'),
        icon: const Icon(Icons.person_add_alt_rounded),
        label: const Text('Add a member…'),
        onPressed: readOnly == null ? _add : null,
      ),
      children: [
        if (members.isEmpty)
          Text(
            'No members yet. Add the public key someone gave you: pasted, '
            'from a file or by its QR code.',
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
            title: Text(m.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    m.shortFingerprint,
                    if (m.checked case final c?)
                      'checked ${_day(c)}'
                    else
                      'fingerprint not checked yet',
                  ].join(' · '),
                ),
                if (m.signingKey == null)
                  Text(
                    'No signing key: their shares cannot be checked. Ask '
                    'them for their member key again and add it.',
                    key: Key('tsm-member-unsigned-${m.recipient.fingerprint}'),
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
                if (!m.canJoinSharedVaults)
                  Text(
                    'A classical key: for exports to them only, not '
                    'protected against a future quantum computer. They make '
                    'a hybrid key (age-keygen -pq) to join shared vaults.',
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
              ],
            ),
            trailing: Wrap(
              spacing: TomSecretsSpacing.s,
              children: [
                if (m.checked == null && readOnly == null)
                  TextButton(
                    key: Key('tsm-member-check-${m.recipient.fingerprint}'),
                    onPressed: () => _check(m),
                    child: const Text('Compare fingerprint'),
                  ),
                if (readOnly == null)
                  IconButton(
                    key: Key('tsm-member-remove-${m.recipient.fingerprint}'),
                    tooltip: 'Remove',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _remove(m),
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
      fontFamily: 'monospace',
      fontWeight: FontWeight.w600,
      letterSpacing: 1.2,
    );

/// Adds the public keys of a pasted text, a file or a QR code; answers how
/// many were added.
class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberState();
}

class _AddMemberState extends State<_AddMemberDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _text = TextEditingController();
  List<TomSecretsReceivedMemberCard> _keys = const [];
  String? _problem;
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
      });
      return;
    }
    try {
      final keys = tomSecretsReadMemberCards(text);
      setState(() {
        _keys = keys;
        _problem = null;
        if (keys.length == 1 && _name.text.trim().isEmpty) {
          _name.text = keys.single.name ?? '';
        }
      });
    } on TomSecretsMemberKeyException catch (e) {
      setState(() {
        _keys = const [];
        _problem = e.message;
      });
    }
  }

  Future<void> _open(TomSecretsFiles files) async {
    final picked = await files.pick();
    if (picked == null) return;
    try {
      _text.text = utf8.decode(picked.bytes);
    } on FormatException {
      setState(() => _problem = '${picked.name} is not a text file');
      return;
    }
    _read();
  }

  Future<void> _scan(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(context, title: 'Scan the member key');
    if (text == null) return;
    _text.text = text;
    _read();
  }

  Future<void> _add() async {
    final session = context.read<TomSecretsSession>();
    setState(() {
      _adding = true;
      _problem = null;
    });
    var added = 0;
    try {
      for (final (i, k) in _keys.indexed) {
        final typed = _name.text.trim();
        final name = _keys.length == 1
            ? typed
            : (k.name ??
                  (typed.isEmpty ? 'Member ${i + 1}' : '$typed ${i + 1}'));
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
          _problem = added == 0
              ? _describe(e)
              : '$added added, then: ${_describe(e)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = context.read<TomSecretsHost>();
    final theme = Theme.of(context);
    final single = _keys.length == 1 ? _keys.single.recipient : null;
    final singleSigning = _keys.length == 1 ? _keys.single.signingKey : null;
    final canAdd =
        !_adding &&
        _keys.isNotEmpty &&
        (_keys.length > 1 || _name.text.trim().isNotEmpty);
    return AlertDialog(
      title: const Text('Add a member'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('tsm-add-member-key'),
                controller: _text,
                minLines: 3,
                maxLines: 6,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                decoration: const InputDecoration(
                  labelText: 'Their public key (age1pq1… or age1…)',
                  alignLabelWithHint: true,
                ),
                onChanged: (_) => _read(),
              ),
              const SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: 8,
                children: [
                  if (host.files != null)
                    OutlinedButton.icon(
                      key: const Key('tsm-add-member-open'),
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Open file…'),
                      onPressed: () => _open(host.files!),
                    ),
                  if (host.scanner != null)
                    OutlinedButton.icon(
                      key: const Key('tsm-add-member-scan'),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('Scan QR code'),
                      onPressed: () => _scan(host.scanner!),
                    ),
                ],
              ),
              const SizedBox(height: TomSecretsSpacing.s),
              if (_keys.length > 1)
                Text(
                  '${_keys.length} keys: each is added under the name its '
                  'file gives it.',
                  key: const Key('tsm-add-member-several'),
                ),
              TextField(
                key: const Key('tsm-add-member-name'),
                controller: _name,
                decoration: InputDecoration(
                  labelText: _keys.length > 1
                      ? 'Name for keys without one'
                      : 'Their name',
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (single != null) ...[
                const SizedBox(height: TomSecretsSpacing.m),
                Text('Fingerprint', style: theme.textTheme.labelMedium),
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
                  Text(
                    'This key names no signing key (a bare key or an older '
                    'key file): their shares will show as not checked. Ask '
                    'for the key file their app saves.',
                    key: const Key('tsm-add-member-unsigned'),
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
                if (!single.isHybrid)
                  Text(
                    'A classical key: it can receive exports only, not '
                    'protected against a future quantum computer, and '
                    'cannot join shared vaults.',
                    key: const Key('tsm-add-member-classical'),
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
              ],
              if (_keys.isNotEmpty)
                CheckboxListTile(
                  key: const Key('tsm-add-member-checked'),
                  contentPadding: EdgeInsets.zero,
                  value: _checked,
                  onChanged: (v) => setState(() => _checked = v ?? false),
                  title: const Text(
                    'I compared the fingerprint with them, by phone or in '
                    'person',
                  ),
                ),
              if (_problem != null)
                Text(
                  _problem!,
                  key: const Key('tsm-add-member-problem'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _adding ? null : () => Navigator.pop(context, 0),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-add-member-go'),
          onPressed: canAdd ? _add : null,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
