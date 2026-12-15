// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Settings screen (part-app, Screens › Settings, phase A): each setting
/// says whose it is, and every one applies as it is changed (tsm_ux2): the
/// device settings written as they change (a stepper's clicks coalesced,
/// text when the field is left), each change said with Undo; only the
/// shared configuration is a document saved with its button.
///
/// - **This machine's service** (the device settings, `settings.get` /
///   `settings.set`): the files served and the default environment, the lock
///   mode with its timeouts, the approval timeout and the code's validity,
///   the pull interval, the offline cache, the reminder period, the approval
///   link, the alerts on unusual use (`security.alerts.*`, stricter only,
///   protocol.md 7.8); and command-line approvals (DP-19), switchable only
///   here.
/// - **Unlock** (the quick unlock, protocol.md 6.4): the PIN (set, change,
///   remove, the attempts left), the biometric after a lock, and what each
///   survives.
/// - **This machine's app**: screen capture (DP-33), start at login (DP-30),
///   stopping the service.
/// - **Run the service on its own**: the service installed for
///   this user and started at login, so it keeps running when the app quits,
///   is ended or is updated; installed, updated and removed here.
/// - **Shared**, in the primary vault: the dimensions with their priority and
///   the files per environment (`tsm.config`, BP-43).
///
/// - **Integrations** (part-os-integration): ssh using the service's agent
///   (`IdentityAgent` in `~/.ssh/config`, its host patterns editable) and
///   git asking `git-credential-tsm`, each a marked block written and
///   removed by the client library; what is not right is said.
/// - **[C] Windows passkeys:** the passkey plugin added to Windows and
///   removed, its state there, the passkeys Windows lists.
///
/// The keys (protection layers, the GitHub token, rotation ages) are on the
/// Keys screen.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        TomSecretsAlertRules,
        TomSecretsBrowser,
        TomSecretsBrowserHostState,
        tomSecretsChromiumDevelopmentId,
        tomSecretsDevelopmentBuild,
        TomSecretsIntegration,
        TomSecretsIntegrationState,
        TomSecretsIntegrations,
        tomSecretsInjectionVariables,
        tomSecretsIsInjectionVariable;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../host_bridge.dart' show TomSecretsHostPreferenceKeys;
import '../ports/desktop_ports.dart';
import '../ports/service_host.dart';
import '../state/clients.dart';
import '../state/health.dart';
import '../state/auto_type.dart';
import '../state/autofill.dart';
import '../state/integrations.dart';
import '../state/os_unlock.dart';
import '../state/refresher.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/stale_login_items.dart';
import '../state/windows_passkeys.dart';
import '../state/settings_search.dart';
import '../widgets/setting_anchor.dart';
import '../widgets/settings_search_header.dart';
import 'settings_index.dart';
import '../widgets/demo_banner.dart';
import '../widgets/set_up_again.dart';
import '../widgets/passkey_vault_dialog.dart' show tomSecretsNewPasskeyRule;
import '../widgets/style.dart';
import 'gate_screens.dart'
    show tomSecretsDescribeAdminError, tomSecretsRememberWarning;
import 'pin_fields.dart' show tomSecretsPinSurvives, tomSecretsSetPinDialog;
import '../widgets/selectable.dart'
    show TomSecretsErrorText, tomSecretsCopyAction;

/// How the Settings screen applies changes, as its first line says
/// (tsm_ux2).
const String tomSecretsSettingsApplyNote =
    'Every setting here applies as you change it: switches and choices at '
    'once, text when you press Enter or leave the field. There is no Save '
    'to press; the message after a change says whether it is in effect and '
    'offers Undo. Only the shared configuration at the bottom is a '
    'document you save with its button.';

/// The Settings screen.
class TomSecretsSettingsView extends StatefulWidget {
  /// The screen; [search] (the top bar's on this page) filters it.
  const TomSecretsSettingsView({super.key, this.search});

  /// The settings search over [tomSecretsDesktopSettingsIndex], or null.
  final TomSecretsSettingsSearch? search;

  @override
  State<TomSecretsSettingsView> createState() => _SettingsState();
}

class _SettingsState extends State<TomSecretsSettingsView> {
  TomSecretsSettingsReport? _report;
  // The device settings as the screen shows them, and as last written: a
  // change is written as it is made (tsm_ux2), the steppers' clicks
  // coalesced for [_writeDelay].
  Map<String, Object?> _draft = const {};
  Map<String, Object?> _written = const {};
  Timer? _writeTimer;
  bool _writing = false;
  String? _error;
  String? _deviceMessage;
  bool? _loginItem;
  late final TextEditingController _config;
  String? _configError;
  final _link = TextEditingController();
  final _injection = TextEditingController();
  final _sshHosts = TextEditingController(text: '*');
  final _awsProfile = TextEditingController();
  final _awsRef = TextEditingController();
  final _dockerRegistry = TextEditingController();
  Map<TomSecretsIntegration, TomSecretsIntegrationState>? _integrations;
  String? _integrationError;

  TomSecretsClientsApi get _api =>
      TomSecretsClientsApi(context.read<TomSecretsServiceConnection>());

  @override
  void initState() {
    super.initState();
    _config = TextEditingController(
      text: context.read<TomSecretsSession>().sharedConfigYaml ?? '',
    );
    unawaited(_load());
    unawaited(context.read<TomSecretsOsUnlock>().refresh());
    final login = context.read<TomSecretsHost>().loginItem;
    if (login != null) {
      unawaited(
        login.isEnabled().then((on) {
          if (mounted) setState(() => _loginItem = on);
        }),
      );
    }
  }

  @override
  void dispose() {
    _writeTimer?.cancel();
    _config.dispose();
    _link.dispose();
    _injection.dispose();
    _sshHosts.dispose();
    _awsProfile.dispose();
    _awsRef.dispose();
    _dockerRegistry.dispose();
    super.dispose();
  }

  List<TomSecretsBrowserHostState>? _browsers;

  Future<void> _loadBrowsers() async {
    final hosts = tomSecretsBrowserHostsOf(context.read<TomSecretsHost>());
    if (hosts == null) return;
    final states = await hosts.states();
    if (mounted) setState(() => _browsers = states);
  }

  Future<void> _switchBrowser(TomSecretsBrowser browser, bool on) async {
    final hosts = tomSecretsBrowserHostsOf(context.read<TomSecretsHost>());
    if (hosts == null) return;
    try {
      if (on) {
        await hosts.install(browser);
      } else {
        await hosts.remove(browser);
      }
      if (mounted) setState(() => _integrationError = null);
    } on Object catch (e) {
      if (mounted) setState(() => _integrationError = '$e');
    }
    await _loadBrowsers();
  }

  Future<void> _loadIntegrations() async {
    unawaited(_loadBrowsers());
    // The provider may have been turned on in System Settings meanwhile.
    unawaited(context.read<TomSecretsAutofill?>()?.refresh());
    unawaited(context.read<TomSecretsWindowsPasskeys?>()?.refresh());
    final integrations = await tomSecretsIntegrationsOf(
      context.read<TomSecretsHost>(),
      context.read<TomSecretsServiceConnection>(),
    );
    if (integrations == null) return;
    final states = {
      for (final i in TomSecretsIntegration.values)
        i: await integrations.status(i),
    };
    if (!mounted) return;
    setState(() {
      _integrations = states;
      final hosts = states[TomSecretsIntegration.ssh]?.hosts;
      if (hosts != null) _sshHosts.text = hosts;
    });
  }

  Future<void> _switchIntegration(TomSecretsIntegration integration, bool on) =>
      _changeIntegrations((integrations) async {
        if (!on) {
          await integrations.uninstall(integration);
          return;
        }
        final hosts = _sshHosts.text.trim();
        final profile = _awsProfile.text.trim();
        final ref = _awsRef.text.trim();
        final registry = _dockerRegistry.text.trim();
        await integrations.install(
          integration,
          hosts: integration == TomSecretsIntegration.ssh && hosts.isNotEmpty
              ? hosts
              : null,
          awsProfiles: {if (profile.isNotEmpty && ref.isNotEmpty) profile: ref},
          dockerRegistries: [if (registry.isNotEmpty) registry],
        );
        if (integration == TomSecretsIntegration.aws) {
          _awsProfile.clear();
          _awsRef.clear();
        }
        if (integration == TomSecretsIntegration.docker) {
          _dockerRegistry.clear();
        }
      });

  /// Writes the ssh Host patterns typed when ssh uses the agent and they
  /// differ from the block's.
  void _commitSshHosts(TomSecretsIntegrationState? ssh) {
    final hosts = _sshHosts.text.trim();
    if (!(ssh?.installed ?? false) || hosts.isEmpty || hosts == ssh?.hosts) {
      return;
    }
    unawaited(_switchIntegration(TomSecretsIntegration.ssh, true));
  }

