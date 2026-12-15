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
        tomSecretsResolveSettings;

import 'mobile_engine.dart' show TomSecretsMobileKeys;

/// The sections of the phone's Settings: the keys the index names them by
/// (never shown; the shown name is the section's element,
/// [tomSecretsMobileSettingsSectionTitleId]).
abstract final class TomSecretsMobileSettingsSections {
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
      TomSecretsMobileSettingsSections.unlock =>
        'settingsIndex.sections.unlockSection',
      TomSecretsMobileSettingsSections.refresh =>
        'settingsIndex.sections.refreshSection',
      TomSecretsMobileSettingsSections.passwords =>
        'settingsIndex.sections.passwordsSection',
      TomSecretsMobileSettingsSections.vaults =>
        'settingsIndex.sections.vaultsSection',
      TomSecretsMobileSettingsSections.device =>
        'settingsIndex.sections.deviceSection',
      _ => throw ArgumentError.value(section, 'section', 'no such section'),
    };

const _unlock = TomSecretsMobileSettingsSections.unlock;
const _refresh = TomSecretsMobileSettingsSections.refresh;
const _passwords = TomSecretsMobileSettingsSections.passwords;
const _vaults = TomSecretsMobileSettingsSections.vaults;
const _device = TomSecretsMobileSettingsSections.device;

/// Every setting of the phone's Settings, in the screen's order.
const List<TomSecretsSettingRef> tomSecretsMobileSettingsIndex = [
  TomSecretsSettingRef('biometric', 'settingsIndex.biometricSetting', _unlock),
  TomSecretsSettingRef(
    'refresh-open',
    'settingsIndex.refreshOpenSetting',
    _refresh,
  ),
  TomSecretsSettingRef(
    TomSecretsMobileKeys.refreshMinutes,
    'settingsIndex.mobileRefreshMinutesSetting',
    _refresh,
  ),
  TomSecretsSettingRef(
    TomSecretsMobileKeys.lockSeconds,
    'settingsIndex.mobileLockSecondsSetting',
    _refresh,
  ),
  TomSecretsSettingRef(
    TomSecretsMobileKeys.clipboardSeconds,
    'settingsIndex.mobileClipboardSecondsSetting',
    _refresh,
  ),
  TomSecretsSettingRef('health', 'settingsIndex.healthSetting', _passwords),
  TomSecretsSettingRef(
    'breach-check',
    'settingsIndex.breachCheckSetting',
    _passwords,
  ),
  TomSecretsSettingRef('shares', 'settingsIndex.sharesSetting', _passwords),
  TomSecretsSettingRef('autofill', 'settingsIndex.autofillSetting', _passwords),
  TomSecretsSettingRef(
    'passkey-rule',
    'settingsIndex.passkeyRuleSetting',
    _passwords,
  ),
  TomSecretsSettingRef('vaults', 'settingsIndex.vaultsSetting', _vaults),
  TomSecretsSettingRef(
    'add-file-vault',
    'settingsIndex.addFileVaultSetting',
    _vaults,
  ),
  TomSecretsSettingRef(
    'show-product',
    'settingsIndex.showProductSetting',
    _vaults,
  ),
  TomSecretsSettingRef('device', 'settingsIndex.deviceSetting', _device),
  TomSecretsSettingRef('device-key', 'settingsIndex.deviceKeySetting', _device),
  TomSecretsSettingRef('kept', 'settingsIndex.keptSetting', _device),
  TomSecretsSettingRef('forget', 'settingsIndex.forgetSetting', _device),
  TomSecretsSettingRef('unlock-pin', 'settingsIndex.unlockPinSetting', _unlock),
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
