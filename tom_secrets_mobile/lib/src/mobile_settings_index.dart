// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The index of the phone's Settings (tsm_ux5): every setting with its
/// section and the element of its texts (`settingsIndex.<name>Setting`: its
/// `title` and its `keywords`, the words it is found by, comma separated),
/// resolved under the phone's scope into the entries the search works on
/// ([tomSecretsMobileSettingsEntries]), so the search finds a setting in the
/// language shown. An entry's id is the `TomSecretsSetting` id around the
/// widget.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        TomSecretsSettingEntry,
        TomSecretsSettingRef,
        tomSecretsId,
        tomSecretsResolveSettings;

import 'mobile_engine.dart' show TomSecretsMobileKeys;

/// The sections of the phone's Settings: the keys the index names them by
/// (never shown; the shown name is the section's element,
/// [tomSecretsMobileSettingsSectionTitleId]).
abstract final class TomSecretsMobileSettingsSections {
  /// This app: its language.
  static const app = 'app';

  /// The biometric unlock and the PIN.
  static const unlock = 'unlock';

  /// The refresh intervals, the lock and the clipboard timeouts.
  static const refresh = 'refresh';

  /// Health, the breach check, the shares, Autofill and passkeys.
  static const passwords = 'passwords';

  /// The vaults and the file vaults.
  static const vaults = 'vaults';

  /// This device's setup.
  static const device = 'device';
}

/// The element of the phone's [section]'s shown name (its `title`).
String tomSecretsMobileSettingsSectionTitleId(String section) =>
    switch (section) {
      TomSecretsMobileSettingsSections.app => tomSecretsId(
        'settingsIndex.sections.appSection',
      ),
      TomSecretsMobileSettingsSections.unlock => tomSecretsId(
        'settingsIndex.sections.unlockSection',
      ),
      TomSecretsMobileSettingsSections.refresh => tomSecretsId(
        'settingsIndex.sections.refreshSection',
      ),
      TomSecretsMobileSettingsSections.passwords => tomSecretsId(
        'settingsIndex.sections.passwordsSection',
      ),
      TomSecretsMobileSettingsSections.vaults => tomSecretsId(
        'settingsIndex.sections.vaultsSection',
      ),
      TomSecretsMobileSettingsSections.device => tomSecretsId(
        'settingsIndex.sections.deviceSection',
      ),
      _ => throw ArgumentError.value(section, 'section', 'no such section'),
    };

const _app = TomSecretsMobileSettingsSections.app;
const _unlock = TomSecretsMobileSettingsSections.unlock;
const _refresh = TomSecretsMobileSettingsSections.refresh;
const _passwords = TomSecretsMobileSettingsSections.passwords;
const _vaults = TomSecretsMobileSettingsSections.vaults;
const _device = TomSecretsMobileSettingsSections.device;

