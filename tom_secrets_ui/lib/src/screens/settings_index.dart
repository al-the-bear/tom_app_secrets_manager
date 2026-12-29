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
import '../state/text_ref.dart'
    show tomSecretsId, tomSecretsRef, tomSecretsText;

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
  TomSecretsSettingsSections.machine => tomSecretsId(
    'settingsIndex.sections.machineSection',
  ),
  TomSecretsSettingsSections.unlock => tomSecretsId(
    'settingsIndex.sections.unlockSection',
  ),
  TomSecretsSettingsSections.app => tomSecretsId(
    'settingsIndex.sections.appSection',
  ),
  TomSecretsSettingsSections.autoType => tomSecretsId(
    'settingsIndex.sections.autoTypeSection',
  ),
  TomSecretsSettingsSections.integrations => tomSecretsId(
    'settingsIndex.sections.integrationsSection',
  ),
  TomSecretsSettingsSections.autofill => tomSecretsId(
    'settingsIndex.sections.autofillSection',
  ),
  TomSecretsSettingsSections.windowsPasskeys => tomSecretsId(
    'settingsIndex.sections.windowsPasskeysSection',
  ),
  TomSecretsSettingsSections.shared => tomSecretsId(
    'settingsIndex.sections.sharedSection',
  ),
  _ => throw ArgumentError.value(section, 'section', 'no such section'),
};

/// One setting of an index (the desktop's or the phone's): the [id] its
/// anchor carries, the [element] holding its `title` and `keywords`, and
/// the key of its [section].
@immutable
final class TomSecretsSettingRef {
  /// A reference.
  const TomSecretsSettingRef(this.id, this.title, this.keywords, this.section);

  /// The anchor's id, unique in the index.
  final String id;

  /// The element of its title, `settingsIndex.<name>TitleMessage`.
  final String title;