  /// Runs [change] on this user's integrations, says what failed, and reads
  /// their states again.
  Future<void> _changeIntegrations(
    Future<void> Function(TomSecretsIntegrations integrations) change,
  ) async {
    final integrations = await tomSecretsIntegrationsOf(
      context.read<TomSecretsHost>(),
      context.read<TomSecretsServiceConnection>(),
    );
    if (integrations == null) return;
    try {
      await change(integrations);
      if (mounted) setState(() => _integrationError = null);
    } on StateError catch (e) {
      if (mounted) setState(() => _integrationError = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _integrationError = '$e');
    }
    await _loadIntegrations();
  }

  Future<void> _load() async {
    unawaited(_loadIntegrations());
    try {
      final report = await _api.settings();
      if (!mounted) return;
      setState(() {
        _report = report;
        _draft = report.device.toJson();
        _written = _draft;
        _link.text = report.device.approvalLink ?? '';
        _injection.text = report.device.allowedInjectionVariables.join(', ');
        _error = null;
      });
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  /// Changes the device setting [key] and writes it after [_writeDelay]
  /// (or at once with [now]), coalescing the changes made meanwhile.
  void _set(String key, Object? value, {bool now = false}) {
    setState(() {
      _draft = {..._draft};
      if (value == null) {
        _draft.remove(key);
      } else {
        _draft[key] = value;
      }
      _deviceMessage = null;
    });
    _scheduleWrite(now: now);
  }

  /// The pause after a change before it is written: a stepper's clicks
  /// become one write.
  static const _writeDelay = Duration(milliseconds: 500);

  void _scheduleWrite({bool now = false}) {
    _writeTimer?.cancel();
    if (now) {
      _writeTimer = null;
      unawaited(_writeDevice());
    } else {
      _writeTimer = Timer(_writeDelay, () => unawaited(_writeDevice()));
    }
  }

  /// Whether a change waits to be written or is being written.
  bool get _devicePending => _writeTimer?.isActive == true || _writing;

  Map<String, Object?> get _lock =>
      (_draft['serviceLock'] as Map? ?? const {}).cast<String, Object?>();

  Map<String, Object?> get _security =>
      (_draft['security'] as Map? ?? const {}).cast<String, Object?>();

  Map<String, Object?> get _alerts =>
      (_security['alerts'] as Map? ?? const {}).cast<String, Object?>();

  /// Sets the alert setting `security.alerts.<key>` (null: its default).
  void _setAlert(String key, Object? value) {
    final alerts = {..._alerts};
    if (value == null) {
      alerts.remove(key);
    } else {
      alerts[key] = value;
    }
    final security = {..._security};
    if (alerts.isEmpty) {
      security.remove('alerts');
    } else {
      security['alerts'] = alerts;
    }
    _set('security', security.isEmpty ? null : security);
  }

  /// The alerts on unusual use this device computes for its hosts
  /// (protocol.md 7.8): each only stricter than the production rules.
  List<Widget> _alertSettings() {
    Widget choice(String key, String label, int fallback, List<int> values) =>
        TomSecretsSetting(
          id: 'alerts-$key',
          child: Row(
            children: [
              Expanded(child: Text(label)),
              DropdownButton<int>(
                key: Key('tsm-settings-alerts-$key'),
                isDense: true,
                value: values.contains(_alerts[key])
                    ? _alerts[key]! as int
                    : fallback,
                items: [
                  for (final v in values)
                    DropdownMenuItem(
                      value: v,
                      child: Text(v == fallback ? '$v (default)' : '$v'),
                    ),
                ],
                onChanged: (v) => _setAlert(key, v == fallback ? null : v),
              ),
            ],
          ),
        );
    return [
      _whose(
        'Alerts on unusual use: computed here from the audit your paired '
        'hosts ship; stricter only (Clients › Alerts)',
      ),
      TomSecretsSetting(
        id: 'alerts-firstUse',
        child: SwitchListTile(
          key: const Key('tsm-settings-alerts-firstUse'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Alert first uses of development secrets on development hosts '
            'too',
          ),
          value: _alerts['firstUse'] == true,
          onChanged: (v) => _setAlert('firstUse', v ? true : null),
        ),
      ),
      choice(
        'volumeLimit',
        'Distinct secrets a program may read in 10 minutes',
        TomSecretsAlertRules.defaultVolumeLimit,
        const [20, 15, 10, 5],
      ),
      choice(
        'volumeFactor',
        'Times its 7-day hourly median a program may read in an hour',
        TomSecretsAlertRules.defaultVolumeFactor,
        const [3, 2, 1],
      ),
      choice(
        'volumeFloor',
        'The hourly limit is at least',
        TomSecretsAlertRules.defaultVolumeFloor,
        const [10, 8, 5, 3],
      ),
      choice(
        'developmentFactor',
        'How many times higher development secrets\' limits are on '
            'development hosts',
        TomSecretsAlertRules.defaultDevelopmentFactor,
        const [5, 3, 2, 1],
      ),
      choice(
        'refusals',
        'Refusals of one program in 10 minutes that alert',
        TomSecretsAlertRules.defaultRefusals,
        const [5, 4, 3, 2],
      ),
    ];
  }

  void _setLock(String key, Object? value) {
    final lock = {..._lock};
    if (value == null) {
      lock.remove(key);
    } else {
      lock[key] = value;
    }
    _set('serviceLock', lock);
  }

  /// The names of the allowed-injection-variables field, or null when one
  /// is no injection variable (protocol.md 7.1).
  List<String>? get _injectionNames {
    final names = [
      for (final n in _injection.text.split(','))
        if (n.trim().isNotEmpty) n.trim(),
    ];
    return names.every(tomSecretsIsInjectionVariable) ? names : null;
  }

  /// Writes the device settings as the screen shows them (the text fields
  /// included), says what changed and whether it is in effect, and offers
  /// Undo; a refused write puts the screen back to what is in effect.
  Future<void> _writeDevice({bool undoable = true}) async {
    _writeTimer = null;
    if (_writing) {
      // One write at a time: this one follows the one running.
      _scheduleWrite();
      return;
    }
    final shown = _draft;
    final link = _link.text.trim();
    final draft = {..._draft};
    if (link.isEmpty) {
      draft.remove('approvalLink');
    } else {
      draft['approvalLink'] = link;
    }
    final injection = _injectionNames;
    if (injection == null) {
      setState(
        () => _deviceMessage =
            'Not changed: only injection variables can be allowed: '
            '${(tomSecretsInjectionVariables.toList()..sort()).join(', ')} '
            'and DYLD_*.',
      );
      return;
    }
    if (injection.isEmpty) {
      draft.remove('allowedInjectionVariables');
    } else {
      draft['allowedInjectionVariables'] = injection;
    }
    final before = _written;
    final changed = _changedKeys(before, draft);
    if (changed.isEmpty) {
      if (mounted) setState(() {});
      return;
    }
    setState(() => _writing = true);
    try {
      final later = await _api.writeSettings(
        TomSecretsDeviceSettings.fromJson(draft),
      );
      if (!mounted) return;
      // Lock mode (c) keeps the session's OS unlock now, so the next lock
      // opens with it; another mode forgets it.
      final connection = context.read<TomSecretsServiceConnection>();
      final osUnlock = context.read<TomSecretsOsUnlock>();
      await connection.refreshStatus();
      if (connection.lockMode == 'c') {
        await osUnlock.keep();
      } else {
        await osUnlock.forgetSession();
      }
      if (!mounted) return;
      final names = _capitalized(changed.map(tomSecretsSettingName).join(', '));
      final message = later.isEmpty
          ? '$names changed; in effect now.'
          : '$names changed. ${_capitalized(later.map(tomSecretsSettingName).join(', '))} '
                '${later.length == 1 ? 'applies' : 'apply'} at the next '
                'unlock.';
      // Changes made while this write ran stay on the screen and follow.
      final more = !identical(_draft, shown);
      setState(() {
        _written = draft;
        if (!more) _draft = draft;
        _writing = false;
        _deviceMessage = message;
      });
      if (more && _writeTimer == null) _scheduleWrite(now: true);
      if (undoable) {
        tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: 'settings',
          message: message,
          action: SnackBarAction(
            key: const Key('tsm-settings-undo'),
            label: 'Undo',
            onPressed: () => unawaited(_undoDevice(before)),
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      _writeTimer?.cancel();
      _writeTimer = null;
      setState(() {
        _writing = false;
        _showDevice(before);
        _deviceMessage =
            'Not changed: ${tomSecretsDescribeAdminError(e)} The screen '
            'shows what is in effect.';
      });
    }
  }

  /// Writes [settings] back (Undo), the screen showing them first.
  Future<void> _undoDevice(Map<String, Object?> settings) async {
    if (!mounted) return;
    _writeTimer?.cancel();
    setState(() => _showDevice(settings));
    await _writeDevice(undoable: false);
  }

  /// Shows [settings] on the screen: the draft and the text fields.
  void _showDevice(Map<String, Object?> settings) {
    _draft = settings;
    _link.text = settings['approvalLink'] as String? ?? '';
    _injection.text = ((settings['allowedInjectionVariables'] as List?) ?? [])
        .join(', ');
  }

  /// The top-level device settings that differ between [a] and [b].
  static List<String> _changedKeys(
    Map<String, Object?> a,
    Map<String, Object?> b,
  ) => [
    for (final k in {...a.keys, ...b.keys})
      if (jsonEncode(a[k]) != jsonEncode(b[k])) k,
  ];

  static String _capitalized(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  Future<void> _setCli(bool on) async {
    try {
      await _api.setCliApprovals(on);
      await _load();
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: 'settings',
          message: tomSecretsDescribeAdminError(e),
          // An error can be copied (tsm_ux15).
          action: tomSecretsCopyAction(tomSecretsDescribeAdminError(e)),
        );
      }
    }
  }

  Future<void> _saveConfig() async {
    final session = context.read<TomSecretsSession>();
    try {
      await session.saveSharedConfig(_config.text);
      if (mounted) setState(() => _configError = null);
      if (mounted) {
        tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: 'settings',
          message: 'The shared configuration is saved in the primary vault.',
        );
      }
    } on TomSecretsConfigException catch (e) {
      if (mounted) setState(() => _configError = e.message);
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() => _configError = tomSecretsDescribeAdminError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final host = context.read<TomSecretsHost>();
    final session = context.watch<TomSecretsSession>();
    Widget gate(String section, Widget child) =>
        TomSecretsSettingsSectionGate(section: section, child: child);
    final list = ListView(
      key: const Key('tsm-settings'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    TomSecretsSpacing.xs,
                    0,
                    TomSecretsSpacing.xs,
                    TomSecretsSpacing.s,
                  ),
                  child: Text(
                    tomSecretsSettingsApplyNote,
                    key: const Key('tsm-settings-apply-note'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (widget.search != null)
                  TomSecretsSettingsSearchHeader(
                    guide: tomSecretsDesktopUserGuide,
                    openUrl: host.openUrl,
                  ),
                gate(
                  TomSecretsSettingsSections.machine,
                  _device(context, session),
                ),
                gate(
                  TomSecretsSettingsSections.unlock,
                  const TomSecretsUnlockSettings(),
                ),
                gate(TomSecretsSettingsSections.app, _app(context, host)),
                if (host.keyboard != null || host.hotkeys != null)
                  gate(
                    TomSecretsSettingsSections.autoType,
                    const _AutoTypeSettings(),
                  ),
                if (host.integrationPaths != null)
                  gate(
                    TomSecretsSettingsSections.integrations,
                    _integrationsSection(theme),
                  ),
                if (_autofillSection(theme) case final autofill?)
                  gate(TomSecretsSettingsSections.autofill, autofill),
                if (_windowsPasskeysSection(theme) case final passkeys?)
                  gate(TomSecretsSettingsSections.windowsPasskeys, passkeys),
                gate(
                  TomSecretsSettingsSections.shared,
                  _shared(context, theme),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final search = widget.search;
    return search == null
        ? list
        : TomSecretsSettingsScope(search: search, child: list);
  }

  Widget _whose(String text) => Padding(
    padding: EdgeInsets.only(bottom: TomSecretsSpacing.xs),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _device(BuildContext context, TomSecretsSession session) {
    final report = _report;
    if (_error != null) {
      return TomSecretsSection(
        title: 'This machine',
        icon: Icons.dns_rounded,
        children: [TomSecretsErrorText(_error!)],
      );
    }
    if (report == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final served = (_draft['servedStores'] as List?)?.cast<String>();
    final primary = report.stores.firstOrNull;
    final envs = {
      ...session.resolution.config.stores.keys,
      ?_draft['defaultEnvironment'] as String?,
    }.toList()..sort();
    final lock = _lock;
    final never = lock['mode'] == 'never';
    final mode = (lock['mode'] as String?) ?? 'idle';
    final os = context.watch<TomSecretsOsUnlock>();
    int seconds(String key, int fallback) =>
        _draft[key] is int ? _draft[key]! as int : fallback;
    return TomSecretsSection(
      title: 'This machine',
      icon: Icons.dns_rounded,
      description:
          'Kept in this machine\'s device settings, by its service. Each '
          'change applies as you make it (text when you press Enter or '
          'leave the field); Undo in the message takes it back.',
      children: [
        if (tomSecretsMayLeaveDemo(context))
          TomSecretsSetting(
            id: 'demo-leave',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.public_off_rounded),
              title: const Text('This machine uses the demo vault'),
              subtitle: const Text(
                'Back to the First run, to set up your own vault: the demo '
                'setup is moved aside, nothing is deleted.',
              ),
              trailing: OutlinedButton(
                key: const Key('tsm-settings-demo-leave'),
                onPressed: () => tomSecretsLeaveDemo(context),
                child: const Text('Leave the demo vault'),
              ),
            ),
          ),
        TomSecretsSetting(
          id: 'serve-all',
          child: SwitchListTile(
            key: const Key('tsm-settings-serve-all'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Serve every file the primary vault names'),
            value: served == null,
            onChanged: (all) => _set(
              'servedStores',
              all ? null : [for (final s in report.stores.skip(1)) s],
            ),
          ),
        ),
        TomSecretsSetting(
          id: 'serve-primary',
          child: SwitchListTile(
            key: const Key('tsm-settings-serve-primary'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Serve the primary vault\'s own entries'),
            subtitle: const Text(
              'Off on a server: it then serves only the files chosen here. It '
              'still unlocks the primary, which holds every vault\'s keys.',
            ),
            value: _draft['servePrimary'] != false,
            onChanged: (on) => _set('servePrimary', on ? null : false),
          ),
        ),
        if (served != null)
          TomSecretsSetting(
            id: 'serve-files',
            child: Wrap(
              spacing: TomSecretsSpacing.s,
              children: [
                if (primary != null)
                  FilterChip(
                    label: Text('$primary (primary)'),
                    selected: _draft['servePrimary'] != false,
                    onSelected: null,
                  ),
                for (final s in report.stores.skip(1))
                  FilterChip(
                    key: Key('tsm-settings-serve-$s'),
                    label: Text(s),
                    selected: served.contains(s),
                    onSelected: (on) => _set('servedStores', [
                      for (final x in report.stores.skip(1))
                        if (x == s ? on : served.contains(x)) x,
                    ]),
                  ),
              ],
            ),
          ),
        TomSecretsSetting(
          id: 'env',
          child: Row(
            children: [
              const Text('Default environment  '),
              DropdownButton<String?>(
                key: const Key('tsm-settings-env'),
                value: _draft['defaultEnvironment'] as String?,
                isDense: true,
                items: [
                  const DropdownMenuItem(value: null, child: Text('none')),
                  for (final e in envs)
                    DropdownMenuItem(value: e, child: Text(e)),
                ],
                onChanged: (e) => _set('defaultEnvironment', e),
              ),
            ],
          ),
        ),
        const Divider(),
        TomSecretsSetting(
          id: 'lock',
          child: Row(
            children: [
              const Text('The service locks  '),
              Flexible(
                child: SegmentedButton<String>(
                  key: const Key('tsm-settings-lock'),
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(
                      value: 'idle',
                      label: Text('(b) when idle'),
                    ),
                    const ButtonSegment(
                      value: 'never',
                      label: Text('(a) never'),
                    ),
                    if (os.host != null)
                      ButtonSegment(
                        value: 'osUnlock',
                        enabled: os.offered || mode == 'osUnlock',
                        label: const Text('(c) idle or screen lock'),
                      ),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => _setLock('mode', s.single),
                ),
              ),
            ],
          ),
        ),
        _osUnlockNote(os, mode),
        if (!never)
          _number(
            'tsm-settings-idle',
            'Idle minutes before it locks',
            ((lock['idleSeconds'] as int?) ?? 1800) ~/ 60,
            (v) => _setLock('idleSeconds', v * 60),
            min: 1,
          ),
        TomSecretsSetting(
          id: 'lock-sleep',
          child: SwitchListTile(
            key: const Key('tsm-settings-lock-sleep'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Lock when the system sleeps'),
            value: lock['lockOnSleep'] == true,
            onChanged: (v) => _setLock('lockOnSleep', v),
          ),
        ),
        _number(
          'tsm-settings-max',
          'Longest unlocked time, hours (0: no limit)',
          ((lock['maxUnlockedSeconds'] as int?) ?? 0) ~/ 3600,
          (v) => _setLock('maxUnlockedSeconds', v == 0 ? null : v * 3600),
        ),
        _number(
          'tsm-settings-approval-timeout',
          'Seconds a request waits for an approval',
          seconds('approvalTimeoutSeconds', 180),
          (v) => _set('approvalTimeoutSeconds', v),
          min: 5,
        ),
        _number(
          'tsm-settings-code-timeout',
          'Minutes an approval code is valid',
          seconds('codeTimeoutSeconds', 300) ~/ 60,
          (v) => _set('codeTimeoutSeconds', v * 60),
          min: 1,
        ),
        _number(
          'tsm-settings-refresh',
          'Minutes between pulls of the GitHub vaults (0: off)',
          seconds('refreshMinutes', 5),
          (v) => _set('refreshMinutes', v),
        ),
        const TomSecretsRefreshWhileOpenField(),
        TomSecretsSetting(
          id: 'cache',
          child: SwitchListTile(
            key: const Key('tsm-settings-cache'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Keep the last fetched vault files on this disk as an offline '
              'cache',
            ),
            subtitle: const Text(
              'Off (the default): the vaults are kept in memory only; a '
              'restarted service fetches them again and waits for GitHub. '
              'On: the service also starts without GitHub, but a copy of '
              'each vault stays on this disk (encrypted as stored): with the '
              'disk and the master password it opens anywhere, and old '
              'copies outlive a rotation. Turning it off deletes the files.',
            ),
            value: _draft['offlineCache'] == true,
            onChanged: (v) => _set('offlineCache', v),
          ),
        ),
        _number(
          'tsm-settings-reminders',
          'Days before a key expires that the reminders start',
          seconds('keyExpiryWarningDays', 14),
          (v) => _set('keyExpiryWarningDays', v),
          min: 1,
        ),
        TomSecretsSetting(
          id: 'link',
          child: TextField(
            key: const Key('tsm-settings-link'),
            controller: _link,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Approval link address',
              helperText:
                  'A VPN or LAN address:port; empty: no link. Applies when '
                  'you press Enter or leave the field.',
            ),
            onChanged: (_) => setState(() => _deviceMessage = null),
            onSubmitted: (_) => _scheduleWrite(now: true),
            onTapOutside: (_) => _commitText(),
          ),
        ),
        TomSecretsSetting(
          id: 'injection',
          child: TextField(
            key: const Key('tsm-settings-injection'),
            controller: _injection,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Programs may be started with',
              helperText:
                  'Injection variables, comma-separated; empty: none. '
                  'A program started with LD_PRELOAD, PYTHONPATH, '
                  'NODE_OPTIONS or the like can run other code inside it; '
                  'its requests are refused. A variable named here is let '
                  'through only for the secrets of development vaults on a '
                  'development device (dev-server, dev-workstation); on '
                  'production it is ignored. Applies when you press Enter or '
                  'leave the field.',
              helperMaxLines: 10,
              errorText: _injectionNames == null
                  ? 'Only injection variables can be named.'
                  : null,
            ),
            onChanged: (_) => setState(() => _deviceMessage = null),
            onSubmitted: (_) => _scheduleWrite(now: true),
            onTapOutside: (_) => _commitText(),
          ),
        ),
        const Divider(),
        ..._alertSettings(),
        _deviceState(),
        const Divider(),
        TomSecretsSetting(
          id: 'cli',
          child: SwitchListTile(
            key: const Key('tsm-settings-cli'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Command-line approvals'),
            subtitle: const Text(
              'Let tsm allow and tsm approve-code on this machine pre-approve '
              'clients and make approval tokens, so agents can set up '
              'environments without a person. Off by default; switched only '
              'here.',
            ),
            value: report.cliApprovals,
            onChanged: (on) => unawaited(_setCli(on)),
          ),
        ),
        if (context.watch<TomSecretsServiceChoice?>() case final choice?) ...[
          const Divider(),
          _ServiceChoiceTile(choice: choice),
        ],
        if (context.read<TomSecretsHost>().serviceInstaller
            case final installer?) ...[
          const Divider(),
          _ServiceInstallTile(installer: installer),
        ],
        if (tomSecretsMaySetUpAgain(context)) ...[
          const Divider(),
          TomSecretsSetting(
            id: 'set-up-again',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restart_alt_rounded),
              title: const Text('Set this machine up again'),
              subtitle: const Text(
                'Back to the First run, to set it up by pairing or from the '
                'emergency sheet: the setup is moved aside, nothing is '
                'deleted, and its keychain items are removed.',
              ),
              trailing: OutlinedButton(
                key: const Key('tsm-settings-set-up-again'),
                onPressed: () => tomSecretsSetUpAgain(context),
                child: const Text('Set this machine up again…'),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Commits a device text field the user left, when it changed.
  void _commitText() {
    final link = _link.text.trim();
    final injection = _injectionNames;
    final linkChanged = link != (_written['approvalLink'] as String? ?? '');
    final injectionChanged =
        injection != null &&
        injection.join(',') !=
            ((_written['allowedInjectionVariables'] as List?) ?? []).join(',');
    if (linkChanged || injectionChanged) _scheduleWrite(now: true);
  }

  /// Where the device settings stand: a change waiting or being written,
  /// else the last change's outcome, else that what is shown is in effect.
  Widget _deviceState() {
    final theme = Theme.of(context);
    final pending = _devicePending;
    final message =
        _deviceMessage ??
        (pending ? null : 'What this section shows is in effect.');
    return Row(
      key: const Key('tsm-settings-device-state'),
      children: [
        if (pending)
          SizedBox(
            width: TomSecretsSpacing.ml,
            height: TomSecretsSpacing.ml,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          Icon(
            Icons.check_circle_outline_rounded,
            size: 16,
            color: theme.colorScheme.primary,
          ),
        SizedBox(width: TomSecretsSpacing.s),
        Expanded(
          child: Text(
            pending ? 'Applying…' : message!,
            key: const Key('tsm-settings-message'),
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  /// Under the lock mode: what the OS unlock is here (part-os-unlock), and
  /// the saved master password (BP-37).
  Widget _osUnlockNote(TomSecretsOsUnlock os, String mode) {
    final muted = TextStyle(color: Theme.of(context).hintColor);
    if (os.host == null) {
      return Text(
        'This machine has no OS unlock (on Linux the master password is the '
        'only unlock): lock mode (c) and a saved master password are not '
        'offered.',
        key: const Key('tsm-settings-os-unlock-none'),
        style: muted,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!os.offered)
          Text(
            '${os.label} is not set up here or cannot be used now (a remote '
            'session): lock mode (c) and a saved master password need it.',
            key: const Key('tsm-settings-os-unlock-unavailable'),
            style: muted,
          ),
        if (os.offered && os.gateOnly)
          Text(
            '${os.label} here is the weaker, gate-only form: it guards the '
            'unlock, but the unlock is kept in the login keychain, where a '
            'program running as you can read it without ${os.label}. The '
            'key-bound form comes with a team-signed build of the app.',
            key: const Key('tsm-settings-os-unlock-gate-only'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (mode == 'osUnlock')
          Text(
            'Mode (c) also locks at the screen lock; ${os.label} or the PIN '
            'undo it (Unlock, below).',
            style: muted,
          ),
        TomSecretsSetting(
          id: 'os-unlock-saved',
          child: SwitchListTile(
            key: const Key('tsm-settings-os-unlock-saved'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Remember the master password of ${os.primary ?? 'the primary'} '
              'with ${os.label}',
            ),
            subtitle: Text(
              tomSecretsRememberWarning(os.label),
              key: const Key('tsm-settings-remember-warning'),
            ),
            value: os.saved,
            onChanged: os.offered && !os.busy
                ? (on) => unawaited(os.setSaved(on))
                : null,
          ),
        ),
        if (os.message != null)
          Text(
            os.message!,
            key: const Key('tsm-settings-os-unlock-message'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Widget _number(
    String key,
    String label,
    int value,
    ValueChanged<int> onChanged, {
    int min = 0,
  }) => TomSecretsSetting(
    id: key.replaceFirst('tsm-settings-', ''),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove),
          onPressed: value <= min ? null : () => onChanged(value - 1),
        ),
        SizedBox(
          width: 48,
          child: Text(
            '$value',
            key: Key(key),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          key: Key('$key-more'),
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add),
          onPressed: () => onChanged(value + 1),
        ),
      ],
    ),
  );

  Widget _app(BuildContext context, TomSecretsHost host) {
    final guard = host.captureGuard;
    final excluded =
        host.preferences.read(TomSecretsHostPreferenceKeys.captureExcluded) !=
        'off';
    return TomSecretsSection(
      title: 'This app',
      icon: Icons.desktop_windows_rounded,
      description: 'Kept in this machine\'s app preferences.',
      children: [
        TomSecretsSetting(
          id: 'capture',
          child: SwitchListTile(
            key: const Key('tsm-settings-capture'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Keep the window out of screenshots and screen '
              'sharing',
            ),
            subtitle: guard.supported
                ? null
                : const Text('This system cannot exclude a window (Linux).'),
            value: excluded,
            onChanged: guard.supported
                ? (on) async {
                    await host.preferences.write(
                      TomSecretsHostPreferenceKeys.captureExcluded,
                      on ? 'on' : 'off',
                    );
                    await guard.setExcluded(on);
                    if (mounted) setState(() {});
                  }
                : null,
          ),
        ),
        TomSecretsSetting(
          id: 'breach-check',
          child: SwitchListTile(
            key: const Key('tsm-settings-breach-check'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Check passwords against known breaches'),
            subtitle: const Text(
              'Have I Been Pwned is asked with the first five characters of '
              'each password\'s SHA-1 hash; new and changed passwords at '
              'once, all of them once a week, each run shown as a '
              'notification.',
            ),
            value: context.watch<TomSecretsHealth>().breachEnabled,
            onChanged: (on) =>
                context.read<TomSecretsHealth>().setBreachEnabled(on),
          ),
        ),
        if (host.loginItem case final login?)
          TomSecretsSetting(
            id: 'login',
            child: SwitchListTile(
              key: const Key('tsm-settings-login'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Start the app at login, in the tray'),
              value: _loginItem ?? false,
              onChanged: _loginItem == null
                  ? null
                  : (on) async {
                      await login.setEnabled(on);
                      final now = await login.isEnabled();
                      if (mounted) setState(() => _loginItem = now);
                    },
            ),
          ),
        if (context.watch<TomSecretsStaleLoginItemsModel?>() case final other?
            when other.asksForPassword) ...[
          TomSecretsSetting(
            id: 'other-builds',
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('tsm-settings-other-builds'),
                icon: const Icon(Icons.login_rounded),
                label: const Text(
                  'Look for other builds that start at login\u2026',
                ),
                onPressed: other.busy ? null : () => unawaited(other.check()),
              ),
            ),
          ),
          Text(
            other.noneFound
                ? 'No other build of Tom Secrets Manager starts at login.'
                : 'macOS asks for an administrator\'s password to read the '
                      'login items.',
            key: other.noneFound
                ? const Key('tsm-settings-other-builds-none')
                : null,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          SizedBox(height: TomSecretsSpacing.m),
        ],
        TomSecretsSetting(
          id: 'stop',
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('tsm-settings-stop'),
              icon: const Icon(Icons.power_settings_new),
              label: const Text('Stop the service'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Stop the secrets service?'),
                    content: const Text(
                      'Programs on this machine get no secrets until the '
                      'service is started and unlocked again.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        key: const Key('tsm-settings-stop-confirm'),
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('Stop'),
                      ),
                    ],
                  ),
                );
                if (ok == true && context.mounted) {
                  // The session's OS unlock ends with the service.
                  await context.read<TomSecretsOsUnlock>().forgetSession();
                  if (!context.mounted) return;
                  await context
                      .read<TomSecretsServiceConnection>()
                      .stopService();
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _integrationsSection(ThemeData theme) {
    final states = _integrations;
    Widget row(TomSecretsIntegration integration, String title, String what) {
      final state = states?[integration];
      return TomSecretsSetting(
        id: 'integration-${integration.name}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: Key('tsm-integration-${integration.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              subtitle: Text(
                state == null
                    ? what
                    : '$what\n${state.file}'
                          '${state.installed && !state.current ? ' — needs repair' : ''}',
              ),
              value: state?.installed ?? false,
              onChanged: state == null
                  ? null
                  : (v) => unawaited(_switchIntegration(integration, v)),
            ),
            for (final p in state?.problems ?? const <String>[])
              Text(
                p,
                key: Key('tsm-integration-${integration.name}-problem'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
      );
    }

    final ssh = states?[TomSecretsIntegration.ssh];
    return TomSecretsSection(
      key: const Key('tsm-settings-integrations'),
      title: 'Integrations',
      icon: Icons.extension_rounded,
      description:
          "This user's tool configuration on this machine; each is a marked "
          'block (# >>> tom secrets >>>) the app writes and removes; nothing '
          'outside it changes.',
      children: [
        row(
          TomSecretsIntegration.ssh,
          'ssh uses the ssh-agent',
          'IdentityAgent in ~/.ssh/config: ssh, git, scp and rsync sign '
              'with the vaults\' SSH keys.',
        ),
        TomSecretsSetting(
          id: 'integration-ssh-hosts',
          child: TextField(
            key: const Key('tsm-integration-ssh-hosts'),
            controller: _sshHosts,
            decoration: const InputDecoration(
              labelText: 'For the hosts (ssh Host patterns)',
              helperText:
                  'Written into ~/.ssh/config when you press Enter or leave '
                  'the field (while ssh uses the agent).',
              isDense: true,
            ),
            onSubmitted: (_) => _commitSshHosts(ssh),
            onTapOutside: (_) => _commitSshHosts(ssh),
          ),
        ),
        row(
          TomSecretsIntegration.git,
          'git asks Tom Secrets Manager for credentials',
          'credential.helper tsm in ~/.gitconfig and git-credential-tsm '
              'beside tsm: git takes the login of its host from the vaults.',
        ),
        row(
          TomSecretsIntegration.aws,
          'AWS profiles take their keys from Tom Secrets Manager',
          'credential_process in ~/.aws/config: tsm aws-credentials reads an '
              "API token entry's access key id (UserName), secret (Password), "
              'SessionToken and Expires.',
        ),
        for (final MapEntry(key: name, value: ref)
            in (states?[TomSecretsIntegration.aws]?.profiles ??
                    const <String, String>{})
                .entries)
          TomSecretsSetting(
            id: 'integration-aws-profiles',
            child: ListTile(
              key: Key('tsm-integration-aws-profile-$name'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('profile $name'),
              subtitle: Text(ref),
              trailing: IconButton(
                key: Key('tsm-integration-aws-remove-$name'),
                tooltip: 'Remove the profile',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => unawaited(
                  _changeIntegrations(
                    (i) => i.uninstall(
                      TomSecretsIntegration.aws,
                      awsProfile: name,
                    ),
                  ),
                ),
              ),
            ),
          ),
        TomSecretsSetting(
          id: 'integration-aws-add',
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('tsm-integration-aws-name'),
                  controller: _awsProfile,
                  decoration: const InputDecoration(
                    labelText: 'AWS profile',
                    helperText: 'default for the default one',
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                flex: 2,
                child: TextField(
                  key: const Key('tsm-integration-aws-ref'),
                  controller: _awsRef,
                  decoration: const InputDecoration(
                    labelText: 'Reference of its key entry',
                    helperText: 'e.g. Cloud/AWS',
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TextButton(
                key: const Key('tsm-integration-aws-add'),
                onPressed: () => unawaited(
                  _switchIntegration(TomSecretsIntegration.aws, true),
                ),
                child: const Text('Add'),
              ),
            ],
          ),
        ),
        row(
          TomSecretsIntegration.docker,
          'Docker asks Tom Secrets Manager for registry logins',
          'credHelpers (or credsStore) in ~/.docker/config.json and '
              'docker-credential-tsm beside tsm: Docker takes the login of a '
              'registry from the vaults.',
        ),
        for (final registry
            in states?[TomSecretsIntegration.docker]?.registries ??
                const <String>[])
          TomSecretsSetting(
            id: 'integration-docker-registries',
            child: ListTile(
              key: Key('tsm-integration-docker-registry-$registry'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(registry),
              trailing: IconButton(
                key: Key('tsm-integration-docker-remove-$registry'),
                tooltip: 'Remove the registry',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => unawaited(
                  _changeIntegrations(
                    (i) => i.uninstall(
                      TomSecretsIntegration.docker,
                      dockerRegistry: registry,
                    ),
                  ),
                ),
              ),
            ),
          ),
        TomSecretsSetting(
          id: 'integration-docker-add',
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('tsm-integration-docker-name'),
                  controller: _dockerRegistry,
                  decoration: const InputDecoration(
                    labelText: 'Registry',
                    helperText: 'e.g. ghcr.io or registry.example:5000',
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TextButton(
                key: const Key('tsm-integration-docker-add'),
                onPressed: () => unawaited(
                  _switchIntegration(TomSecretsIntegration.docker, true),
                ),
                child: const Text('Add'),
              ),
            ],
          ),
        ),
        TomSecretsSetting(
          id: 'integration-docker-every',
          child: CheckboxListTile(
            key: const Key('tsm-integration-docker-every'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text("For every registry (Docker's credsStore)"),
            value:
                states?[TomSecretsIntegration.docker]?.everyRegistry ?? false,
            onChanged: states == null
                ? null
                : (v) => unawaited(
                    _changeIntegrations(
                      (i) => v ?? false
                          ? i.install(
                              TomSecretsIntegration.docker,
                              dockerEveryRegistry: true,
                            )
                          : _dropEveryRegistry(i),
                    ),
                  ),
          ),
        ),
        Text(
          'kubectl: a kubeconfig user runs the exec plugin itself — '
          'exec: {apiVersion: client.authentication.k8s.io/v1, command: '
          'tsm, args: [kube-credential, <reference>]}; a token entry gives '
          'its Password, a certificate entry its certificate and key.',
          key: const Key('tsm-integration-kubectl'),
          style: theme.textTheme.bodySmall,
        ),
        ..._browserRows(theme),
        if (_integrationError != null)
          Text(
            _integrationError!,
            key: const Key('tsm-integration-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }

  /// Password AutoFill on macOS (part-os-integration, DP-50, DP-51): whether
  /// this build has the provider, whether it is turned on in System
  /// Settings (with the way there), the app's switch (off deletes the
  /// snapshot, its key and the QuickType identities) and QuickType.
  Widget? _autofillSection(ThemeData theme) {
    final autofill = context.watch<TomSecretsAutofill?>();
    if (autofill == null) return null;
    final state = autofill.state;
    return TomSecretsSection(
      key: const Key('tsm-settings-autofill'),
      title: 'Password AutoFill',
      icon: Icons.password_rounded,
      description:
          "macOS fills logins in apps and Safari through the app's AutoFill "
          'provider. It reads an encrypted copy of the logins of the personal '
          'and shared vaults on this Mac (never a system vault\'s), each use '
          'after Touch ID or your login password.',
      children: [
        if (!state.available)
          Text(
            state.unavailableReason ?? 'This build has no AutoFill provider.',
            key: const Key('tsm-autofill-unavailable'),
          )
        else ...[
          TomSecretsSetting(
            id: 'autofill-provider',
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    state.providerEnabled
                        ? 'Tom Secrets Manager is turned on as an AutoFill '
                              'provider in System Settings.'
                        : 'Turn on Tom Secrets Manager in System Settings › '
                              'General › AutoFill & Passwords (macOS 15; '
                              'Passwords › Password Options before).',
                    key: const Key('tsm-autofill-system'),
                  ),
                ),
                TextButton(
                  key: const Key('tsm-autofill-open-settings'),
                  onPressed: () => unawaited(autofill.openSettings()),
                  child: const Text('Open System Settings'),
                ),
              ],
            ),
          ),
          TomSecretsSetting(
            id: 'autofill-enabled',
            child: SwitchListTile(
              key: const Key('tsm-autofill-enabled'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Fill passwords with Tom Secrets Manager'),
              subtitle: Text(
                autofill.lastWritten == null
                    ? 'Off deletes the copy and its key from this Mac.'
                    : 'Copy written ${TimeOfDay.fromDateTime(autofill.lastWritten!).format(context)}; '
                          'off deletes it and its key from this Mac.',
              ),
              value: autofill.enabled,
              onChanged: (v) => unawaited(autofill.setEnabled(v)),
            ),
          ),
          TomSecretsSetting(
            id: 'autofill-quicktype',
            child: SwitchListTile(
              key: const Key('tsm-autofill-quicktype'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('QuickType suggestions'),
              subtitle: const Text(
                'The keyboard suggests the login of the site (its site and user '
                'name are registered with macOS, never a password).',
              ),
              value: autofill.quickType,
              onChanged: autofill.enabled
                  ? (v) => unawaited(autofill.setQuickType(v))
                  : null,
            ),
          ),
          TomSecretsSetting(
            id: 'autofill-passkey-rule',
            child: Text(
              tomSecretsNewPasskeyRule +
                  switch (autofill.waitingPasskeys.length) {
                    0 => '',
                    1 =>
                      ' One passkey waits for its vault on the Proposals '
                          'screen.',
                    final n =>
                      ' $n passkeys wait for their vault on the '
                          'Proposals screen.',
                  },
              key: const Key('tsm-autofill-passkey-rule'),
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (autofill.error case final error?)
            Text(
              error,
              key: const Key('tsm-autofill-error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ],
    );
  }

  /// **[C]** Windows passkeys (part-os-integration, DP-120): the plugin
  /// added to Windows and removed, its state there with the way to turn it
  /// on, and how many passkeys Windows lists (their names, never a key).
  Widget? _windowsPasskeysSection(ThemeData theme) {
    final passkeys = context.watch<TomSecretsWindowsPasskeys?>();
    if (passkeys == null) return null;
    final status = passkeys.status;
    final registered =
        status != null &&
        status != TomSecretsWindowsPasskeysStatus.notRegistered;
    return TomSecretsSection(
      key: const Key('tsm-settings-windows-passkeys'),
      title: 'Windows passkeys',
      icon: Icons.key_rounded,
      description:
          'Windows offers the passkeys of the personal and shared vaults '
          '(never a system vault\'s) in its own passkey dialog, in every '
          'browser and app. Windows lists them by name; the service signs '
          'and keeps them, and a new passkey is confirmed here.',
      children: [
        Text(switch (status) {
          null => 'Asking Windows…',
          TomSecretsWindowsPasskeysStatus.notRegistered =>
            'Tom Secrets Manager is not added to Windows.',
          TomSecretsWindowsPasskeysStatus.disabled =>
            'Added to Windows. Turn it on in Windows Settings › Accounts › '
                'Passkeys › Advanced options.',
          TomSecretsWindowsPasskeysStatus.enabled =>
            'Added to Windows and turned on'
                '${passkeys.listed == null ? '' : '; ${passkeys.listed} '
                          '${passkeys.listed == 1 ? 'passkey' : 'passkeys'} '
                          'listed'}.',
        }, key: const Key('tsm-windows-passkeys-state')),
        TomSecretsSetting(
          id: 'windows-passkeys',
          child: Row(
            children: [
              if (!registered)
                FilledButton.tonal(
                  key: const Key('tsm-windows-passkeys-register'),
                  onPressed: passkeys.busy || status == null
                      ? null
                      : () => unawaited(passkeys.register()),
                  child: const Text('Add to Windows'),
                )
              else
                TextButton(
                  key: const Key('tsm-windows-passkeys-unregister'),
                  onPressed: passkeys.busy
                      ? null
                      : () => unawaited(passkeys.unregister()),
                  child: const Text('Remove from Windows'),
                ),
              SizedBox(width: TomSecretsSpacing.s),
              TextButton(
                key: const Key('tsm-windows-passkeys-refresh'),
                onPressed: passkeys.busy
                    ? null
                    : () => unawaited(passkeys.refresh()),
                child: const Text('Check again'),
              ),
            ],
          ),
        ),
        if (passkeys.error case final error?)
          Text(
            error,
            key: const Key('tsm-windows-passkeys-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }

  /// The browsers (part-browser): a switch per browser found on this
  /// machine (or with a manifest installed), writing the native-messaging
  /// manifest that names the browser host beside the service; a browser in
  /// a Flatpak or Snap is named, not offered.
  List<Widget> _browserRows(ThemeData theme) {
    final browsers = _browsers;
    if (browsers == null) return const [];
    final host = context
        .read<TomSecretsHost>()
        .integrationPaths
        ?.browserHostExecutable;
    final missing = host != null && !File(host).existsSync();
    final shown = [
      for (final b in browsers)
        if (b.present || b.installed || b.sandboxed != null) b,
    ];
    return [
      SizedBox(height: TomSecretsSpacing.s),
      Text('Browsers', style: theme.textTheme.titleSmall),
      _whose(
        'The browser extension reaches the vaults through the browser host, '
        'which the browser starts by its native-messaging manifest.',
      ),
      if (missing)
        Text(
          'The browser host is not beside the service ($host): this build '
          'has none.',
          key: const Key('tsm-browser-host-missing'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      if (shown.isEmpty)
        const Text(
          'No Chrome, Chromium, Edge, Brave or Firefox found for this user.',
          key: Key('tsm-browsers-none'),
        ),
      // The extension's development build: its key is public, so only a
      // development build offers to trust it, and says so while it does
      // (protocol.md 5.5).
      if (tomSecretsDevelopmentBuild)
        TomSecretsSetting(
          id: 'browser-development-extension',
          child: SwitchListTile(
            key: const Key('tsm-browser-development-extension'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Trust the development extension'),
            subtitle: const Text(
              'Development builds only. Its key is public: any extension built '
              'with it gets the same id.',
            ),
            value: _draft['browserDevelopmentExtension'] == true,
            onChanged: _report == null
                ? null
                : (v) {
                    _set(
                      'browserDevelopmentExtension',
                      v ? true : null,
                      now: true,
                    );
                  },
          ),
        ),
      if (tomSecretsDevelopmentBuild &&
          _draft['browserDevelopmentExtension'] == true)
        Text(
          'This machine trusts the browser extension\'s development build '
          '($tomSecretsChromiumDevelopmentId), whose key is public. Turn it '
          'off when you are not developing the extension.',
          key: const Key('tsm-browser-development-trusted'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      for (final b in shown)
        if (b.sandboxed case final reason?)
          TomSecretsSetting(
            id: 'browsers',
            child: ListTile(
              key: Key('tsm-browser-${b.browser.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(b.browser.label),
              subtitle: Text(reason),
            ),
          )
        else
          TomSecretsSetting(
            id: 'browsers',
            child: SwitchListTile(
              key: Key('tsm-browser-${b.browser.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(b.browser.label),
              subtitle: Text(
                '${b.manifest}'
                '${b.installed && !b.current ? ' — needs repair: ${b.problems.join(', ')}' : ''}',
              ),
              value: b.installed,
              onChanged: missing
                  ? null
                  : (v) => unawaited(_switchBrowser(b.browser, v)),
            ),
          ),
    ];
  }

  /// Whether the shared configuration's editor differs from the saved one.
  bool _configChanged(BuildContext context) =>
      _config.text.trim() !=
      (context.watch<TomSecretsSession>().sharedConfigYaml ?? '').trim();

  Widget _shared(BuildContext context, ThemeData theme) => TomSecretsSection(
    title: 'Shared by every device',
    icon: Icons.hub_rounded,
    description:
        'Kept in the primary vault (tsm.config): the dimensions in '
        'priority order and the files per environment. A document every '
        'device reads: your edits are written only by "Save in the '
        'primary vault".',
    children: [
      TomSecretsSetting(
        id: 'shared-config',
        child: TextField(
          key: const Key('tsm-settings-config'),
          controller: _config,
          maxLines: 14,
          minLines: 6,
          style: tomSecretsMonospace(fontSize: 12),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintMaxLines: 14,
            hintText:
                'dimensions:\n  - name: host\n  - name: env\n'
                '    default: dev\nstores:\n  prod:\n    - name: prod\n'
                '      github: {repository: owner/vault, path: prod.kdbx}',
            errorText: _configError,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      TomSecretsSetting(
        id: 'shared-config',
        child: Row(
          children: [
            FilledButton.tonal(
              key: const Key('tsm-settings-config-save'),
              onPressed: _configChanged(context)
                  ? () => unawaited(_saveConfig())
                  : null,
              child: const Text('Save in the primary vault'),
            ),
            SizedBox(width: TomSecretsSpacing.m),
            Expanded(
              child: Text(
                _configChanged(context)
                    ? 'Not saved: every device still reads the saved version.'
                    : 'Saved: this is what every device reads.',
                key: const Key('tsm-settings-config-state'),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Settings › Auto-type and quick access (part-app, part-password-manager,
/// DP-41): whether auto-type works here (and the permission it needs), the
/// two global hotkeys.
class _AutoTypeSettings extends StatefulWidget {
  const _AutoTypeSettings();

  @override
  State<_AutoTypeSettings> createState() => _AutoTypeSettingsState();
}

class _AutoTypeSettingsState extends State<_AutoTypeSettings> {
  final Map<String, TextEditingController> _fields = {};
  String? _error;

  TextEditingController _field(TomSecretsQuickAccess quick, String key) =>
      _fields.putIfAbsent(
        key,
        () => TextEditingController(text: quick.hotkey(key)?.toString() ?? ''),
      );

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Applies the hotkey typed into [key]'s field when it differs from the
  /// one in effect, with Undo; a text that is no hotkey changes nothing.
  Future<void> _set(TomSecretsQuickAccess quick, String key) async {
    final text = _fields[key]!.text.trim();
    final hotkey = text.isEmpty ? null : TomSecretsHotkey.parse(text);
    if (text.isNotEmpty && hotkey == null) {
      setState(
        () => _error =
            '"$text" is no hotkey: write it like Ctrl+Shift+Space (with at '
            'least one of Ctrl, Alt, Shift, Cmd and one key). The hotkey in '
            'effect is unchanged.',
      );
      return;
    }
    setState(() => _error = null);
    final before = quick.hotkey(key);
    if (before?.toString() == hotkey?.toString()) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await quick.setHotkey(key, hotkey);
    if (!mounted || quick.hotkeyError != null) return;
    tomShowNotice(
      messenger,
      kind: 'settings',
      message: hotkey == null
          ? 'The hotkey is off; in effect now.'
          : '$hotkey is the hotkey; in effect now.',
      action: SnackBarAction(
        key: const Key('tsm-settings-hotkey-undo'),
        label: 'Undo',
        onPressed: () async {
          await quick.setHotkey(key, before);
          _fields[key]?.text = before?.toString() ?? '';
          if (mounted) setState(() {});
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quick = context.watch<TomSecretsQuickAccess>();
    final support = quick.support;
    final theme = Theme.of(context);
    Widget hotkey(String key, String label) => TomSecretsSetting(
      id: 'hotkey-$key',
      child: Padding(
        padding: EdgeInsets.only(top: TomSecretsSpacing.s),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            SizedBox(
              width: 220,
              child: TextField(
                key: Key('tsm-settings-hotkey-$key'),
                controller: _field(quick, key),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'off',
                ),
                onSubmitted: (_) => unawaited(_set(quick, key)),
                onTapOutside: (_) => unawaited(_set(quick, key)),
              ),
            ),
          ],
        ),
      ),
    );
    return TomSecretsSection(
      key: const Key('tsm-settings-auto-type'),
      title: 'Auto-type and quick access',
      icon: Icons.keyboard_rounded,
      children: [
        Text(
          'Kept in this machine\'s app preferences. Auto-type types a '
          'login\'s user name and password into another program\'s window; '
          'quick access finds a login from anywhere.',
          style: theme.textTheme.bodySmall,
        ),
        TomSecretsSetting(
          id: 'auto-type',
          child: Row(
            children: [
              Icon(
                support.available ? Icons.check_circle : Icons.info_outline,
                size: 18,
                color: support.available
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                child: Text(
                  support.available
                      ? 'Auto-type works on this machine.'
                      : (support.reason ?? 'Auto-type does not work here.'),
                  key: const Key('tsm-settings-auto-type-state'),
                ),
              ),
              if (support.permissionNeeded && quick.keyboard != null)
                FilledButton.tonal(
                  key: const Key('tsm-settings-auto-type-grant'),
                  onPressed: () async {
                    await quick.keyboard!.requestPermission();
                    if (mounted) setState(() {});
                  },
                  child: const Text('Grant…'),
                ),
            ],
          ),
        ),
        if (quick.hotkeys != null) ...[
          hotkey(
            TomSecretsQuickAccessKeys.quickAccessHotkey,
            'Quick access (anywhere)',
          ),
          hotkey(
            TomSecretsQuickAccessKeys.autoTypeHotkey,
            'Type the login of the active window',
          ),
          Text(
            'Write a hotkey like Ctrl+Shift+Space (Cmd on macOS); empty '
            'turns it off. It applies when you press Enter or leave the '
            'field.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (_error ?? quick.hotkeyError case final error?)
          Text(
            error,
            key: const Key('tsm-settings-hotkey-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }
}

/// Docker's helper no longer the store for every registry, its registries
/// kept: everything removed, then the registries written again.
Future<void> _dropEveryRegistry(TomSecretsIntegrations i) async {
  final registries = (await i.status(TomSecretsIntegration.docker)).registries;
  await i.uninstall(TomSecretsIntegration.docker);
  if (registries.isNotEmpty) {
    await i.install(TomSecretsIntegration.docker, dockerRegistries: registries);
  }
}

/// Settings › This machine › "The service this app uses": the kind in use,
/// whether it is remembered, and the start-up choice again.
class _ServiceChoiceTile extends StatelessWidget {
  const _ServiceChoiceTile({required this.choice});

  final TomSecretsServiceChoice choice;

  String _name(TomSecretsServiceKind kind) => choice.nameOf(kind);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remembered = choice.remembered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('The service this app uses', style: theme.textTheme.titleSmall),
        SizedBox(height: TomSecretsSpacing.xs),
        Text(
          'This app uses ${_name(choice.current)}. '
          '${remembered == null ? 'It asks at every start.' : 'It uses '
                    '${_name(remembered)} at every start (hold Shift, Alt '
                    'on Windows, while it starts to choose).'}'
          '${choice.current == TomSecretsServiceKind.inApp ? ' The app\'s '
                    'own service runs while the app runs and opens no '
                    'endpoint: programs on this machine (tsm get, ssh, git, '
                    'the browser) need a service of its own.' : ''}',
          key: const Key('tsm-settings-service-choice-state'),
          style: TextStyle(color: theme.hintColor),
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomSecretsSetting(
          id: 'service-choice',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                key: const Key('tsm-settings-service-choice-change'),
                onPressed: choice.ask,
                child: const Text('Change…'),
              ),
              if (remembered != null)
                OutlinedButton(
                  key: const Key('tsm-settings-service-choice-forget'),
                  onPressed: () => unawaited(choice.forgetRemembered()),
                  child: const Text('Ask at every start'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings › This machine › "Run the service on its own".
class _ServiceInstallTile extends StatefulWidget {
  const _ServiceInstallTile({required this.installer});

  final TomSecretsServiceInstaller installer;

  @override
  State<_ServiceInstallTile> createState() => _ServiceInstallTileState();
}

class _ServiceInstallTileState extends State<_ServiceInstallTile> {
  TomSecretsServiceInstallState? _state;
  bool _busy = false;
  String? _message;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.installer.state().then((s) {
        if (mounted) setState(() => _state = s);
      }),
    );
  }

  Future<void> _do(
    Future<TomSecretsServiceInstallState> Function() action,
    String done,
  ) async {
    setState(() => _busy = true);
    try {
      final s = await action();
      if (mounted) {
        setState(() {
          _state = s;
          _message = done;
          _failed = false;
        });
      }
    } on TomSecretsServiceInstallException catch (e) {
      if (mounted) {
        setState(() {
          _message = e.message;
          _failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.hintColor);
    if (state == null) return const SizedBox.shrink();
    final installed = state.installed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Run the service on its own', style: theme.textTheme.titleSmall),
        SizedBox(height: TomSecretsSpacing.xs),
        Text(
          installed
              ? 'Installed for you in ${state.directory}'
                    '${state.version == null ? '' : ' (${state.version})'}. '
                    'It starts at login and keeps running when the app '
                    'quits, is ended or is updated; the app starts it when '
                    'it does not run.'
              : 'Installed on its own, the service starts at login, keeps '
                    'running when the app quits, is ended or is updated, '
                    'and serves the programs on this machine (tsm get, ssh, '
                    'git, the browser), which the app\'s own service does '
                    'not.',
          key: const Key('tsm-settings-service-install-state'),
          style: muted,
        ),
        if (state.endsWithApp)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: Text(
              'On Windows the service started from the app ends with the '
              'app\'s package: when the app is ended or updated, programs '
              'get no secrets until it is started again.',
              key: const Key('tsm-settings-service-ends-with-app'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        SizedBox(height: TomSecretsSpacing.s),
        TomSecretsSetting(
          id: 'service-install',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                key: const Key('tsm-settings-service-install'),
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _do(
                          widget.installer.install,
                          installed
                              ? 'Updated from this app. The service running '
                                    'now goes on until it is stopped; the '
                                    'installed one starts at the next login or '
                                    'start.'
                              : 'Installed. The service running now goes on '
                                    'until it is stopped; the installed one '
                                    'starts at the next login or start.',
                        ),
                      ),
                child: Text(installed ? 'Update from this app' : 'Install'),
              ),
              if (installed)
                OutlinedButton(
                  key: const Key('tsm-settings-service-uninstall'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _do(
                            widget.installer.uninstall,
                            'Removed. The app starts the service from its own '
                            'folder again.',
                          ),
                        ),
                  child: const Text('Remove'),
                ),
            ],
          ),
        ),
        if (_message != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: Text(
              _message!,
              key: const Key('tsm-settings-service-install-message'),
              style: _failed ? TextStyle(color: theme.colorScheme.error) : null,
            ),
          ),
      ],
    );
  }
}

/// Settings › Unlock: the quick unlock's PIN and biometric (protocol.md
/// 6.4) and what each survives.
class TomSecretsUnlockSettings extends StatefulWidget {
  /// The section (the desktop's and the phone's Settings); [showBiometric]
  /// off where the host's own setting holds the biometric (the phone keeps
  /// the master password behind it, part-mobile).
  const TomSecretsUnlockSettings({super.key, this.showBiometric = true});

  /// Whether the biometric after a lock is switched here.
  final bool showBiometric;

  @override
  State<TomSecretsUnlockSettings> createState() => _UnlockSectionState();
}

class _UnlockSectionState extends State<TomSecretsUnlockSettings> {
  String? _message;
  bool _busy = false;

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
      if (mounted) setState(() => _message = done);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _message = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPin(String done) async {
    final set = await tomSecretsSetPinDialog(context);
    if (set && mounted) setState(() => _message = done);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final os = context.watch<TomSecretsOsUnlock>();
    final quick = c.quickUnlock;
    final muted = TextStyle(color: Theme.of(context).hintColor);
    final until = quick.until?.toLocal();
    final String pinState;
    if (!quick.pinOn) {
      pinState = 'No PIN: only the master password undoes a lock.';
    } else if (quick.pinToRearm) {
      pinState =
          'The PIN is on, and is typed once more since the service '
          'restarted (or you locked completely).';
    } else {
      pinState =
          'The PIN is on: ${quick.attemptsLeft} attempts left'
          '${until == null ? '' : ', until ${until.year}-'
                    '${until.month.toString().padLeft(2, '0')}-'
                    '${until.day.toString().padLeft(2, '0')} '
                    '${until.hour.toString().padLeft(2, '0')}:'
                    '${until.minute.toString().padLeft(2, '0')}'}.';
    }
    return TomSecretsSection(
      title: 'Unlock',
      icon: Icons.pin_rounded,
      children: [
        Text(
          'Kept in memory only (the service\'s; on a phone the app\'s); the '
          'settings keep just the switch that the PIN is on.',
          style: muted,
        ),
        Text(pinState, key: const Key('tsm-settings-pin-state')),
        TomSecretsSetting(
          id: 'unlock-pin',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!quick.pinOn)
                FilledButton.tonal(
                  key: const Key('tsm-settings-pin-set'),
                  onPressed: _busy || c.locked
                      ? null
                      : () => unawaited(_setPin('The PIN is set.')),
                  child: const Text('Set a PIN'),
                ),
              if (quick.pinToRearm)
                FilledButton.tonal(
                  key: const Key('tsm-settings-pin-rearm'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_setPin('The PIN unlocks again.')),
                  child: const Text('Type the PIN'),
                ),
              if (quick.pinOn && !quick.pinToRearm)
                OutlinedButton(
                  key: const Key('tsm-settings-pin-change'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_setPin('The PIN is changed.')),
                  child: const Text('Change the PIN'),
                ),
              if (quick.pinOn)
                OutlinedButton(
                  key: const Key('tsm-settings-pin-remove'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _run(c.removeQuickPin, 'The PIN is removed.'),
                        ),
                  child: const Text('Remove the PIN'),
                ),
            ],
          ),
        ),
        if (os.host != null && widget.showBiometric)
          TomSecretsSetting(
            id: 'unlock-biometric',
            child: SwitchListTile(
              key: const Key('tsm-settings-quick-biometric'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('Unlock with ${os.label} after a lock'),
              subtitle: Text(
                os.offered
                    ? '${os.label} releases the keys the service holds sealed in '
                          'its memory: nothing of the master password is kept '
                          'for it.'
                    : '${os.label} is not set up here or cannot be used now.',
              ),
              value: os.quickOn,
              onChanged: os.offered && !os.busy && !_busy
                  ? (on) => unawaited(os.setQuickOn(on))
                  : null,
            ),
          ),
        Text(
          '$tomSecretsPinSurvives ${os.host == null
              ? 'This machine has no '
                    'biometric unlock (Linux): the PIN is the quick '
                    'unlock.'
              : widget.showBiometric
              ? '${os.label} after a lock lasts the same.'
              : ''}',
          key: const Key('tsm-settings-unlock-survives'),
          style: muted,
        ),
        if (_message != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: Text(_message!, key: const Key('tsm-settings-pin-message')),
          ),
      ],
    );
  }
}

/// "While this app is open, check for changes every …": the refresher's
/// interval ([TomSecretsRefresher]), this device's alone and taken at once
/// (no Save); 30 s unless changed.
class TomSecretsRefreshWhileOpenField extends StatelessWidget {
  /// The field.
  const TomSecretsRefreshWhileOpenField({super.key});

  /// [seconds] as the setting shows it.
  static String label(int seconds) => switch (seconds) {
    0 => 'off',
    < 60 => '$seconds seconds',
    60 => '1 minute',
    _ => '${seconds ~/ 60} minutes',
  };

  @override
  Widget build(BuildContext context) {
    final refresher = context.watch<TomSecretsRefresher>();
    final current = refresher.interval?.inSeconds ?? 0;
    final choices = {...tomSecretsRefreshWhileOpenChoices, current}.toList()
      ..sort();
    return TomSecretsSetting(
      id: 'refresh-open',
      child: Row(
        children: [
          const Flexible(
            child: Text('While this app is open, check for changes every  '),
          ),
          DropdownButton<int>(
            key: const Key('tsm-settings-refresh-open'),
            value: current,
            items: [
              for (final c in choices)
                DropdownMenuItem(value: c, child: Text(label(c))),
            ],
            onChanged: (v) {
              if (v != null) unawaited(refresher.setIntervalSeconds(v));
            },
          ),
        ],
      ),
    );
  }
}
