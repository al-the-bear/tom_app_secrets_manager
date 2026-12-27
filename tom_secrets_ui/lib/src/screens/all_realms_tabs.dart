// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The All realms view of Keys, Clients and Pairing (protocol.md
/// 6.15): every unlocked realm at once, the realm on every row, each action
/// sent in its row's realm (`realm` on the request).
///
/// - **Keys:** the keys and secrets due of every unlocked realm, soonest
///   first; a GitHub token is renewed in its realm, every other key opens
///   its realm's Keys screen, where it is rotated.
/// - **Clients:** the open alerts on unusual use (revoked or marked
///   expected in their realm), the grants (revoked in their realm) and the
///   audit records of the last seven days.
/// - **Pairing:** the device lists; a device is revoked in its realm (a
///   device change: another device there approves it, or its master
///   password).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/clients.dart';
import '../state/pairing_model.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../state/usage_alerts.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'realms_view.dart'
    show TomSecretsAlsoInRealmsDialog, TomSecretsRealmLabel;
import 'renew_token_dialog.dart';
import 'vault_browser.dart' show tomSecretsGuarded;

/// **[D]** The unlocked realms of [c], in its realms' order (the default
/// realm alone on a service without realms).
List<String> tomSecretsUnlockedRealmNames(TomSecretsServiceConnection c) =>
    c.realms.isEmpty
    ? (c.locked ? const [] : [c.defaultRealmName])
    : [
        for (final r in c.realms)
          if (!r.locked) r.name,
      ];

/// A row's realm chip in a column of one width, so the titles line up.
class _RealmColumn extends StatelessWidget {
  const _RealmColumn(this.realm);

  final String realm;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 112,
    child: Align(
      alignment: Alignment.centerLeft,
      child: TomSecretsRealmLabel(realm),
    ),
  );
}

