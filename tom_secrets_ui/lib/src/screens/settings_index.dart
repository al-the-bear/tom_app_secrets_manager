// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The index of the desktop Settings screen (tsm_ux5): every setting with
/// its title, its section and the words it is found by. A setting widget
/// without an entry fails the index test; an entry's id is the
/// `TomSecretsSetting` id around the widget.
library;

import '../state/settings_search.dart';

/// The sections of the desktop Settings screen, as the index names them.
abstract final class TomSecretsSettingsSections {
  /// This machine's service.
  static const machine = 'This machine';

  /// The quick unlock.
  static const unlock = 'Unlock';

  /// This machine's app.
  static const app = 'This app';

  /// Auto-type and the hotkeys.
  static const autoType = 'Auto-type and quick access';

  /// ssh, git, AWS, Docker, the browsers.
  static const integrations = 'Integrations';

  /// The macOS AutoFill provider.
  static const autofill = 'Password AutoFill';

  /// The Windows passkey plugin.
  static const windowsPasskeys = 'Windows passkeys';

  /// The shared configuration.
  static const shared = 'Shared by every device';
}

const _m = TomSecretsSettingsSections.machine;
const _u = TomSecretsSettingsSections.unlock;
const _a = TomSecretsSettingsSections.app;
const _t = TomSecretsSettingsSections.autoType;
const _i = TomSecretsSettingsSections.integrations;
const _f = TomSecretsSettingsSections.autofill;
const _w = TomSecretsSettingsSections.windowsPasskeys;
const _s = TomSecretsSettingsSections.shared;

/// The entry of "Unlock": the PIN (shared with the phone).
const tomSecretsUnlockPinSetting = TomSecretsSettingEntry(
  'unlock-pin',
  'PIN for the quick unlock',
  _u,
  ['pin', 'quick unlock', 'lock', 'set', 'change', 'remove', 'rearm'],
);

/// The entry of "While this app is open, check for changes every" (shared
/// with the phone).
const tomSecretsRefreshOpenSetting = TomSecretsSettingEntry(
  'refresh-open',
  'While this app is open, check for changes every',
  _m,
  ['refresh', 'sync', 'interval', 'seconds', 'minutes', 'fetch', 'poll'],
);

