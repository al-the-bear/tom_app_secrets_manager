// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The dialogs of the Servers screen's owner (protocol.md 6.18,
/// 6.19): a client's policy (new or changed), a new invitation, and the
/// invitation handed over in two steps, the link first and the code after a
/// step between, never both on one screen: the code goes to the person by
/// another channel.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart';

/// The storage kinds a policy may allow, in the order offered.
const List<String> tomSecretsPolicyStorageKinds = ['local', 'github', 'object'];

/// The chip of storage [kind] (`owner.policy.<kind>Chip`).
String _storageChip(String kind) => switch (kind) {
  'github' => tomSecretsId('owner.policy.githubChip'),
  'object' => tomSecretsId('owner.policy.objectChip'),
  _ => tomSecretsId('owner.policy.localChip'),
};

/// A client's policy: a new client ([client] null: its id and name asked
/// too) or a change of [client]'s ([policy] its policy now). Answers the
/// owner request (`owner.client.create` or `owner.client.update`), or null.
class TomSecretsOwnerPolicyDialog extends TomStatefulWidget {
  /// The dialog.
  TomSecretsOwnerPolicyDialog({super.key, this.client, this.policy, this.id});

  /// The client changed, or null for a new one.
  final String? client;

  /// A new client's id, filled in (the setup assistant's).
  final String? id;

  /// Its policy now (`{maxRealms, storageKinds, quotaBytes?, ...}`).
  final Map<String, Object?>? policy;

  @override
  State<TomSecretsOwnerPolicyDialog> createState() => _PolicyState();
}

class _PolicyState extends TomState<TomSecretsOwnerPolicyDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _id = TextEditingController(text: widget.id ?? '');
  final _name = TextEditingController();
  late final _realms = TextEditingController(
    text: '${widget.policy?['maxRealms'] ?? 1}',
  );
  late final _quota = TextEditingController(
    text: switch (widget.policy?['quotaBytes']) {
      final num bytes => '${bytes ~/ (1024 * 1024)}',
      _ => '',
    },
  );
  late final Set<String> _kinds = {
    for (final k in (widget.policy?['storageKinds'] as List? ?? ['local']))
      '$k',
  };

  bool get _isNew => widget.client == null;

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    _realms.dispose();
    _quota.dispose();
    super.dispose();
  }

  Map<String, Object?> _policy() {
    final quota = int.tryParse(_quota.text.trim());
    // What the policy holds beyond these fields stays as it is; an empty
    // quota is none.
    final policy = <String, Object?>{
      ...?widget.policy,
      'maxRealms': int.tryParse(_realms.text.trim()) ?? 1,
      'storageKinds': [
        for (final k in tomSecretsPolicyStorageKinds)
          if (_kinds.contains(k)) k,
      ],
    }..remove('quotaBytes');
    if (quota != null && quota > 0) policy['quotaBytes'] = quota * 1024 * 1024;
    return policy;
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: _isNew
        ? tomSecretsId('owner.newClient.newClientDialog')
        : tomSecretsId('owner.policy.policyDialog'),
    params: {'client': widget.client ?? ''},
    key: const Key('tsm-owner-policy'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isNew) ...[
            TomTextField(
              tomId: 'owner.newClient.idField',
              key: const Key('tsm-owner-new-id'),
              controller: _id,
              autocorrect: false,
            ),
            TomTextField(
              tomId: 'owner.newClient.nameField',
              key: const Key('tsm-owner-new-name'),
              controller: _name,
            ),
          ],
          TomTextField(
            tomId: 'owner.newClient.realmsField',
            key: const Key('tsm-owner-new-realms'),
            controller: _realms,
            keyboardType: TextInputType.number,
          ),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(tomId: 'owner.policy.storageText'),
          Wrap(
            spacing: TomSecretsSpacing.xs,
            children: [
              for (final kind in tomSecretsPolicyStorageKinds)
                TomFilterChip(
                  tomId: _storageChip(kind),
                  key: Key('tsm-owner-policy-$kind'),
                  selected: _kinds.contains(kind),
                  onSelected: (on) => setState(() {
                    if (on) {
                      _kinds.add(kind);
                    } else if (_kinds.length > 1) {
                      _kinds.remove(kind);
                    }
                  }),
                ),
            ],
          ),
          TomTextField(
            tomId: 'owner.policy.quotaField',
            key: const Key('tsm-owner-policy-quota'),
            controller: _quota,
            keyboardType: TextInputType.number,
          ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: () => Navigator.pop(context),
      ),
      TomFilledButton(
        tomId: _isNew
            ? tomSecretsId('owner.newClient.createButton')
            : tomSecretsId('owner.policy.saveButton'),
        key: const Key('tsm-owner-new-create'),
        onPressed: _actions.trigger(
          _isNew
              ? tomSecretsId('owner.newClient.createButton')
              : tomSecretsId('owner.policy.saveButton'),
          () {
            if (!_isNew) {
              Navigator.pop(context, <String, Object?>{
                'op': 'owner.client.update',
                'client': widget.client,
                'policy': _policy(),
              });
              return;
            }
            final id = _id.text.trim();
            if (id.isEmpty) return;
            Navigator.pop(context, <String, Object?>{
              'op': 'owner.client.create',
              'client': id,
              'name': _name.text.trim().isEmpty ? id : _name.text.trim(),
              'policy': _policy(),
            });
          },
        ),
      ),
    ],
  );
}

