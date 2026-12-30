// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Pairing screen (part-sharing, part-app): the giving side of a
/// pairing — the window with its code, addresses and countdown; the bundle
/// chosen once the other device proved the code; the result — and the
/// paired devices with Revoke. Leaving the screen, or the app locking (the
/// shell goes), closes the window and aborts a pairing in progress.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show ScopeCapture;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        TomSecretsAdminRiskWarning,
        TomSecretsIdentityProtection,
        tomSecretsAdminRiskRaised,
        tomSecretsIdentityWords;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/clients.dart';
import '../state/control_location.dart';
import '../state/pairing_model.dart';
import '../state/relay_settings.dart';
import '../state/service_connection.dart';
import '../state/scenario_catalogue.dart' show TomSecretsSetupScreen;
import '../state/session_state.dart';
import '../state/setup_handoff.dart';
import '../state/text_ref.dart';
import '../state/server_token.dart';
import '../widgets/admin_risk_dialog.dart';
import '../widgets/control_location_dialog.dart';
import 'server_groups_section.dart';
import 'server_token_dialog.dart';
import '../widgets/actions.dart';
import '../widgets/password_input.dart';
import '../widgets/qr_code.dart';
import '../widgets/selectable.dart';
import 'setup_assistant.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'grants_view.dart';
import 'host_settings_dialog.dart';
import 'main_shell.dart' show tomSecretsClockTime;
import 'rotate_dialog.dart' show tomSecretsShowRotateDialog;
import 'realms_view.dart';
import 'vault_browser.dart' show tomSecretsAge;

/// Opens the Pairing screen on its own page: the First run wizard's offer
/// to pair another desktop (`TomSecretsFirstRunActions.pair`).
Future<void> tomSecretsShowPairing(BuildContext context) =>
    Navigator.of(context).push(
      TomPageRoute<void>(
        scope: tomSecretsScopeOf(context),
        builder: (_) => Scaffold(
          appBar: AppBar(title: TomText(tomId: 'pairing.page.titleText')),
          body: TomSecretsPairingView(),
        ),
      ),
    );

/// The Pairing screen.
class TomSecretsPairingView extends TomStatefulWidget {
  /// The screen.
  TomSecretsPairingView({super.key});

  @override
  State<TomSecretsPairingView> createState() => _PairingState();
}

