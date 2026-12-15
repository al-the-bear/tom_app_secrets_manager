// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The index of the phone's Settings (tsm_ux5): every setting with its
/// title, its section and the words it is found by; an entry's id is the
/// `TomSecretsSetting` id around the widget.
library;

import 'package:tom_secrets_ui/tom_secrets_ui.dart' show TomSecretsSettingEntry;

import 'mobile_engine.dart' show TomSecretsMobileKeys;

const _unlock = 'Unlock';
const _refresh = 'Refresh and lock';
const _passwords = 'Passwords';
const _vaults = 'Vaults';
const _device = 'This device';

/// Every setting of the phone's Settings, in the screen's order.
const List<TomSecretsSettingEntry> tomSecretsMobileSettingsIndex = [
  TomSecretsSettingEntry(
    'biometric',
    'Unlock with Face ID, Touch ID or the fingerprint',
    _unlock,
    ['biometric', 'face id', 'touch id', 'fingerprint', 'master password'],
  ),
  TomSecretsSettingEntry(
    'refresh-open',
    'While this app is open, check for changes every',
    _refresh,
    ['refresh', 'sync', 'interval', 'seconds', 'fetch'],
  ),
  TomSecretsSettingEntry(
    TomSecretsMobileKeys.refreshMinutes,
    'In the background, look for changes every',
    _refresh,
    ['refresh', 'sync', 'background', 'minutes'],
  ),
  TomSecretsSettingEntry(
    TomSecretsMobileKeys.lockSeconds,
    'Lock in the background after',
    _refresh,
    ['lock', 'background', 'timeout', 'auto-lock'],
  ),
  TomSecretsSettingEntry(
    TomSecretsMobileKeys.clipboardSeconds,
    'Clear the clipboard after',
    _refresh,
    ['clipboard', 'copy', 'clear', 'timeout'],
  ),
  TomSecretsSettingEntry('health', 'Health', _passwords, [
    'weak',
    'reused',
    'old',
    'expiring',
    'breached',
    'report',
  ]),
  TomSecretsSettingEntry(
    'breach-check',
    'Check passwords against known breaches',
    _passwords,
    ['breach', 'pwned', 'hibp', 'have i been pwned'],
  ),
  TomSecretsSettingEntry('shares', 'Shares', _passwords, [
    'share',
    'import',
    'inbox',
    'received',
  ]),
  TomSecretsSettingEntry('autofill', 'Autofill service', _passwords, [
    'autofill',
    'fill',
    'android',
    'logins',
  ]),
  TomSecretsSettingEntry(
    'passkey-rule',
    'New passkeys (Android 14 and later)',
    _passwords,
    ['passkey', 'vault', 'credential manager', 'webauthn'],
  ),
  TomSecretsSettingEntry('vaults', 'Vaults', _vaults, [
    'vault',
    'github',
    'location',
    'not reachable',
  ]),
  TomSecretsSettingEntry('add-file-vault', 'Add a vault from a file', _vaults, [
    'file',
    'kdbx',
    'files',
    'icloud',
    'storage',
  ]),
  TomSecretsSettingEntry(
    'show-product',
    'Show the app\'s own groups',
    _vaults,
    ['groups', '.tom-secrets', 'tsm.grants', 'tsm.sharing', 'hidden'],
  ),
  TomSecretsSettingEntry('device', 'This device', _device, [
    'device',
    'name',
    'primary',
  ]),
  TomSecretsSettingEntry('device-key', 'Device key', _device, [
    'device key',
    'slot',
    'copy',
    'key id',
  ]),
  TomSecretsSettingEntry('kept', 'Kept on this device', _device, [
    'memory',
    'keychain',
    'privacy',
    'storage',
  ]),
  TomSecretsSettingEntry('forget', 'Set this device up again', _device, [
    'pair',
    'pairing',
    'reset',
    'setup',
    'forget',
  ]),
  // The PIN (the desktop's index reads its texts from resources;
  // tsm_i18n10 moves this index there too).
  TomSecretsSettingEntry('unlock-pin', 'PIN for the quick unlock', _unlock, [
    'pin',
    'quick unlock',
    'lock',
    'set',
    'change',
    'remove',
    'rearm',
  ]),
];
