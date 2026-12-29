// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What the app does with the host's capabilities as the service's state
/// changes (part-app): the tray icon and its menu, the system notifications
/// for an unlock request and an approval prompt while the window is closed
/// (DP-31), keeping the window out
/// of screen capture (DP-33), and starting at login on the first start
/// (DP-30).
///
/// Its texts are the sections `notifications` and `tray`, read with the
/// [TomTexts] it is given (the app passes one constructed in its own
/// construction scope), resolved when a notification or the tray menu is
/// handed to the OS.
library;

import 'dart:async';

import 'package:tom_core_kernel/tom_core_kernel.dart'
    show TomAuthState, TomAuthorization, TomTexts;

import 'language.dart';
import 'ports/desktop_ports.dart';
import 'state/auto_type.dart';
import 'state/health.dart';
import 'state/os_unlock.dart';
import 'state/proposals.dart';
import 'state/reminders.dart';
import 'state/service_connection.dart';
import 'state/text_ref.dart';

/// The device preference keys the bridge keeps.
abstract final class TomSecretsHostPreferenceKeys {
  /// Whether the window is kept out of screen capture: `on` (the default,
  /// DP-33) or `off`.
  static const captureExcluded = 'window.captureExcluded';

  /// Set once start-at-login was switched on at the first start (DP-30), so
  /// the user's own choice later is never overridden.
  static const loginItemSet = 'loginItem.initialised';
}

/// Connects the host's capabilities to the connection's state.
final class TomSecretsHostBridge {
  /// A bridge for [host] following [connection]; [osUnlock] keeps the OS
  /// unlock's items; [health]'s breach-check runs become notifications.
  /// [texts] reads its notifications and tray menu, by default a
  /// [TomTexts] of the scope it is constructed in.
  TomSecretsHostBridge({
    required this.host,
    required this.connection,
    this.osUnlock,
    this.health,
    this.quickAccess,
    TomTexts? texts,
  }) : texts = texts ?? TomTexts();

  /// The texts of its notifications and tray menu.
  final TomTexts texts;

  /// Whether the element [id] (a tray item, a notification's action) is
  /// offered under the policy: `full` only, as an action that runs.
  bool _allowed(String id) =>
      TomAuthorization.resolveAuth(texts.path(id)) == TomAuthState.full;

  /// The host.
  final TomSecretsHost host;

  /// The connection.
  final TomSecretsServiceConnection connection;

  /// The OS unlock, or null.
  final TomSecretsOsUnlock? osUnlock;

  /// The health report, or null.
  final TomSecretsHealth? health;

  /// Quick access and auto-type, or null.
  final TomSecretsQuickAccess? quickAccess;
  TomSecretsAutoTypeOutcome? _notifiedOutcome;

  StreamSubscription<TomSecretsBreachRun>? _breachRuns;

  StreamSubscription<Map<String, Object?>>? _events;
  StreamSubscription<TomSecretsSessionEvent>? _session;
  int? _lastStart;
  Timer? _daily;
  bool _reminding = false;
  bool _started = false;

  /// The clock of the daily reminder (tests set it).
  DateTime Function() clock = DateTime.now;

  /// Applies the device's settings and starts following the connection.
  void start() {
    if (_started) return;
    _started = true;
    connection.addListener(_update);
    _events = connection.events.listen(_onEvent);
    _session = host.sessionEvents?.events.listen(
      (e) => unawaited(onSessionEvent(e)),
    );
    // A host without notifications (a phone) shows the runs in its shell.
    if (host.notifier != null) {
      _breachRuns = health?.runs.listen(
        (run) => unawaited(notifyBreachRun(run)),
      );
    }
    unawaited(applyCaptureSetting());
    unawaited(_initLoginItem());
    // While the app runs, a due key is notified once a day (part-key-
    // rotation, Reminders); the hour checks for the next day's.
    _daily = Timer.periodic(
      const Duration(hours: 1),
      (_) => unawaited(remind()),
    );
    quickAccess?.addListener(_onQuickAccess);
    // The tray's menu and tooltip in the language chosen (tsm_i18n12).
    _language = TomSecretsLanguage.current?..addListener(_update);
    _update();
  }

  TomSecretsLanguage? _language;

  /// An auto-type run that did not type everything is said in a
  /// notification (the window is hidden while it types).
  void _onQuickAccess() {
    final outcome = quickAccess?.lastOutcome;
    if (outcome == null || identical(outcome, _notifiedOutcome)) return;
    _notifiedOutcome = outcome;
    if (outcome.result == TomSecretsAutoTypeResult.typed) return;
    final notifier = host.notifier;
    if (notifier == null) return;
    unawaited(
      notifier.notify(
        title: outcome.result == TomSecretsAutoTypeResult.stopped
            ? texts.text('notifications.autoTypeStoppedMessage.text')
            : texts.text('notifications.autoTypeNotStartedMessage.text'),
        body: switch (outcome.message) {
          final message? => tomSecretsText(message, texts),
          null => '',
        },
        onClick: host.window == null
            ? null
            : () => unawaited(host.window!.show()),
      ),
    );
  }