/// Every setting of the desktop Settings screen, in the screen's order.
const List<TomSecretsSettingEntry> tomSecretsDesktopSettingsIndex = [
  TomSecretsSettingEntry('demo-leave', 'Leave the demo vault', _m, [
    'demo',
    'first run',
    'own vault',
  ]),
  TomSecretsSettingEntry(
    'serve-all',
    'Serve every file the primary vault names',
    _m,
    ['files', 'served', 'stores', 'vaults', 'server'],
  ),
  TomSecretsSettingEntry(
    'serve-primary',
    'Serve the primary vault\'s own entries',
    _m,
    ['server', 'primary', 'served'],
  ),
  TomSecretsSettingEntry('serve-files', 'The files served', _m, [
    'files',
    'served',
    'stores',
    'vaults',
    'server',
  ]),
  TomSecretsSettingEntry('env', 'Default environment', _m, [
    'environment',
    'env',
    'dev',
    'prod',
    'staging',
  ]),
  TomSecretsSettingEntry('lock', 'The service locks', _m, [
    'lock',
    'lock mode',
    'idle',
    'never',
    'screen lock',
    'timeout',
    'auto-lock',
  ]),
  TomSecretsSettingEntry(
    'os-unlock-saved',
    'Remember the master password with Touch ID or Windows Hello',
    _m,
    ['remember', 'master password', 'biometric', 'touch id', 'hello', 'os'],
  ),
  TomSecretsSettingEntry('idle', 'Idle minutes before it locks', _m, [
    'lock',
    'idle',
    'timeout',
    'minutes',
    'auto-lock',
  ]),
  TomSecretsSettingEntry('lock-sleep', 'Lock when the system sleeps', _m, [
    'lock',
    'sleep',
    'suspend',
  ]),
  TomSecretsSettingEntry('max', 'Longest unlocked time', _m, [
    'lock',
    'maximum',
    'hours',
    'limit',
    'timeout',
  ]),
  TomSecretsSettingEntry(
    'approval-timeout',
    'Seconds a request waits for an approval',
    _m,
    ['approval', 'prompt', 'timeout', 'wait', 'seconds'],
  ),
  TomSecretsSettingEntry(
    'code-timeout',
    'Minutes an approval code is valid',
    _m,
    ['approval code', 'code', 'valid', 'timeout', 'minutes'],
  ),
  TomSecretsSettingEntry(
    'refresh',
    'Minutes between pulls of the GitHub vaults',
    _m,
    ['refresh', 'sync', 'pull', 'github', 'interval', 'minutes'],
  ),
  tomSecretsRefreshOpenSetting,
  TomSecretsSettingEntry(
    'cache',
    'Keep the last fetched vault files on this disk as an offline cache',
    _m,
    ['offline', 'cache', 'disk', 'copy', 'memory'],
  ),
  TomSecretsSettingEntry(
    'reminders',
    'Days before a key expires that the reminders start',
    _m,
    ['key', 'expiry', 'expires', 'reminder', 'rotation', 'days'],
  ),
  TomSecretsSettingEntry('link', 'Approval link address', _m, [
    'approval link',
    'vpn',
    'lan',
    'address',
    'port',
  ]),
  TomSecretsSettingEntry(
    'injection',
    'Programs may be started with (injection variables)',
    _m,
    ['injection', 'LD_PRELOAD', 'PYTHONPATH', 'NODE_OPTIONS', 'DYLD'],
  ),
  TomSecretsSettingEntry(
    'alerts-firstUse',
    'Alert first uses of development secrets on development hosts too',
    _m,
    ['alerts', 'unusual', 'first use', 'development'],
  ),
  TomSecretsSettingEntry(
    'alerts-volumeLimit',
    'Distinct secrets a program may read in 10 minutes',
    _m,
    ['alerts', 'unusual', 'volume', 'limit'],
  ),
  TomSecretsSettingEntry(
    'alerts-volumeFactor',
    'Times its 7-day hourly median a program may read in an hour',
    _m,
    ['alerts', 'unusual', 'volume', 'median'],
  ),
  TomSecretsSettingEntry(
    'alerts-volumeFloor',
    'The hourly limit is at least',
    _m,
    ['alerts', 'unusual', 'volume', 'hourly'],
  ),
  TomSecretsSettingEntry(
    'alerts-developmentFactor',
    'How many times higher development secrets\' limits are',
    _m,
    ['alerts', 'unusual', 'development'],
  ),
  TomSecretsSettingEntry(
    'alerts-refusals',
    'Refusals of one program in 10 minutes that alert',
    _m,
    ['alerts', 'unusual', 'refusals', 'denied'],
  ),
  TomSecretsSettingEntry('cli', 'Command-line approvals', _m, [
    'tsm',
    'allow',
    'approve-code',
    'agents',
    'command line',
    'cli',
  ]),
  TomSecretsSettingEntry('service-choice', 'The service this app uses', _m, [
    'service',
    'change',
    'in-app',
    'own service',
    'remote',
    'remember',
  ]),
  TomSecretsSettingEntry('service-install', 'Run the service on its own', _m, [
    'service',
    'install',
    'uninstall',
    'login',
    'launchagent',
    'systemd',
    'standalone',
  ]),
  TomSecretsSettingEntry('set-up-again', 'Set this machine up again', _m, [
    'set up again',
    'reset',
    'first run',
    'pair',
    'emergency sheet',
    'lost keys',
    'keychain',
  ]),
  tomSecretsUnlockPinSetting,
  TomSecretsSettingEntry(
    'unlock-biometric',
    'Unlock with Touch ID or Windows Hello after a lock',
    _u,
    ['biometric', 'touch id', 'hello', 'fingerprint', 'quick unlock'],
  ),
  TomSecretsSettingEntry(
    'capture',
    'Keep the window out of screenshots and screen sharing',
    _a,
    ['capture', 'screenshot', 'screen sharing', 'privacy', 'recording'],
  ),
  TomSecretsSettingEntry(
    'breach-check',
    'Check passwords against known breaches',
    _a,
    ['breach', 'pwned', 'hibp', 'have i been pwned', 'health'],
  ),
  TomSecretsSettingEntry('login', 'Start the app at login, in the tray', _a, [
    'login',
    'startup',
    'autostart',
    'tray',
  ]),
  TomSecretsSettingEntry(
    'other-builds',
    'Look for other builds that start at login',
    _a,
    ['login items', 'other builds', 'startup'],
  ),
  TomSecretsSettingEntry('stop', 'Stop the service', _a, [
    'service',
    'stop',
    'quit',
    'shut down',
  ]),
  TomSecretsSettingEntry(
    'auto-type',
    'Auto-type on this machine (the Accessibility permission)',
    _t,
    ['auto-type', 'autotype', 'accessibility', 'permission', 'typing'],
  ),
  TomSecretsSettingEntry(
    'hotkey-quickAccess.hotkey',
    'Quick access hotkey (anywhere)',
    _t,
    ['hotkey', 'shortcut', 'quick access', 'keyboard'],
  ),
  TomSecretsSettingEntry(
    'hotkey-autoType.hotkey',
    'Type the login of the active window (hotkey)',
    _t,
    ['hotkey', 'shortcut', 'auto-type', 'keyboard'],
  ),
  TomSecretsSettingEntry('integration-ssh', 'ssh uses the ssh-agent', _i, [
    'ssh',
    'agent',
    'IdentityAgent',
    'ssh config',
  ]),
  TomSecretsSettingEntry(
    'integration-ssh-hosts',
    'For the hosts (ssh Host patterns)',
    _i,
    ['ssh', 'hosts', 'Host', 'patterns'],
  ),
  TomSecretsSettingEntry(
    'integration-git',
    'git asks Tom Secrets Manager for credentials',
    _i,
    ['git', 'credential helper', 'credentials', 'gitconfig'],
  ),
  TomSecretsSettingEntry(
    'integration-aws',
    'AWS profiles take their keys from Tom Secrets Manager',
    _i,
    ['aws', 'credential_process', 'profile', 'amazon'],
  ),
  TomSecretsSettingEntry('integration-aws-profiles', 'AWS profiles', _i, [
    'aws',
    'profile',
    'remove',
  ]),
  TomSecretsSettingEntry('integration-aws-add', 'Add an AWS profile', _i, [
    'aws',
    'profile',
    'reference',
    'add',
  ]),
  TomSecretsSettingEntry(
    'integration-docker',
    'Docker takes registry logins from Tom Secrets Manager',
    _i,
    ['docker', 'registry', 'credential helper', 'credHelpers'],
  ),
  TomSecretsSettingEntry(
    'integration-docker-registries',
    'Docker registries',
    _i,
    ['docker', 'registry', 'remove'],
  ),
  TomSecretsSettingEntry(
    'integration-docker-add',
    'Add a Docker registry',
    _i,
    ['docker', 'registry', 'add'],
  ),
  TomSecretsSettingEntry(
    'integration-docker-every',
    'Docker: every registry',
    _i,
    ['docker', 'credsStore', 'every registry'],
  ),
  TomSecretsSettingEntry(
    'browser-development-extension',
    'Trust the development extension',
    _i,
    ['browser', 'extension', 'development', 'chrome'],
  ),
  TomSecretsSettingEntry('browsers', 'Browsers', _i, [
    'browser',
    'extension',
    'chrome',
    'chromium',
    'edge',
    'brave',
    'firefox',
    'native messaging',
  ]),
  TomSecretsSettingEntry(
    'autofill-provider',
    'Tom Secrets Manager as an AutoFill provider in System Settings',
    _f,
    ['autofill', 'system settings', 'provider', 'passwords'],
  ),
  TomSecretsSettingEntry(
    'autofill-enabled',
    'Fill passwords with Tom Secrets Manager',
    _f,
    ['autofill', 'fill', 'passwords', 'safari'],
  ),
  TomSecretsSettingEntry('autofill-quicktype', 'QuickType suggestions', _f, [
    'quicktype',
    'keyboard',
    'suggestions',
    'autofill',
  ]),
  TomSecretsSettingEntry(
    'autofill-passkey-rule',
    'Which vault a new passkey goes into',
    _f,
    ['passkey', 'vault', 'new passkey', 'webauthn'],
  ),
  TomSecretsSettingEntry('windows-passkeys', 'Windows passkeys', _w, [
    'passkeys',
    'windows',
    'webauthn',
    'plugin',
    'add to windows',
  ]),
  TomSecretsSettingEntry(
    'shared-config',
    'The shared configuration (tsm.config)',
    _s,
    ['tsm.config', 'dimensions', 'environments', 'yaml', 'shared'],
  ),
];
