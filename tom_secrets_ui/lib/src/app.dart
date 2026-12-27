// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The manager app's root: the controllers of part-app's State provided to
/// the widget tree, and the screen the connection's phase calls for.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsBreachCheck;

import 'host_bridge.dart';
import 'language.dart';
import 'widgets/selectable.dart';
import 'ports/desktop_ports.dart';
import 'ports/service_host.dart';
import 'screens/first_run_wizard.dart';
import 'screens/gate_screens.dart';
import 'screens/pin_fields.dart';
import 'screens/invite_link_opener.dart';
import 'screens/main_shell.dart';
import 'screens/service_choice_screen.dart';
import 'state/approval_watch.dart';
import 'state/owner_console.dart';
import 'state/auto_type.dart';
import 'state/all_realms.dart';
import 'state/autofill.dart';
import 'state/first_run_model.dart';
import 'state/health.dart';
import 'state/os_unlock.dart';
import 'state/refresher.dart';
import 'state/service_choice.dart';
import 'state/service_connection.dart';
import 'state/session_state.dart';
import 'state/stale_login_items.dart';
import 'state/text_ref.dart' show tomSecretsId;
import 'state/usage_alerts.dart';
import 'state/windows_passkeys.dart';
import 'widgets/style.dart';

/// Whether the check while open ([TomSecretsRefresher]) runs in lifecycle
/// [state]: while the window or screen is shown (resumed; inactive, a
/// desktop window that lost the focus) and, on a desktop, also while its
/// window is hidden (minimised, covered by other windows or a full-screen
/// remote session, closed to the menu bar), so a vault another device
/// changed shows within the interval, not at the service's own refresh
/// minutes later. A phone's app checks only while in front (its engine
/// refreshes read-only in the background).
bool tomSecretsChecksWhileOpen(
  AppLifecycleState state, {
  required bool handheld,
}) => switch (state) {
  AppLifecycleState.resumed || AppLifecycleState.inactive => true,
  AppLifecycleState.hidden => !handheld,
  AppLifecycleState.paused || AppLifecycleState.detached => false,
};

/// The Tom Secrets Manager app over [host].
///
/// Its screens read their texts and grades under the scope it is
/// constructed in (the apps construct it in `tomSecretsUiScope`).
class TomSecretsApp extends TomStatefulWidget {
  /// The app; a test passes a [connection] it controls.
  TomSecretsApp({super.key, required this.host, this.connection});

  /// The host's capabilities.
  final TomSecretsHost host;

  /// The connection, when the caller made it (tests); else one over the
  /// host's service.
  final TomSecretsServiceConnection? connection;

  @override
  State<TomSecretsApp> createState() => _TomSecretsAppState();
}

