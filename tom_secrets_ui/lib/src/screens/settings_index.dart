// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The index of the desktop Settings screen (tsm_ux5): every setting with
/// its section and the element of its texts (`settingsIndex.<name>Setting`:
/// its `title` and its `keywords`, the words it is found by, comma
/// separated), resolved under the current scope into the entries the search
/// works on ([tomSecretsDesktopSettingsEntries]), so the search finds a
/// setting in the language shown. A setting widget without an entry fails
/// the index test; an entry's id is the `TomSecretsSetting` id around the
/// widget.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;

import '../state/settings_search.dart';

/// The sections of the desktop Settings screen: the keys the index and the
/// section gates name them by (never shown; the shown name is the section's
/// element, [tomSecretsSettingsSectionTitleId]).
abstract final class TomSecretsSettingsSections {
  /// This machine's service.
  static const machine = 'machine';

  /// The quick unlock.
  static const unlock = 'unlock';

  /// This machine's app.
  static const app = 'app';

  /// Auto-type and the hotkeys.
  static const autoType = 'autoType';

  /// ssh, git, AWS, Docker, the browsers.
  static const integrations = 'integrations';

  /// The macOS AutoFill provider.
  static const autofill = 'autofill';

  /// The Windows passkey plugin.
  static const windowsPasskeys = 'windowsPasskeys';

  /// The shared configuration.
  static const shared = 'shared';
}

/// The element of the [section]'s shown name (its `title`).
String tomSecretsSettingsSectionTitleId(String section) => switch (section) {
  TomSecretsSettingsSections.machine => 'settingsIndex.sections.machineSection',
  TomSecretsSettingsSections.unlock => 'settingsIndex.sections.unlockSection',
  TomSecretsSettingsSections.app => 'settingsIndex.sections.appSection',
  TomSecretsSettingsSections.autoType =>
    'settingsIndex.sections.autoTypeSection',
  TomSecretsSettingsSections.integrations =>
    'settingsIndex.sections.integrationsSection',
  TomSecretsSettingsSections.autofill =>
    'settingsIndex.sections.autofillSection',
  TomSecretsSettingsSections.windowsPasskeys =>
    'settingsIndex.sections.windowsPasskeysSection',
  TomSecretsSettingsSections.shared => 'settingsIndex.sections.sharedSection',
  _ => throw ArgumentError.value(section, 'section', 'no such section'),
};

/// One setting of an index (the desktop's or the phone's): the [id] its
/// anchor carries, the [element] holding its `title` and `keywords`, and
/// the key of its [section].
@immutable
final class TomSecretsSettingRef {
  /// A reference.
  const TomSecretsSettingRef(this.id, this.element, this.section);

  /// The anchor's id, unique in the index.
  final String id;

  /// The element of its texts, `settingsIndex.<name>Setting`.
  final String element;

  /// The key of the section that holds it (the desktop's:
  /// [TomSecretsSettingsSections]).
  final String section;
}

const _machine = TomSecretsSettingsSections.machine;
const _unlock = TomSecretsSettingsSections.unlock;
const _app = TomSecretsSettingsSections.app;
const _autoType = TomSecretsSettingsSections.autoType;
const _integrations = TomSecretsSettingsSections.integrations;
const _autofill = TomSecretsSettingsSections.autofill;
const _windowsPasskeys = TomSecretsSettingsSections.windowsPasskeys;
const _shared = TomSecretsSettingsSections.shared;