  /// Shows a run of the breach check as a notification (DP-39), whether the
  /// window is open or not, with the action "Turn off breach check"; a
  /// click opens the window at Health. Never a password or a title.
  Future<void> notifyBreachRun(TomSecretsBreachRun run) async {
    final notifier = host.notifier;
    final health = this.health;
    if (notifier == null || health == null) return;
    final window = host.window;
    await notifier.notify(
      title: texts.count('notifications.breachTitleMessage', run.breached),
      body: texts.text(
        'notifications.breachMessage.text',
        params: {
          'checked': run.checked,
          'breached': run.breached,
          'full': run.full,
        },
      ),
      onClick: () {
        health.requestShow();
        if (window != null) unawaited(window.show());
      },
      actions: [
        if (_allowed(tomSecretsId('notifications.turnOffBreachCheckAction')))
          TomSecretsNotificationAction(
            id: 'turn-off-breach-check',
            label: texts.text('notifications.turnOffBreachCheckAction.label'),
            onPressed: () => unawaited(health.setBreachEnabled(false)),
          ),
      ],
    );
  }

  /// Notifies the keys due, once a day; a click opens the window.
  Future<bool> remind() async {
    final notifier = host.notifier;
    if (notifier == null || connection.expiringKeys.isEmpty || _reminding) {
      return false;
    }
    _reminding = true;
    try {
      final window = host.window;
      return await TomSecretsReminders(
        connection,
        host.preferences,
      ).notifyDaily(
        notifier,
        now: clock(),
        texts: texts,
        onClick: window == null ? null : () => unawaited(window.show()),
      );
    } finally {
      _reminding = false;
    }
  }

  /// Whether the window is to be kept out of capture (default on, DP-33).
  bool get captureExcluded =>
      host.preferences.read(TomSecretsHostPreferenceKeys.captureExcluded) !=
      'off';

  /// Applies [captureExcluded] to the window.
  Future<bool> applyCaptureSetting() => host.captureGuard.supported
      ? host.captureGuard.setExcluded(captureExcluded)
      : Future.value(false);

  Future<void> _initLoginItem() async {
    final item = host.loginItem;
    if (item == null) return;
    final prefs = host.preferences;
    if (prefs.read(TomSecretsHostPreferenceKeys.loginItemSet) != null) return;
    try {
      await item.setEnabled(true);
      await prefs.write(TomSecretsHostPreferenceKeys.loginItemSet, 'yes');
    } on Object {
      // A platform that refuses leaves it off; the setting can be tried
      // again from the Settings screen.
    }
  }

  /// Stops the service; its session's OS unlock items are forgotten.
  Future<void> stopService() async {
    await osUnlock?.forgetSession();
    try {
      await connection.stopService();
    } on Object {
      // Stopped already, or it refuses: the next start asks for the unlock.
    }
  }

  /// The desktop session's [event] (the app is the sensor, part-service):
  /// the screen lock locks the service in lock mode (c), sleep when the
  /// service's settings say `lockOnSleep`.
  Future<void> onSessionEvent(TomSecretsSessionEvent event) async {
    final c = connection;
    if (c.phase != TomSecretsConnectionPhase.attached || c.locked) return;
    try {
      switch (event) {
        case TomSecretsSessionEvent.screenLocked:
          if (c.lockMode == 'c') await c.lock();
        case TomSecretsSessionEvent.sleep:
          final settings = await c.request('settings.get');
          final lock =
              ((settings['device'] as Map?)?['serviceLock'] as Map?) ??
              const {};
          if (lock['lockOnSleep'] == true) await c.lock();
      }
    } on Object {
      // Locked meanwhile, or the service went away.
    }
  }

