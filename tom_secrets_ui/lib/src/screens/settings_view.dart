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

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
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
import '../state/text_ref.dart';
import '../state/windows_passkeys.dart';
import '../state/settings_search.dart';
import '../widgets/setting_anchor.dart';
import '../widgets/settings_search_header.dart';
import 'settings_index.dart';
import '../widgets/demo_banner.dart';
import '../widgets/set_up_again.dart';
import '../language.dart';
import '../widgets/language_picker.dart';
import '../widgets/actions.dart' show TomSecretsActions, tomSecretsGraded;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'pin_fields.dart' show tomSecretsSetPinDialog;
import '../widgets/selectable.dart'
    show TomSecretsErrorText, tomSecretsCopyAction;

/// The text [key] of the element [id] under the current scope (call it in
/// `buildContent`): a `Section`'s title and description, a plain widget's
/// text.
String _text(String id, String key, [Map<String, Object?>? params]) =>
    TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);

/// The Settings screen.
class TomSecretsSettingsView extends TomStatefulWidget {
  /// The screen; [search] (the top bar's on this page) filters it;
  /// [onShowServers] shows the Servers screen (Servers I own).
  TomSecretsSettingsView({super.key, this.search, this.onShowServers});

  /// **[D]** Shows the Servers screen, where the owner of tsm servers
  /// administers them; null: no such entry.
  final VoidCallback? onShowServers;

  /// The settings search over [tomSecretsDesktopSettingsIndex], or null.
  final TomSecretsSettingsSearch? search;

  @override
  State<TomSecretsSettingsView> createState() => _SettingsState();
}

