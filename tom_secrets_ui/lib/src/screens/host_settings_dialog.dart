// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A paired host's device settings, read and changed over its approval
/// link (part-app, the Pairing screen's device list; protocol.md 6.3
/// `link.settings.get` / `link.settings.set`, 9.7): every setting of
/// `tomSecretsSettingKeys` with its value on that host; what changed is
/// written there, and the host refuses what it cannot take with the reason
/// (a store its primary does not list).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        TomSecretsSettingKey,
        TomSecretsSettingType,
        tomSecretsApplySettings,
        tomSecretsSettingKeys,
        tomSecretsSettingText,
        tomSecretsSettingValue;
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/clients.dart' show tomSecretsSettingName;
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/actions.dart' show TomSecretsActions;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// The `Field` element of the setting [key] (its `label` and `helper`; a
/// text field's `hint`): the app's words for `tomSecretsSettingKeys`.
@visibleForTesting
String tomSecretsHostSettingFieldId(String key) => switch (key) {
  'serviceLock.mode' => tomSecretsId('hostSettings.serviceLockModeField'),
  'serviceLock.idleSeconds' => tomSecretsId(
    'hostSettings.serviceLockIdleSecondsField',
  ),
  'serviceLock.maxUnlockedSeconds' => tomSecretsId(
    'hostSettings.serviceLockMaxUnlockedSecondsField',
  ),
  'serviceLock.lockOnSleep' => tomSecretsId(
    'hostSettings.serviceLockLockOnSleepField',
  ),
  'appLock.mode' => tomSecretsId('hostSettings.appLockModeField'),
  'appLock.idleSeconds' => tomSecretsId('hostSettings.appLockIdleSecondsField'),
  'appLock.maxUnlockedSeconds' => tomSecretsId(
    'hostSettings.appLockMaxUnlockedSecondsField',
  ),
  'appLock.lockOnSleep' => tomSecretsId('hostSettings.appLockLockOnSleepField'),
  'defaultEnvironment' => tomSecretsId('hostSettings.defaultEnvironmentField'),
  'servedStores' => tomSecretsId('hostSettings.servedStoresField'),
  'servePrimary' => tomSecretsId('hostSettings.servePrimaryField'),
  'refreshMinutes' => tomSecretsId('hostSettings.refreshMinutesField'),
  'offlineCache' => tomSecretsId('hostSettings.offlineCacheField'),
  'keyExpiryWarningDays' => tomSecretsId(
    'hostSettings.keyExpiryWarningDaysField',
  ),
  'otherKeyWarningDays' => tomSecretsId(
    'hostSettings.otherKeyWarningDaysField',
  ),
  'secretMaxAgeDays' => tomSecretsId('hostSettings.secretMaxAgeDaysField'),
  'approvalTimeoutSeconds' => tomSecretsId(
    'hostSettings.approvalTimeoutSecondsField',
  ),
  'codeTimeoutSeconds' => tomSecretsId('hostSettings.codeTimeoutSecondsField'),
  'approvalLink' => tomSecretsId('hostSettings.approvalLinkField'),
  'remoteAdmin' => tomSecretsId('hostSettings.remoteAdminField'),
  'keyPairAgeMonths' => tomSecretsId('hostSettings.keyPairAgeMonthsField'),
  'primaryKeyAgeMonths' => tomSecretsId(
    'hostSettings.primaryKeyAgeMonthsField',
  ),
  'vaultKeyAgeMonths' => tomSecretsId('hostSettings.vaultKeyAgeMonthsField'),
  'memberKeyAgeMonths' => tomSecretsId('hostSettings.memberKeyAgeMonthsField'),
  'allowedInjectionVariables' => tomSecretsId(
    'hostSettings.allowedInjectionVariablesField',
  ),
  'browserDevelopmentExtension' => tomSecretsId(
    'hostSettings.browserDevelopmentExtensionField',
  ),
  'security.injectionVariables' => tomSecretsId(
    'hostSettings.securityInjectionVariablesField',
  ),
  'security.folderPin' => tomSecretsId('hostSettings.securityFolderPinField'),
  'security.pins' => tomSecretsId('hostSettings.securityPinsField'),
  'security.tsmRunCommand' => tomSecretsId(
    'hostSettings.securityTsmRunCommandField',
  ),
  'security.prompts' => tomSecretsId('hostSettings.securityPromptsField'),
  'security.folderDecision' => tomSecretsId(
    'hostSettings.securityFolderDecisionField',
  ),
  'security.serveDerivationSource' => tomSecretsId(
    'hostSettings.securityServeDerivationSourceField',
  ),
  'security.quieterAlerts' => tomSecretsId(
    'hostSettings.securityQuieterAlertsField',
  ),
  'security.alerts.firstUse' => tomSecretsId(
    'hostSettings.securityAlertsFirstUseField',
  ),
  'security.alerts.volumeLimit' => tomSecretsId(
    'hostSettings.securityAlertsVolumeLimitField',
  ),
  'security.alerts.volumeFactor' => tomSecretsId(
    'hostSettings.securityAlertsVolumeFactorField',
  ),
  'security.alerts.volumeFloor' => tomSecretsId(
    'hostSettings.securityAlertsVolumeFloorField',
  ),
  'security.alerts.developmentFactor' => tomSecretsId(
    'hostSettings.securityAlertsDevelopmentFactorField',
  ),
  'security.alerts.refusals' => tomSecretsId(
    'hostSettings.securityAlertsRefusalsField',
  ),
  'security.ageReminders' => tomSecretsId(
    'hostSettings.securityAgeRemindersField',
  ),
  'security.auditShipDevelopment' => tomSecretsId(
    'hostSettings.securityAuditShipDevelopmentField',
  ),
  _ => throw ArgumentError.value(key, 'key', 'no device setting'),
};