/// Every setting of the desktop Settings screen, in the screen's order.
const List<TomSecretsSettingRef> tomSecretsDesktopSettingsIndex = [
  TomSecretsSettingRef(
    'demo-leave',
    'settingsIndex.demoLeaveSetting',
    _machine,
  ),
  TomSecretsSettingRef('serve-all', 'settingsIndex.serveAllSetting', _machine),
  TomSecretsSettingRef(
    'serve-primary',
    'settingsIndex.servePrimarySetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'serve-files',
    'settingsIndex.serveFilesSetting',
    _machine,
  ),
  TomSecretsSettingRef('env', 'settingsIndex.envSetting', _machine),
  TomSecretsSettingRef('lock', 'settingsIndex.lockSetting', _machine),
  TomSecretsSettingRef(
    'os-unlock-saved',
    'settingsIndex.osUnlockSavedSetting',
    _machine,
  ),
  TomSecretsSettingRef('idle', 'settingsIndex.idleSetting', _machine),
  TomSecretsSettingRef(
    'lock-sleep',
    'settingsIndex.lockSleepSetting',
    _machine,
  ),
  TomSecretsSettingRef('max', 'settingsIndex.maxSetting', _machine),
  TomSecretsSettingRef(
    'approval-timeout',
    'settingsIndex.approvalTimeoutSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'code-timeout',
    'settingsIndex.codeTimeoutSetting',
    _machine,
  ),
  TomSecretsSettingRef('refresh', 'settingsIndex.refreshSetting', _machine),
  TomSecretsSettingRef(
    'refresh-open',
    'settingsIndex.refreshOpenSetting',
    _machine,
  ),
  TomSecretsSettingRef('cache', 'settingsIndex.cacheSetting', _machine),
  TomSecretsSettingRef('reminders', 'settingsIndex.remindersSetting', _machine),
  TomSecretsSettingRef('link', 'settingsIndex.linkSetting', _machine),
  TomSecretsSettingRef('injection', 'settingsIndex.injectionSetting', _machine),
  TomSecretsSettingRef(
    'alerts-firstUse',
    'settingsIndex.alertsFirstUseSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-volumeLimit',
    'settingsIndex.alertsVolumeLimitSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-volumeFactor',
    'settingsIndex.alertsVolumeFactorSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-volumeFloor',
    'settingsIndex.alertsVolumeFloorSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-developmentFactor',
    'settingsIndex.alertsDevelopmentFactorSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-refusals',
    'settingsIndex.alertsRefusalsSetting',
    _machine,
  ),
  TomSecretsSettingRef('cli', 'settingsIndex.cliSetting', _machine),
  TomSecretsSettingRef(
    'service-choice',
    'settingsIndex.serviceChoiceSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'service-install',
    'settingsIndex.serviceInstallSetting',
    _machine,
  ),
  TomSecretsSettingRef(
    'set-up-again',
    'settingsIndex.setUpAgainSetting',
    _machine,
  ),
  TomSecretsSettingRef('unlock-pin', 'settingsIndex.unlockPinSetting', _unlock),
  TomSecretsSettingRef(
    'unlock-biometric',
    'settingsIndex.unlockBiometricSetting',
    _unlock,
  ),
  TomSecretsSettingRef('capture', 'settingsIndex.captureSetting', _app),
  TomSecretsSettingRef(
    'breach-check',
    'settingsIndex.breachCheckSetting',
    _app,
  ),
  TomSecretsSettingRef('login', 'settingsIndex.loginSetting', _app),
  TomSecretsSettingRef(
    'other-builds',
    'settingsIndex.otherBuildsSetting',
    _app,
  ),
  TomSecretsSettingRef('stop', 'settingsIndex.stopSetting', _app),
  TomSecretsSettingRef('auto-type', 'settingsIndex.autoTypeSetting', _autoType),
  TomSecretsSettingRef(
    'hotkey-quickAccess.hotkey',
    'settingsIndex.hotkeyQuickAccessHotkeySetting',
    _autoType,
  ),
  TomSecretsSettingRef(
    'hotkey-autoType.hotkey',
    'settingsIndex.hotkeyAutoTypeHotkeySetting',
    _autoType,
  ),
  TomSecretsSettingRef(
    'integration-ssh',
    'settingsIndex.integrationSshSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-ssh-hosts',
    'settingsIndex.integrationSshHostsSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-git',
    'settingsIndex.integrationGitSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-aws',
    'settingsIndex.integrationAwsSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-aws-profiles',
    'settingsIndex.integrationAwsProfilesSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-aws-add',
    'settingsIndex.integrationAwsAddSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker',
    'settingsIndex.integrationDockerSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker-registries',
    'settingsIndex.integrationDockerRegistriesSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker-add',
    'settingsIndex.integrationDockerAddSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker-every',
    'settingsIndex.integrationDockerEverySetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'browser-development-extension',
    'settingsIndex.browserDevelopmentExtensionSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'browsers',
    'settingsIndex.browsersSetting',
    _integrations,
  ),
  TomSecretsSettingRef(
    'autofill-provider',
    'settingsIndex.autofillProviderSetting',
    _autofill,
  ),
  TomSecretsSettingRef(
    'autofill-enabled',
    'settingsIndex.autofillEnabledSetting',
    _autofill,
  ),
  TomSecretsSettingRef(
    'autofill-quicktype',
    'settingsIndex.autofillQuicktypeSetting',
    _autofill,
  ),
  TomSecretsSettingRef(
    'autofill-passkey-rule',
    'settingsIndex.autofillPasskeyRuleSetting',
    _autofill,
  ),
  TomSecretsSettingRef(
    'windows-passkeys',
    'settingsIndex.windowsPasskeysSetting',
    _windowsPasskeys,
  ),
  TomSecretsSettingRef(
    'shared-config',
    'settingsIndex.sharedConfigSetting',
    _shared,
  ),
];

/// The settings of [tomSecretsDesktopSettingsIndex] as the search works on
/// them: titles, section names and keywords read under [texts]' scope (by
/// default the scope current now), the keywords split at the commas.
List<TomSecretsSettingEntry> tomSecretsDesktopSettingsEntries([
  TomTexts? texts,
]) => tomSecretsResolveSettings(
  tomSecretsDesktopSettingsIndex,
  tomSecretsSettingsSectionTitleId,
  texts,
);

/// The settings of an index ([refs], the desktop's or the phone's) as the
/// search works on them: each one's title and keywords read from its
/// element, its section's shown name from the element [sectionTitleId]
/// answers for its section key, all under [texts]' scope (by default the
/// scope current now); the keywords split at the commas.
List<TomSecretsSettingEntry> tomSecretsResolveSettings(
  List<TomSecretsSettingRef> refs,
  String Function(String section) sectionTitleId, [
  TomTexts? texts,
]) {
  final t = texts ?? TomTexts();
  return [
    for (final ref in refs)
      TomSecretsSettingEntry.titled(
        ref.id,
        t.text('${ref.element}.title'),
        ref.section,
        sectionTitle: t.text('${sectionTitleId(ref.section)}.title'),
        keywords: [
          for (final word in t.text('${ref.element}.keywords').split(','))
            if (word.trim().isNotEmpty) word.trim(),
        ],
      ),
  ];
}