class _PairingState extends TomState<TomSecretsPairingView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsPairingModel _model;
  late final TomSecretsRelaySettings _relays;

  /// The service's refusal, as `tomSecretsDescribeAdminError` says it.
  TomSecretsTextRef? _error;

  /// What the screen says instead (a pairing window that cannot open, a
  /// change waiting for an approval), shown where [_error] is.
  TomSecretsTextRef? _notice;

  /// The relay chosen for the next window ('' none), null: the default.
  String? _relayChoice;

  /// The device the setup assistant's step pairs (its handoff), named
  /// beside the window's Open button until a window opens.
  String? _setupDevice;

  @override
  void initState() {
    super.initState();
    final host = context.read<TomSecretsHost>();
    final connection = context.read<TomSecretsServiceConnection>();
    _model =
        TomSecretsPairingModel(
            connection,
            addresses: host.pairingAddresses,
            allowLoopback: host.pairingAllowsLoopback,
            discovery: host.pairingDiscovery,
          )
          // [D] The window gives from the realm worked in, and its devices
          // are that realm's (protocol.md 6.15, 9.8).
          ..realm = connection.realm
          ..addListener(_changed);
    _relays = TomSecretsRelaySettings(host.preferences);
    _connection = context.read<TomSecretsServiceConnection>()
      ..addListener(_outcomes)
      ..addListener(_compromiseOutcomes);
    unawaited(_loadDevices().then((_) => _takeHandoff()));
  }

  /// The setup assistant's handoff to Pairing, taken once: a step setting
  /// a paired device's security profile opens "Security profile…" with
  /// the setup's profile chosen; a pairing step names the device to pair
  /// beside the window's Open button (opening a window stays the user's
  /// click).
  Future<void> _takeHandoff() async {
    if (!mounted) return;
    final handoff = context.read<TomSecretsSetupHandoffs?>()?.take(
      TomSecretsSetupScreen.pairing,
    );
    if (handoff == null) return;
    if (handoff.action == TomSecretsSetupHandoff.profile) {
      final name = handoff.first(const ['host', 'device', 'server']);
      final device = _model.devices
          .where((d) => d.device == name && !d.isRevoked)
          .firstOrNull;
      if (device != null) {
        final profile = handoff.values['securityProfile'];
        await _securityProfile(
          device,
          profile: _securityProfiles.contains(profile) ? profile : null,
        );
        return;
      }
    }
    final device = handoff.first(const ['device', 'host', 'server']);
    if (device != null) setState(() => _setupDevice = device);
  }

  /// The security profiles a device may have (protocol.md 6.12).
  static const _securityProfiles = {
    'production',
    'dev-server',
    'dev-workstation',
  };

  late final TomSecretsServiceConnection _connection;
  final Set<String> _doneSeen = {};
  final Set<String> _compromiseSeen = {};

  /// [error] (a refusal described) or [notice] shown, the other cleared;
  /// neither: both cleared.
  void _say({TomSecretsTextRef? error, TomSecretsTextRef? notice}) {
    if (!mounted) return;
    setState(() {
      _error = error;
      _notice = notice;
    });
  }

  /// A device change carried out (`device_change` `done`): the records are
  /// read again, and the waiting message goes.
  void _outcomes() {
    for (final MapEntry(:key, :value)
        in _connection.deviceChangeOutcomes.entries) {
      final id = '${value['changeId']}';
      if (value['state'] != 'done' || !_doneSeen.add(id)) continue;
      _say();
      unawaited(_loadDevices());
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          TomSnackBar(
            tomId: 'pairing.devices.changeDoneMessage',
            scope: widget.constructionScope,
            params: {
              'device': key,
              'action': '${value['action']}',
              'approver': '${value['approver']}',
              'count': (value['rewritten'] as List? ?? const []).length,
            },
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
        _say();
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

  /// Reads the device records; [refresh] (the section's reload) has the
  /// service refresh its stores first, the primary holding them.
  Future<void> _loadDevices({bool refresh = false}) async {
    try {
      if (refresh) {
        await _model.reloadDevices();
        // Read again as asked: an earlier refusal is no longer the state.
        _say();
      } else {
        await _model.loadDevices();
      }
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _open() async {
    _say();
    if (_setupDevice != null) setState(() => _setupDevice = null);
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
      _say(error: tomSecretsDescribeAdminError(e));
    } on Object catch (e) {
      _say(
        notice: tomSecretsRef(
          'pairing.window.openFailedMessage',
          params: {'error': '$e'},
        ),
      );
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
  Widget buildContent(BuildContext context) => ListView(
    key: const Key('tsm-pairing'),
    padding: EdgeInsets.all(TomSecretsSpacing.m),
    children: [
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 820,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _pairSection(context),
              _devicesSection(context),
              TomSecretsServerGroupsSection(),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _pairSection(BuildContext context) {
    final theme = Theme.of(context);
    final m = _model;
    return TomSecretsSection(
      title: TomCtr.text(
        TomCtr.resolvePath('pairing.window.pairSection', TomScope.current),
        'title',
      ),
      icon: Icons.devices_other_rounded,
      children: [
        TomText(
          tomId: 'pairing.window.explanationText',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (_setupDevice != null &&
            m.stage != TomSecretsPairingStage.waiting &&
            m.stage != TomSecretsPairingStage.choosing)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
            child: TomText(
              tomId: 'pairing.window.setupDeviceText',
              key: const Key('tsm-pair-setup-device'),
              params: {'device': _setupDevice!},
            ),
          ),
        ..._realmRow(context),
        if (m.stage == TomSecretsPairingStage.idle ||
            m.stage == TomSecretsPairingStage.paired ||
            m.stage == TomSecretsPairingStage.failed)
          _relayChooser(context),
        if (m.stage == TomSecretsPairingStage.idle ||
            m.stage == TomSecretsPairingStage.paired ||
            m.stage == TomSecretsPairingStage.failed)
          Align(
            alignment: Alignment.centerLeft,
            child: TomFilledButton(
              tomId: 'pairing.window.openButton',
              key: const Key('tsm-pair-open'),
              icon: const Icon(Icons.wifi_tethering),
              onPressed: _actions.trigger('pairing.window.openButton', _open),
            ),
          ),
        if (m.stage == TomSecretsPairingStage.waiting) _waiting(context),
        if (m.stage == TomSecretsPairingStage.choosing) _choosing(context),
        if (m.stage == TomSecretsPairingStage.sending)
          Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.s),
            child: TomText(tomId: 'pairing.window.sendingText'),
          ),
        if (m.message != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: Text(
              tomSecretsText(m.message!),
              key: const Key('tsm-pair-message'),
              style: TextStyle(
                color: m.stage == TomSecretsPairingStage.failed
                    ? theme.colorScheme.error
                    : null,
              ),
            ),
          ),
        if (_error != null || _notice != null)
          TomSecretsErrorText(
            tomSecretsText((_error ?? _notice)!),
            textKey: const Key('tsm-pair-error'),
          ),
      ],
    );
  }

  /// **[D]** The realm the window gives from (protocol.md 6.15, 9.8), the
  /// client-admin choice of a realm on a tsm server, "Join another realm"
  /// and, in a further realm, "Leave this realm".
  List<Widget> _realmRow(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final m = _model;
    final realm = c.realmNamed(c.realmName);
    final idle =
        m.stage == TomSecretsPairingStage.idle ||
        m.stage == TomSecretsPairingStage.paired ||
        m.stage == TomSecretsPairingStage.failed;
    return [
      if (c.hasRealms)
        Padding(
          padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
          child: Row(
            children: [
              TomSecretsRealmLabel(c.realmName),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                child: TomText(
                  tomId: 'realms.pairing.realmText',
                  key: const Key('tsm-pair-realm'),
                  params: {'realm': c.realmName},
                ),
              ),
            ],
          ),
        ),
      if (realm?.kind == 'tsm' && idle)
        TomCheckboxListTile(
          tomId: 'realms.pairing.adminCheckbox',
          key: const Key('tsm-pair-store-admin'),
          contentPadding: EdgeInsets.zero,
          value: m.storeAdmin,
          onChanged: (v) => setState(() => m.storeAdmin = v ?? false),
        ),
      if (idle)
        Padding(
          padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
          child: Wrap(
            spacing: TomSecretsSpacing.s,
            children: [
              TomOutlinedButton(
                tomId: 'realms.pairing.joinButton',
                key: const Key('tsm-pair-join-realm'),
                icon: const Icon(Icons.person_add_alt_1_outlined),
                onPressed: _actions.trigger(
                  'realms.pairing.joinButton',
                  () => tomSecretsAddRealmDialog(
                    context,
                    way: TomSecretsAddRealmWay.pair,
                  ),
                ),
              ),
              if (realm != null && !realm.isDefault)
                TomOutlinedButton(
                  tomId: 'realms.pairing.leaveButton',
                  key: const Key('tsm-pair-leave-realm'),
                  params: {'realm': realm.name},
                  icon: const Icon(Icons.logout_rounded),
                  onPressed: _actions.trigger(
                    'realms.pairing.leaveButton',
                    () => tomSecretsRemoveRealmDialog(
                      context,
                      realm.name,
                      leave: true,
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];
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
          TomText(tomId: 'pairing.window.relayText'),
          TomDropdownButton<String>(
            tomId: 'pairing.window.relaySelect',
            key: const Key('tsm-pair-relay'),
            value: relays.any((r) => r.text == current) ? current : '',
            items: [
              TomDropdownMenuItem(
                tomId: 'pairing.window.noRelayOption',
                value: '',
                child: TomText(tomId: 'pairing.window.noRelayOption'),
              ),
              // The relays by their names (data).
              for (final r in relays)
                DropdownMenuItem(value: r.text, child: Text(r.text)),
            ],
            onChanged: (v) => setState(() => _relayChoice = v ?? ''),
          ),
          if (relays.isEmpty)
            TomText(
              tomId: 'pairing.window.addRelaysText',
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
        TomText(
          tomId: 'pairing.waiting.typeCodeText',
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
          TomText(
            tomId: 'pairing.waiting.addressesText',
            params: {'addresses': m.listening},
            key: const Key('tsm-pair-addresses'),
          ),
        if (m.relay != null && m.relayProblem == null)
          TomText(
            tomId: 'pairing.waiting.relayText',
            params: {'relay': m.relay!.text, 'lan': m.listening.isNotEmpty},
            key: const Key('tsm-pair-relay-line'),
          ),
        if (m.relayProblem != null)
          TomText(
            tomId: 'pairing.waiting.relayProblemText',
            params: {
              'problem': tomSecretsText(m.relayProblem!),
              'lan': m.listening.isNotEmpty,
            },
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
                  child: TomText(
                    tomId: 'pairing.waiting.scanText',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        if (m.announced)
          TomText(
            tomId: 'pairing.waiting.announcedText',
            key: const Key('tsm-pair-announced'),
            style: theme.textTheme.bodySmall,
          ),
        TomText(
          tomId: 'pairing.waiting.countdownText',
          params: {
            'minutes': left.inMinutes,
            'seconds': (left.inSeconds % 60).toString().padLeft(2, '0'),
          },
          key: const Key('tsm-pair-countdown'),
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        TomText(
          tomId: 'pairing.waiting.firewallText',
          style: theme.textTheme.bodySmall,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TomTextButton(
            tomId: 'pairing.waiting.closeButton',
            key: const Key('tsm-pair-cancel'),
            onPressed: _actions.trigger(
              'pairing.waiting.closeButton',
              _model.close,
            ),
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
        TomText(
          tomId: 'pairing.choosing.receiverText',
          params: {'receiver': m.receiver, 'server': m.receiverIsServer},
          key: const Key('tsm-pair-receiver'),
          style: theme.textTheme.titleSmall,
        ),
        if (m.receiverIsServer) ...[
          TomText(
            tomId: 'pairing.choosing.serverText',
            params: {'keyFile': m.serverKeyFile},
            key: const Key('tsm-pair-server'),
            style: theme.textTheme.bodySmall,
          ),
          // A member of a server group (E1, protocol.md 6.28): its key
          // file is the group's.
          if (m.serverGroups.isNotEmpty)
            Wrap(
              spacing: TomSecretsSpacing.s,
              children: [
                TomChoiceChip(
                  tomId: 'pairing.choosing.noGroupChip',
                  key: const Key('tsm-pair-group-none'),
                  selected: m.serverGroup == null,
                  onSelected: (_) => unawaited(m.chooseServerGroup(null)),
                ),
                for (final g in m.serverGroups)
                  TomChoiceChip(
                    tomId: 'pairing.choosing.groupChip',
                    params: {'group': g},
                    key: Key('tsm-pair-group-$g'),
                    selected: m.serverGroup == g,
                    onSelected: (_) => unawaited(m.chooseServerGroup(g)),
                  ),
              ],
            ),
          // Its control location, never beside the primary (6.14); a
          // group's is the group's.
          if (m.serverGroup == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TomOutlinedButton(
                tomId: 'pairing.choosing.controlButton',
                params: {'chosen': m.serverControl != null},
                key: const Key('tsm-pair-control'),
                onPressed: _actions.trigger(
                  'pairing.choosing.controlButton',
                  () => unawaited(_chooseServerControl()),
                ),
              ),
            ),
        ],
        for (final c in m.choices)
          TomCheckboxListTile(
            tomId: 'pairing.choosing.vaultCheckbox',
            params: {
              'name': c.vault.name,
              'primary': c.vault.primary,
              'locator': c.vault.locator,
              'keyFile': c.vault.keyFile != null,
              'repositoryKey': c.vault.repositoryKey != null,
            },
            key: Key('tsm-pair-vault-${c.vault.name}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: c.chosen,
            onChanged:
                m.receiverIsServer && (c.vault.primary || m.serverGroup != null)
                ? null
                : (v) => m.toggle(c, v ?? false),
          ),
        if (m.configYaml != null && !m.receiverIsServer)
          TomCheckboxListTile(
            tomId: 'pairing.choosing.configCheckbox',
            key: const Key('tsm-pair-config'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: m.includeConfig,
            onChanged: (v) => setState(() => m.includeConfig = v ?? false),
          ),
        // A server's own token, one per machine (protocol.md 6.14), checked
        // before the bundle is sent.
        if (m.receiverIsServer && m.serverTokenRepositories.isNotEmpty) ...[
          SizedBox(height: TomSecretsSpacing.s),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TomOutlinedButton(
              tomId: 'pairing.choosing.serverTokenButton',
              params: {'chosen': m.serverToken != null},
              key: const Key('tsm-pair-server-token'),
              onPressed: m.serverControl == null
                  ? null
                  : _actions.trigger(
                      'pairing.choosing.serverTokenButton',
                      () => unawaited(_chooseServerToken()),
                    ),
            ),
          ),
        ],
        if (m.repositories.isNotEmpty &&
            (!m.receiverIsServer || m.serverGroup != null)) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'pairing.choosing.tokenText',
            style: theme.textTheme.bodySmall,
          ),
          for (final r in m.repositories)
            TomSecretsPasswordInput(
              tomId: 'pairing.choosing.tokenField',
              fieldKey: Key('tsm-pair-token-$r'),
              decoration: InputDecoration(
                labelText: TomCtr.text(
                  TomCtr.resolvePath(
                    'pairing.choosing.tokenField',
                    TomScope.current,
                  ),
                  'label',
                  {'repository': r},
                ),
              ),
              onChanged: (v) => m.tokens[r] = v,
            ),
        ],
        SizedBox(height: TomSecretsSpacing.m),
        Row(
          children: [
            TomFilledButton(
              tomId: 'pairing.choosing.pairButton',
              params: {'receiver': m.receiver},
              key: const Key('tsm-pair-confirm'),
              onPressed:
                  m.receiverIsServer &&
                      (m.serverKeyFile == null ||
                          (m.serverTokenRepositories.isNotEmpty &&
                              m.serverToken == null))
                  ? null
                  : _actions.trigger(
                      'pairing.choosing.pairButton',
                      () => unawaited(_confirmPairing()),
                    ),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomTextButton(
              tomId: 'pairing.choosing.declineButton',
              key: const Key('tsm-pair-decline'),
              onPressed: _actions.trigger(
                'pairing.choosing.declineButton',
                m.decline,
              ),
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
    // A date as the device line gives it (data); null: none.
    String? date(DateTime? at) =>
        at?.toLocal().toIso8601String().substring(0, 10);
    return TomSecretsSection(
      title: TomCtr.text(
        TomCtr.resolvePath('pairing.devices.devicesSection', TomScope.current),
        'title',
      ),
      icon: Icons.devices_rounded,
      trailing: TomIconButton(
        tomId: 'pairing.devices.reloadIconButton',
        iconSize: 18,
        icon: const Icon(Icons.refresh),
        onPressed: _actions.trigger(
          'pairing.devices.reloadIconButton',
          () => _loadDevices(refresh: true),
        ),
      ),
      children: [
        if (devices.isEmpty) ...[
          Padding(
            padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.m),
            child: TomText(tomId: 'pairing.devices.emptyText'),
          ),
          // Nothing paired yet: the setup assistant shows every way on
          // (tsm_next11b).
          Align(
            alignment: Alignment.centerLeft,
            child: TomTextButton(
              tomId: 'pairing.devices.setupAssistantButton',
              key: const Key('tsm-pairing-setup-assistant'),
              icon: const Icon(Icons.assistant_rounded),
              onPressed: _actions.trigger(
                'pairing.devices.setupAssistantButton',
                () => showTomSecretsSetupAssistant(
                  context,
                  readOnly: context.read<TomSecretsHost>().handheld,
                  canOpenScreens: false,
                ),
              ),
            ),
          ),
        ],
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
              title: TomText(
                tomId: 'pairing.devices.deviceText',
                params: {
                  'device': d.device,
                  'platform': switch (d.platform) {
                    final platform? => tomSecretsPlatformLabel(platform),
                    null => null,
                  },
                },
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              // A development profile shows (protocol.md 6.12): its name
              // (data).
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
                      tomSecretsText(tomSecretsHostStateText(state)),
                      key: Key('tsm-paired-state-${d.device}'),
                      style: state.degraded
                          ? TextStyle(
                              color: theme.colorScheme.error,
                              fontWeight: FontWeight.w600,
                            )
                          : null,
                    ),
                  // A group member replaced as cattle (protocol.md 6.28): no
                  // gap, the member that took its place.
                  if (_model.replacements[d.device] case final r?)
                    Text(
                      tomSecretsText(
                        tomSecretsReplacementText(
                          replacedBy: r.replacedBy,
                          replaces: r.replaces,
                        ),
                      ),
                      key: Key('tsm-paired-replaced-${d.device}'),
                    ),
                  // A server's identity protection and whether its
                  // admin-breach warning is acknowledged (protocol.md 6.11):
                  // flagged when not, or when only the user's account
                  // protects its key.
                  if (d.serverMode && !d.isRevoked)
                    _adminRiskLine(context, d),
                  // What the server lacks (tsm_vuln28): warnings only.
                  if (_model.hardeningWarnings[d.device] case final warnings?)
                    Text(
                      tomSecretsText(tomSecretsHardeningWarningText(warnings)),
                      key: Key('tsm-paired-hardening-${d.device}'),
                      style: TextStyle(color: theme.colorScheme.tertiary),
                    ),
                  TomText(
                    tomId: 'pairing.devices.detailsText',
                    params: {
                      'paired': date(d.paired),
                      'pairedBy': d.pairedBy,
                      'keys': d.keyIds,
                      'approverKey': d.approverKeyId != null,
                      'approverKeySince': date(d.approverKeySince),
                      'linkKeySince': date(d.linkKeySince),
                      'gitHub': d.githubAuth?.name ?? 'none',
                      'tokenUntil': date(d.githubTokenExpires),
                      'isRevoked': d.isRevoked,
                      'revoked': date(d.revoked),
                      'revokedBy': d.revocation?['approver'],
                      'compromised': d.compromised != null,
                      'noDeviceKey': !d.isRevoked && d.outerKey == null,
                      'deviceKey': _deviceKeyId(d),
                      'pending': switch (outcomes[d.device]) {
                        final o? when o['state'] == 'pending' =>
                          '${o['action']}',
                        _ => null,
                      },
                      'refused': switch (outcomes[d.device]) {
                        final o? when o['state'] == 'refused' =>
                          '${o['action']}',
                        _ => null,
                      },
                      // What that machine's `tsm status` and Status show.
                      'words': _serviceWords(d),
                      'addresses': d.addresses,
                      'labels': d.labels,
                      // A server in server mode: what its key file gives it.
                      'serverMode': !d.serverMode || d.isRevoked
                          ? 'none'
                          : switch (_model.serversVaults[d.device]) {
                              null => 'unknown',
                              final v when v.version == null => 'noKeyFile',
                              _ => 'serves',
                            },
                      'served': _model.serversVaults[d.device]?.served,
                      // Read-only (protocol.md 6.14), with its relays.
                      'readOnly':
                          d.serverMode &&
                          (_model.serversVaults[d.device]?.readOnly ?? false),
                      'relays': _model.serversVaults[d.device]?.relays,
                      // Its own token (protocol.md 6.14), never the token.
                      'serverToken':
                          d.serverMode &&
                              (_model.serversVaults[d.device]?.hasToken ??
                                  false)
                          ? 'tsm-${d.device}'
                          : null,
                      'serverTokenUntil': date(
                        _model.serversVaults[d.device]?.tokenExpires,
                      ),
                      // Moved into server mode while it held the primary:
                      // its keys are to be rotated once it switched.
                      'heldPrimary': d.isRevoked ? null : date(d.heldPrimary),
                      // Where its control files are (protocol.md 6.14).
                      'control': d.serverMode && !d.isRevoked
                          ? d.control
                          : null,
                      'besidePrimary':
                          d.serverMode &&
                          !d.isRevoked &&
                          d.effectiveLayout ==
                              TomSecretsServerLayout.besidePrimary,
                      'layout': d.serverMode ? d.effectiveLayout?.label : null,
                      'moving': d.serverMode && d.controlMovedFrom != null,
                    },
                  ),
                  // Its actions under the line: they never crowd it out.
                  Wrap(
                    children: [
                      tomSecretsGraded(
                        tomSecretsId('pairing.devices.copyIconButton'),
                        context,
                        () => TomSecretsCopyButton(
                          key: Key('tsm-paired-copy-${d.device}'),
                          tooltip: TomCtr.text(
                            TomCtr.resolvePath(
                              tomSecretsId('pairing.devices.copyIconButton'),
                              TomScope.current,
                            ),
                            'tooltip',
                          ),
                        ),
                      ),
                      // [D] A device that left the realm: its own revocation
                      // waits for an approver's (protocol.md 6.15).
                      if (tomSecretsLeftRealm(d))
                        TomFilledButton(
                          tomId: 'realms.pairing.confirmLeftButton',
                          key: Key('tsm-paired-confirm-left-${d.device}'),
                          params: {'device': d.device},
                          onPressed: _actions.trigger(
                            'realms.pairing.confirmLeftButton',
                            () => _change(d, 'revoke'),
                          ),
                        ),
                      if (d.isRevoked)
                        TomTextButton(
                          tomId: 'pairing.devices.forgetButton',
                          key: Key('tsm-paired-forget-${d.device}'),
                          onPressed: _actions.trigger(
                            'pairing.devices.forgetButton',
                            () => _forget(d),
                          ),
                        ),
                      if (d.compromised == null)
                        TomTextButton(
                          tomId: 'pairing.devices.compromisedButton',
                          key: Key('tsm-paired-compromised-${d.device}'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          onPressed: _actions.trigger(
                            'pairing.devices.compromisedButton',
                            () => _compromised(d),
                          ),
                        ),
                      if (!d.isRevoked) ...[
                        TomTextButton(
                          tomId: 'pairing.devices.grantsButton',
                          key: Key('tsm-paired-grants-${d.device}'),
                          onPressed: _actions.trigger(
                            'pairing.devices.grantsButton',
                            () => _grants(d),
                          ),
                        ),
                        TomTextButton(
                          tomId: 'pairing.devices.labelsButton',
                          key: Key('tsm-paired-labels-${d.device}'),
                          onPressed: _actions.trigger(
                            'pairing.devices.labelsButton',
                            () => _labels(d),
                          ),
                        ),
                        if (_model.serversVaults.containsKey(d.device))
                          TomTextButton(
                            tomId: 'pairing.devices.vaultsButton',
                            key: Key('tsm-paired-vaults-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.vaultsButton',
                              () => _serverVaults(d),
                            ),
                          ),
                        TomTextButton(
                          tomId: 'pairing.devices.securityProfileButton',
                          key: Key('tsm-paired-security-${d.device}'),
                          onPressed: _actions.trigger(
                            'pairing.devices.securityProfileButton',
                            () => _securityProfile(d),
                          ),
                        ),
                        if (d.serverMode &&
                            d.control != null &&
                            _model.serversVaults.containsKey(d.device))
                          TomTextButton(
                            tomId: 'pairing.devices.tokenButton',
                            params: {
                              'has':
                                  _model.serversVaults[d.device]?.hasToken ??
                                  false,
                            },
                            key: Key('tsm-paired-token-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.tokenButton',
                              () => _serverToken(d.device),
                            ),
                          ),
                        if (d.serverMode &&
                            _model.serversVaults.containsKey(d.device))
                          TomTextButton(
                            tomId: 'pairing.devices.readOnlyButton',
                            key: Key('tsm-paired-read-only-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.readOnlyButton',
                              () => _readOnly(d),
                            ),
                          ),
                        if (d.serverMode &&
                            _model.serversVaults.containsKey(d.device))
                          TomTextButton(
                            tomId: 'pairing.devices.controlButton',
                            key: Key('tsm-paired-control-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.controlButton',
                              () => _moveControl(d),
                            ),
                          ),
                        if (!d.serverMode && d.outerKey != null)
                          TomTextButton(
                            tomId: 'pairing.devices.makeServerButton',
                            key: Key('tsm-paired-make-server-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.makeServerButton',
                              () => _makeServer(d),
                            ),
                          ),
                        if (d.heldPrimary != null)
                          TomTextButton(
                            tomId: 'pairing.devices.rotatePrimaryButton',
                            key: Key('tsm-paired-rotate-primary-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.rotatePrimaryButton',
                              _rotatePrimary,
                            ),
                          ),
                        if (approvedFor.contains(d.device))
                          TomTextButton(
                            tomId: 'pairing.devices.settingsButton',
                            key: Key('tsm-paired-settings-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.settingsButton',
                              () => tomSecretsHostSettingsDialog(
                                context,
                                _model.connection,
                                d.device,
                              ),
                            ),
                          ),
                        if (d.outerKey == null)
                          TomTextButton(
                            tomId: 'pairing.devices.deviceKeyButton',
                            key: Key('tsm-paired-slot-${d.device}'),
                            onPressed: _actions.trigger(
                              'pairing.devices.deviceKeyButton',
                              () => _setDeviceKey(d),
                            ),
                          ),
                        TomTextButton(
                          tomId: 'pairing.devices.revokeButton',
                          key: Key('tsm-paired-revoke-${d.device}'),
                          onPressed: _actions.trigger(
                            'pairing.devices.revokeButton',
                            () => _revoke(d),
                          ),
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
  /// The server [d]'s identity protection, red with its reason when its
  /// admin-breach warning is not acknowledged or only the user's account
  /// protects its key.
  Widget _adminRiskLine(BuildContext context, TomSecretsDeviceRecord d) {
    final level = TomSecretsIdentityProtection.of(d.identityProtection);
    final weak = level?.weak ?? false;
    final ack = d.adminRisk;
    final reason = tomSecretsAdminRiskRaised(
      ack,
      vaults: [for (final v in ack?['vaults'] as List? ?? const []) '$v'],
      protection: level ?? TomSecretsIdentityProtection.system,
    );
    final flagged = weak || reason != null;
    return TomText(
      tomId: 'adminRisk.serverText',
      key: Key('tsm-paired-admin-risk-${d.device}'),
      params: {'level': level?.id, 'weak': weak, 'reason': reason},
      style: flagged
          ? TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.w600,
            )
          : null,
    );
  }

  Future<void> _grants(TomSecretsDeviceRecord d) => TomDialogs.showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      key: Key('tsm-device-grants-${d.device}'),
      child: Scaffold(
        appBar: AppBar(
          title: TomText(
            tomId: 'pairing.grants.titleText',
            params: {'device': d.device},
          ),
        ),
        body: ChangeNotifierProvider.value(
          value: _model.connection,
          child: TomSecretsGrantsView(host: d.device),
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
    final names = await TomDialogs.showDialog<List<String>>(
      context: context,
      builder: (context) {
        final scope = ScopeCapture();
        return StatefulBuilder(
          builder: scope.wrap2((BuildContext context, StateSetter setDialog) {
            final actions = TomSecretsActions();
            return TomAlertDialog(
              tomId: 'pairing.serverVaults.vaultsDialog',
              params: {'device': d.device},
              key: const Key('tsm-server-vaults'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TomText(tomId: 'pairing.serverVaults.explanationText'),
                    SizedBox(height: TomSecretsSpacing.s),
                    for (final name in current.available)
                      TomCheckboxListTile(
                        tomId: 'pairing.serverVaults.vaultCheckbox',
                        params: {'name': name},
                        key: Key('tsm-server-vault-$name'),
                        dense: true,
                        value: chosen.contains(name),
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
                TomTextButton(
                  tomId: 'common.cancelButton',
                  onPressed: actions.trigger(
                    'common.cancelButton',
                    () => Navigator.of(context).pop(),
                  ),
                ),
                TomFilledButton(
                  tomId: 'common.saveButton',
                  key: const Key('tsm-server-vaults-save'),
                  onPressed: actions.trigger(
                    'common.saveButton',
                    () => Navigator.of(context).pop([
                      for (final n in current.available)
                        if (chosen.contains(n)) n,
                    ]),
                  ),
                ),
              ],
            );
          }),
        );
      },
    );
    if (names == null || !mounted) return;
    // More vaults than acknowledged (protocol.md 6.11): asked again.
    Map<String, Object?>? ack;
    if (_adminRiskRaised(d, names) != null) {
      ack = await _adminRisk(d, names);
      if (ack == null) return;
    }
    try {
      await _model.setServerVaults(d.device, names);
      if (ack != null) await _model.acknowledgeAdminRisk(d.device, ack);
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  /// The admin-breach warning for the server [d] serving [vaults], its
  /// level as its record says; answers the acknowledgement, or null.
  Future<Map<String, Object?>?> _adminRisk(
    TomSecretsDeviceRecord d,
    List<String> vaults,
  ) {
    final level = TomSecretsIdentityProtection.of(d.identityProtection);
    return tomSecretsAcknowledgeAdminRisk(
      context,
      warning: TomSecretsAdminRiskWarning(
        host: d.device,
        vaults: vaults,
        protection: level ?? TomSecretsIdentityProtection.system,
        hardening: _model.hardeningWarnings[d.device] ?? const [],
      ),
      levelKnown: level != null,
      by: _acknowledgedBy(),
    );
  }

  /// Why the server [d]'s acknowledgement does not cover [vaults] at its
  /// reported level, or null.
  String? _adminRiskRaised(TomSecretsDeviceRecord d, List<String> vaults) =>
      tomSecretsAdminRiskRaised(
        d.adminRisk,
        vaults: vaults,
        protection:
            TomSecretsIdentityProtection.of(d.identityProtection) ??
            TomSecretsIdentityProtection.system,
      );

  /// Who acknowledges: this device.
  String _acknowledgedBy() =>
      '${context.read<TomSecretsServiceConnection>().report['host'] ?? 'this device'}';

  /// "Pair" for a server ("This is a server"): what root on it reads,
  /// acknowledged before the pairing goes on (protocol.md 6.11).
  Future<void> _confirmPairing() async {
    final m = _model;
    if (m.receiverIsServer) {
      final ack = await tomSecretsAcknowledgeAdminRisk(
        context,
        warning: TomSecretsAdminRiskWarning(
          host: m.receiver ?? '',
          vaults: [
            for (final c in m.choices)
              if (c.chosen && !c.vault.primary) c.vault.name,
          ],
          protection: TomSecretsIdentityProtection.system,
        ),
        levelKnown: false,
        by: _acknowledgedBy(),
      );
      if (ack == null) return;
      m.serverAdminRisk = ack;
    }
    m.confirm();
  }

  /// "Make it a server…" on a device paired before server mode, which holds
  /// the primary (protocol.md 6.11): the vaults it serves chosen out of the
  /// primary's list, its key file written and its grants moved into it
  /// (`host.serverMode`); then what is left to do: `tsm server switch` on
  /// the server, and the primary's keys rotated, since it held them.
  Future<void> _makeServer(TomSecretsDeviceRecord d) async {
    final available = context.read<TomSecretsSession>().listedVaultNames;
    final chosen = <String>{};
    final names = await TomDialogs.showDialog<List<String>>(
      context: context,
      builder: (context) {
        final scope = ScopeCapture();
        return StatefulBuilder(
          builder: scope.wrap2((BuildContext context, StateSetter setDialog) {
            final actions = TomSecretsActions();
            return TomAlertDialog(
              tomId: 'pairing.makeServer.makeServerDialog',
              params: {'device': d.device},
              key: const Key('tsm-make-server'),
              content: SizedBox(
                width: 520,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TomText(
                      tomId: 'pairing.makeServer.explanationText',
                      params: {'device': d.device},
                    ),
                    SizedBox(height: TomSecretsSpacing.s),
                    if (available.isEmpty)
                      TomText(tomId: 'pairing.makeServer.noVaultText'),
                    for (final name in available)
                      TomCheckboxListTile(
                        tomId: 'pairing.makeServer.vaultCheckbox',
                        params: {'name': name},
                        key: Key('tsm-make-server-vault-$name'),
                        dense: true,
                        value: chosen.contains(name),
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
                TomTextButton(
                  tomId: 'common.cancelButton',
                  onPressed: actions.trigger(
                    'common.cancelButton',
                    () => Navigator.of(context).pop(),
                  ),
                ),
                TomFilledButton(
                  tomId: 'pairing.makeServer.makeButton',
                  key: const Key('tsm-make-server-go'),
                  onPressed: actions.trigger(
                    'pairing.makeServer.makeButton',
                    () => Navigator.of(context).pop([
                      for (final n in available)
                        if (chosen.contains(n)) n,
                    ]),
                  ),
                ),
              ],
            );
          }),
        );
      },
    );
    if (names == null || !mounted) return;
    // What root on it reads (protocol.md 6.11), acknowledged first.
    final ack = await _adminRisk(d, names);
    if (ack == null || !mounted) return;
    // Its control location (protocol.md 6.14), never beside the primary.
    final control = await showTomSecretsControlLocationDialog(
      context,
      appRepositories: TomSecretsServiceAppRepositories(
        context.read<TomSecretsServiceConnection>(),
      ),
      device: d.device,
      repositories: context.read<TomSecretsSession>().listedVaultRepositories,
    );
    if (control == null) return;
    try {
      await _model.makeServer(d.device, names, control: control);
      await _model.acknowledgeAdminRisk(d.device, ack);
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
      return;
    }
    // Its own token (protocol.md 6.14): one per server machine.
    if (mounted) await _serverToken(d.device);
    if (!mounted) return;
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'pairing.serverMade.madeDialog',
          params: {'device': d.device},
          key: const Key('tsm-server-made'),
          content: SizedBox(
            width: 520,
            child: TomSelectableText(
              tomId: 'pairing.serverMade.switchText',
              params: {'device': d.device, 'vaults': names},
            ),
          ),
          actions: [
            TomFilledButton(
              tomId: 'common.okButton',
              onPressed: actions.trigger(
                'common.okButton',
                () => Navigator.of(context).pop(),
              ),
            ),
          ],
        );
      },
    );
  }

  /// The server being paired gets its own token: checked by the service
  /// (`host.token.set` with `check`), sent in the bundle, kept in its key
  /// file once it paired (protocol.md 6.14).
  Future<void> _chooseServerToken() async {
    final receiver = _model.receiver;
    if (receiver == null) return;
    final repositories = _model.serverTokenRepositories;
    final chosen = await showTomSecretsServerTokenDialog(
      context,
      host: receiver,
      repositories: repositories,
      readOnly: true,
      keep: (token, allowWrite) => tomSecretsKeepServerToken(
        _model.connection,
        receiver,
        token,
        allowWrite: allowWrite,
        check: true,
        repositories: repositories,
        readOnly: true,
      ),
    );
    if (chosen != null) {
      _model.chooseServerToken(chosen.token, allowWrite: chosen.allowWrite);
    }
  }

  /// "Renew its token…" on a server (and after "Make it a server…"): the
  /// guide to its own token, checked and kept in its key file
  /// (`host.token.set`, protocol.md 6.14).
  Future<void> _serverToken(String host) async {
    final ({List<String> repositories, bool readOnly}) target;
    try {
      target = await tomSecretsServerTokenTarget(_model.connection, host);
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
      return;
    }
    if (!mounted) return;
    final chosen = await showTomSecretsServerTokenDialog(
      context,
      host: host,
      repositories: target.repositories,
      readOnly: target.readOnly,
      keep: (token, allowWrite) => tomSecretsKeepServerToken(
        _model.connection,
        host,
        token,
        allowWrite: allowWrite,
      ),
    );
    if (chosen != null) await _model.loadDevices();
  }

  /// Chooses the control location of the server being paired (protocol.md
  /// 6.14).
  Future<void> _chooseServerControl() async {
    final receiver = _model.receiver;
    if (receiver == null) return;
    final choice = await showTomSecretsControlLocationDialog(
      context,
      appRepositories: TomSecretsServiceAppRepositories(
        context.read<TomSecretsServiceConnection>(),
      ),
      device: receiver,
      repositories: _model.vaultRepositories,
    );
    if (choice != null) _model.chooseServerControl(choice);
  }

  /// "Control location…" on a server (protocol.md 6.14): where its control
  /// files are, and a move to another place; then the compaction of the
  /// primary's repository offered, whose history still holds the old files.
  Future<void> _moveControl(TomSecretsDeviceRecord d) async {
    final choice = await showTomSecretsControlLocationDialog(
      context,
      appRepositories: TomSecretsServiceAppRepositories(
        context.read<TomSecretsServiceConnection>(),
      ),
      device: d.device,
      repositories: context.read<TomSecretsSession>().listedVaultRepositories,
      current: d.control,
    );
    if (choice == null) return;
    try {
      await _model.moveControl(d.device, choice);
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
      return;
    }
    if (!mounted) return;
    final next = await TomDialogs.showDialog<String>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'pairing.controlMoved.movedDialog',
          params: {'device': d.device, 'control': choice.control},
          key: const Key('tsm-control-moved'),
          content: SizedBox(
            width: 520,
            child: TomText(
              tomId: 'pairing.controlMoved.movedText',
              params: {'device': d.device, 'wasBeside': d.control == null},
            ),
          ),
          actions: [
            TomTextButton(
              tomId: 'common.closeButton',
              key: const Key('tsm-control-moved-close'),
              onPressed: actions.trigger(
                'common.closeButton',
                () => Navigator.of(context).pop('close'),
              ),
            ),
            // A server moved off the primary's repository is offered the
            // read-only switch (protocol.md 6.14).
            if (!(_model.serversVaults[d.device]?.readOnly ?? true))
              TomTextButton(
                tomId: 'pairing.controlMoved.readOnlyButton',
                key: const Key('tsm-control-moved-read-only'),
                onPressed: actions.trigger(
                  'pairing.controlMoved.readOnlyButton',
                  () => Navigator.of(context).pop('readOnly'),
                ),
              ),
            if (d.control == null &&
                context.read<TomSecretsSession>().primaryRepository != null)
              TomFilledButton(
                tomId: 'pairing.controlMoved.compactButton',
                key: const Key('tsm-control-moved-compact'),
                onPressed: actions.trigger(
                  'pairing.controlMoved.compactButton',
                  () => Navigator.of(context).pop('compact'),
                ),
              ),
          ],
        );
      },
    );
    if (next == 'readOnly' && mounted) {
      final now = _model.deviceRecord(d.device);
      if (now != null) await _readOnly(now);
      return;
    }
    if (next != 'compact' || !mounted) return;
    final repository = context.read<TomSecretsSession>().primaryRepository;
    if (repository == null) return;
    try {
      await _model.compactPrimary(repository);
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  /// "Read-only…" on a server (protocol.md 6.14): whether it writes to no
  /// repository, and the relay servers it sends its waiting requests and
  /// audit through (those of this device's relays it keeps an instance
  /// token for).
  Future<void> _readOnly(TomSecretsDeviceRecord d) async {
    final current = _model.serversVaults[d.device];
    if (current == null) return;
    final known = [
      for (final r in _relays.relays)
        if (r.text.startsWith('tsm:')) r,
    ];
    Map<TomSecretsRelayId, bool> kept;
    try {
      kept = await tomSecretsRelayTokensKept(_model.connection, known);
    } on TomSecretsAdminException {
      kept = const {};
    }
    if (!mounted) return;
    final offered = [
      for (final r in known)
        if (kept[r] ?? false) r.text,
    ];
    var readOnly = current.readOnly;
    final chosen = {...current.relays};
    final answer = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final scope = ScopeCapture();
        return StatefulBuilder(
          builder: scope.wrap2((BuildContext context, StateSetter setDialog) {
            final actions = TomSecretsActions();
            return TomAlertDialog(
              tomId: 'pairing.readOnly.readOnlyDialog',
              params: {'device': d.device},
              key: const Key('tsm-read-only'),
              content: SizedBox(
                width: 520,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TomText(
                      tomId: 'pairing.readOnly.explanationText',
                      params: {'device': d.device},
                    ),
                    TomCheckboxListTile(
                      tomId: 'pairing.readOnly.readOnlyCheckbox',
                      key: const Key('tsm-read-only-on'),
                      dense: true,
                      value: readOnly,
                      onChanged: (on) =>
                          setDialog(() => readOnly = on ?? false),
                    ),
                    if (readOnly) ...[
                      TomText(tomId: 'pairing.readOnly.relaysText'),
                      if (offered.isEmpty)
                        TomText(
                          tomId: 'pairing.readOnly.noRelayText',
                          key: const Key('tsm-read-only-no-relay'),
                        ),
                      for (final r in offered)
                        TomCheckboxListTile(
                          tomId: 'pairing.readOnly.relayCheckbox',
                          params: {'relay': r},
                          key: Key('tsm-read-only-relay-$r'),
                          dense: true,
                          value: chosen.contains(r),
                          onChanged: (on) => setDialog(() {
                            if (on ?? false) {
                              chosen.add(r);
                            } else {
                              chosen.remove(r);
                            }
                          }),
                        ),
                    ],
                  ],
                ),
              ),
              actions: [
                TomTextButton(
                  tomId: 'common.cancelButton',
                  onPressed: actions.trigger(
                    'common.cancelButton',
                    () => Navigator.of(context).pop(false),
                  ),
                ),
                TomFilledButton(
                  tomId: 'common.saveButton',
                  key: const Key('tsm-read-only-save'),
                  onPressed: actions.trigger(
                    'common.saveButton',
                    () => Navigator.of(context).pop(true),
                  ),
                ),
              ],
            );
          }),
        );
      },
    );
    if (answer != true) return;
    try {
      await _model.setServerReadOnly(
        d.device,
        readOnly: readOnly,
        relays: [
          for (final r in offered)
            if (readOnly && chosen.contains(r)) r,
        ],
      );
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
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
  /// [profile], when given, is chosen in the dialog (the setup
  /// assistant's).
  Future<void> _securityProfile(
    TomSecretsDeviceRecord d, {
    String? profile,
  }) async {
    final answer =
        await TomDialogs.showDialog<({String profile, String password})>(
          context: context,
          builder: (_) => _SecurityProfileDialog(
            device: d.device,
            profile: profile ?? _model.profileOf(d.device),
          ),
        );
    if (answer == null || !mounted) return;
    // A server (protocol.md 6.11): what root on it reads, acknowledged
    // with the profile it gets.
    Map<String, Object?>? ack;
    if (d.serverMode && !d.isRevoked) {
      ack = await _adminRisk(
        d,
        _model.serversVaults[d.device]?.served ??
            [for (final v in d.adminRisk?['vaults'] as List? ?? const []) '$v'],
      );
      if (ack == null) return;
    }
    try {
      await _model.setProfile(
        d.device,
        answer.profile,
        password: answer.profile == 'production' ? null : answer.password,
      );
      if (ack != null) await _model.acknowledgeAdminRisk(d.device, ack);
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  /// The labels of [d] (comma-separated), which the grant filters select
  /// devices by.
  Future<void> _labels(TomSecretsDeviceRecord d) async {
    final text = await tomSecretsAskText(
      context,
      dialogId: tomSecretsId('pairing.labels.labelsDialog'),
      params: {'device': d.device},
      fieldId: tomSecretsId('pairing.labels.labelsField'),
      goId: tomSecretsId('common.saveButton'),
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
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  Future<void> _revoke(TomSecretsDeviceRecord d) async {
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'pairing.revoke.revokeDialog',
          params: {'device': d.device},
          key: const Key('tsm-paired-revoke'),
          content: SizedBox(
            width: 520,
            child: TomText(
              tomId: 'pairing.revoke.revokeText',
              params: {
                'keys': d.keyIds,
                'advice': tomSecretsText(
                  tomSecretsLostDeviceGitHubAdvice(
                    d.githubAuth,
                    serverToken:
                        _model.serversVaults[d.device]?.hasToken ?? false
                        ? 'tsm-${d.device}'
                        : null,
                  ),
                ),
              },
              key: const Key('tsm-paired-revoke-text'),
            ),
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
              tomId: 'pairing.revoke.revokeButton',
              key: const Key('tsm-paired-revoke-go'),
              onPressed: actions.trigger(
                'pairing.revoke.revokeButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true) return;
    await _change(d, 'revoke');
    if (mounted) await _alsoInOtherRealms(d.device, compromised: false);
  }

  /// **[D]** "Also in my other realms" (protocol.md 6.15): the realms this
  /// device is unlocked in (so an approver there) where [device] is paired
  /// and not revoked, offered to revoke it there too ([compromised]: to
  /// declare it compromised there, with each realm's master password).
  Future<void> _alsoInOtherRealms(
    String device, {
    required bool compromised,
  }) async {
    final c = _connection;
    final others = <String>[];
    for (final r in c.realms) {
      if (r.name == c.realmName || r.locked || r.serverMode) continue;
      try {
        final listed = await c.request('pair.list', {'realm': r.name});
        final devices = (listed['devices'] as List? ?? const []).cast<Map>();
        if (devices.any((m) => m['device'] == device && m['revoked'] == null)) {
          others.add(r.name);
        }
      } on TomSecretsAdminException {
        // Not readable now: not offered.
      }
    }
    if (others.isEmpty || !mounted) return;
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (_) => ChangeNotifierProvider.value(
        value: c,
        child: TomSecretsAlsoInRealmsDialog(
          device: device,
          realms: others,
          compromised: compromised,
        ),
      ),
    );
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
      if (outcome != null) _say(notice: outcome.pending);
      if (outcome != null && mounted) {
        await _alsoInOtherRealms(d.device, compromised: true);
      }
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  /// "Set its device key…" on a device whose record has none: the key that
  /// device's Status (or `tsm status --device-key`) shows, pasted, its id
  /// shown to compare; a device change approved like a revocation (the
  /// approver compares the id too), after which every vault with
  /// per-device keys is written again with its slot.
  Future<void> _setDeviceKey(TomSecretsDeviceRecord d) async {
    final key = await TomDialogs.showDialog<String>(
      context: context,
      builder: (context) => _DeviceKeyDialog(device: d.device),
    );
    if (key == null) return;
    await _change(d, 'slot', outerKey: key);
  }

  /// "Forget" on a revoked device: its record and pairing removed, a device
  /// change approved like a revocation.
  Future<void> _forget(TomSecretsDeviceRecord d) async {
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'pairing.forget.forgetDialog',
          params: {'device': d.device},
          key: const Key('tsm-paired-forget'),
          content: SizedBox(
            width: 480,
            child: TomText(tomId: 'pairing.forget.explanationText'),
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
              tomId: 'pairing.forget.forgetButton',
              key: const Key('tsm-paired-forget-go'),
              onPressed: actions.trigger(
                'pairing.forget.forgetButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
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
    try {
      final started = await _model.changeDevice(
        action,
        d.device,
        outerKey: outerKey,
      );
      if (started.state == 'pending') {
        _say(
          notice: tomSecretsRef(
            'pairing.devices.waitingMessage',
            params: {
              'approvers': started.approvers,
              'action': action,
              'device': d.device,
            },
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (e.details['reason'] == 'password_needed') {
        await _changeWithPassword(d, action, outerKey: outerKey);
        return;
      }
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }

  /// No other trusted device approves the change: the master password does
  ///.
  Future<void> _changeWithPassword(
    TomSecretsDeviceRecord d,
    String action, {
    String? outerKey,
  }) async {
    final password = TextEditingController();
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        // The button that carries the change out, by what it does.
        final goId = switch (action) {
          'revoke' => tomSecretsId('pairing.password.revokeButton'),
          'slot' => tomSecretsId('pairing.password.setButton'),
          _ => tomSecretsId('pairing.password.forgetButton'),
        };
        return TomAlertDialog(
          tomId: 'pairing.password.passwordDialog',
          params: {'device': d.device, 'action': action},
          key: const Key('tsm-paired-revoke-password'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TomText(tomId: 'pairing.password.explanationText'),
                if (action == 'slot')
                  if (tomSecretsDeviceKeyIdOf(outerKey) case final id?) ...[
                    SizedBox(height: TomSecretsSpacing.s),
                    TomText(
                      tomId: 'pairing.password.keyIdText',
                      params: {'id': id, 'device': d.device},
                      key: const Key('tsm-paired-revoke-password-key-id'),
                    ),
                  ],
                TomSecretsPasswordInput(
                  tomId: 'pairing.password.passwordField',
                  fieldKey: const Key('tsm-paired-revoke-password-field'),
                  controller: password,
                  autofocus: true,
                  onSubmitted: (_) => actions.trigger(
                    goId,
                    () => Navigator.pop(context, true),
                  )(),
                ),
              ],
            ),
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
              tomId: goId,
              key: const Key('tsm-paired-revoke-password-go'),
              onPressed: actions.trigger(
                goId,
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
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
      _say();
    } on TomSecretsAdminException catch (e) {
      _say(error: tomSecretsDescribeAdminError(e));
    }
  }
}

/// What cuts a lost device off GitHub, by how it reaches it
/// (part-key-rotation §3, DP-83): the advice, empty for a device that
/// reaches GitHub neither way.
///
/// A server with a token of its own ([serverToken], `tsm-<host>`,
/// protocol.md 6.14) names that token to delete.
TomSecretsTextRef tomSecretsLostDeviceGitHubAdvice(
  TomSecretsGitHubAuth? auth, {
  String? serverToken,
}) => tomSecretsRef(
  'pairing.revoke.gitHubAdviceMessage',
  params: {'auth': auth?.name ?? 'none', 'serverToken': serverToken},
);

/// A host's key file and store [state] (`hosts.state`, protocol.md 9.7) as
/// the device list says it: the key file (server mode) and each vault not
/// current with why and, served from a copy, that copy's time and age; the
/// vaults that are current counted; as of when it came when its link is
/// closed. [now] is the clock (tests).
TomSecretsTextRef tomSecretsHostStateText(
  TomSecretsHostState state, {
  DateTime? now,
}) {
  // What one key file or vault said, the parameters of the text: its
  // state, the reason, and the cached copy it is served from (its age
  // rendered under the current scope: this is called where it is shown).
  Map<String, Object?> said(Map<String, Object?> s) {
    final at = DateTime.tryParse('${s['fetchedAt'] ?? ''}')?.toLocal();
    return {
      'name': s['name'],
      'state': '${s['state']}',
      'reason': s['reason'],
      'copy': at == null
          ? null
          : {
              'time': tomSecretsClockTime(at),
              'age': tomSecretsText(tomSecretsAge(at, now: now)),
            },
    };
  }

  final current = state.stores.where((s) => s['state'] == 'current').length;
  return tomSecretsRef(
    'pairing.devices.hostStateMessage',
    params: {
      'keys': switch (state.hostKeys) {
        final keys? => said(keys),
        null => null,
      },
      'stores': [
        for (final s in state.stores)
          if (s['state'] != 'current') said(s),
      ],
      'current': current > 0 ? current : null,
      'all': current > 1 && current == state.stores.length,
      'noVaults': state.stores.isEmpty && state.hostKeys == null,
      'asOf': state.connected ? null : tomSecretsClockTime(state.received),
    },
  );
}

/// A server's hardening [warnings] (tsm_vuln28, the kinds of its audit's
/// `hardening` record) as the device list says them.
TomSecretsTextRef tomSecretsHardeningWarningText(List<String> warnings) =>
    tomSecretsRef(
      'pairing.devices.hardeningMessage',
      params: {'warnings': warnings},
    );

/// **[D]** A server group member replaced as cattle (protocol.md 6.28) as
/// the device list says it: the member that took its place, the member it
/// replaced.
TomSecretsTextRef tomSecretsReplacementText({
  String? replacedBy,
  String? replaces,
}) => tomSecretsRef(
  'pairing.devices.replacementMessage',
  params: {'replacedBy': replacedBy, 'replaces': replaces},
);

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
class _DeviceKeyDialog extends TomStatefulWidget {
  _DeviceKeyDialog({required this.device});

  final String device;

  @override
  State<_DeviceKeyDialog> createState() => _DeviceKeyDialogState();
}

class _DeviceKeyDialogState extends TomState<_DeviceKeyDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TextEditingController _field = TextEditingController();

  /// What was pasted is no device key.
  bool _notAKey = false;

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
      setState(() => _notAKey = true);
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget buildContent(BuildContext context) {
    final device = widget.device;
    return TomAlertDialog(
      tomId: 'pairing.deviceKey.deviceKeyDialog',
      params: {'device': device},
      key: const Key('tsm-paired-slot'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomText(
                tomId: 'pairing.deviceKey.explanationText',
                params: {'device': device},
              ),
              SizedBox(height: TomSecretsSpacing.s),
              TomTextField(
                tomId: 'pairing.deviceKey.keyField',
                key: const Key('tsm-paired-slot-field'),
                controller: _field,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  errorText: _notAKey
                      ? TomCtr.text(
                          TomCtr.resolvePath(
                            tomSecretsId('pairing.deviceKey.keyField'),
                            TomScope.current,
                          ),
                          'error.notAKey',
                        )
                      : null,
                  errorMaxLines: 3,
                ),
                onChanged: (_) => setState(() => _notAKey = false),
              ),
              if (_keyId case final id?) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomText(
                  tomId: 'pairing.deviceKey.keyIdText',
                  params: {'id': id, 'device': device},
                  key: const Key('tsm-paired-slot-key-id'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.pop(context),
          ),
        ),
        TomFilledButton(
          tomId: 'pairing.deviceKey.setButton',
          key: const Key('tsm-paired-slot-go'),
          onPressed: _actions.trigger('pairing.deviceKey.setButton', _submit),
        ),
      ],
    );
  }
}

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
class _SecurityProfileDialog extends TomStatefulWidget {
  _SecurityProfileDialog({required this.device, required this.profile});

  final String device;
  final String profile;

  @override
  State<_SecurityProfileDialog> createState() => _SecurityProfileDialogState();
}

class _SecurityProfileDialogState extends TomState<_SecurityProfileDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late String _chosen = widget.profile;
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'pairing.securityProfile.profileDialog',
    params: {'device': widget.device},
    key: const Key('tsm-security-profile'),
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
                // The profiles by their names (data), each with its
                // description.
                for (final (id, tomId) in [
                  (
                    'production',
                    tomSecretsId('pairing.securityProfile.productionRadio'),
                  ),
                  (
                    'dev-server',
                    tomSecretsId('pairing.securityProfile.devServerRadio'),
                  ),
                  (
                    'dev-workstation',
                    tomSecretsId('pairing.securityProfile.devWorkstationRadio'),
                  ),
                ])
                  TomRadioListTile<String>(
                    tomId: tomId,
                    params: {'profile': id},
                    key: Key('tsm-security-profile-$id'),
                    value: id,
                    dense: true,
                  ),
              ],
            ),
          ),
          if (_chosen != 'production') ...[
            SizedBox(height: TomSecretsSpacing.s),
            TomText(tomId: 'pairing.securityProfile.developmentText'),
            TomSecretsPasswordInput(
              tomId: 'pairing.securityProfile.passwordField',
              fieldKey: const Key('tsm-security-profile-password'),
              controller: _password,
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
        tomId: 'pairing.securityProfile.setButton',
        key: const Key('tsm-security-profile-go'),
        onPressed: _actions.trigger(
          'pairing.securityProfile.setButton',
          () => Navigator.of(
            context,
          ).pop((profile: _chosen, password: _password.text)),
        ),
      ),
    ],
  );
}

/// What "This device was compromised…" was asked to do.
typedef _CompromiseAsk = ({String password, bool rotate, bool mark});

/// The dialog of "This device was compromised…": what happens, the two
/// rotations (both preselected), the master password typed again.
class _CompromiseDialog extends TomStatefulWidget {
  _CompromiseDialog({required this.device});

  final String device;

  @override
  State<_CompromiseDialog> createState() => _CompromiseDialogState();
}

class _CompromiseDialogState extends TomState<_CompromiseDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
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
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'pairing.compromise.compromiseDialog',
    params: {'device': widget.device},
    key: const Key('tsm-compromise'),
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TomText(
            tomId: 'pairing.compromise.explanationText',
            params: {'device': widget.device},
          ),
          TomCheckboxListTile(
            tomId: 'pairing.compromise.rotateCheckbox',
            key: const Key('tsm-compromise-rotate'),
            contentPadding: EdgeInsets.zero,
            value: _rotate,
            onChanged: (v) => setState(() => _rotate = v ?? true),
          ),
          TomCheckboxListTile(
            tomId: 'pairing.compromise.markCheckbox',
            key: const Key('tsm-compromise-mark'),
            contentPadding: EdgeInsets.zero,
            value: _mark,
            onChanged: (v) => setState(() => _mark = v ?? true),
          ),
          TomSecretsPasswordInput(
            tomId: 'pairing.compromise.passwordField',
            fieldKey: const Key('tsm-compromise-password'),
            controller: _password,
            autofocus: true,
            onSubmitted: (_) =>
                _actions.trigger('pairing.compromise.goButton', _go)(),
          ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.pop(context),
        ),
      ),
      TomFilledButton(
        tomId: 'pairing.compromise.goButton',
        key: const Key('tsm-compromise-go'),
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: _actions.trigger('pairing.compromise.goButton', _go),
      ),
    ],
  );
}

/// **[C]** "This device was compromised…" (protocol.md 6.13) for [device],
/// from the Pairing screen or an alert (Clients › Alerts, 7.8): the dialog
/// (what it does, the two rotations preselected, the master password), then
/// [model]'s `device.compromised` and the report. Answers null when it was
/// cancelled, else whether it is done or waits for another device's
/// approval (`pending` says so, a text the caller shows). Throws
/// `TomSecretsAdminException`.
Future<({bool done, TomSecretsTextRef? pending})?> tomSecretsDeclareCompromised(
  BuildContext context,
  TomSecretsPairingModel model,
  String device,
) async {
  final asked = await TomDialogs.showDialog<_CompromiseAsk>(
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
      pending: tomSecretsRef(
        'pairing.compromise.pendingMessage',
        params: {'device': device, 'approvers': result.report.approvers},
      ),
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
  await TomDialogs.showDialog<void>(
    context: context,
    builder: (context) {
      final actions = TomSecretsActions();
      return TomAlertDialog(
        tomId: 'pairing.report.reportDialog',
        params: {'device': report.device},
        key: const Key('tsm-compromise-report'),
        content: SizedBox(
          width: 640,
          height: 480,
          child: SingleChildScrollView(
            // The report the service wrote (data).
            child: SelectableText(
              markdown,
              key: const Key('tsm-compromise-report-text'),
              style: tomSecretsMonospace(fontSize: 12),
            ),
          ),
        ),
        actions: [
          TomTextButton(
            tomId: 'pairing.report.copyButton',
            key: const Key('tsm-compromise-report-copy'),
            onPressed: actions.trigger(
              'pairing.report.copyButton',
              () => Clipboard.setData(ClipboardData(text: markdown)),
            ),
          ),
          if (files != null)
            TomTextButton(
              tomId: 'pairing.report.saveButton',
              key: const Key('tsm-compromise-report-save'),
              onPressed: actions.trigger(
                'pairing.report.saveButton',
                () => files.save(
                  'compromised-${report.device}-'
                  '${report.at.toIso8601String().substring(0, 10)}.md',
                  Uint8List.fromList(utf8.encode(markdown)),
                ),
              ),
            ),
          TomFilledButton(
            tomId: 'common.closeButton',
            onPressed: actions.trigger(
              'common.closeButton',
              () => Navigator.pop(context),
            ),
          ),
        ],
      );
    },
  );
}