/// A new invitation of the first device of one of [clients] (each `{client,
/// name, policy}`). Answers the `owner.invite.create` request, or null.
class TomSecretsNewInvitationDialog extends TomStatefulWidget {
  /// The dialog over [clients], [client] chosen first.
  TomSecretsNewInvitationDialog({
    super.key,
    required this.clients,
    this.client,
  });

  /// The clients an invitation may be for.
  final List<Map<String, Object?>> clients;

  /// The client chosen first.
  final String? client;

  @override
  State<TomSecretsNewInvitationDialog> createState() => _NewInvitationState();
}

class _NewInvitationState extends TomState<TomSecretsNewInvitationDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late String? _client =
      widget.client ?? widget.clients.firstOrNull?['client'] as String?;
  final _days = TextEditingController(text: '7');
  final _note = TextEditingController();

  /// The first realm's storage, or null: the person chooses.
  String? _storage;
  bool _words = false;
  bool _again = false;

  @override
  void dispose() {
    _days.dispose();
    _note.dispose();
    super.dispose();
  }

  List<String> get _allowed => [
    for (final k
        in ((widget.clients
                        .where((c) => c['client'] == _client)
                        .firstOrNull?['policy']
                    as Map?)?['storageKinds']
                as List? ??
            const ['local']))
      if (tomSecretsPolicyStorageKinds.contains('$k')) '$k',
  ];

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'owner.newInvitation.newInvitationDialog',
    key: const Key('tsm-owner-invite'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TomText(tomId: 'owner.newInvitation.explanationText'),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(tomId: 'owner.newInvitation.clientText'),
          Wrap(
            spacing: TomSecretsSpacing.xs,
            children: [
              for (final c in widget.clients)
                // The client's id (data).
                ChoiceChip(
                  key: Key('tsm-owner-invite-client-${c['client']}'),
                  label: Text('${c['client']}'),
                  selected: c['client'] == _client,
                  onSelected: (_) => setState(() {
                    _client = c['client'] as String?;
                    if (!_allowed.contains(_storage)) _storage = null;
                  }),
                ),
            ],
          ),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(tomId: 'owner.newInvitation.storageText'),
          Wrap(
            spacing: TomSecretsSpacing.xs,
            children: [
              TomChoiceChip(
                tomId: 'owner.newInvitation.chooseChip',
                key: const Key('tsm-owner-invite-storage-none'),
                selected: _storage == null,
                onSelected: (_) => setState(() => _storage = null),
              ),
              for (final kind in _allowed)
                TomChoiceChip(
                  tomId: _storageChip(kind),
                  key: Key('tsm-owner-invite-storage-$kind'),
                  selected: _storage == kind,
                  onSelected: (_) => setState(() => _storage = kind),
                ),
            ],
          ),
          TomTextField(
            tomId: 'owner.newInvitation.daysField',
            key: const Key('tsm-owner-invite-days'),
            controller: _days,
            keyboardType: TextInputType.number,
          ),
          TomTextField(
            tomId: 'owner.newInvitation.noteField',
            key: const Key('tsm-owner-invite-note'),
            controller: _note,
          ),
          TomSwitchListTile(
            tomId: 'owner.newInvitation.wordsSwitch',
            key: const Key('tsm-owner-invite-words'),
            contentPadding: EdgeInsets.zero,
            value: _words,
            onChanged: (v) => setState(() => _words = v),
          ),
          TomSwitchListTile(
            tomId: 'owner.newInvitation.againSwitch',
            key: const Key('tsm-owner-invite-again'),
            contentPadding: EdgeInsets.zero,
            value: _again,
            onChanged: (v) => setState(() => _again = v),
          ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: () => Navigator.pop(context),
      ),
      TomFilledButton(
        tomId: 'owner.newInvitation.createButton',
        key: const Key('tsm-owner-invite-create'),
        onPressed: _client == null
            ? null
            : _actions.trigger('owner.newInvitation.createButton', () {
                final note = _note.text.trim();
                Navigator.pop(context, <String, Object?>{
                  'op': 'owner.invite.create',
                  'client': _client,
                  'expiresDays': int.tryParse(_days.text.trim()) ?? 7,
                  'code': _words ? 'words' : 'digits',
                  'firstRealm': ?_storage,
                  if (note.isNotEmpty) 'note': note,
                  if (_again) 'again': true,
                });
              }),
      ),
    ],
  );
}

