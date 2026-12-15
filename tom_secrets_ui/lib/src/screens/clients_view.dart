// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Clients screen (part-app, Screens › Clients): the waiting approvals;
/// the alerts on unusual use computed from the hosts' shipped audit
/// (Alerts, `alerts_view.dart`, protocol.md 7.8); the requests waiting on the paired servers, published beside the primary
/// vault and answered here (the approval watch, protocol.md 7.5);
/// the grants of every host with their maintenance (Grants, `grants_view.dart`:
/// filters, search, group-by, several revoked or changed at once) and the
/// reminder of grants unused for six months; pre-approving a client for any host; the approval
/// code a waiting request on a headless machine shows, answered with a
/// one-time token (and, for a lasting decision, its grant); and the audit
/// log with filters by time, host, client, reference and outcome.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsGrantFilter;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsSshGrantSecret;

import '../ports/desktop_ports.dart' show TomSecretsHost;
import '../state/approval_watch.dart';
import '../state/clients.dart';
import '../state/service_connection.dart';
import '../state/usage_alerts.dart';
import 'alerts_view.dart';
import '../widgets/style.dart';
import 'approval_prompt.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'grants_view.dart';
import 'vault_browser.dart' show tomSecretsAge;
import '../widgets/selectable.dart';

/// The Clients screen.
class TomSecretsClientsView extends StatefulWidget {
  /// The screen.
  const TomSecretsClientsView({super.key});

  @override
  State<TomSecretsClientsView> createState() => _ClientsViewState();
}