/// The `Select` element of the choice setting [key] (its `hint`).
@visibleForTesting
String tomSecretsHostSettingSelectId(String key) => switch (key) {
  'serviceLock.mode' => tomSecretsId('hostSettings.serviceLockModeSelect'),
  'appLock.mode' => tomSecretsId('hostSettings.appLockModeSelect'),
  _ => throw ArgumentError.value(key, 'key', 'no choice setting'),
};

/// The `Option` element of [choice] of the choice setting [key] (its
/// `label`).
@visibleForTesting
String tomSecretsHostSettingOptionId(String key, String choice) =>
    switch ((key, choice)) {
      ('serviceLock.mode', 'never') => tomSecretsId(
        'hostSettings.serviceLockMode.neverOption',
      ),
      ('serviceLock.mode', 'idle') => tomSecretsId(
        'hostSettings.serviceLockMode.idleOption',
      ),
      ('serviceLock.mode', 'osUnlock') => tomSecretsId(
        'hostSettings.serviceLockMode.osUnlockOption',
      ),
      ('appLock.mode', 'never') => tomSecretsId(
        'hostSettings.appLockMode.neverOption',
      ),
      ('appLock.mode', 'idle') => tomSecretsId(
        'hostSettings.appLockMode.idleOption',
      ),
      ('appLock.mode', 'osUnlock') => tomSecretsId(
        'hostSettings.appLockMode.osUnlockOption',
      ),
      _ => throw ArgumentError.value('$key=$choice', 'choice', 'no choice'),
    };

/// Shows [host]'s device settings over its approval link and writes what
/// the user changes; answers whether anything was written.
Future<bool> tomSecretsHostSettingsDialog(
  BuildContext context,
  TomSecretsServiceConnection connection,
  String host,
) async {
  final written = await TomDialogs.showDialog<bool>(
    context: context,
    builder: (_) => _HostSettingsDialog(connection: connection, host: host),
  );
  return written ?? false;
}

class _HostSettingsDialog extends TomStatefulWidget {
  _HostSettingsDialog({required this.connection, required this.host});

  final TomSecretsServiceConnection connection;
  final String host;

  @override
  State<_HostSettingsDialog> createState() => _HostSettingsState();
}