/// Reads one thing of every unlocked realm and reads it again when the
/// unlocked realms change.
abstract class _AcrossRealmsState<W extends TomStatefulWidget, T>
    extends TomState<W> {
  late final actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsServiceConnection connection = context
      .read<TomSecretsServiceConnection>();

  /// What each realm answered, by realm.
  Map<String, T> byRealm = {};

  /// Why a realm could not be read, by realm.
  Map<String, TomSecretsTextRef> errors = {};
  List<String> _read = const [];
  bool loading = true;

  /// What [realm] holds.
  Future<T> readRealm(String realm);

  /// Whether a store's change or state read every realm again (the device
  /// records come from each realm's primary, which may arrive after the
  /// unlock).
  bool get followsStores => false;

  StreamSubscription<Map<String, Object?>>? _stores;
  Timer? _storesFollow;

  @override
  void initState() {
    super.initState();
    connection.addListener(_follow);
    if (followsStores) {
      _stores = connection.events.listen((e) {
        if (e['op'] != 'store_changed' && e['op'] != 'store_state') return;
        // A burst of events is read once, shortly after.
        _storesFollow?.cancel();
        _storesFollow = Timer(const Duration(milliseconds: 200), () {
          if (mounted) unawaited(load());
        });
      });
    }
    unawaited(load());
  }

  @override
  void dispose() {
    connection.removeListener(_follow);
    unawaited(_stores?.cancel());
    _storesFollow?.cancel();
    super.dispose();
  }

  void _follow() {
    final now = tomSecretsUnlockedRealmNames(connection);
    if (now.join(',') != _read.join(',')) unawaited(load());
  }

  /// Reads every unlocked realm again.
  Future<void> load() async {
    final realms = tomSecretsUnlockedRealmNames(connection);
    _read = realms;
    final read = <String, T>{};
    final failed = <String, TomSecretsTextRef>{};
    for (final realm in realms) {
      try {
        read[realm] = await readRealm(realm);
      } on TomSecretsAdminException catch (e) {
        failed[realm] = tomSecretsDescribeAdminError(e);
      }
    }
    if (!mounted) return;
    setState(() {
      byRealm = read;
      errors = failed;
      loading = false;
    });
  }

  /// The realms that could not be read, each with why.
  List<Widget> errorLines() => [
    for (final MapEntry(key: realm, value: error) in errors.entries)
      Padding(
        padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xs),
        child: TomText(
          tomId: 'realms.all.realmErrorText',
          key: Key('tsm-all-error-$realm'),
          params: {'realm': realm, 'error': tomSecretsText(error)},
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
  ];

  /// An empty list's line.
  Widget empty(String id) => Padding(
    padding: EdgeInsets.all(TomSecretsSpacing.l),
    child: TomText(tomId: id),
  );
}

/// **[D]** The keys and secrets due of every unlocked realm, the realm on
/// every row.
class TomSecretsAllRealmsKeys extends TomStatefulWidget {
  /// The tab; [onShowKeys] works in a realm and shows its Keys screen.
  TomSecretsAllRealmsKeys({super.key, this.onShowKeys});

  /// Called with the realm whose Keys screen a row opens.
  final void Function(String realm)? onShowKeys;

  @override
  State<TomSecretsAllRealmsKeys> createState() => _KeysState();
}

class _KeysState
    extends
        _AcrossRealmsState<TomSecretsAllRealmsKeys, List<TomSecretsKeyInfo>> {
  @override
  Future<List<TomSecretsKeyInfo>> readRealm(String realm) async => [
    // As on the Keys screen: a secret's age once it reminds.
    for (final k in await TomSecretsClientsApi(connection, realm: realm).keys())
      if (k.kind != 'secret_age' || k.reminding) k,
  ];

  Future<void> _renew(String realm, TomSecretsKeyInfo k) async {
    await tomSecretsShowRenewTokenDialog(
      context,
      k.key.substring('github-token:'.length),
      realm: realm,
    );
    await load();
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final rows = [
      for (final MapEntry(key: realm, value: keys) in byRealm.entries)
        for (final k in keys) (realm: realm, key: k),
    ]..sort((a, b) => a.key.expiresAt.compareTo(b.key.expiresAt));
    return ListView(
      key: const Key('tsm-all-realms-keys'),
      padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.m),
      children: [
        ...errorLines(),
        if (!loading && rows.isEmpty)
          empty(tomSecretsId('realms.all.noKeysText')),
        for (final (:realm, :key) in rows)
          ListTile(
            key: Key('tsm-all-key-$realm-${key.key}'),
            dense: true,
            leading: _RealmColumn(realm),
            title: Text(tomSecretsText(key.title)),
            subtitle: TomText(
              tomId: 'keys.list.dueText',
              params: {
                'date': key.expiresAt.toLocal().toIso8601String().substring(
                  0,
                  10,
                ),
                'expired': key.expired,
                'daysAgo': -key.daysLeft,
                'dueToday': key.daysLeft == 0,
                'daysLeft': key.daysLeft,
                'reminding': key.reminding && !key.expired,
              },
              style: TextStyle(
                color: key.expired || key.reminding
                    ? theme.colorScheme.error
                    : null,
              ),
            ),
            trailing: key.kind == 'github_token'
                ? TomTextButton(
                    tomId: 'keys.list.renewButton',
                    key: Key('tsm-all-key-renew-$realm-${key.key}'),
                    onPressed: actions.trigger(
                      'keys.list.renewButton',
                      () => _renew(realm, key),
                    ),
                  )
                : TomTextButton(
                    tomId: 'realms.all.openInRealmButton',
                    key: Key('tsm-all-key-open-$realm-${key.key}'),
                    onPressed: actions.trigger(
                      tomSecretsId('realms.all.openInRealmButton'),
                      () => widget.onShowKeys?.call(realm),
                    ),
                  ),
          ),
      ],
    );
  }
}

/// **[D]** The alerts, grants and audit records of every unlocked realm, the
/// realm on every row.
class TomSecretsAllRealmsClients extends TomStatefulWidget {
  /// The tab.
  TomSecretsAllRealmsClients({super.key});

  @override
  State<TomSecretsAllRealmsClients> createState() => _ClientsState();
}

typedef _ClientsOfRealm = ({
  List<TomSecretsGrant> grants,
  List<TomSecretsAuditLine> audit,
});