class _ClientsViewState extends State<TomSecretsClientsView> {
  /// The filter the Grants tab opens with (the reminder's review).
  TomSecretsGrantFilter _grantsFilter = const TomSecretsGrantFilter();
  int _grantsOpened = 0;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final watch = context.watch<TomSecretsApprovalWatch?>();
    final alerts = context.watch<TomSecretsUsageAlerts?>();
    final grantsTab = 1 + (watch == null ? 0 : 1) + (alerts == null ? 0 : 1);
    return DefaultTabController(
      length: grantsTab + 4,
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomSecretsStaleGrantsReminder(
              onReview: (filter) {
                setState(() {
                  _grantsFilter = filter;
                  _grantsOpened++;
                });
                DefaultTabController.of(context).animateTo(grantsTab);
              },
            ),
            Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: TabBar(
                key: const Key('tsm-clients-tabs'),
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(
                    child: Badge.count(
                      count: c.pendingApprovals,
                      isLabelVisible: c.pendingApprovals > 0,
                      child: Padding(
                        padding: EdgeInsets.only(right: TomSecretsSpacing.s),
                        child: Text('Approvals'),
                      ),
                    ),
                  ),
                  if (alerts != null)
                    Tab(
                      key: const Key('tsm-alerts-tab'),
                      child: Badge.count(
                        count: alerts.open.length,
                        isLabelVisible: alerts.open.isNotEmpty,
                        child: Padding(
                          padding: EdgeInsets.only(right: TomSecretsSpacing.s),
                          child: Text('Alerts'),
                        ),
                      ),
                    ),
                  if (watch != null)
                    Tab(
                      key: const Key('tsm-watch-tab'),
                      child: Badge.count(
                        count: watch.unseen,
                        isLabelVisible: watch.unseen > 0,
                        child: Padding(
                          padding: EdgeInsets.only(right: TomSecretsSpacing.s),
                          child: Text('Waiting on a server'),
                        ),
                      ),
                    ),
                  const Tab(text: 'Grants'),
                  const Tab(text: 'Pre-approve'),
                  const Tab(text: 'Approval code'),
                  const Tab(text: 'Audit log'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  const _ApprovalsTab(),
                  if (alerts != null) TomSecretsAlertsView(alerts),
                  if (watch != null) _WatchTab(watch),
                  TomSecretsGrantsView(
                    key: ValueKey('grants-$_grantsOpened'),
                    initialFilter: _grantsFilter,
                  ),
                  const _PreApproveTab(),
                  const _ApprovalCodeTab(),
                  const _AuditTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ApprovalsTab extends StatelessWidget {
  const _ApprovalsTab();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final prompts = c.prompts;
    if (prompts.isEmpty) {
      return const Center(child: Text('No request waits for an approval.'));
    }
    return ListView(
      key: const Key('tsm-approvals-list'),
      padding: EdgeInsets.all(TomSecretsSpacing.s),
      children: [
        for (final p in prompts)
          Card(
            child: ListTile(
              key: Key('tsm-approval-${p.approvalId}'),
              dense: true,
              leading: TomSecretsChip(
                p.host,
                colour: tomSecretsVaultColour(p.host),
                icon: Icons.computer_rounded,
              ),
              title: Text(
                p.who,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              subtitle: Text(p.refs.join(', ')),
              trailing: FilledButton.tonal(
                key: Key('tsm-approval-open-${p.approvalId}'),
                onPressed: () => unawaited(
                  tomSecretsShowApprovalPrompt(context, p.approvalId),
                ),
                child: const Text('Answer…'),
              ),
            ),
          ),
      ],
    );
  }
}

/// The approval watch: the requests the paired servers published while
/// they wait with an approval code, polled while the switch is on.
class _WatchTab extends StatefulWidget {
  const _WatchTab(this.watch);

  final TomSecretsApprovalWatch watch;

  @override
  State<_WatchTab> createState() => _WatchTabState();
}

class _WatchTabState extends State<_WatchTab> {
  @override
  Widget build(BuildContext context) {
    final watch = widget.watch;
    // Shown: what appeared is seen.
    if (watch.unseen > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => watch.markSeen());
    }
    final requests = watch.requests;
    return ListView(
      key: const Key('tsm-watch-list'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        TomSecretsSection(
          title: 'Requests waiting on your servers',
          copyable: true,
          icon: Icons.dns_rounded,
          children: [
            const Text(
              'A server that cannot reach this desktop publishes the '
              'requests that wait on it beside the primary vault, signed '
              'with its own key and readable only by its approvers. Your '
              'answer reaches the server at its next fetch, within 20 '
              'seconds; nothing is typed there.',
            ),
            SwitchListTile(
              key: const Key('tsm-watch-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Watch my servers (every 15 seconds)'),
              value: watch.watching,
              onChanged: (on) => unawaited(watch.setWatching(on)),
            ),
            for (final MapEntry(key: host, value: error)
                in watch.errors.entries)
              Text(
                '$host: its list could not be read ($error).',
                key: Key('tsm-watch-error-$host'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        if (watch.watching && requests.isEmpty)
          Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.l),
            child: Center(child: Text('No request waits on a server.')),
          ),
        for (final MapEntry(key: host, value: list) in requests.entries)
          for (final MapEntry(key: program, value: items) in {
            for (final r in list)
              r.program: [
                for (final o in list)
                  if (o.program == r.program) o,
              ],
          }.entries)
            Card(
              child: Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        TomSecretsChip(
                          host,
                          colour: tomSecretsVaultColour(host),
                          icon: Icons.computer_rounded,
                        ),
                        SizedBox(width: TomSecretsSpacing.s),
                        Expanded(
                          child: Text(
                            program,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                    if (items.first.hash != null)
                      Padding(
                        padding: EdgeInsets.only(
                          top: TomSecretsSpacing.xs,
                          left: TomSecretsSpacing.xs,
                        ),
                        child: Text('SHA-256 ${items.first.hash}…'),
                      ),
                    if (items.first.parent != null)
                      Padding(
                        padding: EdgeInsets.only(
                          top: TomSecretsSpacing.xs,
                          left: TomSecretsSpacing.xs,
                        ),
                        child: Text('Started by ${items.first.parent}'),
                      ),
                    for (final r in items)
                      ListTile(
                        key: Key('tsm-watch-${r.host}-${r.approvalId}'),
                        dense: true,
                        title: Text(r.refs.join(', ')),
                        subtitle: Text(
                          'Code ${r.code}'
                          '${r.expires == null ? '' : ', waits until ${_clock(r.expires!)}'}',
                        ),
                        trailing: FilledButton.tonal(
                          key: Key('tsm-watch-answer-${r.approvalId}'),
                          onPressed: () =>
                              unawaited(_answer(context, watch, r)),
                          child: const Text('Answer…'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  Future<void> _answer(
    BuildContext context,
    TomSecretsApprovalWatch watch,
    TomSecretsWatchedRequest r,
  ) async {
    final chosen = await showDialog<_WatchAnswer>(
      context: context,
      builder: (_) => _WatchAnswerDialog(r),
    );
    if (chosen == null) return;
    try {
      await watch.answer(
        r,
        decision: chosen.decision,
        secret: chosen.secret,
        folder: chosen.folder,
        pinned: chosen.pinned,
        unitPinned: chosen.unitPinned,
      );
    } on TomSecretsAdminException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tomSecretsDescribeAdminError(e))),
        );
      }
    }
  }
}

typedef _WatchAnswer = ({
  String decision,
  String secret,
  String? folder,
  bool pinned,
  bool unitPinned,
});

/// The answer to a published request: once by default; a lasting answer
/// covers this reference and is pinned unless chosen otherwise.
class _WatchAnswerDialog extends StatefulWidget {
  const _WatchAnswerDialog(this.request);

  final TomSecretsWatchedRequest request;

  @override
  State<_WatchAnswerDialog> createState() => _WatchAnswerDialogState();
}

class _WatchAnswerDialogState extends State<_WatchAnswerDialog> {
  String _decision = 'once';
  String _secret = 'ref';
  bool _pinned = true;
  // Preselected where a systemd unit started the program (protocol.md 7.3).
  bool _unitPinned = true;
  final _folder = TextEditingController();

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  bool get _lasting => _decision != 'once' && _decision != 'never';

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    return AlertDialog(
      key: const Key('tsm-watch-dialog'),
      title: Text('A request on ${r.host}'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              r.program,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            if (r.parent != null) Text('Started by ${r.parent}'),
            if (r.unit != null) Text('In the systemd unit ${r.unit}'),
            SizedBox(height: TomSecretsSpacing.s),
            Text('Asks for ${r.refs.join(', ')}'),
            SizedBox(height: TomSecretsSpacing.m),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.s,
              children: [
                for (final (value, text) in const [
                  ('once', 'Once'),
                  ('always', 'Always'),
                  ('confirm', 'Always, confirm each use'),
                  ('folder', 'Always for a folder'),
                  ('never', 'Never'),
                ])
                  ChoiceChip(
                    key: Key('tsm-watch-decision-$value'),
                    label: Text(text),
                    selected: _decision == value,
                    onSelected: (_) => setState(() => _decision = value),
                  ),
              ],
            ),
            if (_decision == 'folder')
              TextField(
                key: const Key('tsm-watch-folder'),
                controller: _folder,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'The folder the grant covers',
                  isDense: true,
                ),
              ),
            if (_lasting) ...[
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: TomSecretsSpacing.s,
                children: [
                  for (final (value, text) in const [
                    ('ref', 'This secret'),
                    ('store', 'Its whole vault'),
                    ('all', 'Every secret'),
                  ])
                    ChoiceChip(
                      key: Key('tsm-watch-secret-$value'),
                      label: Text(text),
                      selected: _secret == value,
                      onSelected: (_) => setState(() => _secret = value),
                    ),
                ],
              ),
              SwitchListTile(
                key: const Key('tsm-watch-pin'),
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Only while the program file is unchanged (pinned)',
                ),
                value: _pinned,
                onChanged: (v) => setState(() => _pinned = v),
              ),
              if (r.unit != null)
                SwitchListTile(
                  key: const Key('tsm-watch-unit'),
                  contentPadding: EdgeInsets.zero,
                  title: Text('Only when started by ${r.unit}'),
                  value: _unitPinned,
                  onChanged: (v) => setState(() => _unitPinned = v),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-watch-send'),
          onPressed: _decision == 'folder' && _folder.text.trim().isEmpty
              ? null
              : () => Navigator.of(context).pop<_WatchAnswer>((
                  decision: _decision,
                  secret: _lasting ? _secret : 'ref',
                  folder: _decision == 'folder' ? _folder.text.trim() : null,
                  pinned: _pinned,
                  unitPinned: _unitPinned && r.unit != null,
                )),
          child: const Text('Answer'),
        ),
      ],
    );
  }
}

/// The subject kinds a pre-approval or a code's grant may name.
const _subjectKinds = [
  ('exe', 'Executable'),
  ('exe-from', 'Executable started by a parent'),
  ('script', 'Script (interpreter and script)'),
  ('folder', 'Folder'),
  ('interpreter', 'Interpreter'),
];

/// Host, subject, secret and pin fields, shared by the pre-approval and the
/// approval code's grant.
class _GrantFields extends StatelessWidget {
  const _GrantFields({
    required this.kind,
    required this.onKind,
    required this.path,
    required this.interpreter,
    required this.parent,
    required this.secret,
    required this.pin,
    required this.onPin,
    this.secretLabel = 'Secret',
    this.secretHelp =
        'a reference (e.g. telegram.bot_token), store <name>, '
        'or all',
  });

  final String kind;
  final ValueChanged<String> onKind;
  final TextEditingController path;
  final TextEditingController interpreter;
  final TextEditingController parent;
  final String secretLabel;
  final String secretHelp;
  final TextEditingController secret;
  final bool pin;
  final ValueChanged<bool> onPin;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: TomSecretsSpacing.s,
    children: [
      DropdownButtonFormField<String>(
        key: const Key('tsm-grant-kind'),
        isExpanded: true,
        initialValue: kind,
        decoration: const InputDecoration(labelText: 'Who', isDense: true),
        items: [
          for (final (value, text) in _subjectKinds)
            DropdownMenuItem(
              value: value,
              child: Text(text, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => onKind(v ?? kind),
      ),
      if (kind == 'exe-from')
        TextField(
          key: const Key('tsm-grant-parent'),
          controller: parent,
          decoration: const InputDecoration(
            labelText: 'Started by (the parent executable, path)',
            helperText: 'e.g. /usr/bin/git for the ssh git starts',
            isDense: true,
          ),
        ),
      if (kind == 'script')
        TextField(
          key: const Key('tsm-grant-interpreter'),
          controller: interpreter,
          decoration: const InputDecoration(
            labelText: 'Interpreter (path)',
            isDense: true,
          ),
        ),
      TextField(
        key: const Key('tsm-grant-path'),
        controller: path,
        decoration: InputDecoration(
          labelText: switch (kind) {
            'script' => 'Script (path)',
            'folder' => 'Folder (path)',
            'interpreter' => 'Interpreter (path)',
            _ => 'Executable (path)',
          },
          isDense: true,
        ),
      ),
      TextField(
        key: const Key('tsm-grant-secret'),
        controller: secret,
        decoration: InputDecoration(
          labelText: secretLabel,
          helperText: secretHelp,
          isDense: true,
        ),
      ),
      CheckboxListTile(
        key: const Key('tsm-grant-pin'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        value: pin,
        onChanged: (v) => onPin(v == true),
        title: const Text('Only while the program file is unchanged (pinned)'),
      ),
    ],
  );

  /// The subject [kind] with [path] (and [interpreter], or the [parent]
  /// executable) as the grant names it, or null when a path is missing.
  static String? subjectOf(
    String kind,
    String path,
    String interpreter, [
    String parent = '',
  ]) {
    final p = path.trim();
    if (p.isEmpty) return null;
    if (kind == 'exe-from') {
      final from = parent.trim();
      return from.isEmpty ? null : 'exe-from $from => $p';
    }
    if (kind == 'script') {
      final i = interpreter.trim();
      return i.isEmpty ? null : 'script $i $p';
    }
    return '$kind $p';
  }
}

class _PreApproveTab extends StatefulWidget {
  const _PreApproveTab();

  @override
  State<_PreApproveTab> createState() => _PreApproveState();
}

class _PreApproveState extends State<_PreApproveTab> {
  final _host = TextEditingController();
  final _path = TextEditingController();
  final _interpreter = TextEditingController();
  final _parent = TextEditingController();
  final _secret = TextEditingController();
  final _sshHosts = TextEditingController();
  String _kind = 'exe';
  String _decision = 'allow';
  bool _pin = true;
  bool _ssh = false;
  bool _forward = false;
  String? _message;

  @override
  void dispose() {
    for (final c in [_host, _path, _interpreter, _parent, _secret, _sshHosts]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The grant's secret: as typed, or for the ssh-agent the agent secret of
  /// the keys typed with the hosts and forwarding (protocol.md 7.6); null
  /// with [_message] set when it cannot be one.
  String? _secretOf() {
    final typed = _secret.text.trim();
    if (!_ssh) return typed;
    final ssh = TomSecretsSshGrantSecret(
      typed,
      hosts: [
        for (final h in _sshHosts.text.split(RegExp(r'[,\s]+')))
          if (h.trim().isNotEmpty) h.trim(),
      ],
      forward: _forward,
    );
    if (!ssh.valid) {
      setState(
        () => _message =
            'Forwarding is only for one key and named hosts (DP-49).',
      );
      return null;
    }
    return ssh.text;
  }

  Future<void> _add() async {
    final subject = _GrantFields.subjectOf(
      _kind,
      _path.text,
      _interpreter.text,
      _parent.text,
    );
    if (_host.text.trim().isEmpty ||
        subject == null ||
        _secret.text.trim().isEmpty) {
      setState(() => _message = 'Host, who and secret are needed.');
      return;
    }
    final secret = _secretOf();
    if (secret == null) return;
    final api = TomSecretsClientsApi(
      context.read<TomSecretsServiceConnection>(),
    );
    try {
      await api.addGrant(
        host: _host.text.trim(),
        subject: subject,
        secret: secret,
        decision: _decision,
        pin: _pin ? 'hash' : 'off',
      );
      if (mounted) {
        setState(() => _message = 'Added for ${_host.text.trim()}.');
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _message = tomSecretsDescribeAdminError(e));
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.all(TomSecretsSpacing.m),
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 560,
        child: TomSecretsSection(
          title: 'Pre-approve a client for a host',
          icon: Icons.playlist_add_check_rounded,
          children: [
            TextField(
              key: const Key('tsm-grant-host'),
              controller: _host,
              decoration: const InputDecoration(
                labelText: 'Host',
                isDense: true,
              ),
            ),
            CheckboxListTile(
              key: const Key('tsm-grant-ssh'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _ssh,
              onChanged: (v) => setState(() => _ssh = v == true),
              title: const Text('For the ssh-agent (SSH keys)'),
            ),
            _GrantFields(
              kind: _kind,
              onKind: (k) => setState(() => _kind = k),
              path: _path,
              interpreter: _interpreter,
              parent: _parent,
              secret: _secret,
              pin: _pin,
              onPin: (v) => setState(() => _pin = v),
              secretLabel: _ssh ? 'Keys' : 'Secret',
              secretHelp: _ssh
                  ? "a key entry's reference (store/~uuid or store/path), "
                        'store <name>, or all'
                  : 'a reference (e.g. telegram.bot_token), store <name>, '
                        'or all',
            ),
            if (_ssh) ...[
              TextField(
                key: const Key('tsm-grant-ssh-hosts'),
                controller: _sshHosts,
                decoration: const InputDecoration(
                  labelText: 'Only for these hosts',
                  helperText:
                      'host key fingerprints (SHA256:…, ssh-keygen -lf), '
                      'comma separated; empty: any host',
                  isDense: true,
                ),
              ),
              CheckboxListTile(
                key: const Key('tsm-grant-ssh-forward'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _forward,
                onChanged: (v) => setState(() => _forward = v == true),
                title: const Text(
                  'Also over a forwarded agent (ssh -A); each signature is '
                  'confirmed',
                ),
              ),
            ],
            SegmentedButton<String>(
              key: const Key('tsm-grant-decision'),
              segments: const [
                ButtonSegment(value: 'allow', label: Text('Allow')),
                ButtonSegment(
                  value: 'confirm',
                  label: Text('Allow, confirm each use'),
                ),
                ButtonSegment(value: 'never', label: Text('Never')),
              ],
              selected: {_decision},
              onSelectionChanged: (s) => setState(() => _decision = s.single),
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Row(
              children: [
                FilledButton(
                  key: const Key('tsm-grant-add'),
                  onPressed: () => unawaited(_add()),
                  child: const Text('Add the grant'),
                ),
                SizedBox(width: TomSecretsSpacing.m),
                if (_message != null)
                  Expanded(
                    child: Text(_message!, key: const Key('tsm-grant-message')),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _ApprovalCodeTab extends StatefulWidget {
  const _ApprovalCodeTab();

  @override
  State<_ApprovalCodeTab> createState() => _ApprovalCodeState();
}

class _ApprovalCodeState extends State<_ApprovalCodeTab> {
  final _host = TextEditingController();
  final _code = TextEditingController();
  final _path = TextEditingController();
  final _interpreter = TextEditingController();
  final _parent = TextEditingController();
  final _secret = TextEditingController();
  String _kind = 'exe';
  String _decision = 'once';
  bool _pin = true;
  String? _token;
  String? _message;

  @override
  void dispose() {
    for (final c in [_host, _code, _path, _interpreter, _parent, _secret]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _lasting => _decision != 'once';

  Future<void> _issue() async {
    final host = _host.text.trim();
    final code = _code.text.trim();
    if (host.isEmpty || code.isEmpty) {
      setState(() => _message = 'The host and its code are needed.');
      return;
    }
    // A lasting decision is applied from the signed grant only (protocol.md
    // 9.6): the code alone does not say who asks, so the user names it as
    // the waiting host shows it (`tsm approvals`).
    final subject = _lasting
        ? _GrantFields.subjectOf(
            _decision == 'folder' ? 'folder' : _kind,
            _path.text,
            _interpreter.text,
            _parent.text,
          )
        : null;
    if (_lasting && (subject == null || _secret.text.trim().isEmpty)) {
      setState(
        () => _message =
            'A lasting answer needs who asks and the secret, as the host '
            'shows them (tsm approvals).',
      );
      return;
    }
    final api = TomSecretsClientsApi(
      context.read<TomSecretsServiceConnection>(),
    );
    try {
      final token = await api.issueToken(
        host: host,
        code: code,
        decision: _decision,
      );
      if (subject != null) {
        await api.addGrant(
          host: host,
          subject: subject,
          secret: _secret.text.trim(),
          decision: _decision == 'never' ? 'never' : 'allow',
          pin: _pin ? 'hash' : 'off',
        );
      }
      if (mounted) {
        setState(() {
          _token = token;
          _message = subject == null
              ? null
              : 'The grant for $host is written; it applies once the host '
                    'reads the vault again.';
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _token = null;
          _message = e.kind == 'not_found'
              ? 'This device is not paired with $host.'
              : tomSecretsDescribeAdminError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.all(TomSecretsSpacing.m),
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 560,
        child: TomSecretsSection(
          title: 'Answer an approval code',
          icon: Icons.pin_rounded,
          children: [
            const Text(
              'A request waiting on a machine without an attached app shows '
              'a ten-character code. Enter it here and type the token into '
              'that machine: tsm approve <token>.',
            ),
            TextField(
              key: const Key('tsm-code-host'),
              controller: _host,
              decoration: const InputDecoration(
                labelText: 'Host that shows the code',
                isDense: true,
              ),
            ),
            TextField(
              key: const Key('tsm-code-code'),
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Approval code',
                isDense: true,
              ),
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.s,
              children: [
                for (final (value, text) in const [
                  ('once', 'Once'),
                  ('always', 'Always'),
                  ('folder', 'Always for a folder'),
                  ('never', 'Never'),
                ])
                  ChoiceChip(
                    key: Key('tsm-code-decision-$value'),
                    label: Text(text),
                    selected: _decision == value,
                    onSelected: (_) => setState(() => _decision = value),
                  ),
              ],
            ),
            if (_lasting)
              _GrantFields(
                kind: _decision == 'folder' ? 'folder' : _kind,
                onKind: (k) => setState(() => _kind = k),
                path: _path,
                interpreter: _interpreter,
                parent: _parent,
                secret: _secret,
                pin: _pin,
                onPin: (v) => setState(() => _pin = v),
              ),
            SizedBox(height: TomSecretsSpacing.s),
            FilledButton(
              key: const Key('tsm-code-issue'),
              onPressed: () => unawaited(_issue()),
              child: const Text('Make the token'),
            ),
            if (_token != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.ms),
                child: Row(
                  children: [
                    Flexible(
                      child: SelectableText(
                        _token!,
                        key: const Key('tsm-code-token'),
                        style: TextStyle(
                          fontFamily: tomSecretsMonospace().fontFamily,
                          fontSize: 16,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: _token!)),
                    ),
                  ],
                ),
              ),
            if (_message != null)
              Text(_message!, key: const Key('tsm-code-message')),
          ],
        ),
      ),
    ),
  );
}

class _AuditTab extends StatefulWidget {
  const _AuditTab();

  @override
  State<_AuditTab> createState() => _AuditState();
}

class _AuditState extends State<_AuditTab> {
  static const _periods = [
    ('1 h', Duration(hours: 1)),
    ('24 h', Duration(hours: 24)),
    ('7 days', Duration(days: 7)),
    ('30 days', Duration(days: 30)),
  ];
  Duration _period = const Duration(hours: 24);
  final _client = TextEditingController();
  final _ref = TextEditingController();
  String? _host;
  String? _outcome;
  List<TomSecretsAuditLine>? _records;
  String? _error;

  /// The device whose audit is shown: null for this one, else a host this
  /// device holds the shipped audit of (protocol.md 7.7).
  String? _device;
  List<TomSecretsAuditHost> _devices = const [];
  String? _verified;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _client.dispose();
    _ref.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = TomSecretsClientsApi(
      context.read<TomSecretsServiceConnection>(),
    );
    final now = DateTime.now();
    final ref = _ref.text.trim().isEmpty ? null : _ref.text.trim();
    try {
      List<TomSecretsAuditHost> devices;
      try {
        devices = await api.auditHosts();
      } on TomSecretsAdminException {
        devices = const [];
      }
      final device = _device;
      final records = device == null
          ? await api.audit(from: now.subtract(_period), to: now, ref: ref)
          : await api.hostAudit(
              device,
              from: now.subtract(_period),
              to: now,
              ref: ref,
            );
      if (mounted) {
        setState(() {
          _devices = devices;
          _records = records;
          _error = null;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  /// "Verify the audit of `<host>`": its held chain walked again.
  Future<void> _verify(String host) async {
    final api = TomSecretsClientsApi(
      context.read<TomSecretsServiceConnection>(),
    );
    try {
      final v = await api.verifyAudit(host);
      final from = (v['baseSeq'] as int? ?? 0) + 1;
      final text = v['ok'] == true
          ? 'The audit of $host is whole: records $from to ${v['seq']}, '
                'signed up to ${v['signedSeq']}.'
          : 'The audit of $host was changed or cut: '
                '${v['brokenReason']} at record ${v['brokenSeq']} '
                '(whole from $from to ${v['seq']}).';
      if (mounted) setState(() => _verified = text);
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() => _verified = tomSecretsDescribeAdminError(e));
      }
    }
  }

  /// The records shown, as JSON, saved where the user chooses.
  Future<void> _export(List<TomSecretsAuditLine> shown) async {
    final files = context.read<TomSecretsHost>().files;
    final name =
        'audit-${_device ?? 'this-device'}-'
        '${DateTime.now().toUtc().toIso8601String().substring(0, 10)}.json';
    final bytes = Uint8List.fromList(
      utf8.encode(
        const JsonEncoder.withIndent(
          '  ',
        ).convert([for (final r in shown) r.wire]),
      ),
    );
    final saved = await files?.save(name, bytes) ?? false;
    if (mounted && saved) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Saved ${shown.length} records')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final records = _records;
    final client = _client.text.trim().toLowerCase();
    final device = _device;
    final held = device == null
        ? null
        : _devices.where((d) => d.host == device).firstOrNull;
    final shown = [
      for (final r in records ?? const <TomSecretsAuditLine>[])
        if ((_host == null || r.host == _host) &&
            (_outcome == null || r.outcome == _outcome) &&
            (client.isEmpty || r.client.toLowerCase().contains(client)))
          r,
    ];
    final hosts = {
      for (final r in records ?? const <TomSecretsAuditLine>[]) r.host,
      ?_host,
    }.toList()..sort();
    final outcomes = {
      for (final r in records ?? const <TomSecretsAuditLine>[]) r.outcome,
      ?_outcome,
    }.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.m,
            TomSecretsSpacing.s,
            TomSecretsSpacing.m,
            TomSecretsSpacing.xs,
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: TomSecretsSpacing.s,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<String?>(
                key: const Key('tsm-audit-device'),
                value: _device,
                isDense: true,
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('This device'),
                  ),
                  for (final d in _devices)
                    DropdownMenuItem(
                      value: d.host,
                      child: Text(
                        d.alert == null ? d.host : '${d.host} (alert)',
                      ),
                    ),
                ],
                onChanged: (d) {
                  setState(() {
                    _device = d;
                    _verified = null;
                    _records = null;
                  });
                  unawaited(_load());
                },
              ),
              DropdownButton<Duration>(
                key: const Key('tsm-audit-period'),
                value: _period,
                isDense: true,
                items: [
                  for (final (label, d) in _periods)
                    DropdownMenuItem(value: d, child: Text('Last $label')),
                ],
                onChanged: (d) {
                  setState(() => _period = d ?? _period);
                  unawaited(_load());
                },
              ),
              DropdownButton<String?>(
                key: const Key('tsm-audit-host'),
                value: _host,
                isDense: true,
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Every host'),
                  ),
                  for (final h in hosts)
                    DropdownMenuItem(value: h, child: Text(h)),
                ],
                onChanged: (h) => setState(() => _host = h),
              ),
              DropdownButton<String?>(
                key: const Key('tsm-audit-outcome'),
                value: _outcome,
                isDense: true,
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Every outcome'),
                  ),
                  for (final o in outcomes)
                    DropdownMenuItem(value: o, child: Text(o)),
                ],
                onChanged: (o) => setState(() => _outcome = o),
              ),
              SizedBox(
                width: 200,
                child: TextField(
                  key: const Key('tsm-audit-client'),
                  controller: _client,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Client',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  key: const Key('tsm-audit-ref'),
                  controller: _ref,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Reference',
                  ),
                  onSubmitted: (_) => unawaited(_load()),
                ),
              ),
              IconButton(
                tooltip: 'Read again',
                icon: const Icon(Icons.refresh),
                onPressed: () => unawaited(_load()),
              ),
              // The records shown, as lines (tsm_ux15).
              TomSecretsCopyButton(
                key: const Key('tsm-audit-copy'),
                tooltip: 'Copy the records shown',
                text: [
                  for (final r in shown)
                    '${r.time.toLocal().toIso8601String()} ${r.host} '
                        '${r.client}: ${r.sshText ?? r.refs.join(', ')} · '
                        '${r.outcome}'
                        '${r.grantId == null ? '' : ' · grant ${r.grantId}'}',
                ].join('\n'),
              ),
              TextButton.icon(
                key: const Key('tsm-audit-export'),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Export as JSON'),
                onPressed: shown.isEmpty
                    ? null
                    : () => unawaited(_export(shown)),
              ),
              if (device != null)
                TextButton.icon(
                  key: const Key('tsm-audit-verify'),
                  icon: const Icon(Icons.verified_outlined),
                  label: Text('Verify the audit of $device'),
                  onPressed: () => unawaited(_verify(device)),
                ),
            ],
          ),
        ),
        // The chain this device holds of the host, and its alert.
        if (held != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              TomSecretsSpacing.l,
              0,
              TomSecretsSpacing.l,
              TomSecretsSpacing.sm,
            ),
            child: Text(
              held.alert ??
                  'Shipped records ${held.baseSeq + 1} to ${held.seq}, '
                      'signed up to ${held.signedSeq}'
                      '${held.signedTime == null ? '' : ', last signed ${tomSecretsAge(held.signedTime!)}'}.',
              key: const Key('tsm-audit-state'),
              style: held.alert == null
                  ? theme.textTheme.bodySmall
                  : TextStyle(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
            ),
          ),
        if (_verified case final verified?)
          Padding(
            padding: EdgeInsets.fromLTRB(
              TomSecretsSpacing.l,
              0,
              TomSecretsSpacing.l,
              TomSecretsSpacing.sm,
            ),
            child: Text(verified, key: const Key('tsm-audit-verified')),
          ),
        const Divider(height: 1),
        Expanded(
          child: _error != null
              ? Center(child: TomSecretsErrorText(_error!))
              : records == null
              ? const Center(child: CircularProgressIndicator())
              : shown.isEmpty
              ? const Center(child: Text('No records.'))
              : ListView.builder(
                  key: const Key('tsm-audit-list'),
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final r = shown[i];
                    final denied = r.outcome != 'allowed';
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        denied ? Icons.block : Icons.check_circle_outline,
                        size: 18,
                        color: denied
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary,
                      ),
                      title: Text(r.client),
                      subtitle: Text(
                        '${r.sshText ?? r.refs.join(', ')} · ${r.outcome}'
                        '${r.grantId == null ? '' : ' · grant ${r.grantId}'}',
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          TomSecretsChip(
                            r.host,
                            colour: tomSecretsVaultColour(r.host),
                          ),
                          Text(
                            tomSecretsAge(r.time),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