class _HostSettingsState extends TomState<_HostSettingsDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  /// The texts of the notice, resolved when it is shown.
  late final _tomTexts = widget.constructionScope.runInScope(TomTexts.new);
  Map<String, Object?>? _device;
  List<String> _stores = const [];
  final Map<String, String> _values = {};
  final Map<String, String> _original = {};
  final Map<String, TextEditingController> _texts = {};
  bool _busy = true;

  /// What the service answered against the change, or the client
  /// package's message as it words it (a literal, § 9).
  TomSecretsTextRef? _error;

  /// The setting whose value is not one it takes (worded in
  /// [buildContent]).
  TomSecretsSettingKey? _refused;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final t in _texts.values) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final got = await widget.connection.request('link.settings.get', {
        'host': widget.host,
      });
      final device = (got['device'] as Map? ?? const {})
          .cast<String, Object?>();
      if (!mounted) return;
      setState(() {
        _device = device;
        _stores = [for (final s in (got['stores'] as List? ?? const [])) '$s'];
        for (final k in tomSecretsSettingKeys) {
          final text = tomSecretsSettingText(
            tomSecretsSettingValue(device, k.key),
          );
          _values[k.key] = text;
          _original[k.key] = text;
          if (_isText(k)) _texts[k.key] = TextEditingController(text: text);
        }
        _busy = false;
      });
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _refused = null;
          _busy = false;
        });
      }
    }
  }

  static bool _isText(TomSecretsSettingKey k) =>
      k.type != TomSecretsSettingType.boolean &&
      k.type != TomSecretsSettingType.choice;

  String _current(TomSecretsSettingKey k) =>
      _texts[k.key]?.text ?? _values[k.key] ?? '';

  Future<void> _save() async {
    final device = _device;
    if (device == null) return;
    final changes = [
      for (final k in tomSecretsSettingKeys)
        if (_current(k).trim() != _original[k.key]) '${k.key}=${_current(k)}',
    ];
    if (changes.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    // Each changed value checked first, so a refusal names the setting by
    // its label, never its dotted key.
    for (final k in tomSecretsSettingKeys) {
      if (_current(k).trim() == _original[k.key]) continue;
      try {
        k.parse(_current(k));
      } on FormatException {
        setState(() {
          _error = null;
          _refused = k;
        });
        return;
      }
    }
    final Map<String, Object?> next;
    try {
      next = tomSecretsApplySettings(device, changes);
    } on FormatException catch (e) {
      setState(() {
        _error = tomSecretsLiteral(e.message);
        _refused = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _refused = null;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final answer = await widget.connection.request('link.settings.set', {
        'host': widget.host,
        'device': next,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
      final later = [
        for (final k in (answer['nextUnlock'] as List? ?? const []))
          tomSecretsText(tomSecretsSettingName('$k'), _tomTexts),
      ];
      if (messenger != null) {
        tomShowNotice(
          messenger,
          kind: 'host-settings',
          message: _tomTexts.text(
            'hostSettings.writtenMessage.text',
            params: {'host': widget.host, 'later': later},
          ),
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _refused = null;
          _busy = false;
        });
      }
    }
  }

  /// A text of the element [id] under the current scope.
  static String _text(String id, String key, [Map<String, Object?>? params]) =>
      TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);

  /// That [k] does not take the value typed, with the values it takes: a
  /// range, the choices' labels, names; a switch says on or off.
  static String _refusal(TomSecretsSettingKey k) {
    final label = _text(tomSecretsHostSettingFieldId(k.key), 'label');
    return switch (k.type) {
      TomSecretsSettingType.integer => _text(
        tomSecretsId('hostSettings.takesRangeMessage'),
        'text',
        {'label': label, 'min': k.min, 'max': k.max},
      ),
      TomSecretsSettingType.choice => _text(
        tomSecretsId('hostSettings.takesChoicesMessage'),
        'text',
        {
          'label': label,
          'choices': [
            for (final c in k.choices)
              _text(tomSecretsHostSettingOptionId(k.key, c), 'label'),
          ],
        },
      ),
      TomSecretsSettingType.list => _text(
        tomSecretsId('hostSettings.takesNamesMessage'),
        'text',
        {'label': label},
      ),
      TomSecretsSettingType.boolean => _text(
        tomSecretsId('hostSettings.takesOnOffMessage'),
        'text',
        {'label': label},
      ),
      TomSecretsSettingType.text => _text(
        tomSecretsId('hostSettings.takesTextMessage'),
        'text',
        {'label': label},
      ),
    };
  }

  Widget _field(TomSecretsSettingKey k) {
    final id = tomSecretsHostSettingFieldId(k.key);
    final help = Text(
      _text(id, 'helper'),
      style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
    );
    switch (k.type) {
      case TomSecretsSettingType.boolean:
        return TomSwitchListTile(
          tomId: id,
          key: Key('tsm-host-setting-${k.key}'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          subtitle: help,
          value: _values[k.key] == 'true',
          onChanged: _busy
              ? null
              : (v) => setState(() => _values[k.key] = '$v'),
        );
      case TomSecretsSettingType.choice:
        return ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: TomText(tomId: id),
          subtitle: help,
          trailing: TomDropdownButton<String>(
            tomId: tomSecretsHostSettingSelectId(k.key),
            itemHeight: kMinInteractiveDimension,
            key: Key('tsm-host-setting-${k.key}'),
            value: k.choices.contains(_values[k.key]) ? _values[k.key] : null,
            items: [
              for (final c in k.choices)
                TomDropdownMenuItem(
                  tomId: tomSecretsHostSettingOptionId(k.key, c),
                  value: c,
                  child: TomText(
                    tomId: tomSecretsHostSettingOptionId(k.key, c),
                  ),
                ),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() => _values[k.key] = v ?? ''),
          ),
        );
      case _:
        return Padding(
          padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
          child: TomTextField(
            tomId: id,
            key: Key('tsm-host-setting-${k.key}'),
            controller: _texts[k.key],
            enabled: !_busy,
          ),
        );
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final refused = _refused;
    final error = refused != null
        ? _refusal(refused)
        : _error == null
        ? null
        : tomSecretsText(_error!);
    return TomAlertDialog(
      tomId: 'hostSettings.settingsDialog',
      params: {'host': widget.host},
      key: const Key('tsm-host-settings'),
      content: SizedBox(
        width: 560,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(
              tomId: 'hostSettings.introText',
              params: {'host': widget.host, 'stores': _stores},
            ),
            SizedBox(height: TomSecretsSpacing.s),
            if (error != null)
              TomSecretsErrorText(
                error,
                textKey: const Key('tsm-host-settings-error'),
              ),
            if (_device == null && _busy)
              Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.xl),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_device != null)
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final k in tomSecretsSettingKeys) _field(k),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.of(context).pop(false),
          ),
        ),
        TomFilledButton(
          tomId: 'hostSettings.writeButton',
          key: const Key('tsm-host-settings-save'),
          onPressed: _busy || _device == null
              ? null
              : _actions.trigger('hostSettings.writeButton', _save),
        ),
      ],
    );
  }
}
