// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Clients › Alerts (protocol.md 7.8): the alerts on unusual use this
/// device computes from the audit its paired hosts ship to it — a secret
/// served to a program for the first time, unusually many secrets read,
/// a program refused again and again — each with the audit records behind
/// it and the answers "Revoke this grant", "This device was compromised…"
/// and "Expected".
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart';

import '../state/pairing_model.dart';
import '../state/service_connection.dart';
import '../state/usage_alerts.dart';
import '../widgets/style.dart';
import '../widgets/selectable.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'pairing_view.dart' show tomSecretsDeclareCompromised;

/// The Alerts tab of the Clients screen.
class TomSecretsAlertsView extends StatefulWidget {
  /// The tab over [alerts].
  const TomSecretsAlertsView(this.alerts, {super.key});

  /// The alerts of this device's hosts.
  final TomSecretsUsageAlerts alerts;

  @override
  State<TomSecretsAlertsView> createState() => _AlertsViewState();
}

class _AlertsViewState extends State<TomSecretsAlertsView> {
  String? _error;
  bool _showAnswered = false;

  @override
  Widget build(BuildContext context) {
    final alerts = widget.alerts;
    // Shown: what came is seen.
    if (alerts.unseen > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => alerts.markSeen());
    }
    final shown = _showAnswered ? alerts.alerts : alerts.open;
    final error = _error ?? alerts.error;
    return ListView(
      key: const Key('tsm-alerts-list'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        TomSecretsSection(
          title: 'Unusual use on your hosts',
          copyable: true,
          icon: Icons.notification_important_rounded,
          children: [
            const Text(
              'Computed on this device from the audit your paired hosts '
              'ship to it, so a host taken over cannot hide them without '
              'its audit falling behind (shown on the Pairing screen). A '
              'secret served to a program for the first time under a grant, '
              'a program reading unusually many secrets, a program refused '
              '5 times in 10 minutes. "Expected" teaches this device: the '
              'program\'s first use is not alerted again, its volume limit '
              'rises to what it did for 7 days.',
            ),
            SwitchListTile(
              key: const Key('tsm-alerts-answered'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Show the alerts already answered'),
              value: _showAnswered,
              onChanged: (v) => setState(() => _showAnswered = v),
            ),
            if (error != null)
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
              child: Text(
                _showAnswered ? 'No alert.' : 'No alert waits for an answer.',
              ),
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
                  }, color: decision == null ? scheme.error : scheme.outline),
                  SizedBox(width: TomSecretsSpacing.s),
                  TomSecretsCopyButton(key: Key('tsm-alert-copy-${a.id}')),
                  TomSecretsChip(
                    a.host,
                    colour: tomSecretsVaultColour(a.host),
                    icon: Icons.computer_rounded,
                  ),
                  SizedBox(width: TomSecretsSpacing.s),
                  Text(_time(a.time)),
                  const Spacer(),
                  if (decision != null)
                    Text(switch (decision) {
                      TomSecretsAlertDecision.expected => 'Expected',
                      TomSecretsAlertDecision.revoked => 'Grant revoked',
                      TomSecretsAlertDecision.compromised =>
                        'Declared compromised',
                    }, key: Key('tsm-alert-decision-${a.id}')),
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.sm),
                child: SelectableText(
                  a.message(grantLabel: alerts.grantLabel),
                  key: Key('tsm-alert-message-${a.id}'),
                ),
              ),
              ExpansionTile(
                key: Key('tsm-alert-records-${a.id}'),
                tilePadding: EdgeInsets.zero,
                title: Text(
                  'The audit records behind it (${_records(a).length})',
                ),
                children: [
                  for (final i in _records(a))
                    ListTile(
                      dense: true,
                      title: Text('${i.ref ?? i.outcome}  ←  ${i.program}'),
                      subtitle: Text(
                        '#${i.seq}, ${_time(i.time)}, ${i.outcome}'
                        '${i.grantId == null ? '' : ', ${alerts.grantLabel(i.grantId!) ?? 'grant'} ${i.grantId}'}',
                      ),
                    ),
                ],
              ),
              if (decision == null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (a.grantIds.isNotEmpty)
                      OutlinedButton(
                        key: Key('tsm-alert-revoke-${a.id}'),
                        onPressed: () => unawaited(_revoke(a)),
                        child: Text(
                          a.grantIds.length == 1
                              ? 'Revoke this grant'
                              : 'Revoke these ${a.grantIds.length} grants',
                        ),
                      ),
                    OutlinedButton(
                      key: Key('tsm-alert-compromised-${a.id}'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      onPressed: () => unawaited(_compromised(a)),
                      child: const Text('This device was compromised…'),
                    ),
                    FilledButton.tonal(
                      key: Key('tsm-alert-expected-${a.id}'),
                      onPressed: () => alerts.expected(a),
                      child: const Text('Expected'),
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
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('tsm-alert-revoke-dialog'),
        title: Text(
          a.grantIds.length == 1
              ? 'Revoke this grant on ${a.host}?'
              : 'Revoke ${a.grantIds.length} grants on ${a.host}?',
        ),
        content: Text(
          '${a.grantIds.map((id) => '${widget.alerts.grantLabel(id) ?? 'grant'} $id').join(', ')}: '
          'the program asks again at its next request.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-alert-revoke-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (go != true) return;
    try {
      await widget.alerts.revoke(a);
      if (mounted) setState(() => _error = null);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _compromised(TomSecretsUsageAlert a) async {
    final model = TomSecretsPairingModel(
      context.read<TomSecretsServiceConnection>(),
    );
    try {
      final outcome = await tomSecretsDeclareCompromised(
        context,
        model,
        a.host,
      );
      if (outcome == null) return;
      widget.alerts.compromised(a);
      if (mounted) setState(() => _error = outcome.pending);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } finally {
      model.dispose();
    }
  }
}