class _SettingsState extends TomState<TomSecretsSettingsView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  TomSecretsSettingsReport? _report;
  // The device settings as the screen shows them, and as last written: a
  // change is written as it is made (tsm_ux2), the steppers' clicks
  // coalesced for [_writeDelay].
  Map<String, Object?> _draft = const {};
  Map<String, Object?> _written = const {};
  Timer? _writeTimer;
  bool _writing = false;

  /// What the service answered against reading the settings, as it words
  /// it.
  TomSecretsTextRef? _error;

  /// The outcome of the last change of the device settings.
  TomSecretsTextRef? _deviceMessage;
  bool? _loginItem;
  late final TextEditingController _config;
  TomSecretsTextRef? _configError;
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
    Widget choice(
      String key,
      String textId,
      String selectId,
      int fallback,
      List<int> values,
    ) => TomSecretsSetting(
      id: 'alerts-$key',
      child: Row(
        children: [
          Expanded(child: TomText(tomId: textId)),
          TomDropdownButton<int>(
            tomId: selectId,
            key: Key('tsm-settings-alerts-$key'),
            isDense: true,
            value: values.contains(_alerts[key])
                ? _alerts[key]! as int
                : fallback,
            items: [
              for (final v in values)
                TomDropdownMenuItem(
                  tomId: 'settings.alerts.valueOption',
                  value: v,
                  child: TomText(
                    tomId: 'settings.alerts.valueOption',
                    params: {'value': v, 'isDefault': v == fallback},
                  ),
                ),
            ],
            onChanged: (v) => _setAlert(key, v == fallback ? null : v),
          ),
        ],
      ),
    );
    return [
      _whose(tomSecretsId('settings.alerts.whoseText')),
      TomSecretsSetting(
        id: 'alerts-firstUse',
        child: TomSwitchListTile(
          tomId: 'settings.alerts.firstUseSwitch',
          key: const Key('tsm-settings-alerts-firstUse'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          value: _alerts['firstUse'] == true,
          onChanged: (v) => _setAlert('firstUse', v ? true : null),
        ),
      ),
      choice(
        'volumeLimit',
        tomSecretsId('settings.alerts.volumeLimitText'),
        tomSecretsId('settings.alerts.volumeLimitSelect'),
        TomSecretsAlertRules.defaultVolumeLimit,
        const [20, 15, 10, 5],
      ),
      choice(
        'volumeFactor',
        tomSecretsId('settings.alerts.volumeFactorText'),
        tomSecretsId('settings.alerts.volumeFactorSelect'),
        TomSecretsAlertRules.defaultVolumeFactor,
        const [3, 2, 1],
      ),
      choice(
        'volumeFloor',
        tomSecretsId('settings.alerts.volumeFloorText'),
        tomSecretsId('settings.alerts.volumeFloorSelect'),
        TomSecretsAlertRules.defaultVolumeFloor,
        const [10, 8, 5, 3],
      ),
      choice(
        'developmentFactor',
        tomSecretsId('settings.alerts.developmentFactorText'),
        tomSecretsId('settings.alerts.developmentFactorSelect'),
        TomSecretsAlertRules.defaultDevelopmentFactor,
        const [5, 3, 2, 1],
      ),
      choice(
        'refusals',
        tomSecretsId('settings.alerts.refusalsText'),
        tomSecretsId('settings.alerts.refusalsSelect'),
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
        () => _deviceMessage = tomSecretsRef(
          'settings.machine.notInjectionMessage',
          params: {'variables': tomSecretsInjectionVariables.toList()..sort()},
        ),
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
      // The settings' names as tomSecretsSettingName words them.
      final names = [
        for (final k in changed)
          tomSecretsText(tomSecretsSettingName(k), _texts),
      ];
      final TomSecretsTextRef message = later.isEmpty
          ? tomSecretsRef(
              'settings.machine.changedMessage',
              params: {'names': names},
            )
          : tomSecretsRef(
              'settings.machine.changedLaterMessage',
              params: {
                'names': names,
                'later': [
                  for (final k in later)
                    tomSecretsText(tomSecretsSettingName(k), _texts),
                ],
                'laterCount': later.length,
              },
            );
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
        widget.constructionScope.runInScope(
          () => tomShowNotice(
            ScaffoldMessenger.maybeOf(context),
            kind: 'settings',
            message: tomSecretsText(message, _texts),
            action: TomSnackBarAction(
              tomId: 'settings.machine.undoButton',
              key: const Key('tsm-settings-undo'),
              onPressed: _actions.trigger(
                'settings.machine.undoButton',
                () => _undoDevice(before),
              ),
            ),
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
        _deviceMessage = tomSecretsRef(
          'settings.machine.refusedMessage',
          params: {
            'error': tomSecretsText(tomSecretsDescribeAdminError(e), _texts),
          },
        );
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

  Future<void> _setCli(bool on) async {
    try {
      await _api.setCliApprovals(on);
      await _load();
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        final message = tomSecretsText(tomSecretsDescribeAdminError(e), _texts);
        tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: 'settings',
          message: message,
          // An error can be copied (tsm_ux15).
          action: tomSecretsCopyAction(message, _texts),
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
          message: _texts.text('settings.shared.savedMessage.text'),
        );
      }
    } on TomSecretsConfigException catch (e) {
      // The configuration's parser words it (a runtime text, i18n.md § 9).
      if (mounted) setState(() => _configError = tomSecretsLiteral(e.message));
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() => _configError = tomSecretsDescribeAdminError(e));
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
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
                  child: TomText(
                    tomId: 'settings.applyNoteText',
                    key: const Key('tsm-settings-apply-note'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                // [D] The device settings are the realm worked in's
                // (protocol.md 6.15); the app's own hold for every realm.
                if (context.watch<TomSecretsServiceConnection>().hasRealms)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      TomSecretsSpacing.xs,
                      0,
                      TomSecretsSpacing.xs,
                      TomSecretsSpacing.s,
                    ),
                    child: TomText(
                      tomId: 'realms.settings.realmText',
                      key: const Key('tsm-settings-realm'),
                      params: {
                        'realm': context
                            .read<TomSecretsServiceConnection>()
                            .realmName,
                      },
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
                  TomSecretsUnlockSettings(),
                ),
                gate(TomSecretsSettingsSections.app, _app(context, host)),
                if (host.keyboard != null || host.hotkeys != null)
                  gate(
                    TomSecretsSettingsSections.autoType,
                    _AutoTypeSettings(),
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

  /// The line [id] (a `Text` element) saying whose settings follow.
  Widget _whose(String id) => Padding(
    padding: EdgeInsets.only(bottom: TomSecretsSpacing.xs),
    child: TomText(
      tomId: id,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _device(BuildContext context, TomSecretsSession session) {
    final report = _report;
    if (_error != null) {
      return TomSecretsSection(
        title: _text(tomSecretsId('settings.machine.machineSection'), 'title'),
        icon: Icons.dns_rounded,
        children: [TomSecretsErrorText(tomSecretsText(_error!))],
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
    final injectionPath = TomCtr.resolvePath(
      'settings.machine.injectionField',
      TomScope.current,
    );
    return TomSecretsSection(
      title: _text(tomSecretsId('settings.machine.machineSection'), 'title'),
      icon: Icons.dns_rounded,
      description: _text(
        tomSecretsId('settings.machine.machineSection'),
        'description',
      ),
      children: [
        if (tomSecretsMayLeaveDemo(context))
          TomSecretsSetting(
            id: 'demo-leave',
            child: TomListTile(
              tomId: 'settings.machine.demoTile',
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.public_off_rounded),
              trailing: TomOutlinedButton(
                tomId: 'settings.machine.leaveDemoButton',
                key: const Key('tsm-settings-demo-leave'),
                onPressed: _actions.trigger(
                  'settings.machine.leaveDemoButton',
                  () => tomSecretsLeaveDemo(context),
                ),
              ),
            ),
          ),
        TomSecretsSetting(
          id: 'serve-all',
          child: TomSwitchListTile(
            tomId: 'settings.machine.serveAllSwitch',
            key: const Key('tsm-settings-serve-all'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: served == null,
            onChanged: (all) => _set(
              'servedStores',
              all ? null : [for (final s in report.stores.skip(1)) s],
            ),
          ),
        ),
        TomSecretsSetting(
          id: 'serve-primary',
          child: TomSwitchListTile(
            tomId: 'settings.machine.servePrimarySwitch',
            key: const Key('tsm-settings-serve-primary'),
            dense: true,
            contentPadding: EdgeInsets.zero,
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
                  TomFilterChip(
                    tomId: 'settings.machine.primaryStoreChip',
                    params: {'store': primary},
                    selected: _draft['servePrimary'] != false,
                    onSelected: null,
                  ),
                for (final s in report.stores.skip(1))
                  TomFilterChip(
                    tomId: 'settings.machine.serveStoreChip',
                    params: {'store': s},
                    key: Key('tsm-settings-serve-$s'),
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
              TomText(tomId: 'settings.machine.defaultEnvironmentText'),
              TomDropdownButton<String?>(
                tomId: 'settings.machine.defaultEnvironmentSelect',
                key: const Key('tsm-settings-env'),
                value: _draft['defaultEnvironment'] as String?,
                isDense: true,
                items: [
                  TomDropdownMenuItem(
                    tomId: 'settings.machine.noEnvironmentOption',
                    value: null,
                    child: TomText(
                      tomId: 'settings.machine.noEnvironmentOption',
                    ),
                  ),
                  for (final e in envs)
                    TomDropdownMenuItem(
                      tomId: 'settings.machine.environmentOption',
                      value: e,
                      child: TomText(
                        tomId: 'settings.machine.environmentOption',
                        params: {'environment': e},
                      ),
                    ),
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
              TomText(tomId: 'settings.machine.lockModeText'),
              Flexible(
                child: TomSegmentedButton<String>(
                  tomId: 'settings.machine.lockModeSelect',
                  key: const Key('tsm-settings-lock'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 'idle',
                      label: TomText(tomId: 'settings.machine.lockIdleOption'),
                    ),
                    ButtonSegment(
                      value: 'never',
                      label: TomText(tomId: 'settings.machine.lockNeverOption'),
                    ),
                    if (os.host != null)
                      ButtonSegment(
                        value: 'osUnlock',
                        enabled: os.offered || mode == 'osUnlock',
                        label: TomText(
                          tomId: 'settings.machine.lockOsUnlockOption',
                        ),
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
            tomSecretsId('settings.machine.idleMinutesText'),
            ((lock['idleSeconds'] as int?) ?? 1800) ~/ 60,
            (v) => _setLock('idleSeconds', v * 60),
            min: 1,
          ),
        TomSecretsSetting(
          id: 'lock-sleep',
          child: TomSwitchListTile(
            tomId: 'settings.machine.lockOnSleepSwitch',
            key: const Key('tsm-settings-lock-sleep'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: lock['lockOnSleep'] == true,
            onChanged: (v) => _setLock('lockOnSleep', v),
          ),
        ),
        _number(
          'tsm-settings-max',
          tomSecretsId('settings.machine.maxUnlockedHoursText'),
          ((lock['maxUnlockedSeconds'] as int?) ?? 0) ~/ 3600,
          (v) => _setLock('maxUnlockedSeconds', v == 0 ? null : v * 3600),
        ),
        _number(
          'tsm-settings-approval-timeout',
          tomSecretsId('settings.machine.approvalTimeoutText'),
          seconds('approvalTimeoutSeconds', 180),
          (v) => _set('approvalTimeoutSeconds', v),
          min: 5,
        ),
        _number(
          'tsm-settings-code-timeout',
          tomSecretsId('settings.machine.codeTimeoutText'),
          seconds('codeTimeoutSeconds', 300) ~/ 60,
          (v) => _set('codeTimeoutSeconds', v * 60),
          min: 1,
        ),
        _number(
          'tsm-settings-refresh',
          tomSecretsId('settings.machine.refreshMinutesText'),
          seconds('refreshMinutes', 5),
          (v) => _set('refreshMinutes', v),
        ),
        TomSecretsRefreshWhileOpenField(),
        TomSecretsSetting(
          id: 'cache',
          child: TomSwitchListTile(
            tomId: 'settings.machine.offlineCacheSwitch',
            key: const Key('tsm-settings-cache'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _draft['offlineCache'] == true,
            onChanged: (v) => _set('offlineCache', v),
          ),
        ),
        _number(
          'tsm-settings-reminders',
          tomSecretsId('settings.machine.reminderDaysText'),
          seconds('keyExpiryWarningDays', 14),
          (v) => _set('keyExpiryWarningDays', v),
          min: 1,
        ),
        TomSecretsSetting(
          id: 'link',
          child: TomTextField(
            tomId: 'settings.machine.approvalLinkField',
            key: const Key('tsm-settings-link'),
            controller: _link,
            decoration: const InputDecoration(isDense: true),
            onChanged: (_) => setState(() => _deviceMessage = null),
            onSubmitted: (_) => _scheduleWrite(now: true),
            onTapOutside: (_) => _commitText(),
          ),
        ),
        TomSecretsSetting(
          id: 'injection',
          child: TomTextField(
            tomId: 'settings.machine.injectionField',
            key: const Key('tsm-settings-injection'),
            controller: _injection,
            decoration: InputDecoration(
              isDense: true,
              helperMaxLines: 10,
              errorText: _injectionNames == null
                  ? TomCtr.text(injectionPath, 'error.notInjection')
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
          child: TomSwitchListTile(
            tomId: 'settings.machine.cliApprovalsSwitch',
            key: const Key('tsm-settings-cli'),
            dense: true,
            contentPadding: EdgeInsets.zero,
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
            child: TomListTile(
              tomId: 'settings.machine.setUpAgainTile',
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restart_alt_rounded),
              trailing: TomOutlinedButton(
                tomId: 'settings.machine.setUpAgainButton',
                key: const Key('tsm-settings-set-up-again'),
                onPressed: _actions.trigger(
                  'settings.machine.setUpAgainButton',
                  () => tomSecretsSetUpAgain(context),
                ),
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
    final message = _deviceMessage;
    const key = Key('tsm-settings-message');
    final style = theme.textTheme.bodySmall;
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
          child: pending
              ? TomText(
                  tomId: 'settings.machine.applyingText',
                  key: key,
                  style: style,
                )
              : message != null
              ? Text(tomSecretsText(message), key: key, style: style)
              : TomText(
                  tomId: 'settings.machine.inEffectText',
                  key: key,
                  style: style,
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
      return TomText(
        tomId: 'settings.machine.noOsUnlockText',
        key: const Key('tsm-settings-os-unlock-none'),
        style: muted,
      );
    }
    final label = {'osUnlock': tomSecretsText(os.label)};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!os.offered)
          TomText(
            tomId: 'settings.machine.osUnlockUnavailableText',
            params: label,
            key: const Key('tsm-settings-os-unlock-unavailable'),
            style: muted,
          ),
        if (os.offered && os.gateOnly)
          TomText(
            tomId: 'settings.machine.osUnlockGateOnlyText',
            params: label,
            key: const Key('tsm-settings-os-unlock-gate-only'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (mode == 'osUnlock')
          TomText(
            tomId: 'settings.machine.osUnlockModeText',
            params: label,
            style: muted,
          ),
        TomSecretsSetting(
          id: 'os-unlock-saved',
          child: TomSwitchListTile(
            tomId: 'settings.machine.rememberPasswordSwitch',
            params: {
              'osUnlock': tomSecretsText(os.label),
              'primary': os.primary,
            },
            key: const Key('tsm-settings-os-unlock-saved'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            subtitle: TomText(
              tomId: 'settings.machine.rememberWarningText',
              params: label,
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
            tomSecretsText(os.message!),
            key: const Key('tsm-settings-os-unlock-message'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  /// A number setting: the text [textId] and a stepper whose value has the
  /// key [key].
  Widget _number(
    String key,
    String textId,
    int value,
    ValueChanged<int> onChanged, {
    int min = 0,
  }) => TomSecretsSetting(
    id: key.replaceFirst('tsm-settings-', ''),
    child: Row(
      children: [
        Expanded(child: TomText(tomId: textId)),
        TomIconButton(
          tomId: 'settings.machine.lessIconButton',
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove),
          onPressed: value <= min
              ? null
              : _actions.trigger(
                  'settings.machine.lessIconButton',
                  () => onChanged(value - 1),
                ),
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
        TomIconButton(
          tomId: 'settings.machine.moreIconButton',
          key: Key('$key-more'),
          iconSize: 18,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add),
          onPressed: _actions.trigger(
            'settings.machine.moreIconButton',
            () => onChanged(value + 1),
          ),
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
      title: _text(tomSecretsId('settings.app.appSection'), 'title'),
      icon: Icons.desktop_windows_rounded,
      description: _text(
        tomSecretsId('settings.app.appSection'),
        'description',
      ),
      children: [
        // The app's language (tsm_i18n12): switched at once; none where no
        // language is installed (a screen shown alone).
        if (TomSecretsLanguage.current != null)
          TomSecretsSetting(id: 'language', child: TomSecretsLanguagePicker()),
        TomSecretsSetting(
          id: 'capture',
          child: TomSwitchListTile(
            tomId: 'settings.app.captureSwitch',
            key: const Key('tsm-settings-capture'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            subtitle: guard.supported
                ? null
                : TomText(tomId: 'settings.app.captureUnsupportedText'),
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
          child: TomSwitchListTile(
            tomId: 'settings.app.breachCheckSwitch',
            key: const Key('tsm-settings-breach-check'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: context.watch<TomSecretsHealth>().breachEnabled,
            onChanged: (on) =>
                context.read<TomSecretsHealth>().setBreachEnabled(on),
          ),
        ),
        // [D] Servers I own: the owner key and the servers it administers.
        if (widget.onShowServers case final show?)
          TomSecretsSetting(
            id: 'servers-owned',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(
                  tomId: 'settings.app.serversText',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TomOutlinedButton(
                    tomId: 'settings.app.serversButton',
                    key: const Key('tsm-settings-servers'),
                    icon: const Icon(Icons.dns_rounded),
                    onPressed: _actions.trigger(
                      'settings.app.serversButton',
                      show,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (host.loginItem case final login?)
          TomSecretsSetting(
            id: 'login',
            child: TomSwitchListTile(
              tomId: 'settings.app.loginSwitch',
              key: const Key('tsm-settings-login'),
              dense: true,
              contentPadding: EdgeInsets.zero,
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
              child: TomOutlinedButton(
                tomId: 'settings.app.otherBuildsButton',
                key: const Key('tsm-settings-other-builds'),
                icon: const Icon(Icons.login_rounded),
                onPressed: other.busy
                    ? null
                    : _actions.trigger(
                        'settings.app.otherBuildsButton',
                        other.check,
                      ),
              ),
            ),
          ),
          if (other.noneFound)
            TomText(
              tomId: 'settings.app.otherBuildsNoneText',
              key: const Key('tsm-settings-other-builds-none'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            TomText(
              tomId: 'settings.app.otherBuildsPasswordText',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          SizedBox(height: TomSecretsSpacing.m),
        ],
        TomSecretsSetting(
          id: 'stop',
          child: Align(
            alignment: Alignment.centerLeft,
            child: TomOutlinedButton(
              tomId: 'settings.app.stopButton',
              key: const Key('tsm-settings-stop'),
              icon: const Icon(Icons.power_settings_new),
              onPressed: _actions.trigger(
                'settings.app.stopButton',
                () => _stopService(context),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Asks whether to stop the service, and stops it.
  Future<void> _stopService(BuildContext context) async {
    final ok = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (_) => TomAlertDialog(
        tomId: 'settings.app.stopDialog',
        content: TomText(tomId: 'settings.app.stopQuestionText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _actions.trigger(
              'common.cancelButton',
              () => Navigator.of(context).pop(false),
            ),
          ),
          TomFilledButton(
            tomId: 'settings.app.stopConfirmButton',
            key: const Key('tsm-settings-stop-confirm'),
            onPressed: _actions.trigger(
              'settings.app.stopConfirmButton',
              () => Navigator.of(context).pop(true),
            ),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      // The session's OS unlock ends with the service.
      await context.read<TomSecretsOsUnlock>().forgetSession();
      if (!context.mounted) return;
      await context.read<TomSecretsServiceConnection>().stopService();
    }
  }

  Widget _integrationsSection(ThemeData theme) {
    final states = _integrations;
    Widget row(TomSecretsIntegration integration, String switchId) {
      final state = states?[integration];
      return TomSecretsSetting(
        id: 'integration-${integration.name}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomSwitchListTile(
              tomId: switchId,
              params: {
                'file': state?.file,
                'needsRepair':
                    state != null && state.installed && !state.current,
              },
              key: Key('tsm-integration-${integration.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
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
      title: _text(
        tomSecretsId('settings.integrations.integrationsSection'),
        'title',
      ),
      icon: Icons.extension_rounded,
      description: _text(
        tomSecretsId('settings.integrations.integrationsSection'),
        'description',
      ),
      children: [
        row(
          TomSecretsIntegration.ssh,
          tomSecretsId('settings.integrations.sshSwitch'),
        ),
        TomSecretsSetting(
          id: 'integration-ssh-hosts',
          child: TomTextField(
            tomId: 'settings.integrations.sshHostsField',
            key: const Key('tsm-integration-ssh-hosts'),
            controller: _sshHosts,
            decoration: const InputDecoration(isDense: true),
            onSubmitted: (_) => _commitSshHosts(ssh),
            onTapOutside: (_) => _commitSshHosts(ssh),
          ),
        ),
        row(
          TomSecretsIntegration.git,
          tomSecretsId('settings.integrations.gitSwitch'),
        ),
        row(
          TomSecretsIntegration.aws,
          tomSecretsId('settings.integrations.awsSwitch'),
        ),
        for (final MapEntry(key: name, value: ref)
            in (states?[TomSecretsIntegration.aws]?.profiles ??
                    const <String, String>{})
                .entries)
          TomSecretsSetting(
            id: 'integration-aws-profiles',
            child: TomListTile(
              tomId: 'settings.integrations.awsProfileTile',
              params: {'name': name},
              key: Key('tsm-integration-aws-profile-$name'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              subtitle: Text(ref),
              trailing: TomIconButton(
                tomId: 'settings.integrations.removeProfileIconButton',
                key: Key('tsm-integration-aws-remove-$name'),
                icon: const Icon(Icons.close_rounded),
                onPressed: _actions.trigger(
                  'settings.integrations.removeProfileIconButton',
                  () => _changeIntegrations(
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
                child: TomTextField(
                  tomId: 'settings.integrations.awsProfileField',
                  key: const Key('tsm-integration-aws-name'),
                  controller: _awsProfile,
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                flex: 2,
                child: TomTextField(
                  tomId: 'settings.integrations.awsReferenceField',
                  key: const Key('tsm-integration-aws-ref'),
                  controller: _awsRef,
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TomTextButton(
                tomId: 'settings.integrations.addProfileButton',
                key: const Key('tsm-integration-aws-add'),
                onPressed: _actions.trigger(
                  'settings.integrations.addProfileButton',
                  () => _switchIntegration(TomSecretsIntegration.aws, true),
                ),
              ),
            ],
          ),
        ),
        row(
          TomSecretsIntegration.docker,
          tomSecretsId('settings.integrations.dockerSwitch'),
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
              trailing: TomIconButton(
                tomId: 'settings.integrations.removeRegistryIconButton',
                key: Key('tsm-integration-docker-remove-$registry'),
                icon: const Icon(Icons.close_rounded),
                onPressed: _actions.trigger(
                  'settings.integrations.removeRegistryIconButton',
                  () => _changeIntegrations(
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
                child: TomTextField(
                  tomId: 'settings.integrations.registryField',
                  key: const Key('tsm-integration-docker-name'),
                  controller: _dockerRegistry,
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              TomTextButton(
                tomId: 'settings.integrations.addRegistryButton',
                key: const Key('tsm-integration-docker-add'),
                onPressed: _actions.trigger(
                  'settings.integrations.addRegistryButton',
                  () => _switchIntegration(TomSecretsIntegration.docker, true),
                ),
              ),
            ],
          ),
        ),
        TomSecretsSetting(
          id: 'integration-docker-every',
          child: TomCheckboxListTile(
            tomId: 'settings.integrations.everyRegistryCheckbox',
            key: const Key('tsm-integration-docker-every'),
            dense: true,
            contentPadding: EdgeInsets.zero,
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
        row(
          TomSecretsIntegration.office,
          tomSecretsId('settings.integrations.officeSwitch'),
        ),
        TomText(
          tomId: 'settings.integrations.kubectlText',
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
    final written = autofill.lastWritten;
    return TomSecretsSection(
      key: const Key('tsm-settings-autofill'),
      title: _text(tomSecretsId('settings.autofill.autofillSection'), 'title'),
      icon: Icons.password_rounded,
      description: _text(
        tomSecretsId('settings.autofill.autofillSection'),
        'description',
      ),
      children: [
        if (!state.available)
          // The reason the platform layer gives is data; without one, the
          // screen's own words.
          if (state.unavailableReason case final reason?)
            Text(reason, key: const Key('tsm-autofill-unavailable'))
          else
            TomText(
              tomId: 'settings.autofill.unavailableText',
              key: const Key('tsm-autofill-unavailable'),
            )
        else ...[
          TomSecretsSetting(
            id: 'autofill-provider',
            child: Row(
              children: [
                Expanded(
                  child: state.providerEnabled
                      ? TomText(
                          tomId: 'settings.autofill.providerOnText',
                          key: const Key('tsm-autofill-system'),
                        )
                      : TomText(
                          tomId: 'settings.autofill.providerOffText',
                          key: const Key('tsm-autofill-system'),
                        ),
                ),
                TomTextButton(
                  tomId: 'settings.autofill.openSettingsButton',
                  key: const Key('tsm-autofill-open-settings'),
                  onPressed: _actions.trigger(
                    'settings.autofill.openSettingsButton',
                    autofill.openSettings,
                  ),
                ),
              ],
            ),
          ),
          TomSecretsSetting(
            id: 'autofill-enabled',
            child: TomSwitchListTile(
              tomId: 'settings.autofill.enabledSwitch',
              params: {
                'written': written == null
                    ? null
                    : TimeOfDay.fromDateTime(written).format(context),
              },
              key: const Key('tsm-autofill-enabled'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: autofill.enabled,
              onChanged: (v) => unawaited(autofill.setEnabled(v)),
            ),
          ),
          TomSecretsSetting(
            id: 'autofill-quicktype',
            child: TomSwitchListTile(
              tomId: 'settings.autofill.quickTypeSwitch',
              key: const Key('tsm-autofill-quicktype'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: autofill.quickType,
              onChanged: autofill.enabled
                  ? (v) => unawaited(autofill.setQuickType(v))
                  : null,
            ),
          ),
          TomSecretsSetting(
            id: 'autofill-passkey-rule',
            child: TomText(
              tomId: 'settings.autofill.passkeyRuleText',
              params: {'count': autofill.waitingPasskeys.length},
              key: const Key('tsm-autofill-passkey-rule'),
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (autofill.error case final error?)
            Text(
              tomSecretsText(error),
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
    const stateKey = Key('tsm-windows-passkeys-state');
    return TomSecretsSection(
      key: const Key('tsm-settings-windows-passkeys'),
      title: _text(
        tomSecretsId('settings.windowsPasskeys.windowsPasskeysSection'),
        'title',
      ),
      icon: Icons.key_rounded,
      description: _text(
        tomSecretsId('settings.windowsPasskeys.windowsPasskeysSection'),
        'description',
      ),
      children: [
        switch (status) {
          null => TomText(
            tomId: 'settings.windowsPasskeys.askingText',
            key: stateKey,
          ),
          TomSecretsWindowsPasskeysStatus.notRegistered => TomText(
            tomId: 'settings.windowsPasskeys.notAddedText',
            key: stateKey,
          ),
          TomSecretsWindowsPasskeysStatus.disabled => TomText(
            tomId: 'settings.windowsPasskeys.turnedOffText',
            key: stateKey,
          ),
          TomSecretsWindowsPasskeysStatus.enabled => TomText(
            tomId: 'settings.windowsPasskeys.turnedOnText',
            params: {'count': passkeys.listed},
            key: stateKey,
          ),
        },
        TomSecretsSetting(
          id: 'windows-passkeys',
          child: Row(
            children: [
              if (!registered)
                TomFilledButton(
                  tomId: 'settings.windowsPasskeys.addButton',
                  tonal: true,
                  key: const Key('tsm-windows-passkeys-register'),
                  onPressed: passkeys.busy || status == null
                      ? null
                      : _actions.trigger(
                          'settings.windowsPasskeys.addButton',
                          passkeys.register,
                        ),
                )
              else
                TomTextButton(
                  tomId: 'settings.windowsPasskeys.removeButton',
                  key: const Key('tsm-windows-passkeys-unregister'),
                  onPressed: passkeys.busy
                      ? null
                      : _actions.trigger(
                          'settings.windowsPasskeys.removeButton',
                          passkeys.unregister,
                        ),
                ),
              SizedBox(width: TomSecretsSpacing.s),
              TomTextButton(
                tomId: 'settings.windowsPasskeys.checkAgainButton',
                key: const Key('tsm-windows-passkeys-refresh'),
                onPressed: passkeys.busy
                    ? null
                    : _actions.trigger(
                        'settings.windowsPasskeys.checkAgainButton',
                        passkeys.refresh,
                      ),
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
      TomText(
        tomId: 'settings.integrations.browsersText',
        style: theme.textTheme.titleSmall,
      ),
      _whose(tomSecretsId('settings.integrations.browsersWhoseText')),
      if (missing)
        TomText(
          tomId: 'settings.integrations.browserHostMissingText',
          params: {'path': host},
          key: const Key('tsm-browser-host-missing'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      if (shown.isEmpty)
        TomText(
          tomId: 'settings.integrations.noBrowsersText',
          key: const Key('tsm-browsers-none'),
        ),
      // The extension's development build: its key is public, so only a
      // development build offers to trust it, and says so while it does
      // (protocol.md 5.5).
      if (tomSecretsDevelopmentBuild)
        TomSecretsSetting(
          id: 'browser-development-extension',
          child: TomSwitchListTile(
            tomId: 'settings.integrations.developmentExtensionSwitch',
            key: const Key('tsm-browser-development-extension'),
            dense: true,
            contentPadding: EdgeInsets.zero,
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
        TomText(
          tomId: 'settings.integrations.developmentTrustedText',
          params: {'extensionId': tomSecretsChromiumDevelopmentId},
          key: const Key('tsm-browser-development-trusted'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      for (final b in shown)
        if (b.sandboxed case final reason?)
          TomSecretsSetting(
            id: 'browsers',
            // The browser's name and why it is not offered are data.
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
            child: TomSwitchListTile(
              tomId: 'settings.integrations.browserSwitch',
              params: {
                'browser': b.browser.label,
                'manifest': b.manifest,
                'needsRepair': b.installed && !b.current,
                'problems': b.problems,
              },
              key: Key('tsm-browser-${b.browser.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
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
    title: _text(tomSecretsId('settings.shared.sharedSection'), 'title'),
    icon: Icons.hub_rounded,
    description: _text(
      tomSecretsId('settings.shared.sharedSection'),
      'description',
    ),
    children: [
      TomSecretsSetting(
        id: 'shared-config',
        // A field without a label: the section names it; its hint is an
        // example of the document.
        child: tomSecretsGraded(
          'settings.shared.configField',
          context,
          () => TextField(
            key: const Key('tsm-settings-config'),
            controller: _config,
            maxLines: 14,
            minLines: 6,
            style: tomSecretsMonospace(fontSize: 12),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintMaxLines: 14,
              hintText: _text(
                tomSecretsId('settings.shared.configField'),
                'hint',
              ),
              errorText: _configError == null
                  ? null
                  : tomSecretsText(_configError!),
              border: const OutlineInputBorder(),
            ),
          ),
        ),
      ),
      TomSecretsSetting(
        id: 'shared-config',
        child: Row(
          children: [
            TomFilledButton(
              tomId: 'settings.shared.saveButton',
              tonal: true,
              key: const Key('tsm-settings-config-save'),
              onPressed: _configChanged(context)
                  ? _actions.trigger('settings.shared.saveButton', _saveConfig)
                  : null,
            ),
            SizedBox(width: TomSecretsSpacing.m),
            Expanded(
              child: _configChanged(context)
                  ? TomText(
                      tomId: 'settings.shared.notSavedText',
                      key: const Key('tsm-settings-config-state'),
                      style: theme.textTheme.bodySmall,
                    )
                  : TomText(
                      tomId: 'settings.shared.savedText',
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
class _AutoTypeSettings extends TomStatefulWidget {
  _AutoTypeSettings();

  @override
  State<_AutoTypeSettings> createState() => _AutoTypeSettingsState();
}

class _AutoTypeSettingsState extends TomState<_AutoTypeSettings> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final Map<String, TextEditingController> _fields = {};

  /// That the text typed is no hotkey, or null.
  TomSecretsTextRef? _notHotkey;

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
        () => _notHotkey = tomSecretsRef(
          'settings.autoType.notHotkeyMessage',
          params: {'text': text},
        ),
      );
      return;
    }
    setState(() => _notHotkey = null);
    final before = quick.hotkey(key);
    if (before?.toString() == hotkey?.toString()) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await quick.setHotkey(key, hotkey);
    if (!mounted || quick.hotkeyError != null) return;
    tomShowNotice(
      messenger,
      kind: 'settings',
      // The hotkey as the platform writes it (i18n.md § 9).
      message: hotkey == null
          ? _texts.text('settings.autoType.hotkeyOffMessage.text')
          : _texts.text(
              'settings.autoType.hotkeySetMessage.text',
              params: {'hotkey': '$hotkey'},
            ),
      action: widget.constructionScope.runInScope(
        () => TomSnackBarAction(
          tomId: 'settings.autoType.undoButton',
          key: const Key('tsm-settings-hotkey-undo'),
          onPressed: _actions.trigger('settings.autoType.undoButton', () async {
            await quick.setHotkey(key, before);
            _fields[key]?.text = before?.toString() ?? '';
            if (mounted) setState(() {});
          }),
        ),
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final quick = context.watch<TomSecretsQuickAccess>();
    final support = quick.support;
    final theme = Theme.of(context);
    // The field's label stands beside it (its `label`); the field itself
    // shows only its hint.
    Widget hotkey(String key, String fieldId) => TomSecretsSetting(
      id: 'hotkey-$key',
      child: Padding(
        padding: EdgeInsets.only(top: TomSecretsSpacing.s),
        child: Row(
          children: [
            Expanded(child: Text(_text(fieldId, 'label'))),
            SizedBox(
              width: 220,
              child: tomSecretsGraded(
                fieldId,
                context,
                () => TextField(
                  key: Key('tsm-settings-hotkey-$key'),
                  controller: _field(quick, key),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: _text(fieldId, 'hint'),
                  ),
                  onSubmitted: (_) => unawaited(_set(quick, key)),
                  onTapOutside: (_) => unawaited(_set(quick, key)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final notHotkey = _notHotkey;
    final shownError = notHotkey ?? quick.hotkeyError;
    final error = shownError == null ? null : tomSecretsText(shownError);
    return TomSecretsSection(
      key: const Key('tsm-settings-auto-type'),
      title: _text(tomSecretsId('settings.autoType.autoTypeSection'), 'title'),
      icon: Icons.keyboard_rounded,
      children: [
        TomText(
          tomId: 'settings.autoType.introText',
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
                // Why it does not work, as the platform layer says it.
                child: support.available
                    ? TomText(
                        tomId: 'settings.autoType.worksText',
                        key: const Key('tsm-settings-auto-type-state'),
                      )
                    : support.reason != null
                    ? Text(
                        tomSecretsText(support.reason!),
                        key: const Key('tsm-settings-auto-type-state'),
                      )
                    : TomText(
                        tomId: 'settings.autoType.notWorkingText',
                        key: const Key('tsm-settings-auto-type-state'),
                      ),
              ),
              if (support.permissionNeeded && quick.keyboard != null)
                TomFilledButton(
                  tomId: 'settings.autoType.grantButton',
                  tonal: true,
                  key: const Key('tsm-settings-auto-type-grant'),
                  onPressed: _actions.trigger(
                    'settings.autoType.grantButton',
                    () async {
                      await quick.keyboard!.requestPermission();
                      if (mounted) setState(() {});
                    },
                  ),
                ),
            ],
          ),
        ),
        if (quick.hotkeys != null) ...[
          hotkey(
            TomSecretsQuickAccessKeys.quickAccessHotkey,
            tomSecretsId('settings.autoType.quickAccessHotkeyField'),
          ),
          hotkey(
            TomSecretsQuickAccessKeys.autoTypeHotkey,
            tomSecretsId('settings.autoType.autoTypeHotkeyField'),
          ),
          TomText(
            tomId: 'settings.autoType.hotkeyHelpText',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (error != null)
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
class _ServiceChoiceTile extends TomStatelessWidget {
  _ServiceChoiceTile({required this.choice});

  final TomSecretsServiceChoice choice;

  /// [kind] in words, read under the current scope (in [buildContent]):
  /// the app's own service, this machine's running service, the remote
  /// service by its name and address.
  String _name(TomSecretsServiceKind kind) {
    final texts = TomTexts();
    if (kind == TomSecretsServiceKind.inApp) {
      return texts.text('settings.serviceChoice.inAppServiceMessage.text');
    }
    if (kind == TomSecretsServiceKind.local) {
      return texts.text('settings.serviceChoice.localServiceMessage.text');
    }
    final remote = choice.remoteOf(kind);
    return remote == null
        ? texts.text('settings.serviceChoice.someRemoteServiceMessage.text')
        : texts.text(
            'settings.serviceChoice.remoteServiceMessage.text',
            params: {'service': remote.service, 'address': remote.address},
          );
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final actions = TomSecretsActions();
    final remembered = choice.remembered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TomText(
          tomId: 'settings.serviceChoice.titleText',
          style: theme.textTheme.titleSmall,
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        TomText(
          tomId: 'settings.serviceChoice.stateText',
          params: {
            'current': _name(choice.current),
            'remembered': remembered == null ? null : _name(remembered),
            'inApp': choice.current == TomSecretsServiceKind.inApp,
          },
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
              TomFilledButton(
                tomId: 'settings.serviceChoice.changeButton',
                tonal: true,
                key: const Key('tsm-settings-service-choice-change'),
                onPressed: actions.trigger(
                  'settings.serviceChoice.changeButton',
                  choice.ask,
                ),
              ),
              if (remembered != null)
                TomOutlinedButton(
                  tomId: 'settings.serviceChoice.askEveryStartButton',
                  key: const Key('tsm-settings-service-choice-forget'),
                  onPressed: actions.trigger(
                    'settings.serviceChoice.askEveryStartButton',
                    choice.forgetRemembered,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings › This machine › "Run the service on its own".
class _ServiceInstallTile extends TomStatefulWidget {
  _ServiceInstallTile({required this.installer});

  final TomSecretsServiceInstaller installer;

  @override
  State<_ServiceInstallTile> createState() => _ServiceInstallTileState();
}

class _ServiceInstallTileState extends TomState<_ServiceInstallTile> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  TomSecretsServiceInstallState? _state;
  bool _busy = false;

  /// What the last install, update or removal did.
  TomSecretsTextRef? _done;

  /// Why the last one failed, as the installer words it.
  String? _failure;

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
    TomSecretsTextRef done,
  ) async {
    setState(() => _busy = true);
    try {
      final s = await action();
      if (mounted) {
        setState(() {
          _state = s;
          _done = done;
          _failure = null;
        });
      }
    } on TomSecretsServiceInstallException catch (e) {
      if (mounted) {
        setState(() {
          _done = null;
          _failure = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final state = _state;
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.hintColor);
    if (state == null) return const SizedBox.shrink();
    final installed = state.installed;
    final installId = installed
        ? tomSecretsId('settings.serviceInstall.updateButton')
        : tomSecretsId('settings.serviceInstall.installButton');
    final failure = _failure;
    final done = _done;
    final message = failure ?? (done == null ? null : tomSecretsText(done));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TomText(
          tomId: 'settings.serviceInstall.titleText',
          style: theme.textTheme.titleSmall,
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        if (installed)
          TomText(
            tomId: 'settings.serviceInstall.installedText',
            params: {'directory': state.directory, 'version': state.version},
            key: const Key('tsm-settings-service-install-state'),
            style: muted,
          )
        else
          TomText(
            tomId: 'settings.serviceInstall.notInstalledText',
            key: const Key('tsm-settings-service-install-state'),
            style: muted,
          ),
        if (state.endsWithApp)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: TomText(
              tomId: 'settings.serviceInstall.endsWithAppText',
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
              TomFilledButton(
                tomId: installId,
                tonal: true,
                key: const Key('tsm-settings-service-install'),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        installId,
                        () => _do(
                          widget.installer.install,
                          installed
                              ? tomSecretsRef(
                                  tomSecretsId(
                                    'settings.serviceInstall.updatedMessage',
                                  ),
                                )
                              : tomSecretsRef(
                                  tomSecretsId(
                                    'settings.serviceInstall.installedMessage',
                                  ),
                                ),
                        ),
                      ),
              ),
              if (installed)
                TomOutlinedButton(
                  tomId: 'settings.serviceInstall.removeButton',
                  key: const Key('tsm-settings-service-uninstall'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'settings.serviceInstall.removeButton',
                          () => _do(
                            widget.installer.uninstall,
                            tomSecretsRef(
                              tomSecretsId(
                                'settings.serviceInstall.removedMessage',
                              ),
                            ),
                          ),
                        ),
                ),
            ],
          ),
        ),
        if (message != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: Text(
              message,
              key: const Key('tsm-settings-service-install-message'),
              style: failure != null
                  ? TextStyle(color: theme.colorScheme.error)
                  : null,
            ),
          ),
      ],
    );
  }
}

/// Settings › Unlock: the quick unlock's PIN and biometric (protocol.md
/// 6.4) and what each survives.
class TomSecretsUnlockSettings extends TomStatefulWidget {
  /// The section (the desktop's and the phone's Settings); [showBiometric]
  /// off where the host's own setting holds the biometric (the phone keeps
  /// the master password behind it, part-mobile).
  TomSecretsUnlockSettings({super.key, this.showBiometric = true});

  /// Whether the biometric after a lock is switched here.
  final bool showBiometric;

  @override
  State<TomSecretsUnlockSettings> createState() => _UnlockSectionState();
}

class _UnlockSectionState extends TomState<TomSecretsUnlockSettings> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// What the last PIN change did.
  TomSecretsTextRef? _done;

  /// What the service answered against it, as it words it.
  TomSecretsTextRef? _failure;
  bool _busy = false;

  Future<void> _run(
    Future<void> Function() action,
    TomSecretsTextRef done,
  ) async {
    setState(() {
      _busy = true;
      _done = null;
      _failure = null;
    });
    try {
      await action();
      if (mounted) setState(() => _done = done);
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _failure = tomSecretsDescribeAdminError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPin(TomSecretsTextRef done) async {
    final set = await tomSecretsSetPinDialog(context);
    if (set && mounted) {
      setState(() {
        _done = done;
        _failure = null;
      });
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final os = context.watch<TomSecretsOsUnlock>();
    final quick = c.quickUnlock;
    final muted = TextStyle(color: Theme.of(context).hintColor);
    final until = quick.until?.toLocal();
    const pinStateKey = Key('tsm-settings-pin-state');
    final Widget pinState;
    if (!quick.pinOn) {
      pinState = TomText(tomId: 'settings.unlock.noPinText', key: pinStateKey);
    } else if (quick.pinToRearm) {
      pinState = TomText(
        tomId: 'settings.unlock.pinToRearmText',
        key: pinStateKey,
      );
    } else {
      pinState = TomText(
        tomId: 'settings.unlock.pinOnText',
        params: {
          'attempts': quick.attemptsLeft,
          // As the screen has always written it.
          'until': until == null
              ? null
              : '${until.year}-'
                    '${until.month.toString().padLeft(2, '0')}-'
                    '${until.day.toString().padLeft(2, '0')} '
                    '${until.hour.toString().padLeft(2, '0')}:'
                    '${until.minute.toString().padLeft(2, '0')}',
        },
        key: pinStateKey,
      );
    }
    final shown = _failure ?? _done;
    final message = shown == null ? null : tomSecretsText(shown);
    return TomSecretsSection(
      title: _text(tomSecretsId('settings.unlock.unlockSection'), 'title'),
      icon: Icons.pin_rounded,
      children: [
        TomText(tomId: 'settings.unlock.keptText', style: muted),
        pinState,
        TomSecretsSetting(
          id: 'unlock-pin',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!quick.pinOn)
                TomFilledButton(
                  tomId: 'settings.unlock.setPinButton',
                  tonal: true,
                  key: const Key('tsm-settings-pin-set'),
                  onPressed: _busy || c.locked
                      ? null
                      : _actions.trigger(
                          'settings.unlock.setPinButton',
                          () => _setPin(
                            tomSecretsRef('settings.unlock.pinSetMessage'),
                          ),
                        ),
                ),
              if (quick.pinToRearm)
                TomFilledButton(
                  tomId: 'settings.unlock.typePinButton',
                  tonal: true,
                  key: const Key('tsm-settings-pin-rearm'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'settings.unlock.typePinButton',
                          () => _setPin(
                            tomSecretsRef('settings.unlock.pinRearmedMessage'),
                          ),
                        ),
                ),
              if (quick.pinOn && !quick.pinToRearm)
                TomOutlinedButton(
                  tomId: 'settings.unlock.changePinButton',
                  key: const Key('tsm-settings-pin-change'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'settings.unlock.changePinButton',
                          () => _setPin(
                            tomSecretsRef('settings.unlock.pinChangedMessage'),
                          ),
                        ),
                ),
              if (quick.pinOn)
                TomOutlinedButton(
                  tomId: 'settings.unlock.removePinButton',
                  key: const Key('tsm-settings-pin-remove'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'settings.unlock.removePinButton',
                          () => _run(
                            c.removeQuickPin,
                            tomSecretsRef('settings.unlock.pinRemovedMessage'),
                          ),
                        ),
                ),
            ],
          ),
        ),
        if (os.host != null && widget.showBiometric)
          TomSecretsSetting(
            id: 'unlock-biometric',
            child: TomSwitchListTile(
              tomId: 'settings.unlock.biometricSwitch',
              params: {
                'osUnlock': tomSecretsText(os.label),
                'offered': os.offered,
              },
              key: const Key('tsm-settings-quick-biometric'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: os.quickOn,
              onChanged: os.offered && !os.busy && !_busy
                  ? (on) => unawaited(os.setQuickOn(on))
                  : null,
            ),
          ),
        TomText(
          tomId: 'settings.unlock.survivesText',
          params: {
            'noOsUnlock': os.host == null,
            'showBiometric': widget.showBiometric,
            'osUnlock': tomSecretsText(os.label),
          },
          key: const Key('tsm-settings-unlock-survives'),
          style: muted,
        ),
        if (message != null)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
            child: Text(message, key: const Key('tsm-settings-pin-message')),
          ),
      ],
    );
  }
}

/// "While this app is open, check for changes every …": the refresher's
/// interval ([TomSecretsRefresher]), this device's alone and taken at once
/// (no Save); 30 s unless changed.
class TomSecretsRefreshWhileOpenField extends TomStatelessWidget {
  /// The field.
  TomSecretsRefreshWhileOpenField({super.key});

  /// The menu item of [seconds] (its `Option` element and parameters).
  static TomDropdownMenuItem<int> _option(int seconds) {
    final (String id, Map<String, Object?> params) = switch (seconds) {
      0 => (tomSecretsId('settings.refreshOpen.offOption'), const {}),
      < 60 => (
        tomSecretsId('settings.refreshOpen.secondsOption'),
        {'seconds': seconds},
      ),
      60 => (tomSecretsId('settings.refreshOpen.oneMinuteOption'), const {}),
      _ => (
        tomSecretsId('settings.refreshOpen.minutesOption'),
        {'minutes': seconds ~/ 60},
      ),
    };
    return TomDropdownMenuItem(
      tomId: id,
      value: seconds,
      child: TomText(tomId: id, params: params),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final refresher = context.watch<TomSecretsRefresher>();
    final current = refresher.interval?.inSeconds ?? 0;
    final choices = {...tomSecretsRefreshWhileOpenChoices, current}.toList()
      ..sort();
    return TomSecretsSetting(
      id: 'refresh-open',
      child: Row(
        children: [
          Flexible(child: TomText(tomId: 'settings.refreshOpen.intervalText')),
          TomDropdownButton<int>(
            tomId: 'settings.refreshOpen.intervalSelect',
            key: const Key('tsm-settings-refresh-open'),
            value: current,
            items: [for (final c in choices) _option(c)],
            onChanged: (v) {
              if (v != null) unawaited(refresher.setIntervalSeconds(v));
            },
          ),
        ],
      ),
    );
  }
}