  void _update() {
    // A service of another start (started again, or after a crash) drops
    // the session items of the older one.
    final start = connection.serviceStart;
    if (start != null && start != _lastStart) {
      _lastStart = start;
      unawaited(osUnlock?.dropStale().catchError((Object _) {}));
    }
    // The keys due arrive with the status at the unlock, too.
    if (connection.expiringKeys.isNotEmpty) unawaited(remind());
    final tray = host.tray;
    if (tray == null) return;
    final c = connection;
    final attached = c.phase == TomSecretsConnectionPhase.attached;
    final inApp = attached && c.report['inApp'] == true;
    final state = !attached || c.locked
        ? (c.needsAttention
              ? TomSecretsTrayState.attention
              : TomSecretsTrayState.locked)
        : (c.needsAttention
              ? TomSecretsTrayState.attention
              : TomSecretsTrayState.unlocked);
    final window = host.window;
    // A menu item the policy hides is left out; one it disables is shown
    // without its action.
    TomSecretsTrayItem? item(
      String id, {
      Map<String, Object?>? params,
      void Function()? onSelected,
    }) {
      final grade = TomAuthorization.resolveAuth(texts.path(id));
      if (grade == TomAuthState.none) return null;
      // The item's label; its id is a literal where the item is made.
      final label = '$id.label';
      return TomSecretsTrayItem(
        texts.text(label, params: params),
        onSelected: grade == TomAuthState.full ? onSelected : null,
      );
    }

    unawaited(
      tray.update(
        state: state,
        tooltip: texts.text(
          'tray.statusTooltip.tooltip',
          params: {'status': statusLine()},
        ),
        items: [
          if (window != null)
            ?item(
              tomSecretsId('tray.openMenuItem'),
              onSelected: () => unawaited(window.show()),
            ),
          if (attached && !c.locked && quickAccess != null)
            ?item(
              tomSecretsId('tray.quickAccessMenuItem'),
              onSelected: () => unawaited(quickAccess!.open()),
            ),
          if (attached && !c.locked)
            ?item(
              tomSecretsId('tray.lockMenuItem'),
              onSelected: () => unawaited(c.lock().catchError((Object _) {})),
            ),
          if (attached &&
              ((osUnlock?.hasSession ?? false) ||
                  c.quickUnlock.pinArmed ||
                  c.quickUnlock.tokenArmed))
            ?item(
              tomSecretsId('tray.lockCompletelyMenuItem'),
              onSelected: () => unawaited(
                (osUnlock?.lockCompletely() ?? c.lock(completely: true))
                    .catchError((Object _) {}),
              ),
            ),
          if (attached && c.locked && window != null)
            ?item(
              tomSecretsId('tray.unlockMenuItem'),
              onSelected: () => unawaited(window.show()),
            ),
          if (c.pendingApprovals > 0)
            ?item(
              tomSecretsId('tray.approvalsMenuItem'),
              params: {'count': c.pendingApprovals},
              onSelected: window == null
                  ? null
                  : () => unawaited(window.show()),
            ),
          TomSecretsTrayItem(statusLine()),
          const TomSecretsTrayItem.separator(),
          if (window != null)
            ?item(
              // The app's own service ends with the app (protocol.md 6.7).
              tomSecretsId('tray.quitMenuItem'),
              params: {'inApp': inApp},
              onSelected: () => unawaited(window.quit()),
            ),
          if (attached && !inApp)
            ?item(
              tomSecretsId('tray.stopServiceMenuItem'),
              onSelected: () => unawaited(stopService()),
            ),
        ],
      ),
    );
  }

  /// The status line of the tray: the service, then the stores.
  String statusLine({DateTime? now}) {
    final c = connection;
    if (c.phase != TomSecretsConnectionPhase.attached) {
      return texts.text('tray.notRunningMessage.text');
    }
    if (c.locked) return texts.text('tray.lockedMessage.text');
    final stores = c.stores.values.toList();
    if (stores.isEmpty) return texts.text('tray.unlockedMessage.text');
    final offline = stores.where((s) => s.isOffline).toList();
    if (offline.isEmpty) {
      return texts.count('tray.syncedMessage', stores.length);
    }
    final at = offline.first.fetchedAt;
    return texts.text(
      'tray.offlineMessage.text',
      params: {
        'stores': [for (final s in offline) s.name],
        'age': at == null ? null : _age((now ?? DateTime.now()).difference(at)),
      },
    );
  }

  String _age(Duration d) => d.inHours < 1
      ? texts.text(
          'tray.minutesAgoMessage.text',
          params: {'minutes': d.inMinutes},
        )
      : d.inDays < 1
      ? texts.text('tray.hoursAgoMessage.text', params: {'hours': d.inHours})
      : texts.count('tray.daysAgoMessage', d.inDays);

