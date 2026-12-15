// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Pairing screen (part-sharing, part-app): the giving side of a
/// pairing — the window with its code, addresses and countdown; the bundle
/// chosen once the other device proved the code; the result — and the
/// paired devices with Revoke. Leaving the screen, or the app locking (the
/// shell goes), closes the window and aborts a pairing in progress.
library;

import '../widgets/password_input.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, tomSecretsIdentityWords;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/pairing_model.dart';
import '../state/relay_settings.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../widgets/qr_code.dart';
import '../widgets/style.dart';
import '../state/clients.dart';
import 'rotate_dialog.dart' show tomSecretsShowRotateDialog;
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'grants_view.dart';
import 'host_settings_dialog.dart';
import 'main_shell.dart' show tomSecretsClockTime;
import 'vault_browser.dart' show tomSecretsAge;
import '../widgets/selectable.dart';
import '../widgets/actions.dart' show tomSecretsInScopeOf;

/// Opens the Pairing screen on its own page: the First run wizard's offer
/// to pair another desktop (`TomSecretsFirstRunActions.pair`).
Future<void> tomSecretsShowPairing(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Pairing')),
          body: const TomSecretsPairingView(),
        ),
      ),
    );

/// The Pairing screen.
class TomSecretsPairingView extends StatefulWidget {
  /// The screen.
  const TomSecretsPairingView({super.key});

  @override
  State<TomSecretsPairingView> createState() => _PairingState();
}

class _PairingState extends State<TomSecretsPairingView> {
  late final TomSecretsPairingModel _model;
  late final TomSecretsRelaySettings _relays;
  String? _error;

  /// The relay chosen for the next window ('' none), null: the default.
  String? _relayChoice;

  @override
  void initState() {
    super.initState();
    final host = context.read<TomSecretsHost>();
    _model = TomSecretsPairingModel(
      context.read<TomSecretsServiceConnection>(),
      addresses: host.pairingAddresses,
      allowLoopback: host.pairingAllowsLoopback,
      discovery: host.pairingDiscovery,
    )..addListener(_changed);
    _relays = TomSecretsRelaySettings(host.preferences);
    _connection = context.read<TomSecretsServiceConnection>()
      ..addListener(_outcomes)
      ..addListener(_compromiseOutcomes);
    unawaited(_loadDevices());
  }

  late final TomSecretsServiceConnection _connection;
  final Set<String> _doneSeen = {};
  final Set<String> _compromiseSeen = {};

