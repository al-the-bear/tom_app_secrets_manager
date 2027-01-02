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

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsGrantFilter;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsSshGrantSecret;

import '../ports/desktop_ports.dart' show TomSecretsHost;
import '../state/approval_watch.dart';
import '../state/clients.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../state/usage_alerts.dart';
import 'alerts_view.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart';
import 'approval_prompt.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'grants_view.dart';
import 'realms_view.dart' show TomSecretsRealmLabel;
import 'release_keys_view.dart';
import 'vault_browser.dart' show tomSecretsAge;
import '../widgets/selectable.dart';

/// The Clients screen.
class TomSecretsClientsView extends TomStatefulWidget {
  /// The screen.
  TomSecretsClientsView({super.key});

  @override
  State<TomSecretsClientsView> createState() => _ClientsViewState();
}

class _ClientsViewState extends TomState<TomSecretsClientsView> {
  /// The filter the Grants tab opens with (the reminder's review).
  TomSecretsGrantFilter _grantsFilter = const TomSecretsGrantFilter();
  int _grantsOpened = 0;

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final watch = context.watch<TomSecretsApprovalWatch?>();
    final alerts = context.watch<TomSecretsUsageAlerts?>();
    final grantsTab = 1 + (watch == null ? 0 : 1) + (alerts == null ? 0 : 1);
    final scope = ScopeCapture();
    // The caption of a tab whose label sits in a badge (the `text` of the
    // tab's element).
    String tabText(String? path) => TomCtr.text(path, 'text');
    return DefaultTabController(
      length: grantsTab + 5,
      child: Builder(
        builder: scope.wrap1(
          (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // [D] The grants, audit and alerts shown are the realm
              // worked in's (protocol.md 6.15).
              if (c.hasRealms)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    TomSecretsSpacing.m,
                    TomSecretsSpacing.s,
                    TomSecretsSpacing.m,
                    0,
                  ),
                  child: Row(
                    children: [
                      TomSecretsRealmLabel(c.realmName),
                      SizedBox(width: TomSecretsSpacing.s),
                      Expanded(
                        child: TomText(
                          tomId: 'realms.clients.realmText',
                          key: const Key('tsm-clients-realm'),
                          params: {'realm': c.realmName},
                        ),
                      ),
                    ],
                  ),
                ),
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
                    TomTab(
                      tomId: 'clients.tabs.approvalsTab',
                      child: Badge.count(
                        count: c.pendingApprovals,
                        isLabelVisible: c.pendingApprovals > 0,
                        child: Padding(
                          padding: EdgeInsets.only(right: TomSecretsSpacing.s),
                          child: Text(
                            tabText(
                              TomCtr.resolvePath(
                                tomSecretsId('clients.tabs.approvalsTab'),
                                TomScope.current,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (alerts != null)
                      TomTab(
                        tomId: 'clients.tabs.alertsTab',
                        key: const Key('tsm-alerts-tab'),
                        child: Badge.count(
                          count: alerts.open.length,
                          isLabelVisible: alerts.open.isNotEmpty,
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: TomSecretsSpacing.s,
                            ),
                            child: Text(
                              tabText(
                                TomCtr.resolvePath(
                                  tomSecretsId('clients.tabs.alertsTab'),
                                  TomScope.current,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (watch != null)
                      TomTab(
                        tomId: 'clients.tabs.watchTab',
                        key: const Key('tsm-watch-tab'),
                        child: Badge.count(
                          count: watch.unseen,
                          isLabelVisible: watch.unseen > 0,
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: TomSecretsSpacing.s,
                            ),
                            child: Text(
                              tabText(
                                TomCtr.resolvePath(
                                  tomSecretsId('clients.tabs.watchTab'),
                                  TomScope.current,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    TomTab(tomId: 'clients.tabs.grantsTab'),
                    TomTab(tomId: 'clients.tabs.preApproveTab'),
                    TomTab(tomId: 'clients.tabs.codeTab'),
                    TomTab(tomId: 'clients.tabs.auditTab'),
                    TomTab(
                      tomId: 'clients.tabs.releaseKeysTab',
                      key: const Key('tsm-release-keys-tab'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _ApprovalsTab(),
                    if (alerts != null) TomSecretsAlertsView(alerts),
                    if (watch != null) _WatchTab(watch),
                    TomSecretsGrantsView(
                      key: ValueKey('grants-$_grantsOpened'),
                      initialFilter: _grantsFilter,
                    ),
                    _PreApproveTab(),
                    _ApprovalCodeTab(),
                    _AuditTab(),
                    TomSecretsReleaseKeysView(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApprovalsTab extends TomStatelessWidget {
  _ApprovalsTab();

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final prompts = c.prompts;
    if (prompts.isEmpty) {
      return Center(child: TomText(tomId: 'clients.waiting.emptyText'));
    }
    final actions = TomSecretsActions();
    return ListView(
      key: const Key('tsm-approvals-list'),
      padding: EdgeInsets.all(TomSecretsSpacing.s),
      children: [
        for (final p in prompts)
          Card(
            child: ListTile(
              key: Key('tsm-approval-${p.approvalId}'),
              dense: true,
              // [D] The realm that asks (protocol.md 6.15): every realm's
              // waiting prompts are listed here.
              leading: Wrap(
                spacing: TomSecretsSpacing.xs,
                children: [
                  if (c.hasRealms)
                    TomSecretsRealmLabel(p.realm ?? c.defaultRealmName),
                  TomSecretsChip(
                    p.host,
                    colour: tomSecretsVaultColour(p.host),
                    icon: Icons.computer_rounded,
                  ),
                ],
              ),
              title: Text(
                tomSecretsText(p.who),
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              subtitle: Text(p.refs.join(', ')),
              trailing: TomFilledButton(
                tomId: 'clients.waiting.answerButton',
                tonal: true,
                key: Key('tsm-approval-open-${p.approvalId}'),
                onPressed: actions.trigger(
                  'clients.waiting.answerButton',
                  () => tomSecretsShowApprovalPrompt(context, p.approvalId),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The approval watch: the requests the paired servers published while
/// they wait with an approval code, polled while the switch is on.
class _WatchTab extends TomStatefulWidget {
  _WatchTab(this.watch);

  final TomSecretsApprovalWatch watch;

  @override
  State<_WatchTab> createState() => _WatchTabState();
}

class _WatchTabState extends TomState<_WatchTab> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  // The notices' texts, under the scope the tab was constructed in.
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);

  @override
  Widget buildContent(BuildContext context) {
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
          title: TomCtr.text(
            TomCtr.resolvePath(
              'clients.watch.requestsSection',
              TomScope.current,
            ),
            'title',
          ),
          copyable: true,
          icon: Icons.dns_rounded,
          children: [
            TomText(tomId: 'clients.watch.explanationText'),
            TomSwitchListTile(
              tomId: 'clients.watch.watchSwitch',
              key: const Key('tsm-watch-switch'),
              contentPadding: EdgeInsets.zero,
              value: watch.watching,
              onChanged: (on) => unawaited(watch.setWatching(on)),
            ),
            for (final MapEntry(key: host, value: error)
                in watch.errors.entries)
              TomText(
                tomId: 'clients.watch.readErrorText',
                params: {'host': host, 'error': error},
                key: Key('tsm-watch-error-$host'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        if (watch.watching && requests.isEmpty)
          Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.l),
            child: Center(child: TomText(tomId: 'clients.watch.emptyText')),
          ),
        for (final MapEntry(key: host, value: list) in requests.entries)
          // One card per program: its executable and the command it runs.
          for (final items in {
            for (final r in list)
              (r.executable, r.command): [
                for (final o in list)
                  if (o.executable == r.executable && o.command == r.command) o,
              ],
          }.values)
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
                            tomSecretsText(items.first.programText),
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
                        child: TomText(
                          tomId: 'clients.watch.hashText',
                          params: {'hash': items.first.hash},
                        ),
                      ),
                    if (items.first.parent != null)
                      Padding(
                        padding: EdgeInsets.only(
                          top: TomSecretsSpacing.xs,
                          left: TomSecretsSpacing.xs,
                        ),
                        child: TomText(
                          tomId: 'clients.watch.startedByText',
                          params: {'parent': items.first.parent},
                        ),
                      ),
                    for (final r in items)
                      ListTile(
                        key: Key('tsm-watch-${r.host}-${r.approvalId}'),
                        dense: true,
                        title: Text(r.refs.join(', ')),
                        subtitle: TomText(
                          tomId: 'clients.watch.codeText',
                          params: {
                            'code': r.code,
                            'until': r.expires == null
                                ? null
                                : _clock(r.expires!),
                          },
                        ),
                        trailing: TomFilledButton(
                          tomId: 'clients.watch.answerButton',
                          tonal: true,
                          key: Key('tsm-watch-answer-${r.approvalId}'),
                          onPressed: _actions.trigger(
                            'clients.watch.answerButton',
                            () => _answer(context, watch, r),
                          ),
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
    final chosen = await TomDialogs.showDialog<_WatchAnswer>(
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
        forGroup: chosen.forGroup,
      );
    } on TomSecretsAdminException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          TomSnackBar(
            content: Text(
              tomSecretsText(tomSecretsDescribeAdminError(e), _texts),
            ),
          ),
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
  bool forGroup,
});

/// The answer to a published request: once by default; a lasting answer
/// covers this reference and is pinned unless chosen otherwise.
class _WatchAnswerDialog extends TomStatefulWidget {
  _WatchAnswerDialog(this.request);

  final TomSecretsWatchedRequest request;

  @override
  State<_WatchAnswerDialog> createState() => _WatchAnswerDialogState();
}

class _WatchAnswerDialogState extends TomState<_WatchAnswerDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  String _decision = 'once';
  String _secret = 'ref';
  bool _pinned = true;
  // Preselected where a systemd unit started the program (protocol.md 7.3).
  bool _unitPinned = true;
  // Off by default: a grant for one member is the narrower answer.
  bool _forGroup = false;
  final _folder = TextEditingController();

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  bool get _lasting => _decision != 'once' && _decision != 'never';

  @override
  Widget buildContent(BuildContext context) {
    final r = widget.request;
    return TomAlertDialog(
      tomId: 'clients.watchAnswer.requestDialog',
      params: {'host': r.host},
      key: const Key('tsm-watch-dialog'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tomSecretsText(r.programText),
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            if (r.parent != null)
              TomText(
                tomId: 'clients.watch.startedByText',
                params: {'parent': r.parent},
              ),
            if (r.unit != null)
              TomText(
                tomId: 'clients.watchAnswer.unitText',
                params: {'unit': r.unit},
              ),
            SizedBox(height: TomSecretsSpacing.s),
            TomText(
              tomId: 'clients.watchAnswer.asksText',
              params: {'refs': r.refs},
            ),
            SizedBox(height: TomSecretsSpacing.m),
            Wrap(
              spacing: TomSecretsSpacing.s,
              runSpacing: TomSecretsSpacing.s,
              children: [
                for (final (value, id) in [
                  ('once', tomSecretsId('clients.watchAnswer.onceChip')),
                  ('always', tomSecretsId('clients.watchAnswer.alwaysChip')),
                  ('confirm', tomSecretsId('clients.watchAnswer.confirmChip')),
                  ('folder', tomSecretsId('clients.watchAnswer.folderChip')),
                  ('never', tomSecretsId('clients.watchAnswer.neverChip')),
                ])
                  TomChoiceChip(
                    tomId: id,
                    key: Key('tsm-watch-decision-$value'),
                    selected: _decision == value,
                    onSelected: (_) => setState(() => _decision = value),
                  ),
              ],
            ),
            if (_decision == 'folder')
              TomTextField(
                tomId: 'clients.watchAnswer.folderField',
                key: const Key('tsm-watch-folder'),
                controller: _folder,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(isDense: true),
              ),
            if (_lasting) ...[
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: TomSecretsSpacing.s,
                children: [
                  for (final (value, id) in [
                    ('ref', tomSecretsId('clients.watchAnswer.thisSecretChip')),
                    (
                      'store',
                      tomSecretsId('clients.watchAnswer.wholeVaultChip'),
                    ),
                    (
                      'all',
                      tomSecretsId('clients.watchAnswer.everySecretChip'),
                    ),
                  ])
                    TomChoiceChip(
                      tomId: id,
                      key: Key('tsm-watch-secret-$value'),
                      selected: _secret == value,
                      onSelected: (_) => setState(() => _secret = value),
                    ),
                ],
              ),
              TomSwitchListTile(
                tomId: 'clients.watchAnswer.pinSwitch',
                key: const Key('tsm-watch-pin'),
                contentPadding: EdgeInsets.zero,
                value: _pinned,
                onChanged: (v) => setState(() => _pinned = v),
              ),
              if (r.unit != null)
                TomSwitchListTile(
                  tomId: 'clients.watchAnswer.unitSwitch',
                  params: {'unit': r.unit},
                  key: const Key('tsm-watch-unit'),
                  contentPadding: EdgeInsets.zero,
                  value: _unitPinned,
                  onChanged: (v) => setState(() => _unitPinned = v),
                ),
              if (r.group != null)
                TomSwitchListTile(
                  tomId: 'clients.watchAnswer.groupSwitch',
                  params: {'group': r.group},
                  key: const Key('tsm-watch-group'),
                  contentPadding: EdgeInsets.zero,
                  value: _forGroup,
                  // A group's grant is pinned by the program's hash.
                  onChanged: (v) => setState(() {
                    _forGroup = v;
                    if (v) _pinned = true;
                  }),
                ),
            ],
          ],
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
          tomId: 'clients.watchAnswer.answerButton',
          key: const Key('tsm-watch-send'),
          onPressed: _decision == 'folder' && _folder.text.trim().isEmpty
              ? null
              : _actions.trigger(
                  'clients.watchAnswer.answerButton',
                  () => Navigator.of(context).pop<_WatchAnswer>((
                    decision: _decision,
                    secret: _lasting ? _secret : 'ref',
                    folder: _decision == 'folder' ? _folder.text.trim() : null,
                    pinned: _pinned,
                    unitPinned: _unitPinned && r.unit != null,
                    forGroup: _forGroup && r.group != null,
                  )),
                ),
        ),
      ],
    );
  }
}

/// The subject kinds a pre-approval or a code's grant may name, with the
/// option that names each.
final _subjectKinds = [
  ('exe', tomSecretsId('clients.grantFields.exeOption')),
  ('exe-from', tomSecretsId('clients.grantFields.exeFromOption')),
  ('script', tomSecretsId('clients.grantFields.scriptOption')),
  ('folder', tomSecretsId('clients.grantFields.folderOption')),
  ('interpreter', tomSecretsId('clients.grantFields.interpreterOption')),
];

/// Host, subject, secret and pin fields, shared by the pre-approval and the
/// approval code's grant.
class _GrantFields extends TomStatelessWidget {
  _GrantFields({
    required this.kind,
    required this.onKind,
    required this.path,
    required this.interpreter,
    required this.parent,
    required this.secret,
    required this.pin,
    required this.onPin,
    this.sshKeys = false,
  });

  final String kind;
  final ValueChanged<String> onKind;
  final TextEditingController path;
  final TextEditingController interpreter;
  final TextEditingController parent;

  /// The secret names the ssh-agent's keys (the Keys field instead of the
  /// Secret field).
  final bool sshKeys;
  final TextEditingController secret;
  final bool pin;
  final ValueChanged<bool> onPin;

  @override
  Widget buildContent(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: TomSecretsSpacing.s,
    children: [
      TomDropdownButtonFormField<String>(
        tomId: 'clients.grantFields.whoSelect',
        key: const Key('tsm-grant-kind'),
        isExpanded: true,
        value: kind,
        decoration: InputDecoration(
          labelText: TomCtr.text(
            TomCtr.resolvePath(
              'clients.grantFields.whoSelect',
              TomScope.current,
            ),
            'label',
          ),
          isDense: true,
        ),
        items: [
          for (final (value, id) in _subjectKinds)
            TomDropdownMenuItem(
              tomId: id,
              value: value,
              child: TomText(tomId: id, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => onKind(v ?? kind),
      ),
      if (kind == 'exe-from')
        TomTextField(
          tomId: 'clients.grantFields.parentField',
          key: const Key('tsm-grant-parent'),
          controller: parent,
          decoration: const InputDecoration(isDense: true),
        ),
      if (kind == 'script')
        TomTextField(
          tomId: 'clients.grantFields.interpreterField',
          key: const Key('tsm-grant-interpreter'),
          controller: interpreter,
          decoration: const InputDecoration(isDense: true),
        ),
      TomTextField(
        tomId: switch (kind) {
          'script' => tomSecretsId('clients.grantFields.scriptPathField'),
          'folder' => tomSecretsId('clients.grantFields.folderPathField'),
          'interpreter' => tomSecretsId(
            'clients.grantFields.interpreterPathField',
          ),
          _ => tomSecretsId('clients.grantFields.executablePathField'),
        },
        key: const Key('tsm-grant-path'),
        controller: path,
        decoration: const InputDecoration(isDense: true),
      ),
      TomTextField(
        tomId: sshKeys
            ? tomSecretsId('clients.grantFields.keysField')
            : tomSecretsId('clients.grantFields.secretField'),
        key: const Key('tsm-grant-secret'),
        controller: secret,
        decoration: const InputDecoration(isDense: true),
      ),
      TomCheckboxListTile(
        tomId: 'clients.grantFields.pinCheckbox',
        key: const Key('tsm-grant-pin'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        value: pin,
        onChanged: (v) => onPin(v == true),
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

class _PreApproveTab extends TomStatefulWidget {
  _PreApproveTab();

  @override
  State<_PreApproveTab> createState() => _PreApproveState();
}

class _PreApproveState extends TomState<_PreApproveTab> {
  late final _actions = TomSecretsActions(widget.constructionScope);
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

  /// The message under the button: a text of the screen, or the service's
  /// refusal ([_failure]).
  TomSecretsTextRef? _message;
  TomSecretsAdminException? _failure;

  @override
  void dispose() {
    for (final c in [_host, _path, _interpreter, _parent, _secret, _sshHosts]) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(TomSecretsTextRef message) => setState(() {
    _message = message;
    _failure = null;
  });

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
      _say(tomSecretsRef('clients.preApprove.forwardingMessage'));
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
      _say(tomSecretsRef('clients.preApprove.neededMessage'));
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
        _say(
          tomSecretsRef(
            'clients.preApprove.addedMessage',
            params: {'host': _host.text.trim()},
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _message = null;
          _failure = e;
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final failure = _failure;
    final message = failure != null
        ? tomSecretsText(tomSecretsDescribeAdminError(failure))
        : _message == null
        ? null
        : tomSecretsText(_message!);
    return SingleChildScrollView(
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 560,
          child: TomSecretsSection(
            title: TomCtr.text(
              TomCtr.resolvePath(
                'clients.preApprove.preApproveSection',
                TomScope.current,
              ),
              'title',
            ),
            icon: Icons.playlist_add_check_rounded,
            children: [
              TomTextField(
                tomId: 'clients.preApprove.hostField',
                key: const Key('tsm-grant-host'),
                controller: _host,
                decoration: const InputDecoration(isDense: true),
              ),
              TomCheckboxListTile(
                tomId: 'clients.preApprove.sshCheckbox',
                key: const Key('tsm-grant-ssh'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _ssh,
                onChanged: (v) => setState(() => _ssh = v == true),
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
                sshKeys: _ssh,
              ),
              if (_ssh) ...[
                TomTextField(
                  tomId: 'clients.preApprove.sshHostsField',
                  key: const Key('tsm-grant-ssh-hosts'),
                  controller: _sshHosts,
                  decoration: const InputDecoration(isDense: true),
                ),
                TomCheckboxListTile(
                  tomId: 'clients.preApprove.forwardCheckbox',
                  key: const Key('tsm-grant-ssh-forward'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _forward,
                  onChanged: (v) => setState(() => _forward = v == true),
                ),
              ],
              TomSegmentedButton<String>(
                tomId: 'clients.preApprove.decisionSelect',
                key: const Key('tsm-grant-decision'),
                segments: [
                  ButtonSegment(
                    value: 'allow',
                    label: TomText(tomId: 'clients.preApprove.allowOption'),
                  ),
                  ButtonSegment(
                    value: 'confirm',
                    label: TomText(tomId: 'clients.preApprove.confirmOption'),
                  ),
                  ButtonSegment(
                    value: 'never',
                    label: TomText(tomId: 'clients.preApprove.neverOption'),
                  ),
                ],
                selected: {_decision},
                onSelectionChanged: (s) => setState(() => _decision = s.single),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              Row(
                children: [
                  TomFilledButton(
                    tomId: 'clients.preApprove.addButton',
                    key: const Key('tsm-grant-add'),
                    onPressed: _actions.trigger(
                      'clients.preApprove.addButton',
                      _add,
                    ),
                  ),
                  SizedBox(width: TomSecretsSpacing.m),
                  if (message != null)
                    Expanded(
                      child: Text(message, key: const Key('tsm-grant-message')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApprovalCodeTab extends TomStatefulWidget {
  _ApprovalCodeTab();

  @override
  State<_ApprovalCodeTab> createState() => _ApprovalCodeState();
}

class _ApprovalCodeState extends TomState<_ApprovalCodeTab> {
  late final _actions = TomSecretsActions(widget.constructionScope);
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

  /// The message under the token: a text of the screen, or the service's
  /// refusal ([_failure]).
  TomSecretsTextRef? _message;
  TomSecretsAdminException? _failure;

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
      setState(() {
        _message = tomSecretsRef('clients.code.neededMessage');
        _failure = null;
      });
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
      setState(() {
        _message = tomSecretsRef('clients.code.lastingMessage');
        _failure = null;
      });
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
          _failure = null;
          _message = subject == null
              ? null
              : tomSecretsRef(
                  'clients.code.writtenMessage',
                  params: {'host': host},
                );
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _token = null;
          if (e.kind == 'not_found') {
            _message = tomSecretsRef(
              'clients.code.notPairedMessage',
              params: {'host': host},
            );
            _failure = null;
          } else {
            _message = null;
            _failure = e;
          }
        });
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final failure = _failure;
    final message = failure != null
        ? tomSecretsText(tomSecretsDescribeAdminError(failure))
        : _message == null
        ? null
        : tomSecretsText(_message!);
    return SingleChildScrollView(
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 560,
          child: TomSecretsSection(
            title: TomCtr.text(
              TomCtr.resolvePath('clients.code.codeSection', TomScope.current),
              'title',
            ),
            icon: Icons.pin_rounded,
            children: [
              TomText(tomId: 'clients.code.explanationText'),
              TomTextField(
                tomId: 'clients.code.hostField',
                key: const Key('tsm-code-host'),
                controller: _host,
                decoration: const InputDecoration(isDense: true),
              ),
              TomTextField(
                tomId: 'clients.code.codeField',
                key: const Key('tsm-code-code'),
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(isDense: true),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: TomSecretsSpacing.s,
                runSpacing: TomSecretsSpacing.s,
                children: [
                  for (final (value, id) in [
                    ('once', tomSecretsId('clients.code.onceChip')),
                    ('always', tomSecretsId('clients.code.alwaysChip')),
                    ('folder', tomSecretsId('clients.code.folderChip')),
                    ('never', tomSecretsId('clients.code.neverChip')),
                  ])
                    TomChoiceChip(
                      tomId: id,
                      key: Key('tsm-code-decision-$value'),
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
              TomFilledButton(
                tomId: 'clients.code.makeTokenButton',
                key: const Key('tsm-code-issue'),
                onPressed: _actions.trigger(
                  'clients.code.makeTokenButton',
                  _issue,
                ),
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
                      TomIconButton(
                        tomId: 'common.copyIconButton',
                        icon: const Icon(Icons.copy),
                        onPressed: _actions.trigger(
                          'common.copyIconButton',
                          () => Clipboard.setData(ClipboardData(text: _token!)),
                        ),
                      ),
                    ],
                  ),
                ),
              if (message != null)
                Text(message, key: const Key('tsm-code-message')),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuditTab extends TomStatefulWidget {
  _AuditTab();

  @override
  State<_AuditTab> createState() => _AuditState();
}

class _AuditState extends TomState<_AuditTab> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  static final _periods = [
    (tomSecretsId('clients.audit.lastHourOption'), Duration(hours: 1)),
    (tomSecretsId('clients.audit.lastDayOption'), Duration(hours: 24)),
    (tomSecretsId('clients.audit.lastWeekOption'), Duration(days: 7)),
    (tomSecretsId('clients.audit.lastMonthOption'), Duration(days: 30)),
  ];
  Duration _period = const Duration(hours: 24);
  final _client = TextEditingController();
  final _ref = TextEditingController();
  String? _host;
  String? _outcome;
  List<TomSecretsAuditLine>? _records;
  TomSecretsAdminException? _error;

  /// The device whose audit is shown: null for this one, else a host this
  /// device holds the shipped audit of (protocol.md 7.7).
  String? _device;
  List<TomSecretsAuditHost> _devices = const [];

  /// **[D]** The tsm server realms whose audit this device keeps as a
  /// client admin (protocol.md 6.17); one is shown as [_device]
  /// `store:<realm>`.
  List<TomSecretsStoreAuditRealm> _stores = const [];

  static const String _storePrefix = 'store:';

  /// What the last "Verify the audit of" found: a text of the screen, or
  /// the service's refusal ([_verifyFailure]).
  TomSecretsTextRef? _verified;
  TomSecretsAdminException? _verifyFailure;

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
      final stores = await api.storeAudits();
      final device = _device;
      final records = device == null
          ? await api.audit(from: now.subtract(_period), to: now, ref: ref)
          : device.startsWith(_storePrefix)
          ? [
              for (final r in await api.storeAudit(
                device.substring(_storePrefix.length),
                from: now.subtract(_period),
                to: now,
              ))
                if (ref == null || r.refs.any((x) => x.contains(ref))) r,
            ]
          : await api.hostAudit(
              device,
              from: now.subtract(_period),
              to: now,
              ref: ref,
            );
      if (mounted) {
        setState(() {
          _devices = devices;
          _stores = stores;
          _records = records;
          _error = null;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = e);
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
      final TomSecretsTextRef found = v['ok'] == true
          ? tomSecretsRef(
              'clients.audit.wholeMessage',
              params: {
                'host': host,
                'from': from,
                'seq': v['seq'],
                'signed': v['signedSeq'],
              },
            )
          : tomSecretsRef(
              'clients.audit.brokenMessage',
              params: {
                'host': host,
                'reason': v['brokenReason'],
                'broken': v['brokenSeq'],
                'from': from,
                'seq': v['seq'],
              },
            );
      if (mounted) {
        setState(() {
          _verified = found;
          _verifyFailure = null;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _verified = null;
          _verifyFailure = e;
        });
      }
    }
  }

  /// The records shown, as JSON, saved where the user chooses.
  Future<void> _export(List<TomSecretsAuditLine> shown) async {
    final files = context.read<TomSecretsHost>().files;
    final name =
        'audit-${(_device ?? 'this-device').replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')}-'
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
      final texts = TomTexts(widget.constructionScope);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        TomSnackBar(
          content: Text(
            texts.count('clients.audit.savedMessage', shown.length),
          ),
        ),
      );
    }
  }

  /// The parameters of [r]'s line: what it asked for (the ssh-agent's text
  /// or the references), its outcome and grant. Called in `buildContent`
  /// (the ssh-agent's text is read under its scope).
  static Map<String, Object?> _recordParams(TomSecretsAuditLine r) => {
    'ssh': switch (r.sshText) {
      final ssh? => tomSecretsText(ssh),
      null => null,
    },
    'refs': r.refs,
    'outcome': r.outcome,
    'purpose': r.purpose,
    'grant': r.grantId,
  };

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final scope = ScopeCapture();
    final records = _records;
    final client = _client.text.trim().toLowerCase();
    final device = _device;
    final held = device == null
        ? null
        : _devices.where((d) => d.host == device).firstOrNull;
    final store = device == null || !device.startsWith(_storePrefix)
        ? null
        : _stores
              .where((s) => s.realm == device.substring(_storePrefix.length))
              .firstOrNull;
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
    final verifyFailure = _verifyFailure;
    final verified = verifyFailure != null
        ? tomSecretsText(tomSecretsDescribeAdminError(verifyFailure))
        : _verified == null
        ? null
        : tomSecretsText(_verified!);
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
              TomDropdownButton<String?>(
                tomId: 'clients.audit.deviceSelect',
                key: const Key('tsm-audit-device'),
                value: _device,
                isDense: true,
                items: [
                  TomDropdownMenuItem<String?>(
                    tomId: 'clients.audit.thisDeviceOption',
                    value: null,
                    child: TomText(tomId: 'clients.audit.thisDeviceOption'),
                  ),
                  for (final d in _devices)
                    DropdownMenuItem(
                      value: d.host,
                      child: d.alert == null
                          ? Text(d.host)
                          : TomText(
                              tomId: 'clients.audit.alertDeviceText',
                              params: {'host': d.host},
                            ),
                    ),
                  // The vaults of a tsm server realm (protocol.md 6.17).
                  for (final st in _stores)
                    DropdownMenuItem(
                      key: Key('tsm-audit-store-${st.label}'),
                      value: '$_storePrefix${st.realm}',
                      child: st.problem == null
                          ? TomText(
                              tomId: 'clients.audit.serverVaultText',
                              params: {'realm': st.label},
                            )
                          : TomText(
                              tomId: 'clients.audit.serverVaultAlertText',
                              params: {'realm': st.label},
                            ),
                    ),
                ],
                onChanged: (d) {
                  setState(() {
                    _device = d;
                    _verified = null;
                    _verifyFailure = null;
                    _records = null;
                  });
                  unawaited(_load());
                },
              ),
              TomDropdownButton<Duration>(
                tomId: 'clients.audit.periodSelect',
                key: const Key('tsm-audit-period'),
                value: _period,
                isDense: true,
                items: [
                  for (final (id, d) in _periods)
                    TomDropdownMenuItem(
                      tomId: id,
                      value: d,
                      child: TomText(tomId: id),
                    ),
                ],
                onChanged: (d) {
                  setState(() => _period = d ?? _period);
                  unawaited(_load());
                },
              ),
              TomDropdownButton<String?>(
                tomId: 'clients.audit.hostSelect',
                key: const Key('tsm-audit-host'),
                value: _host,
                isDense: true,
                items: [
                  TomDropdownMenuItem<String?>(
                    tomId: 'clients.audit.everyHostOption',
                    value: null,
                    child: TomText(tomId: 'clients.audit.everyHostOption'),
                  ),
                  for (final h in hosts)
                    DropdownMenuItem(value: h, child: Text(h)),
                ],
                onChanged: (h) => setState(() => _host = h),
              ),
              TomDropdownButton<String?>(
                tomId: 'clients.audit.outcomeSelect',
                key: const Key('tsm-audit-outcome'),
                value: _outcome,
                isDense: true,
                items: [
                  TomDropdownMenuItem<String?>(
                    tomId: 'clients.audit.everyOutcomeOption',
                    value: null,
                    child: TomText(tomId: 'clients.audit.everyOutcomeOption'),
                  ),
                  for (final o in outcomes)
                    DropdownMenuItem(value: o, child: Text(o)),
                ],
                onChanged: (o) => setState(() => _outcome = o),
              ),
              SizedBox(
                width: 200,
                child: TomTextField(
                  tomId: 'clients.audit.clientSearchField',
                  key: const Key('tsm-audit-client'),
                  controller: _client,
                  decoration: const InputDecoration(isDense: true),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(
                width: 220,
                child: TomTextField(
                  tomId: 'clients.audit.referenceSearchField',
                  key: const Key('tsm-audit-ref'),
                  controller: _ref,
                  decoration: const InputDecoration(isDense: true),
                  onSubmitted: (_) => unawaited(_load()),
                ),
              ),
              TomIconButton(
                tomId: 'clients.audit.reloadIconButton',
                icon: const Icon(Icons.refresh),
                onPressed: _actions.trigger(
                  'clients.audit.reloadIconButton',
                  _load,
                ),
              ),
              // The records shown, as lines (tsm_ux15).
              tomSecretsGraded(
                'clients.audit.copyIconButton',
                context,
                () => TomSecretsCopyButton(
                  key: const Key('tsm-audit-copy'),
                  tooltip: TomCtr.text(
                    TomCtr.resolvePath(
                      'clients.audit.copyIconButton',
                      TomScope.current,
                    ),
                    'tooltip',
                  ),
                  text: [
                    for (final r in shown)
                      tomSecretsText(
                        tomSecretsRef(
                          tomSecretsId('clients.audit.recordLineMessage'),
                          params: {
                            ..._recordParams(r),
                            'time': r.time.toLocal().toIso8601String(),
                            'host': r.host,
                            'client': r.client,
                          },
                        ),
                      ),
                  ].join('\n'),
                ),
              ),
              TomTextButton(
                tomId: 'clients.audit.exportButton',
                key: const Key('tsm-audit-export'),
                icon: const Icon(Icons.download_outlined),
                onPressed: shown.isEmpty
                    ? null
                    : _actions.trigger(
                        'clients.audit.exportButton',
                        () => _export(shown),
                      ),
              ),
              if (device != null && store == null)
                TomTextButton(
                  tomId: 'clients.audit.verifyButton',
                  params: {'device': device},
                  key: const Key('tsm-audit-verify'),
                  icon: const Icon(Icons.verified_outlined),
                  onPressed: _actions.trigger(
                    'clients.audit.verifyButton',
                    () => _verify(device),
                  ),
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
            child: held.alert != null
                ? Text(
                    held.alert!,
                    key: const Key('tsm-audit-state'),
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                : TomText(
                    tomId: 'clients.audit.heldText',
                    params: {
                      'from': held.baseSeq + 1,
                      'seq': held.seq,
                      'signed': held.signedSeq,
                      'lastSigned': held.signedTime == null
                          ? null
                          : tomSecretsText(tomSecretsAge(held.signedTime!)),
                    },
                    key: const Key('tsm-audit-state'),
                    style: theme.textTheme.bodySmall,
                  ),
          ),
        // A server realm's audit: checked against the server's identity
        // key as it arrives (protocol.md 6.17).
        if (store != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              TomSecretsSpacing.l,
              0,
              TomSecretsSpacing.l,
              TomSecretsSpacing.sm,
            ),
            child: store.problem != null
                ? TomText(
                    tomId: 'clients.audit.storeBrokenText',
                    params: {'problem': store.problem, 'seq': store.seq},
                    key: const Key('tsm-audit-state'),
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                : TomText(
                    tomId: 'clients.audit.storeHeldText',
                    params: {
                      'seq': store.seq,
                      'received': store.received == null
                          ? null
                          : tomSecretsText(tomSecretsAge(store.received!)),
                    },
                    key: const Key('tsm-audit-state'),
                    style: theme.textTheme.bodySmall,
                  ),
          ),
        if (verified != null)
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
              ? Center(
                  child: TomSecretsErrorText(
                    tomSecretsText(tomSecretsDescribeAdminError(_error!)),
                  ),
                )
              : records == null
              ? const Center(child: CircularProgressIndicator())
              : shown.isEmpty
              ? Center(child: TomText(tomId: 'clients.audit.noRecordsText'))
              : ListView.builder(
                  key: const Key('tsm-audit-list'),
                  itemCount: shown.length,
                  itemBuilder: scope.wrap2((context, i) {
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
                      subtitle: TomText(
                        tomId: 'clients.audit.recordText',
                        params: _recordParams(r),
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
                            tomSecretsText(tomSecretsAge(r.time)),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    );
                  }),
                ),
        ),
      ],
    );
  }
}
