// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The shell once unlocked (part-app, Navigation): the rail on the left,
/// the top bar (search over every open vault, the tree/list and the
/// vault-aware/uniform switches, the sync
/// status of the GitHub vaults, the pending-approvals and key-expiry badges,
/// the lock button) and the keyboard shortcuts.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_core_sync/tom_core_sync.dart' show TomSyncState;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_sync_ui/tom_sync_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/entry_requests.dart';
import '../state/approval_watch.dart';
import '../state/owner_console.dart';
import '../state/auto_type.dart';
import '../state/autofill.dart';
import '../state/health.dart';
import '../state/integrations.dart';
import '../state/refresher.dart';
import '../state/reminders.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/settings_search.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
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
import 'owner_view.dart';
import 'pairing_view.dart';
import 'health_view.dart';
import 'proposals_view.dart';
import 'quick_access.dart';
import 'environments_view.dart';
import 'settings_index.dart';
import 'settings_view.dart';
import 'sharing_view.dart';
import 'realms_view.dart';
import 'setup_assistant.dart';
import '../state/scenario_catalogue.dart' show TomSecretsSetupScreen;
import '../state/setup_handoff.dart';
import 'status_view.dart';
import 'vault_browser.dart';
import '../package_scope.dart';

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

  /// The tsm servers this device owns: the owner key, the proposals, the
  /// clients, realms and invitations (protocol.md 6.26); and the tenant
  /// keys of the clients this device is an admin of (6.33).
  servers,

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
class TomSecretsMainShell extends TomStatefulWidget {
  /// The shell; [clipboard] is the protected clipboard.
  TomSecretsMainShell({super.key, required this.clipboard});

  /// The protected clipboard.
  final TomProtectedClipboard clipboard;

  @override
  State<TomSecretsMainShell> createState() => _MainShellState();
}