  /// A device change carried out (`device_change` `done`): the records are
  /// read again, and the waiting message goes.
  void _outcomes() {
    for (final MapEntry(:key, :value)
        in _connection.deviceChangeOutcomes.entries) {
      final id = '${value['changeId']}';
      if (value['state'] != 'done' || !_doneSeen.add(id)) continue;
      if (mounted) setState(() => _error = null);
      unawaited(_loadDevices());
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              '${value['action'] == 'revoke' ? '$key is revoked' : '$key: ${value['action']} done'} '
              '(approved by ${value['approver']}); '
              '${(value['rewritten'] as List? ?? const []).length} vault(s) '
              'written again without its slot.',
            ),
          ),
        );
      }
    }
  }

  /// A compromise that waited for an approval was carried out
  /// (`device_compromised`): its report shown once.
  void _compromiseOutcomes() {
    for (final MapEntry(:key, :value)
        in _connection.compromiseOutcomes.entries) {
      final report = value['report'];
      if (report is! Map || !_compromiseSeen.add('$key ${report['at']}')) {
        continue;
      }
      unawaited(_loadDevices());
      if (mounted) {
        setState(() => _error = null);
        unawaited(
          _showCompromiseReport(
            context,
            TomSecretsCompromiseReport.fromJson(report.cast()),
            '${value['markdown'] ?? ''}',
          ),
        );
      }
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDevices() async {
    try {
      await _model.loadDevices();
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _open() async {
    setState(() => _error = null);
    _model.configYaml = null;
    final choice = _relayChoice;
    _model.pairingRelay = choice == null
        ? _relays.pairingRelay
        : choice.isEmpty
        ? null
        : TomSecretsRelayId.parse(choice);
    try {
      final config = context.read<TomSecretsSession>().sharedConfigYaml;
      await _model.open();
      _model.configYaml = config;
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = 'The pairing window cannot open: $e');
      }
    }
  }

  @override
  void dispose() {
    _connection
      ..removeListener(_outcomes)
      ..removeListener(_compromiseOutcomes);
    _model
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(
    key: const Key('tsm-pairing'),
    padding: EdgeInsets.all(TomSecretsSpacing.m),
    children: [
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 820,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_pairSection(context), _devicesSection(context)],
          ),
        ),
      ),
    ],
  );

  Widget _pairSection(BuildContext context) {
    final theme = Theme.of(context);
    final m = _model;
    return TomSecretsSection(
      title: 'Pair a device',
      icon: Icons.devices_other_rounded,
      children: [
        Text(
          'Brings another of your machines into your fleet: it gets the '
          'vaults you choose with their keys, and the two approve for each '
          'other. The other machine connects over the same network or the '
          'VPN and types the code; you then choose what it gets. A relay '
          'carries the pairing to a machine that reaches neither.',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (m.stage == TomSecretsPairingStage.idle ||
            m.stage == TomSecretsPairingStage.paired ||
            m.stage == TomSecretsPairingStage.failed)
          _relayChooser(context),
        if (m.stage == TomSecretsPairingStage.idle ||
            m.stage == TomSecretsPairingStage.paired ||
            m.stage == TomSecretsPairingStage.failed)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const Key('tsm-pair-open'),
              icon: const Icon(Icons.wifi_tethering),
              label: const Text('Pair a device'),
              onPressed: () => unawaited(_open()),
            ),
          ),
        if (m.stage == TomSecretsPairingStage.waiting) _waiting(context),
        if (m.stage == TomSecretsPairingStage.choosing) _choosing(context),
        if (m.stage == TomSecretsPairingStage.sending)
          Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.s),
            child: Text('Sending…'),
          ),
        if (m.message != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: Text(
              m.message!,
              key: const Key('tsm-pair-message'),
              style: TextStyle(
                color: m.stage == TomSecretsPairingStage.failed
                    ? theme.colorScheme.error
                    : null,
              ),
            ),
          ),
        if (_error != null)
          TomSecretsErrorText(_error!, textKey: const Key('tsm-pair-error')),
      ],
    );
  }

  Widget _relayChooser(BuildContext context) {
    final relays = _relays.offering(TomSecretsRelayService.pairing);
    final current = _relayChoice ?? _relays.pairingRelay?.text ?? '';
    return Padding(
      padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          const Text('Also through a relay: '),
          DropdownButton<String>(
            key: const Key('tsm-pair-relay'),
            value: relays.any((r) => r.text == current) ? current : '',
            items: [
              const DropdownMenuItem(
                value: '',
                child: Text('None (the LAN and the VPN)'),
              ),
              for (final r in relays)
                DropdownMenuItem(value: r.text, child: Text(r.text)),
            ],
            onChanged: (v) => setState(() => _relayChoice = v ?? ''),
          ),
          if (relays.isEmpty)
            Text(
              'Add relays on the Sharing screen.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _waiting(BuildContext context) {
    final theme = Theme.of(context);
    final m = _model;
    final left = m.remaining;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'On the other machine, type this code:',
          style: theme.textTheme.bodyMedium,
        ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.s),
          child: SelectableText(
            m.code!.text,
            key: const Key('tsm-pair-code'),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontFamily: tomSecretsMonospace().fontFamily,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (m.listening.isNotEmpty)
          Text(
            'and connect to ${m.listening.join(' or ')}.',
            key: const Key('tsm-pair-addresses'),
          ),
        if (m.relay != null && m.relayProblem == null)
          Text(
            m.listening.isEmpty
                ? 'and pair through the relay ${m.relay!.text}.'
                : 'Or, where it reaches neither, through the relay '
                      '${m.relay!.text}.',
            key: const Key('tsm-pair-relay-line'),
          ),
        if (m.relayProblem != null)
          Text(
            '${m.relayProblem!}. '
            '${m.listening.isEmpty ? '' : 'The pairing waits on the LAN and the VPN only.'}',
            key: const Key('tsm-pair-relay-problem'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (m.invitation case final invitation?)
          Padding(
            padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.s),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomSecretsQrCode(
                  key: const Key('tsm-pair-qr'),
                  data: invitation.text,
                  size: 180,
                ),
                SizedBox(width: TomSecretsSpacing.m),
                Expanded(
                  child: Text(
                    'A phone or tablet scans this code instead: its setup '
                    'screen › "Scan the desktop\'s code". It holds the '
                    'addresses, the code and the relay.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        if (m.announced)
          Text(
            'Announced on this network: on the same network the other '
            'machine finds this one by the code alone. Over the VPN it '
            'needs the address.',
            key: const Key('tsm-pair-announced'),
            style: theme.textTheme.bodySmall,
          ),
        Text(
          'Open for ${left.inMinutes}:'
          '${(left.inSeconds % 60).toString().padLeft(2, '0')} more; the '
          'code works once.',
          key: const Key('tsm-pair-countdown'),
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        Text(
          'macOS and Windows Defender Firewall ask once whether this app may '
          'accept connections: allow it, or the other machine cannot reach '
          'this one.',
          style: theme.textTheme.bodySmall,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('tsm-pair-cancel'),
            onPressed: () => unawaited(_model.close()),
            child: const Text('Close the pairing window'),
          ),
        ),
      ],
    );
  }

  Widget _choosing(BuildContext context) {
    final theme = Theme.of(context);
    final m = _model;
    return Column(
      key: const Key('tsm-pair-choosing'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          m.receiverIsServer
              ? '${m.receiver} proved the code. This is a server: choose the '
                    'vaults it serves.'
              : '${m.receiver} proved the code. Choose what it gets:',
          key: const Key('tsm-pair-receiver'),
          style: theme.textTheme.titleSmall,
        ),
        if (m.receiverIsServer)
          Text(
            'It holds only these vaults\' keys, in its key file '
            '${m.serverKeyFile ?? ''}, which this device writes; it never '
            'gets the primary vault or the master password.',
            key: const Key('tsm-pair-server'),
            style: theme.textTheme.bodySmall,
          ),
        for (final c in m.choices)
          CheckboxListTile(
            key: Key('tsm-pair-vault-${c.vault.name}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: c.chosen,
            onChanged: m.receiverIsServer && c.vault.primary
                ? null
                : (v) => m.toggle(c, v ?? false),
            title: Text(
              c.vault.primary ? '${c.vault.name} (primary)' : c.vault.name,
            ),
            subtitle: Text(
              [
                c.vault.locator,
                if (c.vault.keyFile != null) 'with its key file',
                if (c.vault.repositoryKey != null) 'with its repository key',
              ].join(' · '),
            ),
          ),
        if (m.configYaml != null && !m.receiverIsServer)
          CheckboxListTile(
            key: const Key('tsm-pair-config'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: m.includeConfig,
            onChanged: (v) => setState(() => m.includeConfig = v ?? false),
            title: const Text('The shared configuration (dimensions)'),
          ),
        if (m.repositories.isNotEmpty) ...[
          SizedBox(height: TomSecretsSpacing.s),
          Text(
            'A GitHub token for this device (optional): paste a fine-grained '
            'token made for it. This machine\'s own token is never sent.',
            style: theme.textTheme.bodySmall,
          ),
          for (final r in m.repositories)
            tomSecretsInScopeOf(
              context,
              () => TomSecretsPasswordInput(
                fieldKey: Key('tsm-pair-token-$r'),
                decoration: InputDecoration(labelText: 'Token for $r'),
                onChanged: (v) => m.tokens[r] = v,
              ),
            ),
        ],
        SizedBox(height: TomSecretsSpacing.m),
        Row(
          children: [
            FilledButton(
              key: const Key('tsm-pair-confirm'),
              onPressed: m.confirm,
              child: Text('Pair ${m.receiver}'),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TextButton(
              key: const Key('tsm-pair-decline'),
              onPressed: m.decline,
              child: const Text('Decline'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _devicesSection(BuildContext context) {
    final theme = Theme.of(context);
    final devices = _model.devices;
    // The hosts this device approves for, with a session open or tried
    // (status `links`, role `host`): their settings are reached over the
    // approval link.
    final connection = context.watch<TomSecretsServiceConnection>();
    final report = connection.report;
    final outcomes = connection.deviceChangeOutcomes;
    final approvedFor = {
      for (final l in (report['links'] as List? ?? const []))
        if (l is Map && l['role'] == 'host') '${l['device']}',
    };
    String date(DateTime? at) =>
        at == null ? '—' : at.toLocal().toIso8601String().substring(0, 10);
    return TomSecretsSection(
      title: 'Paired devices',
      icon: Icons.devices_rounded,
      trailing: IconButton(
        tooltip: 'Read again',
        iconSize: 18,
        icon: const Icon(Icons.refresh),
        onPressed: () => unawaited(_loadDevices()),
      ),
      children: [
        if (devices.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.m),
            child: Text('No device is paired yet.'),
          ),
        for (final d in devices)
          // "Copy details" copies the device's lines (tsm_ux15).
          TomSecretsCopyBlock(
            child: ListTile(
              key: Key('tsm-paired-${d.device}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                d.isRevoked
                    ? Icons.block
                    : _model.auditAlerts.containsKey(d.device)
                    ? Icons.report_gmailerrorred
                    : Icons.computer,
                color: d.isRevoked || _model.auditAlerts.containsKey(d.device)
                    ? theme.colorScheme.error
                    : null,
              ),
              title: Text(
                [
                  d.device,
                  if (d.platform case final platform?)
                    tomSecretsPlatformLabel(platform),
                ].join(' · '),
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              // A development profile shows (protocol.md 6.12).
              trailing:
                  _model.profileOf(d.device) == 'production' || d.isRevoked
                  ? null
                  : Chip(
                      key: Key('tsm-paired-profile-${d.device}'),
                      label: Text(_model.profileOf(d.device)),
                      backgroundColor: theme.colorScheme.tertiaryContainer,
                      labelStyle: TextStyle(
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Its audit is behind, broken or unsigned (protocol.md 7.7).
                  if (_model.auditAlerts[d.device] case final alert?)
                    Text(
                      alert,
                      key: Key('tsm-paired-audit-${d.device}'),
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  // Its key file and vaults as it last said (protocol.md 9.7):
                  // a headless server offline shows here with its copy's age.
                  if (_model.hostStates[d.device] case final state?
                      when !d.isRevoked)
                    Text(
                      tomSecretsHostStateText(state),
                      key: Key('tsm-paired-state-${d.device}'),
                      style: state.degraded
                          ? TextStyle(
                              color: theme.colorScheme.error,
                              fontWeight: FontWeight.w600,
                            )
                          : null,
                    ),
                  // What the server lacks (tsm_vuln28): warnings only.
                  if (_model.hardeningWarnings[d.device] case final warnings?)
                    Text(
                      tomSecretsHardeningWarningText(warnings),
                      key: Key('tsm-paired-hardening-${d.device}'),
                      style: TextStyle(color: theme.colorScheme.tertiary),
                    ),
                  Text(
                    [
                      'paired ${date(d.paired)}'
                          '${d.pairedBy == null ? '' : ' by ${d.pairedBy}'}',
                      'keys received: '
                          '${d.keyIds.isEmpty ? 'none' : d.keyIds.join(', ')}',
                      if (d.approverKeyId != null)
                        'approver key since ${date(d.approverKeySince)}',
                      if (d.linkKeySince != null)
                        'link key since ${date(d.linkKeySince)}',
                      if (d.githubAuth == TomSecretsGitHubAuth.app)
                        'GitHub: signed in with the App'
                      else if (d.githubAuth == TomSecretsGitHubAuth.token)
                        'GitHub: a pasted token'
                            '${d.githubTokenExpires == null ? '' : ' until ${date(d.githubTokenExpires)}'}',
                      if (d.isRevoked)
                        'revoked ${date(d.revoked)}'
                            '${d.revocation?['approver'] == null ? '' : ', approved by ${d.revocation!['approver']}'}'
                            '${d.compromised == null ? '' : ', declared compromised'}',
                      if (!d.isRevoked && d.outerKey == null)
                        'no device key yet: per-device vaults have no slot for it',
                      if (_deviceKeyId(d) case final id?) 'device key $id',
                      if (outcomes[d.device] case final o?
                          when o['state'] == 'pending')
                        '${_changeName(o['action'])} waiting for approval',
                      if (outcomes[d.device] case final o?
                          when o['state'] == 'refused')
                        '${_changeName(o['action'])} refused',
                      // What that machine's `tsm status` and Status show.
                      if (_serviceWords(d) case final words?)
                        'service identity: $words',
                      if (d.addresses.isNotEmpty)
                        'addresses: ${d.addresses.join(', ')}',
                      if (d.labels.isNotEmpty) 'labels: ${d.labels.join(', ')}',
                      // A server in server mode: what its key file gives it.
                      if (d.serverMode && !d.isRevoked)
                        switch (_model.serversVaults[d.device]) {
                          null => 'server mode',
                          final v when v.version == null =>
                            'server mode: no key file yet',
                          final v =>
                            'server mode, serves: '
                                '${v.served.isEmpty ? 'nothing' : v.served.join(', ')}',
                        },
                      // Moved into server mode while it held the primary: its
                      // keys are to be rotated once it switched.
                      if (d.heldPrimary != null && !d.isRevoked)
                        'held the primary\'s keys until ${date(d.heldPrimary)}: '
                            'rotate them once it switched',
                    ].join(' · '),
                  ),
                  // Its actions under the line: they never crowd it out.
                  Wrap(
                    children: [
                      TomSecretsCopyButton(
                        key: Key('tsm-paired-copy-${d.device}'),
                      ),
                      if (d.isRevoked)
                        TextButton(
                          key: Key('tsm-paired-forget-${d.device}'),
                          onPressed: () => unawaited(_forget(d)),
                          child: const Text('Forget'),
                        ),
                      if (d.compromised == null)
                        TextButton(
                          key: Key('tsm-paired-compromised-${d.device}'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          onPressed: () => unawaited(_compromised(d)),
                          child: const Text('This device was compromised…'),
                        ),
                      if (!d.isRevoked) ...[
                        TextButton(
                          key: Key('tsm-paired-grants-${d.device}'),
                          onPressed: () => unawaited(_grants(d)),
                          child: const Text('Grants'),
                        ),
                        TextButton(
                          key: Key('tsm-paired-labels-${d.device}'),
                          onPressed: () => unawaited(_labels(d)),
                          child: const Text('Labels…'),
                        ),
                        if (_model.serversVaults.containsKey(d.device))
                          TextButton(
                            key: Key('tsm-paired-vaults-${d.device}'),
                            onPressed: () => unawaited(_serverVaults(d)),
                            child: const Text('Change…'),
                          ),
                        TextButton(
                          key: Key('tsm-paired-security-${d.device}'),
                          onPressed: () => unawaited(_securityProfile(d)),
                          child: const Text('Security profile…'),
                        ),
                        if (!d.serverMode && d.outerKey != null)
                          TextButton(
                            key: Key('tsm-paired-make-server-${d.device}'),
                            onPressed: () => unawaited(_makeServer(d)),
                            child: const Text('Make it a server…'),
                          ),
                        if (d.heldPrimary != null)
                          TextButton(
                            key: Key('tsm-paired-rotate-primary-${d.device}'),
                            onPressed: () => unawaited(_rotatePrimary()),
                            child: const Text('Rotate the primary\'s keys…'),
                          ),
                        if (approvedFor.contains(d.device))
                          TextButton(
                            key: Key('tsm-paired-settings-${d.device}'),
                            onPressed: () => unawaited(
                              tomSecretsHostSettingsDialog(
                                context,
                                _model.connection,
                                d.device,
                              ),
                            ),
                            child: const Text('Settings…'),
                          ),
                        if (d.outerKey == null)
                          TextButton(
                            key: Key('tsm-paired-slot-${d.device}'),
                            onPressed: () => unawaited(_setDeviceKey(d)),
                            child: const Text('Set its device key…'),
                          ),
                        TextButton(
                          key: Key('tsm-paired-revoke-${d.device}'),
                          onPressed: () => unawaited(_revoke(d)),
                          child: const Text('Revoke'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// A device's page of grants (protocol.md 7.3): the Grants view of its
  /// host alone.
  Future<void> _grants(TomSecretsDeviceRecord d) => showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      key: Key('tsm-device-grants-${d.device}'),
      child: Scaffold(
        appBar: AppBar(title: Text('Grants of ${d.device}')),
        body: ChangeNotifierProvider.value(
          value: _model.connection,
          child: tomSecretsInScopeOf(
            context,
            () => TomSecretsGrantsView(host: d.device),
          ),
        ),
      ),
    ),
  );

  /// The vaults the server [d] serves (protocol.md 6.10): chosen out of the
  /// primary's list and written into its key file by this device.
  Future<void> _serverVaults(TomSecretsDeviceRecord d) async {
    final current = _model.serversVaults[d.device];
    if (current == null) return;
    final chosen = {...current.served};
    final names = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          key: const Key('tsm-server-vaults'),
          title: Text('Vaults of ${d.device}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'The server holds the keys of these vaults only, in its '
                  'key file; it never opens the primary vault.',
                ),
                SizedBox(height: TomSecretsSpacing.s),
                for (final name in current.available)
                  CheckboxListTile(
                    key: Key('tsm-server-vault-$name'),
                    dense: true,
                    value: chosen.contains(name),
                    title: Text(name),
                    onChanged: (on) => setDialog(() {
                      if (on ?? false) {
                        chosen.add(name);
                      } else {
                        chosen.remove(name);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('tsm-server-vaults-save'),
              onPressed: () => Navigator.of(context).pop([
                for (final n in current.available)
                  if (chosen.contains(n)) n,
              ]),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (names == null) return;
    try {
      await _model.setServerVaults(d.device, names);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  /// "Make it a server…" on a device paired before server mode, which holds
  /// the primary (protocol.md 6.11): the vaults it serves chosen out of the
  /// primary's list, its key file written and its grants moved into it
  /// (`host.serverMode`); then what is left to do: `tsm server switch` on
  /// the server, and the primary's keys rotated, since it held them.
  Future<void> _makeServer(TomSecretsDeviceRecord d) async {
    final available = context.read<TomSecretsSession>().listedVaultNames;
    final chosen = <String>{};
    final names = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          key: const Key('tsm-make-server'),
          title: Text('Make ${d.device} a server?'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${d.device} then holds the keys of the vaults ticked '
                  'only, in its key file, which this device writes; its '
                  'grants move there too. It no longer opens the primary '
                  'once it switched: run tsm server switch on it. It held '
                  'the primary\'s keys until then, so rotate them after.',
                ),
                SizedBox(height: TomSecretsSpacing.s),
                if (available.isEmpty)
                  const Text('The primary lists no vault to give it.'),
                for (final name in available)
                  CheckboxListTile(
                    key: Key('tsm-make-server-vault-$name'),
                    dense: true,
                    value: chosen.contains(name),
                    title: Text(name),
                    onChanged: (on) => setDialog(() {
                      if (on ?? false) {
                        chosen.add(name);
                      } else {
                        chosen.remove(name);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('tsm-make-server-go'),
              onPressed: () => Navigator.of(context).pop([
                for (final n in available)
                  if (chosen.contains(n)) n,
              ]),
              child: const Text('Make it a server'),
            ),
          ],
        ),
      ),
    );
    if (names == null) return;
    try {
      await _model.makeServer(d.device, names);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('tsm-server-made'),
        title: Text('${d.device} is a server now'),
        content: SizedBox(
          width: 520,
          child: SelectableText(
            'Its key file gives it '
            '${names.isEmpty ? 'no vault yet' : names.join(', ')}. On '
            '${d.device}, run:\n\n  tsm server switch\n\nIt asks for the '
            'master password once more, forgets the primary\'s keys and '
            'starts again in server mode, without a password. Then rotate '
            'the primary\'s keys: Rotate the primary\'s keys… on its line.',
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  /// The primary's keys rotated (the Keys screen's dialog), offered on a
  /// server that held them before it moved into server mode; the service
  /// clears the mark once the primary is re-keyed.
  Future<void> _rotatePrimary() async {
    final store = context.read<TomSecretsSession>().primaryStore;
    if (store == null) return;
    await tomSecretsShowRotateDialog(context, store);
    await _loadDevices();
  }

  /// "Security profile…" (protocol.md 6.12): `production`, `dev-server` or
  /// `dev-workstation` for [d]; a development profile with the master
  /// password typed again, `production` at once.
  Future<void> _securityProfile(TomSecretsDeviceRecord d) async {
    final answer = await showDialog<({String profile, String password})>(
      context: context,
      builder: (_) => _SecurityProfileDialog(
        device: d.device,
        profile: _model.profileOf(d.device),
      ),
    );
    if (answer == null) return;
    try {
      await _model.setProfile(
        d.device,
        answer.profile,
        password: answer.profile == 'production' ? null : answer.password,
      );
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  /// The labels of [d] (comma-separated), which the grant filters select
  /// devices by.
  Future<void> _labels(TomSecretsDeviceRecord d) async {
    final text = await tomSecretsAskText(
      context,
      dialogId: 'pairing.labels.labelsDialog',
      params: {'device': d.device},
      fieldId: 'pairing.labels.labelsField',
      goId: 'common.saveButton',
      value: d.labels.join(', '),
      dialogKey: const Key('tsm-paired-labels'),
      fieldKey: const Key('tsm-paired-labels-field'),
      goKey: const Key('tsm-paired-labels-save'),
    );
    if (text == null) return;
    try {
      await TomSecretsClientsApi(_model.connection).setDeviceLabels(d.device, [
        for (final l in text.split(','))
          if (l.trim().isNotEmpty) l.trim(),
      ]);
      await _model.loadDevices();
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _revoke(TomSecretsDeviceRecord d) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('tsm-paired-revoke'),
        title: Text('Revoke ${d.device}?'),
        content: SizedBox(
          width: 520,
          child: Text(
            'It no longer approves for this machine, and this machine no '
            'longer approves for it. Every vault with per-device keys is '
            'written again without its slot, so it cannot open what is '
            'written from then on. Another of your devices approves the '
            'revocation (or, with no other, your master password). It keeps '
            'the keys it received and what it already read: rotate '
            '${d.keyIds.isEmpty ? 'nothing it was given' : 'the keys ${d.keyIds.join(', ')}'} '
            'on the Keys screen if it is lost or no longer trusted.'
            '${tomSecretsLostDeviceGitHubAdvice(d.githubAuth)}',
            key: const Key('tsm-paired-revoke-text'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-paired-revoke-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (go != true) return;
    await _change(d, 'revoke');
  }

  /// **[C]** "This device was compromised…" (protocol.md 6.13): what it
  /// does, the two rotations (both preselected) and the master password;
  /// then the report, or the wait for another device's approval.
  Future<void> _compromised(TomSecretsDeviceRecord d) async {
    try {
      final outcome = await tomSecretsDeclareCompromised(
        context,
        _model,
        d.device,
      );
      if (mounted && outcome != null) setState(() => _error = outcome.pending);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  /// "Set its device key…" on a device whose record has none: the key that
  /// device's Status (or `tsm status --device-key`) shows, pasted, its id
  /// shown to compare; a device change approved like a revocation (the
  /// approver compares the id too), after which every vault with
  /// per-device keys is written again with its slot.
  Future<void> _setDeviceKey(TomSecretsDeviceRecord d) async {
    final key = await showDialog<String>(
      context: context,
      builder: (context) => _DeviceKeyDialog(device: d.device),
    );
    if (key == null) return;
    await _change(d, 'slot', outerKey: key);
  }

  /// "Forget" on a revoked device: its record and pairing removed, a device
  /// change approved like a revocation.
  Future<void> _forget(TomSecretsDeviceRecord d) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('tsm-paired-forget'),
        title: Text('Forget ${d.device}?'),
        content: SizedBox(
          width: 480,
          child: Text(
            'Its record goes from the primary vault. It is revoked already: '
            'it has no slot in the vaults with per-device keys. Another of '
            'your devices approves it (or, with no other, your master '
            'password).',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-paired-forget-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (go != true) return;
    await _change(d, 'forget');
  }

  /// Prepares the device change [action] of [d]: it waits for another
  /// device's approval, or takes the master password where there is none.
  Future<void> _change(
    TomSecretsDeviceRecord d,
    String action, {
    String? outerKey,
  }) async {
    final what = _changeName(action);
    try {
      final started = await _model.changeDevice(
        action,
        d.device,
        outerKey: outerKey,
      );
      if (mounted && started.state == 'pending') {
        setState(
          () => _error =
              'Waiting for ${started.approvers.join(' or ')} to approve '
              'the $what of ${d.device}.',
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (e.details['reason'] == 'password_needed') {
        await _changeWithPassword(d, action, outerKey: outerKey);
        return;
      }
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  /// No other trusted device approves the change: the master password does
  ///.
  Future<void> _changeWithPassword(
    TomSecretsDeviceRecord d,
    String action, {
    String? outerKey,
  }) async {
    final (verb, title) = switch (action) {
      'revoke' => ('Revoke', 'Revoke ${d.device}'),
      'slot' => ('Set', 'Set the device key of ${d.device}'),
      _ => ('Forget', 'Forget ${d.device}'),
    };
    final password = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('tsm-paired-revoke-password'),
        title: Text('$title with the master password'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'No other trusted device can approve it, so the master '
                'password does.',
              ),
              if (action == 'slot')
                if (tomSecretsDeviceKeyIdOf(outerKey) case final id?) ...[
                  SizedBox(height: TomSecretsSpacing.s),
                  Text(
                    'Device key id $id: compare it with the id under Status '
                    '› Device key on ${d.device} (or `tsm status` there) '
                    'before you set it.',
                    key: const Key('tsm-paired-revoke-password-key-id'),
                  ),
                ],
              tomSecretsInScopeOf(
                context,
                () => TomSecretsPasswordInput(
                  fieldKey: const Key('tsm-paired-revoke-password-field'),
                  controller: password,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Master password',
                  ),
                  onSubmitted: (_) => Navigator.pop(context, true),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-paired-revoke-password-go'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(verb),
          ),
        ],
      ),
    );
    final text = password.text;
    password.dispose();
    if (go != true) return;
    try {
      await _model.changeDevice(
        action,
        d.device,
        password: text,
        outerKey: outerKey,
      );
      if (mounted) setState(() => _error = null);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }
}

/// What cuts a lost device off GitHub, by how it reaches it
/// (part-key-rotation §3, DP-83): a leading space and the advice, or empty.
String tomSecretsLostDeviceGitHubAdvice(TomSecretsGitHubAuth? auth) =>
    switch (auth) {
      TomSecretsGitHubAuth.token =>
        ' On GitHub, delete this device\'s token (Settings › Developer '
            'settings › Personal access tokens).',
      TomSecretsGitHubAuth.app =>
        ' It is signed in with the GitHub App: revoke the App\'s '
            'authorization on GitHub (Settings › Applications › Authorized '
            'GitHub Apps); every signed-in device must sign in again.',
      null => '',
    };

/// A host's key file and store [state] (`hosts.state`, protocol.md 9.7) as
/// the device list says it: the key file (server mode) and each vault not
/// current with why and, served from a copy, that copy's time and age; the
/// vaults that are current counted; as of when it came when its link is
/// closed. [now] is the clock (tests).
String tomSecretsHostStateText(TomSecretsHostState state, {DateTime? now}) {
  String copy(Object? fetchedAt) {
    final at = DateTime.tryParse('${fetchedAt ?? ''}')?.toLocal();
    return at == null
        ? ''
        : ', the cached copy from ${tomSecretsClockTime(at)} '
              '(${tomSecretsAge(at, now: now)})';
  }

  String said(Map<String, Object?> s) {
    final reason = s['reason'];
    return switch (s['state']) {
      'current' => 'current',
      'offline' => 'offline${copy(s['fetchedAt'])}',
      'token_expired' => 'GitHub refused its token${copy(s['fetchedAt'])}',
      'needs_unlock' => 'waits for its own password',
      'rolled_back' => 'an older file was found',
      'refused' => 'refused${reason == null ? '' : ' ($reason)'}',
      final other => '$other${reason == null ? '' : ' ($reason)'}',
    };
  }

  final parts = <String>[
    if (state.hostKeys case final keys?) 'Key file ${said(keys)}',
    for (final s in state.stores)
      if (s['state'] != 'current') '${s['name']} ${said(s)}',
  ];
  final current = state.stores.where((s) => s['state'] == 'current').length;
  if (current > 0) {
    final all = current == state.stores.length;
    parts.add(
      '${all && current > 1 ? 'all $current' : '$current'} '
      '${current == 1 ? 'vault' : 'vaults'} current',
    );
  } else if (state.stores.isEmpty && state.hostKeys == null) {
    parts.add('no vaults open');
  }
  final asOf = state.connected
      ? ''
      : ' (as of ${tomSecretsClockTime(state.received)}, the link is closed)';
  return '${parts.join('; ')}$asOf';
}

/// A server's hardening [warnings] (tsm_vuln28, the kinds of its audit's
/// `hardening` record) as the device list says them.
String tomSecretsHardeningWarningText(List<String> warnings) =>
    'Hardening: ${[for (final w in warnings) switch (w) {
        'memory_lock' => 'memory not locked (LimitMEMLOCK=infinity)',
        'swap' => 'unencrypted swap',
        'core_dumps' => 'core dumps on',
        'attach' => 'other processes may attach',
        _ => w,
      }].join(', ')}';

/// How a device's platform (`macos`, `ios`, ...) is shown; another name
/// is shown as it is.
String tomSecretsPlatformLabel(String platform) => switch (platform) {
  'macos' => 'macOS',
  'ios' => 'iOS',
  'windows' => 'Windows',
  'linux' => 'Linux',
  'android' => 'Android',
  'fuchsia' => 'Fuchsia',
  _ => platform,
};

/// The dialog of "Set its device key…": the key of [device] pasted,
/// answered (without white space) once it reads as a device key.
class _DeviceKeyDialog extends StatefulWidget {
  const _DeviceKeyDialog({required this.device});

  final String device;

  @override
  State<_DeviceKeyDialog> createState() => _DeviceKeyDialogState();
}

class _DeviceKeyDialogState extends State<_DeviceKeyDialog> {
  final TextEditingController _field = TextEditingController();
  String? _problem;

  /// The id of the key pasted so far, or null.
  String? get _keyId =>
      tomSecretsDeviceKeyIdOf(_field.text.replaceAll(RegExp(r'\s'), ''));

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _field.text.replaceAll(RegExp(r'\s'), '');
    try {
      TomSecretsSlotPublicKey.fromBase64(text);
    } on Object {
      setState(
        () => _problem =
            'That is not a device key: copy it whole from that device\'s '
            'Status (Device key, Copy) or from `tsm status --device-key` '
            'there.',
      );
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    return AlertDialog(
      key: const Key('tsm-paired-slot'),
      title: Text('Set the device key of $device'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$device has no device key in its record yet, so the vaults '
                'with per-device keys have no slot for it. On $device, copy '
                'its key from Status (Device key) or run `tsm status '
                '--device-key`, and paste it here. Every vault with '
                'per-device keys is then written again with its slot. '
                'Another of your devices approves it (or, with no other, '
                'your master password).',
              ),
              SizedBox(height: TomSecretsSpacing.s),
              TextField(
                key: const Key('tsm-paired-slot-field'),
                controller: _field,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: 'Its device key',
                  errorText: _problem,
                  errorMaxLines: 3,
                ),
                onChanged: (_) => setState(() => _problem = null),
              ),
              if (_keyId case final id?) ...[
                SizedBox(height: TomSecretsSpacing.s),
                Text(
                  'Device key id $id: compare it with the id under Status › '
                  'Device key on $device. The device that approves the '
                  'change is shown the same id.',
                  key: const Key('tsm-paired-slot-key-id'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-paired-slot-go'),
          onPressed: _submit,
          child: const Text('Set'),
        ),
      ],
    );
  }
}

/// What a device change [action] is called in a sentence.
String _changeName(Object? action) => switch (action) {
  'revoke' => 'revocation',
  'slot' => 'device key',
  'forget' => 'removal',
  _ => 'change',
};

/// The short id of [d]'s device key (its slot public key), or null when it
/// has none or it cannot be read.
String? _deviceKeyId(TomSecretsDeviceRecord d) =>
    tomSecretsDeviceKeyIdOf(d.outerKey);

/// The words of the identity key [d]'s service presents, or null for a
/// device that runs none (a phone) or has not said it yet.
String? _serviceWords(TomSecretsDeviceRecord d) {
  final key = d.serviceKey;
  if (key == null) return null;
  try {
    return tomSecretsIdentityWords(base64.decode(key));
  } on FormatException {
    return null;
  }
}

/// The security profile dialog of one device (protocol.md 6.12): answers
/// the profile chosen and the master password typed (for a development
/// profile), or null when cancelled.
class _SecurityProfileDialog extends StatefulWidget {
  const _SecurityProfileDialog({required this.device, required this.profile});

  final String device;
  final String profile;

  @override
  State<_SecurityProfileDialog> createState() => _SecurityProfileDialogState();
}

class _SecurityProfileDialogState extends State<_SecurityProfileDialog> {
  late String _chosen = widget.profile;
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('tsm-security-profile'),
    title: Text('Security profile of ${widget.device}'),
    content: SizedBox(
      width: 540,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RadioGroup<String>(
            groupValue: _chosen,
            onChanged: (v) => setState(() => _chosen = v ?? _chosen),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (id, text) in const [
                  (
                    'production',
                    'Every vault, every check. For servers and desktops '
                        'with real secrets.',
                  ),
                  (
                    'dev-server',
                    'Development vaults only, with the checks they relax. '
                        'For development and test servers.',
                  ),
                  (
                    'dev-workstation',
                    'Development vaults with their relaxed checks; personal '
                        'and shared vaults with every check; no system '
                        'vault. For a developer\'s desktop or laptop.',
                  ),
                ])
                  RadioListTile<String>(
                    key: Key('tsm-security-profile-$id'),
                    value: id,
                    dense: true,
                    title: Text(id),
                    subtitle: Text(text),
                  ),
              ],
            ),
          ),
          if (_chosen != 'production') ...[
            SizedBox(height: TomSecretsSpacing.s),
            const Text(
              'A development profile relaxes checks for development '
              'secrets on that device. Type the master password to '
              'confirm.',
            ),
            tomSecretsInScopeOf(
              context,
              () => TomSecretsPasswordInput(
                fieldKey: const Key('tsm-security-profile-password'),
                controller: _password,
                decoration: const InputDecoration(labelText: 'Master password'),
              ),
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
        key: const Key('tsm-security-profile-go'),
        onPressed: () => Navigator.of(
          context,
        ).pop((profile: _chosen, password: _password.text)),
        child: const Text('Set'),
      ),
    ],
  );
}

/// What "This device was compromised…" was asked to do.
typedef _CompromiseAsk = ({String password, bool rotate, bool mark});

/// The dialog of "This device was compromised…": what happens, the two
/// rotations (both preselected), the master password typed again.
class _CompromiseDialog extends StatefulWidget {
  const _CompromiseDialog({required this.device});

  final String device;

  @override
  State<_CompromiseDialog> createState() => _CompromiseDialogState();
}

class _CompromiseDialogState extends State<_CompromiseDialog> {
  final TextEditingController _password = TextEditingController();
  bool _rotate = true;
  bool _mark = true;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _go() {
    if (_password.text.isEmpty) return;
    Navigator.pop<_CompromiseAsk>(context, (
      password: _password.text,
      rotate: _rotate,
      mark: _mark,
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('tsm-compromise'),
    title: Text('${widget.device} was compromised?'),
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'At once: ${widget.device} is revoked, its grants are revoked, '
            'its approval links and waiting requests go, and every vault with '
            'per-device keys is written again without its slot. Another of '
            'your devices approves the revocation where one approves for '
            'this machine. Then a report: what its audit shows it was served '
            '(certain) and every vault it held keys for (the worst case).',
          ),
          CheckboxListTile(
            key: const Key('tsm-compromise-rotate'),
            contentPadding: EdgeInsets.zero,
            value: _rotate,
            onChanged: (v) => setState(() => _rotate = v ?? true),
            title: const Text('Rotate the vault keys'),
            subtitle: const Text(
              'A guided rotation of every vault it could reach, started '
              'now; finish it on the Keys screen ("Finish now").',
            ),
          ),
          CheckboxListTile(
            key: const Key('tsm-compromise-mark'),
            contentPadding: EdgeInsets.zero,
            value: _mark,
            onChanged: (v) => setState(() => _mark = v ?? true),
            title: const Text('Mark the served secrets for rotation'),
            subtitle: const Text(
              'Tagged "rotate", expiring today; derivation sources are named '
              'to rotate at their provider.',
            ),
          ),
          tomSecretsInScopeOf(
            context,
            () => TomSecretsPasswordInput(
              fieldKey: const Key('tsm-compromise-password'),
              controller: _password,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Master password'),
              onSubmitted: (_) => _go(),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('tsm-compromise-go'),
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: _go,
        child: const Text('Revoke and report'),
      ),
    ],
  );
}

/// **[C]** "This device was compromised…" (protocol.md 6.13) for [device],
/// from the Pairing screen or an alert (Clients › Alerts, 7.8): the dialog
/// (what it does, the two rotations preselected, the master password), then
/// [model]'s `device.compromised` and the report. Answers null when it was
/// cancelled, else whether it is done or waits for another device's
/// approval (`pending` says so). Throws `TomSecretsAdminException`.
Future<({bool done, String? pending})?> tomSecretsDeclareCompromised(
  BuildContext context,
  TomSecretsPairingModel model,
  String device,
) async {
  final asked = await showDialog<_CompromiseAsk>(
    context: context,
    builder: (context) => _CompromiseDialog(device: device),
  );
  if (asked == null) return null;
  final result = await model.declareCompromised(
    device,
    password: asked.password,
    rotate: asked.rotate,
    mark: asked.mark,
  );
  if (result.report.state == 'pending') {
    return (
      done: false,
      pending:
          '$device is cut off: its links are closed. Waiting for '
          '${result.report.approvers.join(' or ')} to approve its '
          'revocation; the report follows.',
    );
  }
  if (context.mounted) {
    await _showCompromiseReport(context, result.report, result.markdown);
  }
  return (done: true, pending: null);
}

/// The report of a compromise: shown, saved as Markdown where the user
/// chooses, copied.
Future<void> _showCompromiseReport(
  BuildContext context,
  TomSecretsCompromiseReport report,
  String markdown,
) async {
  final files = context.read<TomSecretsHost>().files;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('tsm-compromise-report'),
      title: Text('${report.device} was declared compromised'),
      content: SizedBox(
        width: 640,
        height: 480,
        child: SingleChildScrollView(
          child: SelectableText(
            markdown,
            key: const Key('tsm-compromise-report-text'),
            style: tomSecretsMonospace(fontSize: 12),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('tsm-compromise-report-copy'),
          onPressed: () =>
              unawaited(Clipboard.setData(ClipboardData(text: markdown))),
          child: const Text('Copy'),
        ),
        if (files != null)
          TextButton(
            key: const Key('tsm-compromise-report-save'),
            onPressed: () => unawaited(
              files.save(
                'compromised-${report.device}-'
                '${report.at.toIso8601String().substring(0, 10)}.md',
                Uint8List.fromList(utf8.encode(markdown)),
              ),
            ),
            child: const Text('Save as Markdown…'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