class _TomSecretsAppState extends TomState<TomSecretsApp>
    with WidgetsBindingObserver {
  // The texts of what the app hands to the OS (notifications, the tray
  // menu), read under the scope the app is constructed in.
  late final TomTexts _texts = widget.constructionScope.runInScope(
    TomTexts.new,
  );
  // The host of the kind chosen at start-up, where the app chooses.
  late final TomSecretsSwitchingServiceHost? _switching =
      widget.host.serviceHosts == null
      ? null
      : TomSecretsSwitchingServiceHost(
          widget.host.serviceHosts!,
          initial: widget.host.serviceHosts!.kinds.first,
        );
  late final TomSecretsServiceConnection _connection =
      widget.connection ??
      TomSecretsServiceConnection(_switching ?? widget.host.service);
  late final TomSecretsServiceChoice? _choice = _switching == null
      ? null
      : TomSecretsServiceChoice(
          hosts: widget.host.serviceHosts!,
          switching: _switching,
          connection: _connection,
          preferences: widget.host.preferences,
          askAtStart: widget.host.askServiceAtStart,
        );
  late final TomSecretsSession _session = TomSecretsSession(
    _connection,
    widget.host.preferences,
    systemVaultsReadOnly: widget.host.systemVaultsReadOnly,
    mailboxRelayFor: widget.host.mailboxRelayFor,
  );
  // The other builds' login items, where the host finds them.
  late final TomSecretsStaleLoginItemsModel? _staleLoginItems =
      widget.host.staleLoginItems == null
      ? null
      : TomSecretsStaleLoginItemsModel(
          port: widget.host.staleLoginItems!,
          preferences: widget.host.preferences,
        );
  late final TomSecretsRefresher _refresher = TomSecretsRefresher(
    connection: _connection,
    preferences: widget.host.preferences,
  );
  late final TomProtectedClipboard _clipboard = TomProtectedClipboard(
    port: widget.host.clipboard,
    clearAfter: widget.host.clipboardClearAfter,
  );
  // Constructed in the app's scope: it words the OS prompt's reasons.
  late final TomSecretsOsUnlock _osUnlock = widget.constructionScope.runInScope(
    () => TomSecretsOsUnlock(
      connection: _connection,
      host: widget.host.osUnlock,
      preferences: widget.host.preferences,
    ),
  );
  // The other unlocked realms' sessions, for the fills across realms
  // (protocol.md 6.15); only where the host fills from the app.
  late final TomSecretsAllRealms? _fillRealms =
      widget.host.autofill == null && widget.host.windowsPasskeys == null
      ? null
      : TomSecretsAllRealms(
          _connection,
          widget.host.preferences,
          skip: () => _session.realm,
        );
  late final TomSecretsAutofill? _autofill = widget.host.autofill == null
      ? null
      : TomSecretsAutofill(
          port: widget.host.autofill!,
          session: _session,
          preferences: widget.host.preferences,
          otherRealms: _fillRealms,
        );
  late final TomSecretsWindowsPasskeys? _windowsPasskeys =
      widget.host.windowsPasskeys == null
      ? null
      : TomSecretsWindowsPasskeys(
          port: widget.host.windowsPasskeys!,
          session: _session,
          otherRealms: _fillRealms,
        );
  // The host's breach check, else the range API over a client of the app's
  // own (closed with the app).
  late final TomSecretsBreachCheck? _ownBreachCheck =
      widget.host.breachCheck == null ? TomSecretsBreachCheck() : null;
  late final TomSecretsHealth _health = TomSecretsHealth(
    session: _session,
    preferences: widget.host.preferences,
    check: widget.host.breachCheck ?? _ownBreachCheck!,
  );
  late final TomSecretsQuickAccess _quickAccess = TomSecretsQuickAccess(
    session: _session,
    preferences: widget.host.preferences,
    keyboard: widget.host.keyboard,
    hotkeys: widget.host.hotkeys,
    window: widget.host.window,
    macOS: widget.host.macOS,
  );
  late final TomSecretsApprovalWatch _watch = TomSecretsApprovalWatch(
    connection: _connection,
    preferences: widget.host.preferences,
    notifier: widget.host.notifier,
    window: widget.host.window,
    texts: _texts,
  );
  // The owner of tsm servers: the owner key in the host's keychain, the
  // proposals waiting for it polled and told (protocol.md 6.26).
  late final TomSecretsOwnerConsole _owner = TomSecretsOwnerConsole(
    keychain: widget.host.ownerKeychain ?? () async => null,
    preferences: widget.host.preferences,
    notifier: widget.host.notifier,
    window: widget.host.window,
    texts: _texts,
  );
  // The alerts on unusual use, where this device computes them (7.8).
  late final TomSecretsUsageAlerts? _alerts = widget.host.alertState == null
      ? null
      : TomSecretsUsageAlerts(
          connection: _connection,
          notifier: widget.host.notifier,
          window: widget.host.window,
          state: widget.host.alertState,
          texts: _texts,
        );
  late final TomSecretsHostBridge _bridge = TomSecretsHostBridge(
    host: widget.host,
    connection: _connection,
    osUnlock: _osUnlock,
    health: _health,
    quickAccess: _quickAccess,
    texts: _texts,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_staleLoginItems?.start().catchError((Object _) {}));
    _bridge.start();
    _health.start();
    _watch.start();
    unawaited(_owner.start());
    _alerts?.start();
    unawaited(_quickAccess.registerHotkeys());
    if (widget.connection == null) {
      final choice = _choice;
      unawaited(choice == null ? _connection.connect() : choice.start());
    }
    unawaited(_autofill?.refresh());
    unawaited(_windowsPasskeys?.refresh());
  }

  /// The check while open follows the window ([tomSecretsChecksWhileOpen]).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _refresher.foreground = tomSecretsChecksWhileOpen(
      state,
      handheld: widget.host.handheld,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresher.dispose();
    _staleLoginItems?.dispose();
    _bridge.dispose();
    _health.dispose();
    _watch.dispose();
    _owner.dispose();
    _alerts?.dispose();
    _quickAccess.dispose();
    _ownBreachCheck?.close();
    _autofill?.dispose();
    _windowsPasskeys?.dispose();
    _fillRealms?.dispose();
    _osUnlock.dispose();
    _session.dispose();
    _choice?.dispose();
    if (widget.connection == null) _connection.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => MultiProvider(
    providers: [
      Provider<TomSecretsHost>.value(value: widget.host),
      ChangeNotifierProvider.value(value: _connection),
      // Null where the app does not choose its service (watched as
      // nullable).
      ChangeNotifierProvider<TomSecretsServiceChoice?>.value(value: _choice),
      ChangeNotifierProvider.value(value: _session),
      ChangeNotifierProvider.value(value: _refresher),
      ChangeNotifierProvider<TomSecretsStaleLoginItemsModel?>.value(
        value: _staleLoginItems,
      ),
      ChangeNotifierProvider.value(value: _osUnlock),
      ChangeNotifierProvider.value(value: _health),
      ChangeNotifierProvider.value(value: _quickAccess),
      ChangeNotifierProvider<TomSecretsApprovalWatch?>.value(value: _watch),
      ChangeNotifierProvider.value(value: _owner),
      // Null where this device computes no alerts (watched as nullable).
      ChangeNotifierProvider<TomSecretsUsageAlerts?>.value(value: _alerts),
      // Null where the host has no AutoFill (watched as nullable).
      ChangeNotifierProvider<TomSecretsAutofill?>.value(value: _autofill),
      ChangeNotifierProvider<TomSecretsWindowsPasskeys?>.value(
        value: _windowsPasskeys,
      ),
    ],
    child: MaterialApp(
      // The product's name (a proper name, i18n.md § 9).
      title: 'Tom Secrets Manager',
      debugShowCheckedModeBanner: false,
      theme: tomSecretsTheme(Brightness.light),
      darkTheme: tomSecretsTheme(Brightness.dark),
      // The language shown (tsm_i18n12), for Material's own texts too.
      locale: tomSecretsLocale,
      supportedLocales: tomSecretsLocales,
      localizationsDelegates: tomSecretsLocalizationsDelegates,
      // Every screen's and dialog's text can be selected (tsm_ux15).
      builder: tomSecretsSelectableApp,
      home: _Gate(clipboard: _clipboard),
    ),
  );
}