/// The invitation just created ([invitation]: the server's
/// `owner.invitation`) handed over in two steps: the link, then, after
/// "Next: the code", the code to send by another channel. The two are never
/// on one screen.
class TomSecretsInvitationHandOverDialog extends TomStatefulWidget {
  /// The dialog for [invitation] of [client].
  TomSecretsInvitationHandOverDialog({
    super.key,
    required this.invitation,
    required this.client,
  });

  /// The server's answer: `link`, `code`, `expires`, `words`.
  final Map<String, Object?> invitation;

  /// The client invited.
  final String client;

  @override
  State<TomSecretsInvitationHandOverDialog> createState() => _HandOverState();
}

class _HandOverState extends TomState<TomSecretsInvitationHandOverDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  bool _code = false;

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: text));
    tomShowNotice(
      messenger,
      kind: 'copied',
      message: _texts.text('owner.handOver.copiedMessage.text'),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final i = widget.invitation;
    final expires = DateTime.tryParse('${i['expires']}')?.toLocal();
    final mono = tomSecretsMonospace(fontSize: 13);
    return TomAlertDialog(
      tomId: 'owner.handOver.handOverDialog',
      params: {'client': widget.client, 'code': _code},
      key: const Key('tsm-owner-hand-over'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _code
              ? [
                  TomText(tomId: 'owner.handOver.codeText'),
                  SizedBox(height: TomSecretsSpacing.s),
                  // The code (data): shown here only, never with the link.
                  SelectableText(
                    '${i['code']}',
                    key: const Key('tsm-owner-hand-over-code'),
                    style: mono.copyWith(fontSize: 22),
                  ),
                  SizedBox(height: TomSecretsSpacing.s),
                  TomText(
                    tomId: 'owner.handOver.wordsText',
                    params: {'words': '${i['words'] ?? ''}'},
                  ),
                ]
              : [
                  TomText(tomId: 'owner.handOver.linkText'),
                  SizedBox(height: TomSecretsSpacing.s),
                  // The link (data): never shown with the code.
                  SelectableText(
                    '${i['link']}',
                    key: const Key('tsm-owner-hand-over-link'),
                    style: mono,
                  ),
                  SizedBox(height: TomSecretsSpacing.s),
                  TomText(
                    tomId: 'owner.handOver.expiresText',
                    params: {
                      'expires': expires == null
                          ? ''
                          : expires
                                .toIso8601String()
                                .substring(0, 16)
                                .replaceFirst('T', ' '),
                    },
                  ),
                ],
        ),
      ),
      actions: _code
          ? [
              TomTextButton(
                tomId: 'owner.handOver.copyCodeButton',
                key: const Key('tsm-owner-hand-over-copy-code'),
                onPressed: _actions.trigger(
                  'owner.handOver.copyCodeButton',
                  () => _copy('${i['code']}'),
                ),
              ),
              TomFilledButton(
                tomId: 'owner.handOver.doneButton',
                key: const Key('tsm-owner-hand-over-done'),
                onPressed: _actions.trigger(
                  'owner.handOver.doneButton',
                  () => Navigator.pop(context),
                ),
              ),
            ]
          : [
              TomTextButton(
                tomId: 'owner.handOver.copyLinkButton',
                key: const Key('tsm-owner-hand-over-copy-link'),
                onPressed: _actions.trigger(
                  'owner.handOver.copyLinkButton',
                  () => _copy('${i['link']}'),
                ),
              ),
              TomFilledButton(
                tomId: 'owner.handOver.nextButton',
                key: const Key('tsm-owner-hand-over-next'),
                onPressed: _actions.trigger(
                  'owner.handOver.nextButton',
                  () => setState(() => _code = true),
                ),
              ),
            ],
    );
  }
}