  Future<void> _onEvent(Map<String, Object?> event) async {
    final op = event['op'];
    if (op == 'key_expiry') {
      await remind();
      return;
    }
    if (op == 'store_state' && event['state'] == 'rolled_back') {
      // Shown whether the window is open or not: someone may hold the
      // repository's token (protocol.md 6.8).
      final notifier = host.notifier;
      final window = host.window;
      await notifier?.notify(
        title: texts.text('notifications.rolledBackTitleMessage.text'),
        body: texts.text(
          'notifications.rolledBackMessage.text',
          params: {'store': event['store']},
        ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    if (op == 'split_view' && event['resolved'] != true) {
      // A tsm server showed devices different heads (protocol.md 6.21):
      // writes to the vault stop until the user chooses, so the user is
      // told whether the window is open or not.
      final notifier = host.notifier;
      final window = host.window;
      await notifier?.notify(
        title: texts.text('notifications.splitViewTitleMessage.text'),
        body: texts.text(
          'notifications.splitViewMessage.text',
          params: {
            'store': event['store'],
            'serverRealm': event['serverRealm'],
          },
        ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    if (op == 'security_profile') {
      // A device's security profile changed (protocol.md 6.12), here or on
      // another device: told whether the window is open or not.
      final notifier = host.notifier;
      final window = host.window;
      await notifier?.notify(
        title: texts.text('notifications.securityProfileTitleMessage.text'),
        body: texts.text(
          'notifications.securityProfileMessage.text',
          params: {'device': event['device'], 'profile': event['profile']},
        ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    if (op == 'audit_alert' && event['kind'] != null) {
      // A host's audit is behind, broken or unsigned (protocol.md 7.7):
      // told whether the window is open or not.
      final notifier = host.notifier;
      final window = host.window;
      // The service's own message is shown as it came (data).
      final message = event['message'];
      await notifier?.notify(
        title: event['kind'] == 'lag'
            ? texts.text('notifications.auditLagTitleMessage.text')
            : texts.text('notifications.auditBrokenTitleMessage.text'),
        body: message != null
            ? '$message'
            : texts.text(
                'notifications.auditMessage.text',
                params: {'host': event['host']},
              ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    if (op != 'unlock_needed' &&
        op != 'approval_needed' &&
        op != 'devicechange_needed' &&
        op != 'proposal') {
      return;
    }
    final notifier = host.notifier;
    final window = host.window;
    if (notifier == null) return;
    if (window != null && await window.isVisible()) return;
    if (op == 'approval_needed') {
      // The notification only opens the window, where the prompt waits on
      // top; the decision is taken there, with the client shown in full
      // (DP-31). It never names a secret.
      final prompt = TomSecretsApprovalPrompt.fromEvent(event);
      if (prompt == null) return;
      await notifier.notify(
        // [D] The realm that asks (protocol.md 6.15).
        title: texts.text(
          'notifications.approvalTitleMessage.text',
          params: {'realm': event['realm']},
        ),
        body: prompt.browser
            ? texts.text(
                'notifications.approvalBrowserMessage.text',
                params: {'host': prompt.host, 'site': prompt.site},
              )
            : texts.count(
                'notifications.approvalMessage',
                prompt.refs.length,
                params: {
                  'who': tomSecretsText(prompt.who, texts),
                  'host': prompt.host,
                },
              ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    if (op == 'devicechange_needed') {
      // [C] Only what is asked and by which machine; the decision is taken
      // in the window.
      final prompt = TomSecretsDeviceChangePrompt.fromEvent(event);
      if (prompt == null) return;
      await notifier.notify(
        title: texts.text(
          'notifications.deviceChangeTitleMessage.text',
          params: {'realm': event['realm']},
        ),
        body: texts.text(
          'notifications.deviceChangeMessage.text',
          params: {
            'host': prompt.host,
            'action': prompt.action,
            'device': prompt.device,
          },
        ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    if (op == 'proposal') {
      // Never the password: the site and the user only.
      final proposal = TomSecretsProposal.fromEvent(event, 0);
      if (proposal == null) return;
      await notifier.notify(
        title: texts.text('notifications.proposalTitleMessage.text'),
        body: proposal.isFile
            ? texts.text(
                'notifications.fileProposalMessage.text',
                params: {'name': proposal.site},
              )
            : texts.text(
                'notifications.proposalMessage.text',
                params: {'site': proposal.site, 'userName': proposal.userName},
              ),
        onClick: window == null ? null : () => unawaited(window.show()),
      );
      return;
    }
    final identity = (event['identity'] as Map?)?.cast<String, Object?>();
    final who = identity?['exe'] ?? identity?['script'];
    await notifier.notify(
      title: texts.text(
        'notifications.unlockTitleMessage.text',
        params: {'realm': event['realm']},
      ),
      body: texts.text(
        'notifications.unlockMessage.text',
        params: {'who': who},
      ),
      onClick: window == null ? null : () => unawaited(window.show()),
    );
  }

  /// Stops following the connection.
  void dispose() {
    connection.removeListener(_update);
    _language?.removeListener(_update);
    _daily?.cancel();
    quickAccess?.removeListener(_onQuickAccess);
    unawaited(_breachRuns?.cancel());
    unawaited(_events?.cancel());
    unawaited(_session?.cancel());
  }
}