class _ClientsState
    extends _AcrossRealmsState<TomSecretsAllRealmsClients, _ClientsOfRealm> {
  /// How far back the audit is read.
  static const _auditDays = 7;

  /// The most audit records shown.
  static const _auditRows = 200;

  @override
  Future<_ClientsOfRealm> readRealm(String realm) async {
    final api = TomSecretsClientsApi(connection, realm: realm);
    final now = DateTime.now();
    return (
      grants: await api.grants(),
      audit: await api.audit(
        from: now.subtract(const Duration(days: _auditDays)),
        to: now,
      ),
    );
  }

  Future<void> _revokeGrant(String realm, TomSecretsGrant g) async {
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'grants.revoke.revokeDialog',
          params: {'count': 1},
          key: const Key('tsm-all-grant-revoke-dialog'),
          content: TomText(
            tomId: 'grants.revoke.grantText',
            params: {
              'host': g.host,
              'secret': tomSecretsText(g.secretTextRef),
              'decision': g.decision,
            },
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
              tomId: 'grants.revoke.revokeButton',
              key: const Key('tsm-all-grant-revoke-go'),
              params: {'count': 1},
              onPressed: actions.trigger(
                'grants.revoke.revokeButton',
                () => Navigator.pop(dialog, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await tomSecretsGuarded(
      context,
      () => TomSecretsClientsApi(connection, realm: realm).revoke(g),
    );
    await load();
  }

  Future<void> _revokeAlert(
    TomSecretsUsageAlerts alerts,
    TomSecretsUsageAlert a,
  ) async {
    await tomSecretsGuarded(context, () => alerts.revoke(a));
    await load();
  }

  Widget _heading(String id) => Padding(
    padding: EdgeInsets.only(
      top: TomSecretsSpacing.m,
      bottom: TomSecretsSpacing.xs,
    ),
    child: TomText(tomId: id, style: Theme.of(context).textTheme.titleSmall),
  );

  @override
  Widget buildContent(BuildContext context) {
    final alerts = context.watch<TomSecretsUsageAlerts?>();
    final open = alerts?.open ?? const <TomSecretsUsageAlert>[];
    final grants = [
      for (final MapEntry(key: realm, value: c) in byRealm.entries)
        for (final g in c.grants) (realm: realm, grant: g),
    ];
    final audit = [
      for (final MapEntry(key: realm, value: c) in byRealm.entries)
        for (final l in c.audit) (realm: realm, line: l),
    ]..sort((a, b) => b.line.time.compareTo(a.line.time));
    return ListView(
      key: const Key('tsm-all-realms-clients'),
      padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.m),
      children: [
        ...errorLines(),
        if (alerts != null) ...[
          _heading(tomSecretsId('realms.all.alertsHeadingText')),
          if (open.isEmpty) empty(tomSecretsId('realms.all.noAlertsText')),
          for (final a in open)
            ListTile(
              key: Key('tsm-all-alert-${a.id}'),
              dense: true,
              leading: _RealmColumn(alerts.realmOf(a) ?? ''),
              title: Text(tomSecretsText(alerts.messageOf(a))),
              subtitle: Text(a.host),
              trailing: Wrap(
                spacing: TomSecretsSpacing.xs,
                children: [
                  if (a.grantIds.isNotEmpty)
                    TomTextButton(
                      tomId: 'alerts.alert.revokeButton',
                      key: Key('tsm-all-alert-revoke-${a.id}'),
                      onPressed: actions.trigger(
                        'alerts.alert.revokeButton',
                        () => _revokeAlert(alerts, a),
                      ),
                    ),
                  TomTextButton(
                    tomId: 'alerts.alert.expectedButton',
                    key: Key('tsm-all-alert-expected-${a.id}'),
                    onPressed: actions.trigger(
                      'alerts.alert.expectedButton',
                      () => alerts.expected(a),
                    ),
                  ),
                ],
              ),
            ),
        ],
        _heading(tomSecretsId('realms.all.grantsHeadingText')),
        if (!loading && grants.isEmpty)
          empty(tomSecretsId('realms.all.noGrantsText')),
        for (final (:realm, :grant) in grants)
          ListTile(
            key: Key('tsm-all-grant-$realm-${grant.key}'),
            dense: true,
            leading: _RealmColumn(realm),
            title: Text(
              grant.subject,
              style: TextStyle(
                fontFamily: tomSecretsMonospace().fontFamily,
                fontSize: 12,
              ),
            ),
            subtitle: TomText(
              tomId: 'grants.revoke.grantText',
              params: {
                'host': grant.host,
                'secret': tomSecretsText(grant.secretTextRef),
                'decision': grant.decision,
              },
            ),
            trailing: TomTextButton(
              tomId: 'grants.list.revokeButton',
              key: Key('tsm-all-grant-revoke-$realm-${grant.id}'),
              onPressed: actions.trigger(
                'grants.list.revokeButton',
                () => _revokeGrant(realm, grant),
              ),
            ),
          ),
        _heading(tomSecretsId('realms.all.auditHeadingText')),
        if (!loading && audit.isEmpty)
          empty(tomSecretsId('realms.all.noAuditText')),
        for (final (:realm, :line) in audit.take(_auditRows))
          ListTile(
            key: Key(
              'tsm-all-audit-$realm-${line.time.toIso8601String()}-'
              '${line.refs.join(',')}',
            ),
            dense: true,
            leading: _RealmColumn(realm),
            title: Text(line.client.isEmpty ? line.host : line.client),
            subtitle: TomText(
              tomId: 'realms.all.auditText',
              params: {
                'time': line.time
                    .toLocal()
                    .toIso8601String()
                    .substring(0, 16)
                    .replaceFirst('T', ' '),
                'outcome': line.outcome,
                'refs': line.refs.join(', '),
                'hasRefs': line.refs.isNotEmpty,
              },
            ),
          ),
      ],
    );
  }
}

/// **[D]** The device lists of every unlocked realm, the realm on every row.
class TomSecretsAllRealmsPairing extends TomStatefulWidget {
  /// The tab.
  TomSecretsAllRealmsPairing({super.key});

  @override
  State<TomSecretsAllRealmsPairing> createState() => _PairingState();
}

class _PairingState
    extends
        _AcrossRealmsState<
          TomSecretsAllRealmsPairing,
          List<TomSecretsDeviceRecord>
        > {
  @override
  bool get followsStores => true;

  @override
  Future<List<TomSecretsDeviceRecord>> readRealm(String realm) async {
    final model = TomSecretsPairingModel(connection)..realm = realm;
    try {
      await model.loadDevices();
      return model.devices;
    } finally {
      model.dispose();
    }
  }

  Future<void> _revoke(String realm, TomSecretsDeviceRecord d) async {
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (_) => ChangeNotifierProvider.value(
        value: connection,
        child: TomSecretsAlsoInRealmsDialog(
          device: d.device,
          realms: [realm],
          compromised: false,
          also: false,
        ),
      ),
    );
    await load();
  }

  @override
  Widget buildContent(BuildContext context) {
    final rows = [
      for (final MapEntry(key: realm, value: devices) in byRealm.entries)
        for (final d in devices) (realm: realm, device: d),
    ];
    return ListView(
      key: const Key('tsm-all-realms-pairing'),
      padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.m),
      children: [
        ...errorLines(),
        if (!loading && rows.isEmpty)
          empty(tomSecretsId('realms.all.noDevicesText')),
        for (final (:realm, :device) in rows)
          ListTile(
            key: Key('tsm-all-device-$realm-${device.device}'),
            dense: true,
            leading: _RealmColumn(realm),
            title: Text(device.device),
            subtitle: TomText(
              tomId: 'realms.all.deviceText',
              params: {
                'platform': device.platform ?? '',
                'hasPlatform': (device.platform ?? '').isNotEmpty,
                'date': device.paired.toLocal().toIso8601String().substring(
                  0,
                  10,
                ),
                'revoked': device.isRevoked,
                'server': device.serverMode,
              },
            ),
            trailing: device.isRevoked
                ? null
                : TomTextButton(
                    tomId: 'pairing.devices.revokeButton',
                    key: Key('tsm-all-device-revoke-$realm-${device.device}'),
                    onPressed: actions.trigger(
                      'pairing.devices.revokeButton',
                      () => _revoke(realm, device),
                    ),
                  ),
          ),
      ],
    );
  }
}