class _MainShellState extends TomState<TomSecretsMainShell> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final FocusNode _search = FocusNode(debugLabel: 'search');
  final TextEditingController _query = TextEditingController();
  // On Settings the top bar searches the settings (tsm_ux5).
  // Its index read in the shown language (tsm_i18n8).
  late final _settingsSearch = TomSecretsSettingsSearch(
    widget.constructionScope.runInScope(tomSecretsDesktopSettingsEntries),
  );
  final TextEditingController _settingsQuery = TextEditingController();
  TomSecretsDestination _destination = TomSecretsDestination.vaults;

  bool get _onSettings => _destination == TomSecretsDestination.settings;

  /// **[D]** Whether the destination has an All realms view: the vaults,
  /// Health, Keys, Clients and Pairing show every unlocked realm at once.
  bool get _allRealmsDestination => _allRealmsTab != null;

  /// **[D]** The All realms view's tab of the destination, or null.
  TomSecretsAllRealmsTab? get _allRealmsTab => switch (_destination) {
    TomSecretsDestination.vaults => TomSecretsAllRealmsTab.entries,
    TomSecretsDestination.health => TomSecretsAllRealmsTab.health,
    TomSecretsDestination.keys => TomSecretsAllRealmsTab.keys,
    TomSecretsDestination.clients => TomSecretsAllRealmsTab.clients,
    TomSecretsDestination.pairing => TomSecretsAllRealmsTab.pairing,
    _ => null,
  };

  /// **[D]** The destination of the All realms view's [tab].
  static TomSecretsDestination _destinationOf(TomSecretsAllRealmsTab tab) =>
      switch (tab) {
        TomSecretsAllRealmsTab.entries => TomSecretsDestination.vaults,
        TomSecretsAllRealmsTab.health => TomSecretsDestination.health,
        TomSecretsAllRealmsTab.keys => TomSecretsDestination.keys,
        TomSecretsAllRealmsTab.clients => TomSecretsDestination.clients,
        TomSecretsAllRealmsTab.pairing => TomSecretsDestination.pairing,
      };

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
        message: _texts.text(
          'shell.notices.integrationsMessage.text',
          params: {
            'names': [for (final i in repaired) i.name],
            'helper': repaired.length == 1 && repaired.single.name == 'git',
          },
        ),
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
        message: _texts.text('shell.notices.offlineCacheRemovedMessage.text'),
      );
    }
    if (browsers.isNotEmpty) {
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'browser-integration',
        message: _texts.text(
          'shell.notices.browserIntegrationMessage.text',
          params: {
            'browsers': [for (final b in browsers) b.label],
          },
        ),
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
    final search = _actions.trigger(
      tomSecretsId('shell.shortcuts.searchAction'),
      () {
        // On Settings the field searches the settings; elsewhere the vaults.
        if (!_onSettings) {
          setState(() => _destination = TomSecretsDestination.vaults);
        }
        _search.requestFocus();
      },
    );
    final lock = _actions.trigger(
      tomSecretsId('shell.shortcuts.lockAction'),
      _lock,
    );
    final refresh = _actions.trigger(
      tomSecretsId('shell.shortcuts.refreshAction'),
      () => context.read<TomSecretsRefresher>().refresh(),
    );
    final newEntry = _actions.trigger(
      tomSecretsId('shell.shortcuts.newEntryAction'),
      () => tomSecretsNewEntry(context),
    );
    final treeView = _actions.trigger(
      tomSecretsId('shell.shortcuts.treeViewAction'),
      () {
        session.listView = false;
      },
    );
    final listView = _actions.trigger(
      tomSecretsId('shell.shortcuts.listViewAction'),
      () {
        session.listView = true;
      },
    );
    for (final meta in [true, false]) {
      SingleActivator key(LogicalKeyboardKey k) =>
          SingleActivator(k, meta: meta, control: !meta);
      bindings[key(LogicalKeyboardKey.keyF)] = search;
      bindings[key(LogicalKeyboardKey.keyL)] = lock;
      bindings[key(LogicalKeyboardKey.keyR)] = refresh;
      bindings[key(LogicalKeyboardKey.keyN)] = newEntry;
      bindings[key(LogicalKeyboardKey.digit1)] = treeView;
      bindings[key(LogicalKeyboardKey.digit2)] = listView;
    }
    return bindings;
  }

  /// The `Text` element of [d]'s label on the rail.
  static String _railTextId(TomSecretsDestination d) => switch (d) {
    TomSecretsDestination.vaults => tomSecretsId('shell.rail.vaultsText'),
    TomSecretsDestination.environments => tomSecretsId(
      'shell.rail.environmentsText',
    ),
    TomSecretsDestination.conflicts => tomSecretsId('shell.rail.conflictsText'),
    TomSecretsDestination.clients => tomSecretsId('shell.rail.clientsText'),
    TomSecretsDestination.proposals => tomSecretsId('shell.rail.proposalsText'),
    TomSecretsDestination.health => tomSecretsId('shell.rail.healthText'),
    TomSecretsDestination.keys => tomSecretsId('shell.rail.keysText'),
    TomSecretsDestination.pairing => tomSecretsId('shell.rail.pairingText'),
    TomSecretsDestination.servers => tomSecretsId('shell.rail.serversText'),
    TomSecretsDestination.sharing => tomSecretsId('shell.rail.sharingText'),
    TomSecretsDestination.import => tomSecretsId('shell.rail.importText'),
    TomSecretsDestination.settings => tomSecretsId('shell.rail.settingsText'),
    TomSecretsDestination.status => tomSecretsId('shell.rail.statusText'),
  };

  /// The handoff a step of the setup assistant left for its screen.
  final TomSecretsSetupHandoffs _handoffs = TomSecretsSetupHandoffs();

  /// The setup assistant; a step's screen it asks for is opened here with
  /// the setup's values handed to it.
  Future<void> _openSetupAssistant() async {
    final handoff = await showTomSecretsSetupAssistant(
      context,
      readOnly: context.read<TomSecretsHost>().handheld,
    );
    if (handoff == null || !mounted) return;
    final screen = handoff.screen;
    _handoffs.put(handoff);
    // Add a realm is a dialog of the rail, not a destination.
    if (screen == TomSecretsSetupScreen.addRealm) {
      await tomSecretsAddRealmDialog(context);
      return;
    }
    setState(() => _destination = tomSecretsDestinationOfSetupScreen(screen));
  }

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final texts = TomTexts();
    String text(String id, String key) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key);
    // The rail's labels, by destination.
    final rail = {
      for (final d in TomSecretsDestination.values)
        d: text(_railTextId(d), 'label'),
    };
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
    // Proposals waiting for this device's owner key on its servers.
    final owner = context.watch<TomSecretsOwnerConsole>();
    // [D] The requested entries to fill count with the proposals
    // (protocol.md 5.11).
    final waitingPasskeys =
        (context.watch<TomSecretsAutofill?>()?.waitingPasskeys.length ?? 0) +
        context.watch<TomSecretsSession>().requestedEntries.length;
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
                builder: scope.wrap2(
                  (context, constraints) => SingleChildScrollView(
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
                            child: Column(
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TomTooltip(
                                      tomId: 'shell.rail.appTooltip',
                                      child: TomSecretsAvatar(
                                        icon: Icons.shield_rounded,
                                        colour: tomSecretsSeed,
                                        size: 38,
                                      ),
                                    ),
                                    // [D] Add a realm (protocol.md 6.15).
                                    TomSecretsAddRealmButton(),
                                  ],
                                ),
                                // [D] The device's realms, with more than one.
                                TomSecretsRealmSwitcher(
                                  onAllRealms: () => setState(() {
                                    if (!_allRealmsDestination) {
                                      _destination =
                                          TomSecretsDestination.vaults;
                                    }
                                  }),
                                ),
                              ],
                            ),
                          ),
                          onDestinationSelected: (i) => setState(() {
                            _destination = TomSecretsDestination.values[i];
                            // [D] A screen of one realm leaves the All
                            // realms view for the realm worked in.
                            if (!_allRealmsDestination) c.allRealms = false;
                          }),
                          destinations: [
                            NavigationRailDestination(
                              icon: const Icon(Icons.inventory_2_outlined),
                              selectedIcon: const Icon(
                                Icons.inventory_2_rounded,
                              ),
                              label: Text(rail[TomSecretsDestination.vaults]!),
                            ),
                            NavigationRailDestination(
                              icon: const Icon(Icons.view_column_outlined),
                              selectedIcon: const Icon(
                                Icons.view_column_rounded,
                              ),
                              label: Text(
                                rail[TomSecretsDestination.environments]!,
                              ),
                            ),
                            NavigationRailDestination(
                              icon: Badge.count(
                                key: const Key('tsm-conflicts-badge'),
                                count: conflicts,
                                isLabelVisible: conflicts > 0,
                                child: const Icon(Icons.call_split_outlined),
                              ),
                              selectedIcon: const Icon(
                                Icons.call_split_rounded,
                              ),
                              label: Text(
                                rail[TomSecretsDestination.conflicts]!,
                              ),
                            ),
                            NavigationRailDestination(
                              icon: Badge.count(
                                key: const Key('tsm-clients-badge'),
                                count: c.pendingApprovals + watched,
                                isLabelVisible:
                                    c.pendingApprovals + watched > 0,
                                child: const Icon(Icons.how_to_reg_outlined),
                              ),
                              selectedIcon: const Icon(
                                Icons.how_to_reg_rounded,
                              ),
                              label: Text(rail[TomSecretsDestination.clients]!),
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
                              label: Text(
                                rail[TomSecretsDestination.proposals]!,
                              ),
                            ),
                            NavigationRailDestination(
                              icon: const Icon(
                                Icons.health_and_safety_outlined,
                              ),
                              selectedIcon: const Icon(
                                Icons.health_and_safety_rounded,
                              ),
                              label: Text(rail[TomSecretsDestination.health]!),
                            ),
                            NavigationRailDestination(
                              icon: Badge.count(
                                key: const Key('tsm-keys-rail-badge'),
                                count: reminders.shown.length,
                                isLabelVisible: reminders.shown.isNotEmpty,
                                child: const Icon(Icons.key_outlined),
                              ),
                              selectedIcon: const Icon(Icons.key_rounded),
                              label: Text(rail[TomSecretsDestination.keys]!),
                            ),
                            NavigationRailDestination(
                              icon: const Icon(Icons.devices_other_outlined),
                              selectedIcon: const Icon(
                                Icons.devices_other_rounded,
                              ),
                              label: Text(rail[TomSecretsDestination.pairing]!),
                            ),
                            NavigationRailDestination(
                              icon: Badge.count(
                                key: const Key('tsm-servers-badge'),
                                count: owner.waiting,
                                isLabelVisible: owner.waiting > 0,
                                child: const Icon(Icons.dns_outlined),
                              ),
                              selectedIcon: const Icon(Icons.dns_rounded),
                              label: Text(rail[TomSecretsDestination.servers]!),
                            ),
                            NavigationRailDestination(
                              icon: Badge.count(
                                key: const Key('tsm-sharing-badge'),
                                count: session.inbox.length,
                                isLabelVisible: session.inbox.isNotEmpty,
                                child: const Icon(Icons.group_outlined),
                              ),
                              selectedIcon: const Icon(Icons.group_rounded),
                              label: Text(rail[TomSecretsDestination.sharing]!),
                            ),
                            NavigationRailDestination(
                              icon: const Icon(Icons.download_outlined),
                              selectedIcon: const Icon(Icons.download_rounded),
                              label: Text(rail[TomSecretsDestination.import]!),
                            ),
                            NavigationRailDestination(
                              icon: const Icon(Icons.settings_outlined),
                              selectedIcon: const Icon(Icons.settings_rounded),
                              label: Text(
                                rail[TomSecretsDestination.settings]!,
                              ),
                            ),
                            NavigationRailDestination(
                              icon: const Icon(Icons.monitor_heart_outlined),
                              selectedIcon: const Icon(Icons.monitor_heart),
                              label: Text(rail[TomSecretsDestination.status]!),
                            ),
                          ],
                        ),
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
                          // [D] The realm worked in, or every realm.
                          if (c.hasRealms) ...[
                            c.allRealms
                                ? TomText(
                                    tomId: 'realms.all.titleText',
                                    key: const Key('tsm-top-all-realms'),
                                  )
                                : TomSecretsRealmLabel(c.realmName),
                            SizedBox(width: TomSecretsSpacing.s),
                          ],
                          Expanded(
                            child: CallbackShortcuts(
                              bindings: {
                                const SingleActivator(
                                  LogicalKeyboardKey.escape,
                                ): _actions.trigger(
                                  tomSecretsId(
                                    'shell.shortcuts.clearSearchAction',
                                  ),
                                  () {
                                    if (_onSettings) _clearSettingsSearch();
                                  },
                                ),
                              },
                              child: TomTextField(
                                tomId: _onSettings
                                    ? tomSecretsId(
                                        'shell.top.settingsSearchField',
                                      )
                                    : tomSecretsId(
                                        'shell.top.vaultsSearchField',
                                      ),
                                key: const Key('tsm-search'),
                                controller: _onSettings
                                    ? _settingsQuery
                                    : _query,
                                focusNode: _search,
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(Icons.search),
                                  // The short hint of a narrow window;
                                  // else the field's own.
                                  hintText: narrowBar
                                      ? text(
                                          tomSecretsId(
                                            'shell.top.shortSearchText',
                                          ),
                                          'label',
                                        )
                                      : null,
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
                          TomSegmentedButton<bool>(
                            tomId: 'shell.top.viewSelect',
                            key: const Key('tsm-view-switch'),
                            segments: [
                              ButtonSegment(
                                value: false,
                                icon: const Icon(Icons.account_tree_outlined),
                                label: wideBar
                                    ? TomText(tomId: 'shell.top.treeOption')
                                    : null,
                                tooltip: text(
                                  tomSecretsId('shell.top.treeOption'),
                                  'label',
                                ),
                              ),
                              ButtonSegment(
                                value: true,
                                icon: const Icon(Icons.view_list_outlined),
                                label: wideBar
                                    ? TomText(tomId: 'shell.top.listOption')
                                    : null,
                                tooltip: text(
                                  tomSecretsId('shell.top.listOption'),
                                  'label',
                                ),
                              ),
                            ],
                            selected: {session.listView},
                            onSelectionChanged: (s) =>
                                session.listView = s.single,
                          ),
                          SizedBox(width: TomSecretsSpacing.s),
                          TomSegmentedButton<bool>(
                            tomId: 'shell.top.columnsSelect',
                            key: const Key('tsm-vaults-switch'),
                            segments: [
                              ButtonSegment(
                                value: true,
                                icon: const Icon(Icons.dns_outlined),
                                label: wideBar
                                    ? TomText(
                                        tomId: 'shell.top.vaultAwareOption',
                                      )
                                    : null,
                                tooltip: text(
                                  tomSecretsId('shell.top.vaultAwareTooltip'),
                                  'tooltip',
                                ),
                              ),
                              ButtonSegment(
                                value: false,
                                icon: const Icon(Icons.table_rows_outlined),
                                label: wideBar
                                    ? TomText(tomId: 'shell.top.uniformOption')
                                    : null,
                                tooltip: text(
                                  tomSecretsId('shell.top.uniformTooltip'),
                                  'tooltip',
                                ),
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
                              child: tomSecretsInPackageScope(
                                'tom_sync_ui',
                                () => TomSyncIndicator(
                                  key: Key('tsm-sync-${s.name}'),
                                  iconOnly: true,
                                  presentation: TomSyncPresentation.of(
                                    tomSecretsSyncSummary(s, texts),
                                  ),
                                ),
                              ),
                            ),
                          if (c.pendingApprovals > 0) ...[
                            Tooltip(
                              message: texts.count(
                                'shell.top.approvalsWaitingMessage',
                                c.pendingApprovals,
                              ),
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
                            TomIconButton(
                              tomId: 'shell.top.keysDueIconButton',
                              params: {'count': c.expiringKeys.length},
                              onPressed: _actions.trigger(
                                tomSecretsId('shell.top.keysDueIconButton'),
                                () => setState(
                                  () =>
                                      _destination = TomSecretsDestination.keys,
                                ),
                              ),
                              icon: Badge.count(
                                key: const Key('tsm-keys-badge'),
                                count: c.expiringKeys.length,
                                child: const Icon(Icons.key_outlined),
                              ),
                            ),
                          if (session.saving.isNotEmpty) ...[
                            TomSecretsSavingIndicator(),
                            SizedBox(width: TomSecretsSpacing.s),
                          ],
                          TomSecretsRefreshButton(showTime: !narrowBar),
                          // Help: the setup assistant (tsm_next11b).
                          TomPopupMenuButton<String>(
                            tomId: 'shell.top.helpSelect',
                            key: const Key('tsm-help'),
                            icon: const Icon(Icons.help_outline_rounded),
                            itemBuilder: (_) => [
                              TomPopupMenuItem(
                                tomId: 'shell.top.setupAssistantMenuItem',
                                key: const Key('tsm-help-setup'),
                                value: 'setup',
                                onTap: _actions.trigger(
                                  'shell.top.setupAssistantMenuItem',
                                  _openSetupAssistant,
                                ),
                                child: TomText(
                                  tomId: 'shell.top.setupAssistantMenuItem',
                                ),
                              ),
                            ],
                          ),
                          TomIconButton(
                            tomId: 'shell.top.lockIconButton',
                            key: const Key('tsm-lock'),
                            icon: const Icon(Icons.lock_outline),
                            onPressed: _actions.trigger(
                              'shell.top.lockIconButton',
                              _lock,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    TomSecretsWaitingSaveBanner(),
                    if (tomSecretsShowsDemoVault(session))
                      TomSecretsDemoBanner(
                        hintId: tomSecretsMayLeaveDemo(context)
                            ? tomSecretsId('shell.demo.leaveHintText')
                            : tomSecretsId('shell.demo.userGuideHintText'),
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
                    TomSecretsStaleLoginItemsBanner(),
                    Expanded(
                      child: c.allRealms && _allRealmsDestination
                          ? TomSecretsAllRealmsView(
                              tab: _allRealmsTab,
                              onTab: (tab) => setState(
                                () => _destination = _destinationOf(tab),
                              ),
                              onOpen: () => setState(
                                () =>
                                    _destination = TomSecretsDestination.vaults,
                              ),
                              // A key's row: its realm's Keys screen.
                              onShowKeys: (realm) async {
                                await c.selectRealm(realm);
                                if (mounted) {
                                  setState(
                                    () => _destination =
                                        TomSecretsDestination.keys,
                                  );
                                }
                              },
                            )
                          // [D] Each realm's screens are its own: a realm
                          // worked in anew builds them afresh.
                          : KeyedSubtree(
                              key: ValueKey('tsm-realm-screens-${c.realmName}'),
                              child: Provider<TomSecretsSetupHandoffs>.value(
                                value: _handoffs,
                                child: switch (_destination) {
                                  TomSecretsDestination.vaults =>
                                    TomSecretsVaultBrowser(
                                      clipboard: widget.clipboard,
                                    ),
                                  TomSecretsDestination.environments =>
                                    TomSecretsEnvironmentsView(
                                      clipboard: widget.clipboard,
                                    ),
                                  TomSecretsDestination.conflicts =>
                                    TomSecretsConflictsView(),
                                  TomSecretsDestination.clients =>
                                    TomSecretsClientsView(),
                                  TomSecretsDestination.proposals =>
                                    TomSecretsProposalsView(),
                                  TomSecretsDestination.health =>
                                    TomSecretsHealthView(
                                      onOpen: (ref) {
                                        setState(
                                          () => _destination =
                                              TomSecretsDestination.vaults,
                                        );
                                        context
                                                .read<TomSecretsSession>()
                                                .selectedEntry =
                                            ref;
                                      },
                                    ),
                                  TomSecretsDestination.keys =>
                                    TomSecretsKeysView(
                                      onOpen: (ref) {
                                        setState(
                                          () => _destination =
                                              TomSecretsDestination.vaults,
                                        );
                                        context
                                                .read<TomSecretsSession>()
                                                .selectedEntry =
                                            ref;
                                      },
                                    ),
                                  TomSecretsDestination.pairing =>
                                    TomSecretsPairingView(),
                                  TomSecretsDestination.servers =>
                                    TomSecretsOwnerView(),
                                  TomSecretsDestination.sharing =>
                                    TomSecretsSharingView(),
                                  TomSecretsDestination.import =>
                                    TomSecretsImportView(),
                                  TomSecretsDestination.settings =>
                                    TomSecretsSettingsView(
                                      search: _settingsSearch,
                                      onShowServers: () => setState(
                                        () => _destination =
                                            TomSecretsDestination.servers,
                                      ),
                                    ),
                                  TomSecretsDestination.status =>
                                    TomSecretsStatusView(),
                                },
                              ),
                            ),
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
/// last synced at its last fetch. The words it hands the indicator are the
/// sub-section `shell.sync`, read with [texts].
TomSyncSummary tomSecretsSyncSummary(TomSecretsStoreState s, TomTexts texts) =>
    TomSyncSummary(
      scope: s.name,
      state: s.notPushed > 0 ? TomSyncState.dirty : TomSyncState.clean,
      offline: s.isOffline,
      pendingCount: s.notPushed,
      lastSyncedAt: s.fetchedAt,
      offlineLocations: s.isOffline
          ? [TomOfflineLocation(label: s.name, pendingCount: s.notPushed)]
          : const [],
      noun: texts.text('shell.sync.changeMessage.text'),
      nounPlural: texts.text('shell.sync.changesMessage.text'),
      applicationName: texts.text('shell.sync.applicationMessage.text'),
    );

/// The [TomSecretsReminderBanner.openButtonId] of a shell whose keys are
/// renewed in Settings (the mobile shell).
final String tomSecretsReminderOpenSettingsId = tomSecretsId(
  'shell.reminders.openSettingsButton',
);

/// The banner of the keys due (part-key-rotation, Reminders): what is due,
/// the button [openButtonId] (to the screen where the key is renewed), and
/// Snooze until each key's next reminder step.
class TomSecretsReminderBanner extends TomStatelessWidget {
  /// The banner of [keys].
  TomSecretsReminderBanner({
    super.key,
    required this.keys,
    required this.onOpen,
    required this.onSnooze,
    String? openButtonId,
  }) : openButtonId =
           openButtonId ?? tomSecretsId('shell.reminders.openKeysButton');

  /// The keys due.
  final List<TomSecretsDueKey> keys;

  /// Opens where they are renewed.
  final VoidCallback onOpen;

  /// Snoozes them until their next step.
  final Future<void> Function() onSnooze;

  /// The id of the open button's `Button` element (its `label`), in the
  /// scope the banner is constructed in; it runs as the action of that id.
  final String openButtonId;

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final actions = TomSecretsActions();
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
        TomTexts().count(
          'shell.reminders.dueMessage',
          keys.length,
          params: {
            'keys': [for (final k in keys.take(3)) tomSecretsText(k.label)],
            'more': keys.length > 3,
          },
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'shell.reminders.snoozeButton',
          key: const Key('tsm-reminder-snooze'),
          onPressed: actions.trigger('shell.reminders.snoozeButton', onSnooze),
        ),
        TomFilledButton(
          tomId: openButtonId,
          key: const Key('tsm-reminder-open'),
          tonal: true,
          onPressed: actions.trigger(openButtonId, onOpen),
        ),
      ],
    );
  }
}

/// "Saving…" with a small spinner, while a save goes to GitHub
/// ([TomSecretsSession.saving]): the change is shown already, its commit
/// takes seconds.
class TomSecretsSavingIndicator extends TomStatelessWidget {
  /// The indicator.
  TomSecretsSavingIndicator({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final stores = context.watch<TomSecretsSession>().saving;
    return TomTooltip(
      tomId: 'shell.saving.savingTooltip',
      params: {'stores': stores.toList()},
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
          TomText(tomId: 'shell.saving.savingText'),
        ],
      ),
    );
  }
}

/// The Refresh action (Cmd/Ctrl+R): fetches every vault now, with the time
/// of the last fetch beside it and a spinner while it runs.
class TomSecretsRefreshButton extends TomStatelessWidget {
  /// The button; [showTime]: the last fetch's time beside it (else only in
  /// its tooltip; a failed fetch is said beside it always).
  TomSecretsRefreshButton({super.key, this.showTime = true});

  /// Whether "fetched hh:mm" stands beside the button.
  final bool showTime;

  @override
  Widget buildContent(BuildContext context) {
    final refresher = context.watch<TomSecretsRefresher>();
    final actions = TomSecretsActions();
    final last = refresher.lastFetch;
    final problem = refresher.problem;
    final shortcut = defaultTargetPlatform == TargetPlatform.macOS
        ? '⌘R'
        : 'Ctrl+R';
    final params = <String, Object?>{
      'time': last == null ? null : tomSecretsClockTime(last),
      'shortcut': shortcut,
      'problem': problem,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showTime || problem != null)
          TomText(
            tomId: problem == null
                ? (last == null
                      ? tomSecretsId('shell.refresh.notFetchedText')
                      : tomSecretsId('shell.refresh.fetchedText'))
                : switch (refresher.problemKind) {
                    'offline' => tomSecretsId('shell.refresh.offlineText'),
                    'token_expired' => tomSecretsId(
                      'shell.refresh.tokenExpiredText',
                    ),
                    _ => tomSecretsId('shell.refresh.failedText'),
                  },
            params: params,
            key: const Key('tsm-last-fetch'),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: problem == null
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : Theme.of(context).colorScheme.error,
            ),
          ),
        TomIconButton(
          tomId: 'shell.refresh.refreshIconButton',
          params: params,
          key: const Key('tsm-refresh'),
          onPressed: refresher.refreshing
              ? null
              : actions.trigger(
                  'shell.refresh.refreshIconButton',
                  refresher.refresh,
                ),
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

/// The rail's destination of a setup step's [screen]: the First run, done
/// on this device already, shows its result on Status; Add a realm is the
/// rail's dialog (opened by the shell, the vaults behind it).
TomSecretsDestination tomSecretsDestinationOfSetupScreen(
  TomSecretsSetupScreen screen,
) => switch (screen) {
  TomSecretsSetupScreen.pairing => TomSecretsDestination.pairing,
  TomSecretsSetupScreen.serverGroups => TomSecretsDestination.pairing,
  TomSecretsSetupScreen.servers => TomSecretsDestination.servers,
  TomSecretsSetupScreen.keys => TomSecretsDestination.keys,
  TomSecretsSetupScreen.firstRun => TomSecretsDestination.status,
  TomSecretsSetupScreen.addRealm => TomSecretsDestination.vaults,
};
