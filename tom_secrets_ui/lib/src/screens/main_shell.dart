// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The shell once unlocked (part-app, Navigation): the rail on the left,
/// the top bar (search over every open vault, the tree/list and the
/// vault-aware/uniform switches, the sync
/// status of the GitHub vaults, the pending-approvals and key-expiry badges,
/// the lock button) and the keyboard shortcuts.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_sync/tom_core_sync.dart' show TomSyncState;
import 'package:tom_sync_ui/tom_sync_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/entry_requests.dart';
import '../state/approval_watch.dart';
import '../state/auto_type.dart';
import '../state/autofill.dart';
import '../state/health.dart';
import '../state/integrations.dart';
import '../state/refresher.dart';
import '../state/reminders.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/settings_search.dart';
import '../widgets/demo_banner.dart';
import '../widgets/waiting_save.dart';
import '../widgets/style.dart';
import 'approval_prompt.dart';
import 'device_change_prompt.dart';
import 'clients_view.dart';
import 'conflicts_view.dart';
import 'import_view.dart';
import 'keys_view.dart';
import 'other_builds.dart';
import 'pairing_view.dart';
import 'health_view.dart';
import 'proposals_view.dart';
import 'quick_access.dart';
import 'environments_view.dart';
import 'settings_index.dart';
import 'settings_view.dart';
import 'sharing_view.dart';
import 'status_view.dart';
import 'vault_browser.dart';

/// The rail's destinations.
enum TomSecretsDestination {
  /// The vault browser.
  vaults,

  /// The same keys across the environments' files.
  environments,

  /// The unsettled merge conflicts.
  conflicts,

  /// The approvals, the allow list, approval codes and the audit log.
  clients,

  /// The logins the browser extension and git's helper proposed.
  proposals,

  /// The health report: weak, reused, old, expiring, breached, short keys.
  health,

  /// The keys with their dates, the rotation ages.
  keys,

  /// Pairing another device, the paired devices (part-sharing).
  pairing,

  /// The user's member key and the directory of members (part-sharing,
  /// phase C).
  sharing,

  /// Importing an export of another password manager.
  import,

  /// The settings.
  settings,

  /// The Status screen.
  status,
}

/// The shell.
class TomSecretsMainShell extends StatefulWidget {
  /// The shell; [clipboard] is the protected clipboard.
  const TomSecretsMainShell({super.key, required this.clipboard});

  /// The protected clipboard.
  final TomProtectedClipboard clipboard;

  @override
  State<TomSecretsMainShell> createState() => _MainShellState();
}

class _MainShellState extends State<TomSecretsMainShell> {
  final FocusNode _search = FocusNode(debugLabel: 'search');
  final TextEditingController _query = TextEditingController();
  // On Settings the top bar searches the settings (tsm_ux5).
  final TomSecretsSettingsSearch _settingsSearch = TomSecretsSettingsSearch(
    tomSecretsDesktopSettingsIndex,
  );
  final TextEditingController _settingsQuery = TextEditingController();
  TomSecretsDestination _destination = TomSecretsDestination.vaults;

  bool get _onSettings => _destination == TomSecretsDestination.settings;

  /// Clears the settings search (Esc, or leaving Settings).
  void _clearSettingsSearch() {
    _settingsQuery.clear();
    _settingsSearch.clear();
  }

  final Set<String> _prompted = {};
  bool _promptOpen = false;
  TomSecretsServiceConnection? _connection;
  TomSecretsEntryRequests? _requests;
  TomSecretsSession? _session;
  TomSecretsHealth? _health;
  int _healthShown = 0;
  TomSecretsQuickAccess? _quickAccess;
  TomSecretsQuickAccessRequest? _quickShown;

  /// Quick access asked for its popup (a hotkey, the tray): shown once.
  void _showQuickAccess() {
    final request = _quickAccess?.request;
    if (request == null || identical(request, _quickShown) || !mounted) {
      return;
    }
    _quickShown = request;
    unawaited(
      tomSecretsShowQuickAccess(
        context,
        request: request,
        clipboard: widget.clipboard,
      ),
    );
  }

