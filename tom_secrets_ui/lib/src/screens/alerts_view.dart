// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Clients › Alerts (protocol.md 7.8): the alerts on unusual use this
/// device computes from the audit its paired hosts ship to it — a secret
/// served to a program for the first time, unusually many secrets read,
/// a program refused again and again — each with the audit records behind
/// it and the answers "Revoke this grant", "This device was compromised…"
/// and "Expected".
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart';

import '../state/pairing_model.dart';
import '../state/text_ref.dart';
import '../state/service_connection.dart';
import '../state/usage_alerts.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart';
import '../widgets/selectable.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'pairing_view.dart' show tomSecretsDeclareCompromised;
import 'realms_view.dart' show TomSecretsRealmLabel;

/// The Alerts tab of the Clients screen.
class TomSecretsAlertsView extends TomStatefulWidget {
  /// The tab over [alerts].
  TomSecretsAlertsView(this.alerts, {super.key});

  /// The alerts of this device's hosts.
  final TomSecretsUsageAlerts alerts;

  @override
  State<TomSecretsAlertsView> createState() => _AlertsViewState();
}

class _AlertsViewState extends TomState<TomSecretsAlertsView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _pending;
  bool _showAnswered = false;

  @override
  Widget buildContent(BuildContext context) {
    final alerts = widget.alerts;
    // Shown: what came is seen.
    if (alerts.unseen > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => alerts.markSeen());
    }
    final shown = _showAnswered ? alerts.alerts : alerts.open;
    final pollError = alerts.error;
    // The poll's failure is the service's message (data, § 9).
    final errorRef =
        _error ??
        _pending ??
        (pollError == null ? null : tomSecretsLiteral(pollError));
    final error = errorRef == null ? null : tomSecretsText(errorRef);
    return ListView(
      key: const Key('tsm-alerts-list'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        TomSecretsSection(
          title: TomCtr.text(
            TomCtr.resolvePath(
              'alerts.unusual.unusualSection',
              TomScope.current,
            ),
            'title',
          ),
          copyable: true,
          icon: Icons.notification_important_rounded,
          children: [
            TomText(tomId: 'alerts.unusual.explanationText'),
            TomSwitchListTile(
              tomId: 'alerts.unusual.answeredSwitch',
              key: const Key('tsm-alerts-answered'),
              contentPadding: EdgeInsets.zero,
              value: _showAnswered,
              onChanged: (v) => setState(() => _showAnswered = v),
            ),
            if (error != null)
              // A message of the service or the state (data, tsm_i18n9).
              Text(
                error,
                key: const Key('tsm-alerts-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        if (shown.isEmpty)
          Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.l),
            child: Center(
              child: _showAnswered
                  ? TomText(tomId: 'alerts.list.noneText')
                  : TomText(tomId: 'alerts.list.noneOpenText'),
            ),
          ),
        for (final a in shown) _alertCard(context, a),
      ],
    );
  }

  Widget _alertCard(BuildContext context, TomSecretsUsageAlert a) {
    final alerts = widget.alerts;
    final decision = alerts.decisionOf(a);
    final scheme = Theme.of(context).colorScheme;
    final records = _records(a);
    // "Copy details" copies the alert's lines (tsm_ux15).
    return TomSecretsCopyBlock(
      child: Card(
        key: Key('tsm-alert-${a.id}'),
        child: Padding(
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(switch (a.kind) {
                    TomSecretsUsageAlertKind.firstUse =>
                      Icons.fiber_new_rounded,
                    TomSecretsUsageAlertKind.volume => Icons.stacked_bar_chart,
                    TomSecretsUsageAlertKind.refusals => Icons.block_rounded,
                    TomSecretsUsageAlertKind.revokedDevice =>
                      Icons.phonelink_erase_rounded,
                    TomSecretsUsageAlertKind.newVault =>
                      Icons.lock_open_rounded,
                  }, color: decision == null ? scheme.error : scheme.outline),
                  SizedBox(width: TomSecretsSpacing.s),
                  tomSecretsGraded(
                    'alerts.alert.copyIconButton',
                    context,
                    () => TomSecretsCopyButton(
                      key: Key('tsm-alert-copy-${a.id}'),
                      tooltip: TomCtr.text(
                        TomCtr.resolvePath(
                          'alerts.alert.copyIconButton',
                          TomScope.current,
                        ),
                        'tooltip',
                      ),
                    ),
                  ),
                  // [D] Its realm, with more than one (protocol.md 6.15).
                  if (context.watch<TomSecretsServiceConnection>().hasRealms)
                    if (alerts.realmOf(a) case final realm?) ...[
                      TomSecretsRealmLabel(realm),
                      SizedBox(width: TomSecretsSpacing.xs),
                    ],
                  // The host's name (data).
                  TomSecretsChip(
                    a.host,
                    colour: tomSecretsVaultColour(a.host),
                    icon: Icons.computer_rounded,
                  ),
                  SizedBox(width: TomSecretsSpacing.s),
                  Text(_time(a.time)),
                  const Spacer(),
                  if (decision != null)
                    switch (decision) {
                      TomSecretsAlertDecision.expected => TomText(
                        tomId: 'alerts.alert.expectedText',
                        key: Key('tsm-alert-decision-${a.id}'),
                      ),
                      TomSecretsAlertDecision.revoked => TomText(
                        tomId: 'alerts.alert.revokedText',
                        key: Key('tsm-alert-decision-${a.id}'),
                      ),
                      TomSecretsAlertDecision.compromised => TomText(
                        tomId: 'alerts.alert.compromisedText',
                        key: Key('tsm-alert-decision-${a.id}'),
                      ),
                    },
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.sm),
                // The alert's sentence (`alerts.alert.<kind>Message`).
                child: SelectableText(
                  tomSecretsText(alerts.messageOf(a)),
                  key: Key('tsm-alert-message-${a.id}'),
                ),
              ),
              TomExpansionTile(
                tomId: 'alerts.alert.recordsTile',
                params: {'count': records.length},
                // The theme's dense list tiles, as ExpansionTile took them.
                dense: true,
                key: Key('tsm-alert-records-${a.id}'),
                tilePadding: EdgeInsets.zero,
                children: [
                  for (final i in records)
                    TomListTile(
                      tomId: 'alerts.alert.recordTile',
                      params: {
                        'what': i.ref ?? i.outcome,
                        'program': i.program,
                        'seq': i.seq,
                        'time': _time(i.time),
                        'outcome': i.outcome,
                        'grantId': i.grantId,
                        // What the grant covers (`alerts.grant.*Message`).
                        'grantLabel': switch (i.grantId) {
                          final id? => switch (alerts.grantLabel(id)) {
                            final label? => tomSecretsText(label),
                            null => null,
                          },
                          null => null,
                        },
                      },
                      dense: true,
                    ),
                ],
              ),
              if (decision == null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (a.grantIds.isNotEmpty)
                      TomOutlinedButton(
                        tomId: 'alerts.alert.revokeButton',
                        params: {'count': a.grantIds.length},
                        key: Key('tsm-alert-revoke-${a.id}'),
                        onPressed: _actions.trigger(
                          'alerts.alert.revokeButton',
                          () => _revoke(a),
                        ),
                      ),
                    // A realm's alert names a device of the server, which
                    // the Pairing screen does not know.
                    if (!a.store)
                      TomOutlinedButton(
                        tomId: 'alerts.alert.compromisedButton',
                        key: Key('tsm-alert-compromised-${a.id}'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: scheme.error,
                        ),
                        onPressed: _actions.trigger(
                          'alerts.alert.compromisedButton',
                          () => _compromised(a),
                        ),
                      ),
                    TomFilledButton(
                      tomId: 'alerts.alert.expectedButton',
                      tonal: true,
                      key: Key('tsm-alert-expected-${a.id}'),
                      onPressed: _actions.trigger(
                        'alerts.alert.expectedButton',
                        () => alerts.expected(a),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The records, one line per record (a record of several secrets shows
  /// each).
  static List<TomSecretsUsageAlertItem> _records(TomSecretsUsageAlert a) =>
      [...a.items]..sort((x, y) => x.seq.compareTo(y.seq));

  static String _time(DateTime t) {
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} '
        '${two(l.hour)}:${two(l.minute)}';
  }

  Future<void> _revoke(TomSecretsUsageAlert a) async {
    final grants = [
      for (final id in a.grantIds)
        {
          'id': id,
          'label': switch (widget.alerts.grantLabel(id)) {
            final label? => tomSecretsText(label, _texts),
            null => null,
          },
        },
    ];
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'alerts.revoke.revokeDialog',
          params: {'count': a.grantIds.length, 'host': a.host},
          key: const Key('tsm-alert-revoke-dialog'),
          content: TomText(
            tomId: 'alerts.revoke.grantsText',
            params: {'grants': grants},
          ),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(dialog, false),
              ),
            ),
            TomFilledButton(
              tomId: 'alerts.revoke.revokeButton',
              key: const Key('tsm-alert-revoke-go'),
              onPressed: actions.trigger(
                'alerts.revoke.revokeButton',
                () => Navigator.pop(dialog, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true) return;
    try {
      await widget.alerts.revoke(a);
      if (mounted) {
        setState(() {
          _error = null;
          _pending = null;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _compromised(TomSecretsUsageAlert a) async {
    // [D] Declared in the alert's realm.
    final model = TomSecretsPairingModel(
      context.read<TomSecretsServiceConnection>(),
    )..realm = widget.alerts.realmOf(a);
    try {
      final outcome = await tomSecretsDeclareCompromised(
        context,
        model,
        a.host,
      );
      if (outcome == null) return;
      widget.alerts.compromised(a);
      if (mounted) {
        setState(() {
          _error = null;
          _pending = outcome.pending;
        });
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      model.dispose();
    }
  }
}