/// Every setting of the phone's Settings, in the screen's order.
final List<TomSecretsSettingRef> tomSecretsMobileSettingsIndex = [
  TomSecretsSettingRef(
    'language',
    tomSecretsId('settingsIndex.languageTitleMessage'),
    tomSecretsId('settingsIndex.languageKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'setup-assistant',
    tomSecretsId('settingsIndex.setupAssistantTitleMessage'),
    tomSecretsId('settingsIndex.setupAssistantKeywordsMessage'),
    _app,
  ),
  TomSecretsSettingRef(
    'biometric',
    tomSecretsId('settingsIndex.biometricTitleMessage'),
    tomSecretsId('settingsIndex.biometricKeywordsMessage'),
    _unlock,
  ),
  TomSecretsSettingRef(
    'refresh-open',
    tomSecretsId('settingsIndex.refreshOpenTitleMessage'),
    tomSecretsId('settingsIndex.refreshOpenKeywordsMessage'),
    _refresh,
  ),
  TomSecretsSettingRef(
    TomSecretsMobileKeys.refreshMinutes,
    tomSecretsId('settingsIndex.mobileRefreshMinutesTitleMessage'),
    tomSecretsId('settingsIndex.mobileRefreshMinutesKeywordsMessage'),
    _refresh,
  ),
  TomSecretsSettingRef(
    TomSecretsMobileKeys.lockSeconds,
    tomSecretsId('settingsIndex.mobileLockSecondsTitleMessage'),
    tomSecretsId('settingsIndex.mobileLockSecondsKeywordsMessage'),
    _refresh,
  ),
  TomSecretsSettingRef(
    TomSecretsMobileKeys.clipboardSeconds,
    tomSecretsId('settingsIndex.mobileClipboardSecondsTitleMessage'),
    tomSecretsId('settingsIndex.mobileClipboardSecondsKeywordsMessage'),
    _refresh,
  ),
  TomSecretsSettingRef(
    'health',
    tomSecretsId('settingsIndex.healthTitleMessage'),
    tomSecretsId('settingsIndex.healthKeywordsMessage'),
    _passwords,
  ),
  TomSecretsSettingRef(
    'breach-check',
    tomSecretsId('settingsIndex.breachCheckTitleMessage'),
    tomSecretsId('settingsIndex.breachCheckKeywordsMessage'),
    _passwords,
  ),
  TomSecretsSettingRef(
    'shares',
    tomSecretsId('settingsIndex.sharesTitleMessage'),
    tomSecretsId('settingsIndex.sharesKeywordsMessage'),
    _passwords,
  ),
  TomSecretsSettingRef(
    'autofill',
    tomSecretsId('settingsIndex.autofillTitleMessage'),
    tomSecretsId('settingsIndex.autofillKeywordsMessage'),
    _passwords,
  ),
  TomSecretsSettingRef(
    'passkey-rule',
    tomSecretsId('settingsIndex.passkeyRuleTitleMessage'),
    tomSecretsId('settingsIndex.passkeyRuleKeywordsMessage'),
    _passwords,
  ),
  TomSecretsSettingRef(
    'vaults',
    tomSecretsId('settingsIndex.vaultsTitleMessage'),
    tomSecretsId('settingsIndex.vaultsKeywordsMessage'),
    _vaults,
  ),
  TomSecretsSettingRef(
    'add-file-vault',
    tomSecretsId('settingsIndex.addFileVaultTitleMessage'),
    tomSecretsId('settingsIndex.addFileVaultKeywordsMessage'),
    _vaults,
  ),
  TomSecretsSettingRef(
    'show-product',
    tomSecretsId('settingsIndex.showProductTitleMessage'),
    tomSecretsId('settingsIndex.showProductKeywordsMessage'),
    _vaults,
  ),
  TomSecretsSettingRef(
    'device',
    tomSecretsId('settingsIndex.deviceTitleMessage'),
    tomSecretsId('settingsIndex.deviceKeywordsMessage'),
    _device,
  ),
  TomSecretsSettingRef(
    'device-key',
    tomSecretsId('settingsIndex.deviceKeyTitleMessage'),
    tomSecretsId('settingsIndex.deviceKeyKeywordsMessage'),
    _device,
  ),
  TomSecretsSettingRef(
    'kept',
    tomSecretsId('settingsIndex.keptTitleMessage'),
    tomSecretsId('settingsIndex.keptKeywordsMessage'),
    _device,
  ),
  TomSecretsSettingRef(
    'forget',
    tomSecretsId('settingsIndex.forgetTitleMessage'),
    tomSecretsId('settingsIndex.forgetKeywordsMessage'),
    _device,
  ),
  TomSecretsSettingRef(
    'unlock-pin',
    tomSecretsId('settingsIndex.unlockPinTitleMessage'),
    tomSecretsId('settingsIndex.unlockPinKeywordsMessage'),
    _unlock,
  ),
];

/// The settings of [tomSecretsMobileSettingsIndex] as the search works on
/// them: titles, section names and keywords read under [texts]' scope (by
/// default the scope current now, the phone's in its Settings), the
/// keywords split at the commas.
List<TomSecretsSettingEntry> tomSecretsMobileSettingsEntries([
  TomTexts? texts,
]) => tomSecretsResolveSettings(
  tomSecretsMobileSettingsIndex,
  tomSecretsMobileSettingsSectionTitleId,
  texts,
);