  /// A notification of the breach check was clicked: show Health.
  void _showHealth() {
    final health = _health;
    if (health == null || !mounted) return;
    if (health.showRequests == _healthShown) return;
    _healthShown = health.showRequests;
    setState(() => _destination = TomSecretsDestination.health);
  }

  /// An entry asked for from outside (the browser host's `openApp`), shown
  /// in the vault browser once its vault is open.
  void _showRequested() {
    final requests = _requests;
    final session = _session;
    final ref = requests?.pending;
    if (ref == null || session == null || !mounted) return;
    if (session.entryOf(ref) == null) return;
    requests!.take();
    setState(() => _destination = TomSecretsDestination.vaults);
    session.selectedEntry = ref;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final requests = context.read<TomSecretsHost>().entryRequests;
    final session = context.read<TomSecretsSession>();
    if (!identical(requests, _requests) || !identical(session, _session)) {
      _requests?.removeListener(_showRequested);
      _session?.removeListener(_showRequested);
      _requests = requests?..addListener(_showRequested);
      _session = session..addListener(_showRequested);
      WidgetsBinding.instance.addPostFrameCallback((_) => _showRequested());
    }
    final quick = context.read<TomSecretsQuickAccess>();
    if (!identical(quick, _quickAccess)) {
      _quickAccess?.removeListener(_showQuickAccess);
      _quickAccess = quick..addListener(_showQuickAccess);
      WidgetsBinding.instance.addPostFrameCallback((_) => _showQuickAccess());
    }
    final health = context.read<TomSecretsHealth>();
    if (!identical(health, _health)) {
      _health?.removeListener(_showHealth);
      _health = health..addListener(_showHealth);
      _healthShown = health.showRequests;
    }
    final c = context.read<TomSecretsServiceConnection>();
    if (!identical(c, _connection)) {
      _connection?.removeListener(_onConnection);
      _connection = c..addListener(_onConnection);
      WidgetsBinding.instance.addPostFrameCallback((_) => _onConnection());
      if (!_integrationsChecked) {
        _integrationsChecked = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_checkIntegrations()),
        );
      }
    }
  }

  bool _integrationsChecked = false;

  /// The preference holding the `offlineCacheRemoved` time already told.
  static const String _cacheRemovedSeen = 'offlineCacheRemovedSeen';

  /// At every start (part-os-integration, "Keeping it right"): the
  /// installed integrations still name this machine's agent and helper,
  /// else they are written again and the user is told.
  Future<void> _checkIntegrations() async {
    final repaired = await tomSecretsCheckIntegrations(
      context.read<TomSecretsHost>(),
      context.read<TomSecretsServiceConnection>(),
    );
    if (!mounted) return;
    final browsers = await tomSecretsCheckBrowserHosts(
      context.read<TomSecretsHost>(),
    );
    if (!mounted) return;
    if (repaired.isNotEmpty) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'integrations',
        message:
            'Updated the ${repaired.map((i) => i.name).join(' and ')} '
            'integration to name this machine\'s '
            '${repaired.length == 1 && repaired.single.name == 'git' ? 'helper' : 'agent'}.',
      );
    }
    // Once, after the service applied the in-memory default to this
    // device's settings and deleted its offline cache.
    final connection = context.read<TomSecretsServiceConnection>();
    final removed = connection.report['offlineCacheRemoved'];
    final preferences = context.read<TomSecretsHost>().preferences;
    if (removed is String && preferences.read(_cacheRemovedSeen) != removed) {
      await preferences.write(_cacheRemovedSeen, removed);
      if (!mounted) return;
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'offline-cache-removed',
        message:
            'The vaults are now kept in memory only: this device\'s offline '
            'copies were deleted. Settings › "Keep the last fetched vault '
            'files on this disk" turns them on again.',
      );
    }
    if (browsers.isNotEmpty) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'browser-integration',
        message:
            'Updated the browser integration of '
            '${browsers.map((b) => b.label).join(', ')}: the app moved or '
            'was updated.',
      );
    }
  }

  @override
  void dispose() {
    _requests?.removeListener(_showRequested);
    _session?.removeListener(_showRequested);
    _connection?.removeListener(_onConnection);
    _health?.removeListener(_showHealth);
    _quickAccess?.removeListener(_showQuickAccess);
    _search.dispose();
    _query.dispose();
    _settingsQuery.dispose();
    _settingsSearch.dispose();
    super.dispose();
  }

  /// A new prompt is shown as a dialog on top at once, the window brought to
  /// the front (part-app, Approval prompt); with the window closed the host bridge's notification opens
  /// the window, where the dialog waits. One dialog at a time, the others
  /// after it; a prompt dismissed with Later stays under Clients.
  void _onConnection() {
    final c = _connection;
    if (c == null || _promptOpen || !mounted) return;
    final next = c.prompts
        .where((p) => !_prompted.contains(p.approvalId))
        .firstOrNull;
    // [C] A device change another machine asks this one to approve.
    final change = next == null
        ? c.deviceChangePrompts
              .where((p) => !_prompted.contains(p.approvalId))
              .firstOrNull
        : null;
    final id = next?.approvalId ?? change?.approvalId;
    if (id == null) return;
    _prompted.add(id);
    _promptOpen = true;
    // The prompt is on top of the app, and an open window in front of the
    // other apps: a request waits for it (part-app, Approval prompt). A
    // window closed to the tray stays closed: the host bridge's
    // notification opens it (DP-31).
    final window = context.read<TomSecretsHost>().window;
    if (window != null) {
      unawaited(window.isVisible().then((open) => open ? window.show() : null));
    }
    unawaited(
      (next != null
              ? tomSecretsShowApprovalPrompt(context, id)
              : tomSecretsShowDeviceChangePrompt(context, id))
          .whenComplete(() {
            _promptOpen = false;
            if (mounted) _onConnection();
          }),
    );
  }

  void _lock() => unawaited(
    context.read<TomSecretsServiceConnection>().lock().catchError(
      (Object _) {},
    ),
  );

  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final session = context.read<TomSecretsSession>();
    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final meta in [true, false]) {
      SingleActivator key(LogicalKeyboardKey k) =>
          SingleActivator(k, meta: meta, control: !meta);
      bindings[key(LogicalKeyboardKey.keyF)] = () {
        // On Settings the field searches the settings; elsewhere the vaults.
        if (!_onSettings) {
          setState(() => _destination = TomSecretsDestination.vaults);
        }
        _search.requestFocus();
      };
      bindings[key(LogicalKeyboardKey.keyL)] = _lock;
      bindings[key(LogicalKeyboardKey.keyR)] = () =>
          unawaited(context.read<TomSecretsRefresher>().refresh());
      bindings[key(LogicalKeyboardKey.keyN)] = () =>
          unawaited(tomSecretsNewEntry(context));
      bindings[key(LogicalKeyboardKey.digit1)] = () => session.listView = false;
      bindings[key(LogicalKeyboardKey.digit2)] = () => session.listView = true;
    }
    return bindings;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final session = context.watch<TomSecretsSession>();
    if (_query.text != session.query) _query.text = session.query;
    // Away from Settings the settings search is over: the vault search is
    // back in the top bar.
    if (!_onSettings && _settingsSearch.query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_onSettings) _clearSettingsSearch();
      });
    }
    final reminders = TomSecretsReminders(
      c,
      context.read<TomSecretsHost>().preferences,
    );
    final conflicts = {for (final r in session.conflictRows) r.ref}.length;
    // Below this width the top bar's switches show their icons alone (with
    // tooltips), so the search field keeps its room (tsm_ux6).
    final wideBar = MediaQuery.sizeOf(context).width >= 1500;
    // Below 1200 px (the window's minimum is 960, tsm_ux18) the search
    // keeps its room: a short hint, the last fetch's time in the Refresh
    // button's tooltip.
    final narrowBar =
        MediaQuery.sizeOf(context).width < tomSecretsNarrowWindowWidth;
    // New requests the paired servers published (the approval watch).
    final watched = context.watch<TomSecretsApprovalWatch?>()?.unseen ?? 0;
    final waitingPasskeys =
        context.watch<TomSecretsAutofill?>()?.waitingPasskeys.length ?? 0;
    final github = c.stores.values.where(
      (s) => s.source == 'github' || s.source == 'cache',
    );
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: FocusScope(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              // Scrolls on a window too short for every destination
              // (tsm_ux6); fills the height otherwise.
              LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: NavigationRail(
                        key: const Key('tsm-rail'),
                        selectedIndex: _destination.index,
                        labelType: NavigationRailLabelType.all,
                        leading: Padding(
                          padding: EdgeInsets.only(
                            top: TomSecretsSpacing.s,
                            bottom: TomSecretsSpacing.m,
                          ),
                          child: Tooltip(
                            message: 'Tom Secrets Manager',
                            child: TomSecretsAvatar(
                              icon: Icons.shield_rounded,
                              colour: tomSecretsSeed,
                              size: 38,
                            ),
                          ),
                        ),
                        onDestinationSelected: (i) => setState(
                          () => _destination = TomSecretsDestination.values[i],
                        ),
                        destinations: [
                          const NavigationRailDestination(
                            icon: Icon(Icons.inventory_2_outlined),
                            selectedIcon: Icon(Icons.inventory_2_rounded),
                            label: Text('Vaults'),
                          ),
                          const NavigationRailDestination(
                            icon: Icon(Icons.view_column_outlined),
                            selectedIcon: Icon(Icons.view_column_rounded),
                            label: Text('Environments'),
                          ),
                          NavigationRailDestination(
                            icon: Badge.count(
                              key: const Key('tsm-conflicts-badge'),
                              count: conflicts,
                              isLabelVisible: conflicts > 0,
                              child: const Icon(Icons.call_split_outlined),
                            ),
                            selectedIcon: const Icon(Icons.call_split_rounded),
                            label: const Text('Conflicts'),
                          ),
                          NavigationRailDestination(
                            icon: Badge.count(
                              key: const Key('tsm-clients-badge'),
                              count: c.pendingApprovals + watched,
                              isLabelVisible: c.pendingApprovals + watched > 0,
                              child: const Icon(Icons.how_to_reg_outlined),
                            ),
                            selectedIcon: const Icon(Icons.how_to_reg_rounded),
                            label: const Text('Clients'),
                          ),
                          NavigationRailDestination(
                            icon: Badge.count(
                              key: const Key('tsm-proposals-badge'),
                              count: c.proposals.length + waitingPasskeys,
                              isLabelVisible:
                                  c.proposals.length + waitingPasskeys > 0,
                              child: const Icon(Icons.add_task_outlined),
                            ),
                            selectedIcon: const Icon(Icons.add_task_rounded),
                            label: const Text('Proposals'),
                          ),
                          const NavigationRailDestination(
                            icon: Icon(Icons.health_and_safety_outlined),
                            selectedIcon: Icon(Icons.health_and_safety_rounded),
                            label: Text('Health'),
                          ),
                          NavigationRailDestination(
                            icon: Badge.count(
                              key: const Key('tsm-keys-rail-badge'),
                              count: reminders.shown.length,
                              isLabelVisible: reminders.shown.isNotEmpty,
                              child: const Icon(Icons.key_outlined),
                            ),
                            selectedIcon: const Icon(Icons.key_rounded),
                            label: const Text('Keys'),
                          ),
                          const NavigationRailDestination(
                            icon: Icon(Icons.devices_other_outlined),
                            selectedIcon: Icon(Icons.devices_other_rounded),
                            label: Text('Pairing'),
                          ),
                          NavigationRailDestination(
                            icon: Badge.count(
                              key: const Key('tsm-sharing-badge'),
                              count: session.inbox.length,
                              isLabelVisible: session.inbox.isNotEmpty,
                              child: const Icon(Icons.group_outlined),
                            ),
                            selectedIcon: const Icon(Icons.group_rounded),
                            label: const Text('Sharing'),
                          ),
                          const NavigationRailDestination(
                            icon: Icon(Icons.download_outlined),
                            selectedIcon: Icon(Icons.download_rounded),
                            label: Text('Import'),
                          ),
                          const NavigationRailDestination(
                            icon: Icon(Icons.settings_outlined),
                            selectedIcon: Icon(Icons.settings_rounded),
                            label: Text('Settings'),
                          ),
                          const NavigationRailDestination(
                            icon: Icon(Icons.monitor_heart_outlined),
                            selectedIcon: Icon(Icons.monitor_heart),
                            label: Text('Status'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  children: [
                    Container(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      padding: EdgeInsets.symmetric(
                        horizontal: TomSecretsSpacing.m,
                        vertical: TomSecretsSpacing.s,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: CallbackShortcuts(
                              bindings: {
                                const SingleActivator(
                                  LogicalKeyboardKey.escape,
                                ): () {
                                  if (_onSettings) _clearSettingsSearch();
                                },
                              },
                              child: TextField(
                                key: const Key('tsm-search'),
                                controller: _onSettings
                                    ? _settingsQuery
                                    : _query,
                                focusNode: _search,
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(Icons.search),
                                  hintText: narrowBar
                                      ? 'Search'
                                      : _onSettings
                                      ? 'Search settings'
                                      : 'Search every vault',
                                  isDense: true,
                                ),
                                onSubmitted: (_) {
                                  if (_onSettings) {
                                    _settingsSearch.selectFirst();
                                  }
                                },
                                onChanged: (q) {
                                  if (_onSettings) {
                                    _settingsSearch.query = q;
                                    return;
                                  }
                                  session.query = q;
                                  if (_destination !=
                                      TomSecretsDestination.vaults) {
                                    setState(
                                      () => _destination =
                                          TomSecretsDestination.vaults,
                                    );
                                  }
                                },
                              ),
                            ),
                          ),
                          SizedBox(width: TomSecretsSpacing.m),
                          SegmentedButton<bool>(
                            key: const Key('tsm-view-switch'),
                            segments: [
                              ButtonSegment(
                                value: false,
                                icon: const Icon(Icons.account_tree_outlined),
                                label: wideBar ? const Text('Tree') : null,
                                tooltip: 'Tree',
                              ),
                              ButtonSegment(
                                value: true,
                                icon: const Icon(Icons.view_list_outlined),
                                label: wideBar ? const Text('List') : null,
                                tooltip: 'List',
                              ),
                            ],
                            selected: {session.listView},
                            onSelectionChanged: (s) =>
                                session.listView = s.single,
                          ),
                          SizedBox(width: TomSecretsSpacing.s),
                          SegmentedButton<bool>(
                            key: const Key('tsm-vaults-switch'),
                            segments: [
                              ButtonSegment(
                                value: true,
                                icon: const Icon(Icons.dns_outlined),
                                label: wideBar
                                    ? const Text('Vault-aware')
                                    : null,
                                tooltip:
                                    'System vaults show keys, overlays, '
                                    'bindings and readers; personal ones '
                                    'logins, URLs and TOTP',
                              ),
                              ButtonSegment(
                                value: false,
                                icon: const Icon(Icons.table_rows_outlined),
                                label: wideBar ? const Text('Uniform') : null,
                                tooltip: 'One column set for every vault',
                              ),
                            ],
                            selected: {session.vaultAware},
                            onSelectionChanged: (s) =>
                                session.vaultAware = s.single,
                          ),
                          SizedBox(width: TomSecretsSpacing.m),
                          for (final s in github)
                            Padding(
                              padding: EdgeInsets.only(
                                right: TomSecretsSpacing.s,
                              ),
                              child: TomSyncIndicator(
                                key: Key('tsm-sync-${s.name}'),
                                iconOnly: true,
                                presentation: TomSyncPresentation.of(
                                  tomSecretsSyncSummary(s),
                                ),
                              ),
                            ),
                          if (c.pendingApprovals > 0) ...[
                            Tooltip(
                              message:
                                  '${c.pendingApprovals} approvals waiting',
                              child: Badge.count(
                                key: const Key('tsm-approvals-badge'),
                                count: c.pendingApprovals,
                                child: const Icon(Icons.how_to_reg_outlined),
                              ),
                            ),
                            // Clear of what follows, the badge included.
                            SizedBox(width: TomSecretsSpacing.m),
                          ],
                          if (c.expiringKeys.isNotEmpty)
                            IconButton(
                              tooltip:
                                  '${c.expiringKeys.length} keys due: open '
                                  'Keys',
                              onPressed: () => setState(
                                () => _destination = TomSecretsDestination.keys,
                              ),
                              icon: Badge.count(
                                key: const Key('tsm-keys-badge'),
                                count: c.expiringKeys.length,
                                child: const Icon(Icons.key_outlined),
                              ),
                            ),
                          if (session.saving.isNotEmpty) ...[
                            const TomSecretsSavingIndicator(),
                            SizedBox(width: TomSecretsSpacing.s),
                          ],
                          TomSecretsRefreshButton(showTime: !narrowBar),
                          IconButton(
                            key: const Key('tsm-lock'),
                            tooltip: 'Lock',
                            icon: const Icon(Icons.lock_outline),
                            onPressed: _lock,
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    const TomSecretsWaitingSaveBanner(),
                    if (tomSecretsShowsDemoVault(session))
                      TomSecretsDemoBanner(
                        hint: tomSecretsMayLeaveDemo(context)
                            ? 'To use your own vault instead: "Leave the demo '
                                  'vault".'
                            : 'To use your own vault instead, see "Leaving '
                                  'the demo vault" in the user guide.',
                      ),
                    if (reminders.shown.isNotEmpty &&
                        _destination != TomSecretsDestination.keys)
                      TomSecretsReminderBanner(
                        keys: reminders.shown,
                        onOpen: () => setState(
                          () => _destination = TomSecretsDestination.keys,
                        ),
                        onSnooze: () async {
                          await reminders.snooze(reminders.shown);
                          if (mounted) setState(() {});
                        },
                      ),
                    const TomSecretsStaleLoginItemsBanner(),
                    Expanded(
                      child: switch (_destination) {
                        TomSecretsDestination.vaults => TomSecretsVaultBrowser(
                          clipboard: widget.clipboard,
                        ),
                        TomSecretsDestination.environments =>
                          TomSecretsEnvironmentsView(
                            clipboard: widget.clipboard,
                          ),
                        TomSecretsDestination.conflicts =>
                          const TomSecretsConflictsView(),
                        TomSecretsDestination.clients =>
                          const TomSecretsClientsView(),
                        TomSecretsDestination.proposals =>
                          const TomSecretsProposalsView(),
                        TomSecretsDestination.health => TomSecretsHealthView(
                          onOpen: (ref) {
                            setState(
                              () => _destination = TomSecretsDestination.vaults,
                            );
                            context.read<TomSecretsSession>().selectedEntry =
                                ref;
                          },
                        ),
                        TomSecretsDestination.keys => TomSecretsKeysView(
                          onOpen: (ref) {
                            setState(
                              () => _destination = TomSecretsDestination.vaults,
                            );
                            context.read<TomSecretsSession>().selectedEntry =
                                ref;
                          },
                        ),
                        TomSecretsDestination.pairing =>
                          const TomSecretsPairingView(),
                        TomSecretsDestination.sharing =>
                          const TomSecretsSharingView(),
                        TomSecretsDestination.import =>
                          const TomSecretsImportView(),
                        TomSecretsDestination.settings =>
                          TomSecretsSettingsView(search: _settingsSearch),
                        TomSecretsDestination.status =>
                          const TomSecretsStatusView(),
                      },
                    ),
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

/// The window width below which the app takes its narrow layout
/// (tsm_ux18): the top bar's short search hint, the vault browser's two
/// panes ([TomSecretsVaultBrowser]). The desktop window's minimum is 960.
const double tomSecretsNarrowWindowWidth = 1200;

/// The sync summary of a GitHub vault for `tom_sync_ui`'s indicator:
/// its changes not yet pushed, offline while served from its cached copy,
/// last synced at its last fetch.
TomSyncSummary tomSecretsSyncSummary(TomSecretsStoreState s) => TomSyncSummary(
  scope: s.name,
  state: s.notPushed > 0 ? TomSyncState.dirty : TomSyncState.clean,
  offline: s.isOffline,
  pendingCount: s.notPushed,
  lastSyncedAt: s.fetchedAt,
  offlineLocations: s.isOffline
      ? [TomOfflineLocation(label: s.name, pendingCount: s.notPushed)]
      : const [],
  noun: 'change',
  nounPlural: 'changes',
  applicationName: 'the secrets service',
);

/// The banner of the keys due (part-key-rotation, Reminders): what is due,
/// [openLabel] (the screen where the key is renewed), and Snooze until each
/// key's next reminder step.
class TomSecretsReminderBanner extends StatelessWidget {
  /// The banner of [keys].
  const TomSecretsReminderBanner({
    super.key,
    required this.keys,
    required this.onOpen,
    required this.onSnooze,
    this.openLabel = 'Open Keys',
  });

  /// The keys due.
  final List<TomSecretsDueKey> keys;

  /// Opens where they are renewed.
  final VoidCallback onOpen;

  /// Snoozes them until their next step.
  final Future<void> Function() onSnooze;

  /// The open button's label.
  final String openLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final expired = keys.any((k) => k.daysLeft < 0);
    return MaterialBanner(
      key: const Key('tsm-reminder-banner'),
      dividerColor: Colors.transparent,
      backgroundColor: expired
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.tertiaryContainer,
      leading: Icon(
        Icons.key_rounded,
        color: expired ? theme.colorScheme.error : theme.colorScheme.tertiary,
      ),
      content: Text(
        '${keys.length == 1 ? 'A key is due' : '${keys.length} keys are due'}: '
        '${keys.take(3).map((k) => k.label).join(', ')}'
        '${keys.length > 3 ? ', …' : ''}',
      ),
      actions: [
        TextButton(
          key: const Key('tsm-reminder-snooze'),
          onPressed: () => unawaited(onSnooze()),
          child: const Text('Snooze'),
        ),
        FilledButton.tonal(
          key: const Key('tsm-reminder-open'),
          onPressed: onOpen,
          child: Text(openLabel),
        ),
      ],
    );
  }
}

/// "Saving…" with a small spinner, while a save goes to GitHub
/// ([TomSecretsSession.saving]): the change is shown already, its commit
/// takes seconds.
class TomSecretsSavingIndicator extends StatelessWidget {
  /// The indicator.
  const TomSecretsSavingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final stores = context.watch<TomSecretsSession>().saving;
    return Tooltip(
      message: 'Saving ${stores.join(', ')} to GitHub',
      child: Row(
        key: const Key('tsm-saving'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: TomSecretsSpacing.ml,
            height: TomSecretsSpacing.ml,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: TomSecretsSpacing.s),
          Text('Saving…'),
        ],
      ),
    );
  }
}

/// The Refresh action (Cmd/Ctrl+R): fetches every vault now, with the time
/// of the last fetch beside it and a spinner while it runs.
class TomSecretsRefreshButton extends StatelessWidget {
  /// The button; [showTime]: the last fetch's time beside it (else only in
  /// its tooltip; a failed fetch is said beside it always).
  const TomSecretsRefreshButton({super.key, this.showTime = true});

  /// Whether "fetched hh:mm" stands beside the button.
  final bool showTime;

  @override
  Widget build(BuildContext context) {
    final refresher = context.watch<TomSecretsRefresher>();
    final last = refresher.lastFetch;
    final problem = refresher.problem;
    final shortcut = defaultTargetPlatform == TargetPlatform.macOS
        ? '⌘R'
        : 'Ctrl+R';
    final fetched = last == null
        ? 'not fetched yet'
        : 'fetched ${tomSecretsClockTime(last)}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showTime || problem != null)
          Text(
            problem == null
                ? fetched
                : switch (refresher.problemKind) {
                    'offline' => 'GitHub cannot be reached',
                    'token_expired' => 'GitHub refused the token',
                    _ => 'fetch failed',
                  },
            key: const Key('tsm-last-fetch'),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: problem == null
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : Theme.of(context).colorScheme.error,
            ),
          ),
        IconButton(
          key: const Key('tsm-refresh'),
          tooltip: problem == null
              ? 'Refresh: fetch every vault now ($shortcut); $fetched'
              : 'Refresh ($shortcut); the last fetch failed: $problem',
          onPressed: refresher.refreshing
              ? null
              : () => unawaited(refresher.refresh()),
          icon: refresher.refreshing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    );
  }
}

/// [at] in local time as `HH:MM:SS`.
String tomSecretsClockTime(DateTime at) {
  final local = at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}