  /// The element of the words it is found by, comma-separated,
  /// `settingsIndex.<name>KeywordsMessage`.
  final String keywords;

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
final List<TomSecretsSettingRef> tomSecretsDesktopSettingsIndex = [
  TomSecretsSettingRef(
    'demo-leave',
    tomSecretsId('settingsIndex.demoLeaveTitleMessage'),
    tomSecretsId('settingsIndex.demoLeaveKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'serve-all',
    tomSecretsId('settingsIndex.serveAllTitleMessage'),
    tomSecretsId('settingsIndex.serveAllKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'serve-primary',
    tomSecretsId('settingsIndex.servePrimaryTitleMessage'),
    tomSecretsId('settingsIndex.servePrimaryKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'serve-files',
    tomSecretsId('settingsIndex.serveFilesTitleMessage'),
    tomSecretsId('settingsIndex.serveFilesKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'env',
    tomSecretsId('settingsIndex.envTitleMessage'),
    tomSecretsId('settingsIndex.envKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'lock',
    tomSecretsId('settingsIndex.lockTitleMessage'),
    tomSecretsId('settingsIndex.lockKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'os-unlock-saved',
    tomSecretsId('settingsIndex.osUnlockSavedTitleMessage'),
    tomSecretsId('settingsIndex.osUnlockSavedKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'idle',
    tomSecretsId('settingsIndex.idleTitleMessage'),
    tomSecretsId('settingsIndex.idleKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'lock-sleep',
    tomSecretsId('settingsIndex.lockSleepTitleMessage'),
    tomSecretsId('settingsIndex.lockSleepKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'max',
    tomSecretsId('settingsIndex.maxTitleMessage'),
    tomSecretsId('settingsIndex.maxKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'approval-timeout',
    tomSecretsId('settingsIndex.approvalTimeoutTitleMessage'),
    tomSecretsId('settingsIndex.approvalTimeoutKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'code-timeout',
    tomSecretsId('settingsIndex.codeTimeoutTitleMessage'),
    tomSecretsId('settingsIndex.codeTimeoutKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'refresh',
    tomSecretsId('settingsIndex.refreshTitleMessage'),
    tomSecretsId('settingsIndex.refreshKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'refresh-open',
    tomSecretsId('settingsIndex.refreshOpenTitleMessage'),
    tomSecretsId('settingsIndex.refreshOpenKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'cache',
    tomSecretsId('settingsIndex.cacheTitleMessage'),
    tomSecretsId('settingsIndex.cacheKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'reminders',
    tomSecretsId('settingsIndex.remindersTitleMessage'),
    tomSecretsId('settingsIndex.remindersKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'link',
    tomSecretsId('settingsIndex.linkTitleMessage'),
    tomSecretsId('settingsIndex.linkKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'injection',
    tomSecretsId('settingsIndex.injectionTitleMessage'),
    tomSecretsId('settingsIndex.injectionKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-firstUse',
    tomSecretsId('settingsIndex.alertsFirstUseTitleMessage'),
    tomSecretsId('settingsIndex.alertsFirstUseKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-volumeLimit',
    tomSecretsId('settingsIndex.alertsVolumeLimitTitleMessage'),
    tomSecretsId('settingsIndex.alertsVolumeLimitKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-volumeFactor',
    tomSecretsId('settingsIndex.alertsVolumeFactorTitleMessage'),
    tomSecretsId('settingsIndex.alertsVolumeFactorKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-volumeFloor',
    tomSecretsId('settingsIndex.alertsVolumeFloorTitleMessage'),
    tomSecretsId('settingsIndex.alertsVolumeFloorKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-developmentFactor',
    tomSecretsId('settingsIndex.alertsDevelopmentFactorTitleMessage'),
    tomSecretsId('settingsIndex.alertsDevelopmentFactorKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'alerts-refusals',
    tomSecretsId('settingsIndex.alertsRefusalsTitleMessage'),
    tomSecretsId('settingsIndex.alertsRefusalsKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'cli',
    tomSecretsId('settingsIndex.cliTitleMessage'),
    tomSecretsId('settingsIndex.cliKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'service-choice',
    tomSecretsId('settingsIndex.serviceChoiceTitleMessage'),
    tomSecretsId('settingsIndex.serviceChoiceKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'service-install',
    tomSecretsId('settingsIndex.serviceInstallTitleMessage'),
    tomSecretsId('settingsIndex.serviceInstallKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'set-up-again',
    tomSecretsId('settingsIndex.setUpAgainTitleMessage'),
    tomSecretsId('settingsIndex.setUpAgainKeywordsMessage'),
    _machine,
  ),
  TomSecretsSettingRef(
    'unlock-pin',
    tomSecretsId('settingsIndex.unlockPinTitleMessage'),
    tomSecretsId('settingsIndex.unlockPinKeywordsMessage'),
    _unlock,
  ),
  TomSecretsSettingRef(
    'unlock-biometric',
    tomSecretsId('settingsIndex.unlockBiometricTitleMessage'),
    tomSecretsId('settingsIndex.unlockBiometricKeywordsMessage'),
    _unlock,
  ),
  TomSecretsSettingRef(
    'language',
    tomSecretsId('settingsIndex.languageTitleMessage'),
    tomSecretsId('settingsIndex.languageKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'capture',
    tomSecretsId('settingsIndex.captureTitleMessage'),
    tomSecretsId('settingsIndex.captureKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'breach-check',
    tomSecretsId('settingsIndex.breachCheckTitleMessage'),
    tomSecretsId('settingsIndex.breachCheckKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'servers-owned',
    tomSecretsId('settingsIndex.serversOwnedTitleMessage'),
    tomSecretsId('settingsIndex.serversOwnedKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'login',
    tomSecretsId('settingsIndex.loginTitleMessage'),
    tomSecretsId('settingsIndex.loginKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'other-builds',
    tomSecretsId('settingsIndex.otherBuildsTitleMessage'),
    tomSecretsId('settingsIndex.otherBuildsKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'stop',
    tomSecretsId('settingsIndex.stopTitleMessage'),
    tomSecretsId('settingsIndex.stopKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'auto-type',
    tomSecretsId('settingsIndex.autoTypeTitleMessage'),
    tomSecretsId('settingsIndex.autoTypeKeywordsMessage'),
    _autoType,
  ),
  TomSecretsSettingRef(
    'hotkey-quickAccess.hotkey',
    tomSecretsId('settingsIndex.hotkeyQuickAccessHotkeyTitleMessage'),
    tomSecretsId('settingsIndex.hotkeyQuickAccessHotkeyKeywordsMessage'),
    _autoType,
  ),
  TomSecretsSettingRef(
    'hotkey-autoType.hotkey',
    tomSecretsId('settingsIndex.hotkeyAutoTypeHotkeyTitleMessage'),
    tomSecretsId('settingsIndex.hotkeyAutoTypeHotkeyKeywordsMessage'),
    _autoType,
  ),
  TomSecretsSettingRef(
    'integration-ssh',
    tomSecretsId('settingsIndex.integrationSshTitleMessage'),
    tomSecretsId('settingsIndex.integrationSshKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-ssh-hosts',
    tomSecretsId('settingsIndex.integrationSshHostsTitleMessage'),
    tomSecretsId('settingsIndex.integrationSshHostsKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-git',
    tomSecretsId('settingsIndex.integrationGitTitleMessage'),
    tomSecretsId('settingsIndex.integrationGitKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-aws',
    tomSecretsId('settingsIndex.integrationAwsTitleMessage'),
    tomSecretsId('settingsIndex.integrationAwsKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-aws-profiles',
    tomSecretsId('settingsIndex.integrationAwsProfilesTitleMessage'),
    tomSecretsId('settingsIndex.integrationAwsProfilesKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-aws-add',
    tomSecretsId('settingsIndex.integrationAwsAddTitleMessage'),
    tomSecretsId('settingsIndex.integrationAwsAddKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker',
    tomSecretsId('settingsIndex.integrationDockerTitleMessage'),
    tomSecretsId('settingsIndex.integrationDockerKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker-registries',
    tomSecretsId('settingsIndex.integrationDockerRegistriesTitleMessage'),
    tomSecretsId('settingsIndex.integrationDockerRegistriesKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker-add',
    tomSecretsId('settingsIndex.integrationDockerAddTitleMessage'),
    tomSecretsId('settingsIndex.integrationDockerAddKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-docker-every',
    tomSecretsId('settingsIndex.integrationDockerEveryTitleMessage'),
    tomSecretsId('settingsIndex.integrationDockerEveryKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'integration-office',
    tomSecretsId('settingsIndex.integrationOfficeTitleMessage'),
    tomSecretsId('settingsIndex.integrationOfficeKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'browser-development-extension',
    tomSecretsId('settingsIndex.browserDevelopmentExtensionTitleMessage'),
    tomSecretsId('settingsIndex.browserDevelopmentExtensionKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'browsers',
    tomSecretsId('settingsIndex.browsersTitleMessage'),
    tomSecretsId('settingsIndex.browsersKeywordsMessage'),
    _integrations,
  ),
  TomSecretsSettingRef(
    'autofill-provider',
    tomSecretsId('settingsIndex.autofillProviderTitleMessage'),
    tomSecretsId('settingsIndex.autofillProviderKeywordsMessage'),
    _autofill,
  ),
  TomSecretsSettingRef(
    'autofill-enabled',
    tomSecretsId('settingsIndex.autofillEnabledTitleMessage'),
    tomSecretsId('settingsIndex.autofillEnabledKeywordsMessage'),
    _autofill,
  ),
  TomSecretsSettingRef(
    'autofill-quicktype',
    tomSecretsId('settingsIndex.autofillQuicktypeTitleMessage'),
    tomSecretsId('settingsIndex.autofillQuicktypeKeywordsMessage'),
    _autofill,
  ),
  TomSecretsSettingRef(
    'autofill-passkey-rule',
    tomSecretsId('settingsIndex.autofillPasskeyRuleTitleMessage'),
    tomSecretsId('settingsIndex.autofillPasskeyRuleKeywordsMessage'),
    _autofill,
  ),
  TomSecretsSettingRef(
    'windows-passkeys',
    tomSecretsId('settingsIndex.windowsPasskeysTitleMessage'),
    tomSecretsId('settingsIndex.windowsPasskeysKeywordsMessage'),
    _windowsPasskeys,
  ),
  TomSecretsSettingRef(
    'shared-config',
    tomSecretsId('settingsIndex.sharedConfigTitleMessage'),
    tomSecretsId('settingsIndex.sharedConfigKeywordsMessage'),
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
/// The shown name of the section element [id] (its `title`).
String _sectionTitle(TomTexts texts, String id) {
  final path = '$id.title';
  return texts.text(path);
}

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
        tomSecretsText(tomSecretsRef(ref.title), t),
        ref.section,
        sectionTitle: _sectionTitle(t, sectionTitleId(ref.section)),
        keywords: [
          for (final word in tomSecretsText(
            tomSecretsRef(ref.keywords),
            t,
          ).split(','))
            if (word.trim().isNotEmpty) word.trim(),
        ],
      ),
  ];
}