class _Gate extends TomStatelessWidget {
  _Gate({required this.clipboard});

  final TomProtectedClipboard clipboard;

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final keyFiles = context.read<TomSecretsHost>().keyFiles;
    if (c.firstRunOpen) return _FirstRunGate();
    final choice = context.watch<TomSecretsServiceChoice?>();
    if (choice != null && choice.asking) {
      return ChangeNotifierProvider<TomSecretsServiceChoice>.value(
        value: choice,
        child: TomSecretsServiceChoiceScreen(),
      );
    }
    return switch (c.phase) {
      TomSecretsConnectionPhase.attached =>
        c.locked
            ? TomSecretsUnlockScreen(keyFiles: keyFiles)
            : c.pinStep != null
            ? TomSecretsPinStepScreen()
            // [D] An invitation link the OS opened: "Add a realm" once
            // unlocked.
            : TomSecretsInviteLinkOpener(
                child:
                    context.read<TomSecretsHost>().shell?.call(
                      context,
                      clipboard,
                    ) ??
                    TomSecretsMainShell(clipboard: clipboard),
              ),
      TomSecretsConnectionPhase.claimNeeded => TomSecretsClaimScreen(
        keyFiles: keyFiles,
      ),
      _ => TomSecretsConnectionScreen(),
    };
  }
}

/// The First run wizard, once the host handed over where it writes.
class _FirstRunGate extends TomStatefulWidget {
  _FirstRunGate();

  @override
  State<_FirstRunGate> createState() => _FirstRunGateState();
}

class _FirstRunGateState extends TomState<_FirstRunGate> {
  TomSecretsFirstRunModel? _model;
  Object? _failure;

  @override
  void initState() {
    super.initState();
    final host = context.read<TomSecretsHost>();
    final connection = context.read<TomSecretsServiceConnection>();
    connection.host.firstRun().then(
      (firstRun) {
        if (!mounted) return;
        setState(
          () => _model = TomSecretsFirstRunModel(
            firstRun: firstRun,
            connection: connection,
            discovery: host.pairingDiscovery,
            ownAddresses: host.pairingAddresses,
            demoToken: host.demoToken,
            createDemo: host.createDemo,
          ),
        );
      },
      onError: (Object e) {
        if (mounted) setState(() => _failure = e);
      },
    );
  }

  @override
  void dispose() {
    _model?.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final model = _model;
    if (model != null) return TomSecretsFirstRunWizard(model: model);
    return TomSecretsGateCard(
      titleId: tomSecretsId('app.firstRunGate.titleText'),
      icon: Icons.key_rounded,
      children: [
        if (_failure == null)
          const Center(child: CircularProgressIndicator())
        else
          TomText(
            tomId: 'app.firstRunGate.failedText',
            params: {'failure': _failure},
          ),
      ],
    );
  }
}
