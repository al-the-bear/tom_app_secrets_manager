// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop app's screenshots for its user guide
/// (`tom_secrets_app/doc/images/`): each screen and its important states
/// pumped over the fake service and demo vaults, at 1440×900, with the real
/// fonts — the vault browser in the light and the dark theme, every other
/// shot in the light theme. Each shot drives the app the way the app tests
/// do (the same keys, fake service calls and events). Runs only with
/// `flutter test --tags screenshots --update-goldens`, which writes the
/// files; a normal run skips it. Demo data only.
@Tags(['screenshots'])
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_storage/settings.dart'
    show TomInMemoryGatedSecretStore, TomInMemorySecretStore;
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsBrowser, TomSecretsBrowserHosts;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:tom_secrets_ui/screenshots.dart';
import 'package:tom_secrets_ui/src/screens/remove_vault_dialog.dart'
    show tomSecretsRemoveVaultDialog;
import 'package:tom_flutter_ui/tom_flutter_ui.dart' show TomDialogs;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import '../support/fake_service.dart';
import '../support/scope.dart';

/// Where the desktop app's guide keeps its images, from this file.
const _images = '../../../tom_secrets_app/doc/images';

/// Whether this run leaves the screenshots out.
final bool _skip = tomSecretsScreenshotsSkip(autoUpdateGoldenFiles) != null;

/// The path the light screenshot of [screen] in [state] is written to.
String _light(String screen, String state) =>
    '$_images/${tomSecretsScreenshotName(screen, state, Brightness.light)}';

/// A screenshot test: skipped unless the run writes the goldens.
void _shot(String description, WidgetTesterCallback body) =>
    testWidgets(description, body, skip: _skip);

/// The demo user's home, as the screenshots show it.
const _demoHome = '/Users/demo';

/// The demo user's data directory, as the first-run shots show it.
const _demoData = '$_demoHome/Library/Application Support/Tom Secrets';

/// The scratch folders of a shot, under `.dart_tool/`.
Directory _scratch(String name) {
  final root = Directory('.dart_tool/screenshots_$name')
    ..createSync(recursive: true);
  final dir = Directory(root.createTempSync('run').absolute.path);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// Maps [_demoHome] onto a scratch folder: the integrations write their
/// files into a demo home whose paths the screen shows as a demo user's.
final class _DemoHome extends IOOverrides {
  _DemoHome(this.scratch);

  final String scratch;

  String _map(String path) =>
      path == _demoHome || path.startsWith('$_demoHome/')
      ? '$scratch${path.substring(_demoHome.length)}'
      : path;

  @override
  File createFile(String path) => super.createFile(_map(path));

  @override
  Directory createDirectory(String path) => super.createDirectory(_map(path));

  @override
  Link createLink(String path) => super.createLink(_map(path));

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) =>
      super.fseGetType(_map(path), followLinks);

  @override
  FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      super.fseGetTypeSync(_map(path), followLinks);
}

/// A service's identity words, as the demo shows them.
const _demoWords = 'harbor-violet-cedar-lantern-maple-orbit-pebble-quill';

/// Another service's identity words.
const _otherWords = 'walrus-dahlia-cherry-bronze-ladder-canyon-fountain-mint';

/// The demo PIN.
const _demoPin = 'tiger7';

/// The services on other machines this app paired with (demo addresses).
final class _Remotes implements TomSecretsRemoteServices {
  _Remotes(this.hostOf);

  final FakeHost Function() hostOf;
  final Map<String, FakeHost> hosts = {};
  final List<TomSecretsRemoteService> paired = [];

  @override
  List<TomSecretsRemoteService> get services => List.of(paired);

  TomSecretsRemoteService add(
    String service, {
    required String address,
    required DateTime at,
  }) {
    final r = TomSecretsRemoteService(
      id: 'r${paired.length + 1}',
      service: service,
      address: address,
      words: _otherWords,
      pairedAt: at,
    );
    paired.add(r);
    hosts[r.id] = hostOf();
    return r;
  }

  @override
  Future<TomSecretsRemoteService> pair(String address, String code) async =>
      add('server1', address: address, at: DateTime.utc(2026, 12, 2));

  @override
  Future<void> forget(String id) async => paired.removeWhere((r) => r.id == id);
}

/// The services the app may use: its own, this machine's running one and
/// the paired ones.
final class _Hosts implements TomSecretsServiceHosts {
  _Hosts(this.inApp, this.local) : remotes = _Remotes(() => local);

  final FakeHost inApp;
  final FakeHost local;

  @override
  final _Remotes remotes;

  @override
  TomSecretsServiceHost hostFor(TomSecretsServiceKind kind) =>
      kind == TomSecretsServiceKind.inApp
      ? inApp
      : kind == TomSecretsServiceKind.local
      ? local
      : remotes.hosts[kind.remoteId]!;

  @override
  List<TomSecretsServiceKind> get kinds => [
    TomSecretsServiceKind.inApp,
    TomSecretsServiceKind.local,
    for (final r in remotes.services) r.kind,
  ];

  @override
  Future<bool> isSetUp() async => true;
}

/// The service installed on its own for the demo user.
final class _Installer implements TomSecretsServiceInstaller {
  const _Installer();

  static const _state = TomSecretsServiceInstallState(
    installed: true,
    directory:
        '$_demoHome/Library/Application Support/TomSecretsManagerService',
    version: '0.1.15',
  );

  @override
  Future<TomSecretsServiceInstallState> state() async => _state;

  @override
  Future<TomSecretsServiceInstallState> install() async => _state;

  @override
  Future<TomSecretsServiceInstallState> uninstall() async =>
      const TomSecretsServiceInstallState(installed: false);
}

/// A light Argon2id for the first runs.
const _argon2 = KdbxArgon2(
  type: KdbxArgon2Type.argon2id,
  memory: 19 << 20,
  iterations: 2,
);

/// A breach check that finds nothing (no request leaves the test).
TomSecretsBreachCheck _quietBreachCheck() => TomSecretsBreachCheck(
  client: MockClient(
    (_) async => http.Response('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA:0', 200),
  ),
);

/// Files picked from and saved to a demo disk.
final class _Files implements TomSecretsFiles {
  final Map<String, Uint8List> disk = {};
  String? next;

  @override
  Future<({String name, Uint8List bytes})?> pick() async => null;

  @override
  Future<bool> save(String name, Uint8List bytes) async => true;

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async => next;

  @override
  Future<Uint8List> read(String path) async => Uint8List.fromList(disk[path]!);

  @override
  Future<bool> delete(String path) async => disk.remove(path) != null;
}

/// The window, always shown.
final class _Window implements TomSecretsWindowHost {
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> quit() async {}
}

/// A keyboard that types nowhere.
final class _Keyboard implements TomSecretsKeyboard {
  @override
  TomSecretsAutoTypeSupport support() => TomSecretsAutoTypeSupport.ok;
  @override
  Future<bool> requestPermission() async => true;
  @override
  TomSecretsWindow? activeWindow() =>
      const TomSecretsWindow(title: 'Demo Terminal', id: '7', pid: 4242);
  @override
  bool secureInputActive() => false;
  @override
  TomSecretsTextRef? takeRefusal() => null;
  @override
  void typeCharacter(String character) {}
  @override
  void press(TomSecretsAutoTypeKeyPress press) {}
}

/// Global hotkeys pressed by the test.
final class _Hotkeys implements TomSecretsHotkeys {
  final Map<String, void Function()> registered = {};

  @override
  Future<void> register(
    String id,
    TomSecretsHotkey hotkey,
    void Function() onPressed,
  ) async => registered[id] = onPressed;

  @override
  Future<void> unregister(String id) async => registered.remove(id);
}

/// macOS's AutoFill, turned on in System Settings.
final class _Autofill implements TomSecretsAutofillPort {
  @override
  Future<TomSecretsAutofillState> state() async =>
      const TomSecretsAutofillState(available: true, providerEnabled: true);
  @override
  Future<void> storeKey(Uint8List key, String keyId) async {}
  @override
  Future<void> writeSnapshot(Uint8List sealed) async {}
  @override
  Future<void> remove() async {}
  @override
  Future<void> setIdentities(List<TomSecretsAutofillIdentity> list) async {}
  @override
  Future<void> openSettings() async {}
  @override
  Future<List<({String id, TomSecretsPasskey passkey})>>
  pendingPasskeys() async => const [];
  @override
  Future<void> clearPendingPasskeys(List<String> ids) async {}
}

/// The session events of the desktop (screen lock, sleep), never sent.
final class _SessionEvents implements TomSecretsSessionEvents {
  final StreamController<TomSecretsSessionEvent> _controller =
      StreamController.broadcast();

  @override
  Stream<TomSecretsSessionEvent> get events => _controller.stream;
}

/// A capture guard that can keep the window out of screenshots, as macOS
/// and Windows can.
final class _CaptureGuard implements TomSecretsCaptureGuard {
  @override
  bool get supported => true;

  @override
  Future<bool> setExcluded(bool excluded) async => true;
}

/// The Windows passkey plugin, not added to Windows yet.
final class _WindowsPasskeys implements TomSecretsWindowsPasskeysPort {
  @override
  Future<TomSecretsWindowsPasskeysStatus> status() async =>
      TomSecretsWindowsPasskeysStatus.notRegistered;
  @override
  Future<void> register() async {}
  @override
  Future<void> unregister() async {}
  @override
  Future<void> syncCredentials(
    List<TomSecretsWindowsPasskeyName> names,
  ) async {}
}

/// The Windows passkey plugin standing at [current] in Windows.
final class _WindowsPasskeysAt implements TomSecretsWindowsPasskeysPort {
  _WindowsPasskeysAt(this.current);

  final TomSecretsWindowsPasskeysStatus current;

  @override
  Future<TomSecretsWindowsPasskeysStatus> status() async => current;
  @override
  Future<void> register() async {}
  @override
  Future<void> unregister() async {}
  @override
  Future<void> syncCredentials(
    List<TomSecretsWindowsPasskeyName> names,
  ) async {}
}

/// The demo stores with two passkeys in `primary` (demo keys only).
Future<List<FakeStore>> _passkeyStores() async {
  final mail = await tomSecretsCreatePasskey(
    rpId: 'mail.example.com',
    userHandle: Uint8List.fromList([1, 2, 3, 4]),
    userName: 'demo-user@example.com',
  );
  final shop = await tomSecretsCreatePasskey(
    rpId: 'shop.example.com',
    userHandle: Uint8List.fromList([5, 6, 7, 8]),
    userName: 'demo-user',
  );
  final primary = await demoVault('primary', demoPassword, (f) {
    addEntry(
      f,
      'Db/Main',
      password: 'demo-db-pw',
      fields: {'UserName': 'demo-user', 'URL': 'https://db.example'},
    );
    tomSecretsKeepPasskey(f, mail.passkey);
    tomSecretsKeepPasskey(f, shop.passkey);
  });
  final team = await demoVault('team', 'team-demo-pw', (f) {
    addEntry(f, 'Api/Token', password: 'demo-api-token').tags.set('prod;api');
  });
  return [
    FakeStore('primary', demoPassword, primary),
    FakeStore('team', 'team-demo-pw', team),
  ];
}

/// A demo OpenVPN profile (no real host, no key).
const _demoOvpn =
    'client\n'
    'dev tun\n'
    'proto udp\n'
    'remote vpn.example.com 1194\n'
    'resolv-retry infinite\n'
    'nobind\n'
    'persist-key\n'
    'persist-tun\n'
    'remote-cert-tls server\n'
    'cipher AES-256-GCM\n'
    'auth-user-pass\n'
    'verb 3\n';

/// The vault browser's demo: `primary` with logins (one with a one-time
/// code), an SSH key, a certificate, a PGP key, a note, an API token and an
/// overlay; `team` with a tagged login. With [attachment], a note with a
/// demo VPN profile attached. With [fixedKeys] (the golden baseline, which
/// must render the same in every run) the SSH, certificate and PGP keys
/// are the demo keys of `baseline_keys.json`, and the primary holds the
/// demo member key [_baselineMemberKey] made on 2026-12-01 (else the
/// Sharing screen makes a new one); otherwise the keys are generated. Demo
/// keys only.
Future<List<FakeStore>> _browserStores({
  bool attachment = false,
  bool fixedKeys = false,
}) async {
  final fixed = fixedKeys
      ? (jsonDecode(
          File('test/screenshots/baseline_keys.json').readAsStringSync(),
        ) as Map<String, Object?>)
      : null;
  final member = fixedKeys
      ? await TomSecretsMemberKey.parse(_baselineMemberKey)
      : null;
  final sshKey = fixed == null
      ? (await tomSecretsGenerateSshKey(comment: 'deploy@demo')).privateKey
      : Uint8List.fromList(utf8.encode(fixed['sshPrivateKey']! as String));
  final certificate = fixed == null
      ? tomSecretsGenerateCertificate(commonName: 'web.example.com')
      : null;
  final certificatePem =
      certificate?.certificatePem ?? fixed!['certificatePem']! as String;
  final certificateKeyPem =
      certificate?.privateKeyPem ?? fixed!['certificateKeyPem']! as String;
  final pgp = fixed == null
      ? tomSecretsGeneratePgpKey(
          userId: 'Release signing <release@example.com>',
          expiresAfter: const Duration(days: 730),
        )
      : null;
  final pgpArmored =
      pgp?.privateArmored ?? fixed!['pgpPrivateArmored']! as String;
  final pgpPassphrase = pgp?.passphrase ?? fixed!['pgpPassphrase']! as String;
  final primary = await demoVault('primary', demoPassword, (f) {
    addEntry(
      f,
      'Web/Mail',
      password: 'demo-mail-pw-7Qx!',
      fields: {
        'UserName': 'demo-user@example.com',
        'URL': 'https://mail.example.com',
        'otp':
            'otpauth://totp/Mail:demo-user@example.com'
            '?secret=JBSWY3DPEHPK3PXP&issuer=Mail',
      },
    ).tags.set('personal');
    addEntry(
      f,
      'Web/Shop',
      password: 'demo-shop-pw-3k9#',
      fields: {
        'UserName': 'demo-user@example.com',
        'URL': 'https://shop.example.com',
      },
    );
    addEntry(
      f,
      'Db/Main',
      password: 'demo-db-pw',
      fields: {'UserName': 'demo-user', 'URL': 'https://db.example.com'},
    );
    addEntry(f, '@host:bomber/Db/Main', password: 'demo-bomber-pw');
    addEntry(
      f,
      'Bot',
      password: 'demo-bot-token',
      fields: {'tsm.key': 'telegram.bot_token', 'tsm.type': 'api-token'},
    );
    tomSecretsWriteSshKey(
      addEntry(f, 'Servers/Deploy key'),
      attachmentName: 'id_ed25519',
      privateKey: sshKey,
    );
    tomSecretsWriteCertificate(
      addEntry(f, 'Servers/Web certificate'),
      certificatePem: certificatePem,
      privateKeyPem: certificateKeyPem,
    );
    tomSecretsWritePgpKey(
      addEntry(
        f,
        'Mail/Release signing',
        fields: {'UserName': 'release@example.com'},
      ),
      privateArmored: pgpArmored,
      passphrase: pgpPassphrase,
    );
    addEntry(f, 'Recovery codes', fields: {'tsm.type': 'note'});
    if (attachment) {
      addEntry(f, 'Office VPN', fields: {'tsm.type': 'note'}).createBinary(
        isProtected: false,
        name: 'demo.ovpn',
        bytes: Uint8List.fromList(utf8.encode(_demoOvpn)),
      );
    }
    // What the product keeps for itself (hidden unless asked for).
    TomSecretsMetadata(
      store: 'primary',
      kind: TomSecretsVaultKind.personal,
    ).writeTo(f);
    addEntry(
      f,
      '$tomSecretsProductGroup/vaults/team',
      password: 'team-demo-pw',
      fields: {'URL': 'github:demo-owner/demo-vaults/team.kdbx'},
    );
    addEntry(f, '$tomSecretsProductGroup/devices/mbp');
    addEntry(f, '$tomSecretsGrantsGroup/mbp/demo-grant');
    addEntry(f, '$tomSecretsSharingGroup/Demo member');
    if (member != null) {
      tomSecretsAddMemberKey(
        f,
        member,
      ).times.creationTime.set(DateTime.utc(2026, 12, 1, 9));
    }
  });
  member?.dispose();
  final team = await demoVault('team', 'team-demo-pw', (f) {
    addEntry(f, 'Api/Token', password: 'demo-api-token').tags.set('prod;api');
  });
  return [
    FakeStore('primary', demoPassword, primary),
    FakeStore('team', 'team-demo-pw', team),
  ];
}

/// A demo member key for the golden baseline (tsm_i18n1): fixed, so the
/// Sharing screen's QR code and fingerprint are the same in every run.
/// Made for these tests only; it encrypts nothing anywhere.
const _baselineMemberKey =
    'AGE-SECRET-KEY-PQ-1LNUVRR4DULY96DREZUPXQ4AE6JZSAJ30WX5QG6D4UH7TZP4E2GJSNVLJMJ';

/// The demo stores with `team` in a GitHub repository, listed with its
/// keys in the primary (the Keys screen rotates it).
Future<List<FakeStore>> _listedStores() async {
  const team = 'github:al-the-bear/demo-vaults/team.kdbx';
  final primary = await demoVault('primary', demoPassword, (f) {
    addEntry(f, 'Db/Main', password: 'demo-db-pw');
    TomSecretsPrimaryVaults(f).put(
      TomSecretsVaultKeys(
        name: 'team',
        locator: team,
        password: 'team-demo-pw',
      ),
    );
  });
  final stored = await demoVault('team', 'team-demo-pw', (f) {
    addEntry(f, 'Api/Token', password: 'demo-api-token');
  });
  return [
    FakeStore('primary', demoPassword, primary),
    FakeStore('team', 'team-demo-pw', stored, location: team),
  ];
}

/// A key with a date as the service reports it (`keys`).
Map<String, Object?> _key(String kind, String key, int days, {String? vault}) {
  final at = DateTime.now().toUtc().add(Duration(days: days, hours: 2));
  return {
    'kind': kind,
    'key': key,
    'vault': ?vault,
    'expiresAt': at.toIso8601String(),
    'daysLeft': days,
    'reminding': days <= 30,
  };
}

/// A request waiting for an approval (`approval_needed`).
Map<String, Object?> _prompt(String id) => {
  'approvalId': id,
  'host': 'demo-host',
  'identity': {
    'kind': 'exe',
    'exe': '/usr/local/bin/demo-tool',
    'args': ['--sync'],
    'cwd': '/home/demo/work',
    'parent': {'exe': '/bin/zsh'},
  },
  'refs': ['telegram.bot_token'],
  'resolved': [
    {'store': 'primary', 'path': 'Bot', 'kind': 'api-token'},
  ],
};

/// A 1Password CSV export with demo data: two logins and an archived one.
const _onePasswordCsv =
    '"Title","Url","Username","Password","OTPAuth","Favorite","Archived","Tags","Notes"\n'
    '"Demo Mail","https://mail.example.com","demo.user@example.com","demo-pw-1","","true","false","mail","Demo note"\n'
    '"Demo Shop","https://shop.example.com","shopper","demo-pw-2","","false","false","","" \n'
    '"Demo Old","https://old.example.com","old","demo-old-pw","","false","true","",""\n';

void main() {
  setUpAll(tomSecretsLoadScreenshotFonts);

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  /// The window at the desktop size in [theme].
  void desktop(WidgetTester tester, [Brightness theme = Brightness.light]) {
    tester.view.physicalSize = TomSecretsScreenshotSizes.desktop;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = theme;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  }

  /// The app over [host], at the desktop size in [theme].
  Future<void> pumpApp(
    WidgetTester tester,
    TomSecretsHost host, [
    Brightness theme = Brightness.light,
  ]) async {
    desktop(tester, theme);
    await tester.pumpWidget(
      inPackage(
        () => RepaintBoundary(
          key: const Key('tsm-screenshot'),
          child: TomSecretsApp(host: host),
        ),
      ),
    );
    await wait(tester, 1);
  }

  /// Types the master password and unlocks.
  Future<void> unlock(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.pumpAndSettle();
  }

  /// A host over [service] with a breach check that finds nothing.
  TomSecretsHost hostOf(
    FakeService service, {
    TomSecretsFiles? files,
    Future<bool> Function(Uri url)? openUrl,
    TomSecretsBreachCheck? breachCheck,
  }) => TomSecretsHost(
    service: FakeHost(service),
    preferences: TomSecretsMemoryPreferences(),
    files: files,
    openUrl: openUrl,
    breachCheck: breachCheck ?? _quietBreachCheck(),
    qrSources: const _QrSources(),
  );

  /// The app over [service] (default: the demo vaults) and [host],
  /// unlocked.
  Future<FakeService> unlocked(
    WidgetTester tester, {
    FakeService? service,
    TomSecretsHost Function(FakeService service)? host,
    Brightness theme = Brightness.light,
  }) async {
    final s = service ?? FakeService(await tester.runAsync(demoStores) ?? []);
    await pumpApp(tester, (host ?? hostOf)(s), theme);
    await unlock(tester);
    return s;
  }

  /// A Mac-like host over [service]: Touch ID as the OS unlock (a gated
  /// store in memory), the screen lock's session events and a capture
  /// guard that can keep the window out of screenshots.
  TomSecretsHost macHost(
    FakeService service, {
    TomSecretsAutofillPort? autofill,
  }) => TomSecretsHost(
    service: FakeHost(service),
    preferences: TomSecretsMemoryPreferences(),
    breachCheck: _quietBreachCheck(),
    osUnlock: TomSecretsOsUnlockHost(
      store: TomInMemoryGatedSecretStore(),
      label: 'Touch ID',
    ),
    sessionEvents: _SessionEvents(),
    captureGuard: _CaptureGuard(),
    macOS: true,
    autofill: autofill,
  );

  /// A Windows-like host over [service]: Windows Hello as the OS unlock
  /// (a gated store in memory), the screen lock's session events, a capture
  /// guard and the Windows passkey plugin over [passkeys].
  TomSecretsHost windowsHost(
    FakeService service,
    TomSecretsWindowsPasskeysPort passkeys,
  ) => TomSecretsHost(
    service: FakeHost(service),
    preferences: TomSecretsMemoryPreferences(),
    breachCheck: _quietBreachCheck(),
    osUnlock: TomSecretsOsUnlockHost(
      store: TomInMemoryGatedSecretStore(),
      label: 'Windows Hello',
    ),
    sessionEvents: _SessionEvents(),
    captureGuard: _CaptureGuard(),
    windowsPasskeys: passkeys,
  );

  /// The session of the shell.
  TomSecretsSession session(WidgetTester tester) => tester
      .element(find.byKey(const Key('tsm-rail')))
      .read<TomSecretsSession>();

  /// The rail's destination [label].
  Future<void> go(WidgetTester tester, String label, [int rounds = 3]) async {
    final destination = find.descendant(
      of: find.byKey(const Key('tsm-rail')),
      matching: find.text(label),
    );
    // The rail scrolls on a short window.
    await tester.ensureVisible(destination);
    await tester.pumpAndSettle();
    await tester.tap(destination);
    await tester.pumpAndSettle();
    await wait(tester, rounds);
  }

  /// Taps [finder] after scrolling it into view.
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  /// Scrolls [finder] to the top of its scroll view.
  Future<void> scrollToTop(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(finder));
    await tester.pumpAndSettle();
  }

  /// Settles and writes the light screenshot of [screen] in [state].
  Future<void> snap(WidgetTester tester, String screen, String state) async {
    await wait(tester, 3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const Key('tsm-screenshot')),
      matchesGoldenFile(_light(screen, state)),
    );
  }

  for (final theme in Brightness.values) {
    testWidgets('the vault browser, unlocked (${theme.name})', (tester) async {
      await unlocked(tester, theme: theme);
      expect(find.byType(TomSecretsMainShell), findsOneWidget);
      await expectLater(
        find.byKey(const Key('tsm-screenshot')),
        matchesGoldenFile(
          '$_images/${tomSecretsScreenshotName('vaults', 'unlocked', theme)}',
        ),
      );
    }, skip: _skip);
  }

  // The Microsoft Store's screenshots (store publishing): 1920 × 1080
  // physical pixels (1600 × 900 at a pixel ratio of 1.2), written into
  // TSM_STORE_SCREENSHOTS (default build/store_screenshots of this
  // package), folder windows/.
  group('the Microsoft Store', () {
    final out =
        Platform.environment['TSM_STORE_SCREENSHOTS'] ??
        'build/store_screenshots';
    const ratio = 1.2;

    Future<FakeService> windows(
      WidgetTester tester, [
      Brightness theme = Brightness.light,
    ]) async {
      final s = FakeService(await tester.runAsync(_browserStores) ?? []);
      await pumpApp(tester, hostOf(s), theme);
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = ratio;
      await tester.pump();
      await unlock(tester);
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();
      final ref = session(tester).index
          .firstWhere((v) => v.title == 'Mail')
          .ref;
      await tester.tap(find.byKey(Key('tsm-entry-$ref')));
      await tester.pumpAndSettle();
      return s;
    }

    Future<void> store(WidgetTester tester, String name) async {
      await wait(tester, 3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(
        () => tomSecretsWriteScreenshotPng(
          tester.renderObject(find.byKey(const Key('tsm-screenshot'))),
          '$out/windows/$name.png',
          ratio,
        ),
      );
    }

    for (final theme in Brightness.values) {
      _shot('a login in the vault browser (${theme.name})', (tester) async {
        await windows(tester, theme);
        await store(tester, '01-vaults-${theme.name}');
      });
    }

    _shot('the generator', (tester) async {
      await windows(tester);
      await tester.tap(find.byKey(const Key('tsm-generate')));
      await tester.pumpAndSettle();
      await store(tester, '02-generator');
    });

    _shot('the approval prompt', (tester) async {
      final service = await windows(tester);
      service.ask(_prompt('a-1'));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
      await store(tester, '03-approval');
    });
  });

  // The layout review (tsm_ux6): Settings page by page and the entry
  // editor at 1280 x 800 and 1920 x 1080, written into
  // TSM_LAYOUT_SCREENSHOTS (default build/layout_screenshots of this
  // package), for a person comparing before and after; never committed.
  group('the layout review', () {
    final out =
        Platform.environment['TSM_LAYOUT_SCREENSHOTS'] ??
        'build/layout_screenshots';

    Future<void> write(WidgetTester tester, String name) async {
      await wait(tester, 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(
        () => tomSecretsWriteScreenshotPng(
          tester.renderObject(find.byKey(const Key('tsm-screenshot'))),
          '$out/$name.png',
          1,
        ),
      );
    }

    for (final size in const [Size(1280, 800), Size(1920, 1080)]) {
      final at = '${size.width.toInt()}x${size.height.toInt()}';
      _shot('Settings and the entry editor at $at', (tester) async {
        await unlocked(tester, host: macHost);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpAndSettle();
        await go(tester, 'Settings');
        final list = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const Key('tsm-settings')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        var page = 1;
        await write(tester, 'settings-$at-${page++}');
        while (list.position.pixels < list.position.maxScrollExtent) {
          list.position.jumpTo(
            (list.position.pixels + list.position.viewportDimension * 0.9)
                .clamp(0, list.position.maxScrollExtent),
          );
          await write(tester, 'settings-$at-${page++}');
        }
        await go(tester, 'Vaults');
        await tester.tap(find.byTooltip('List'));
        await tester.pumpAndSettle();
        final ref = session(tester).index
            .firstWhere((v) => v.title == 'Main')
            .ref;
        await tester.tap(find.byKey(Key('tsm-entry-$ref')));
        await write(tester, 'entry-editor-$at');
      });
    }
  });

  group('1 gates', () {
    _shot('no service running', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      await pumpApp(
        tester,
        TomSecretsHost(
          service: FakeHost(service, running: false),
          preferences: TomSecretsMemoryPreferences(),
        ),
      );
      expect(find.text('The service is not running'), findsOneWidget);
      await snap(tester, 'connect', 'noservice');
    });

    // This machine's running service, remembered, held by another admin:
    // the way back to the app's own service under the card (tsm_ux4).
    _shot('a claim is needed', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      final hosts = _Hosts(
        FakeHost(service),
        FakeHost(service)..claimNeeded = true,
      );
      final preferences = TomSecretsMemoryPreferences();
      await tester.runAsync(
        () => preferences.write(
          TomSecretsServiceChoice.rememberedKey,
          TomSecretsServiceKind.local.name,
        ),
      );
      await pumpApp(
        tester,
        TomSecretsHost(
          service: hosts.inApp,
          serviceHosts: hosts,
          preferences: preferences,
        ),
      );
      await wait(tester, 3);
      expect(find.byType(TomSecretsClaimScreen), findsOneWidget);
      expect(find.byKey(const Key('tsm-gate-use-own')), findsOneWidget);
      await snap(tester, 'claim', 'needed');
    });

    _shot('locked', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      await pumpApp(tester, hostOf(service));
      expect(find.byKey(const Key('tsm-unlock')), findsOneWidget);
      await snap(tester, 'unlock', 'locked');
    });

    /// The start-up question over the app's own service, this machine's
    /// running service used before, and a paired service on a server.
    Future<_Hosts> choice(WidgetTester tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      final hosts = _Hosts(FakeHost(service), FakeHost(service));
      hosts.remotes.add(
        'nas',
        address: '10.8.0.6:47740',
        at: DateTime.utc(2026, 11, 20),
      );
      final preferences = TomSecretsMemoryPreferences();
      await tester.runAsync(() async {
        await preferences.write(
          TomSecretsServiceChoice.rememberedKey,
          TomSecretsServiceKind.inApp.name,
        );
        await preferences.write(
          TomSecretsServiceChoice.historyKey,
          jsonEncode([
            {'kind': 'inApp', 'lastUsed': '2026-12-01T09:00:00Z'},
            {
              'kind': 'local',
              'lastUsed': '2026-11-28T18:30:00Z',
              'words': _demoWords,
            },
          ]),
        );
      });
      await pumpApp(
        tester,
        TomSecretsHost(
          service: hosts.inApp,
          serviceHosts: hosts,
          askServiceAtStart: true,
          preferences: preferences,
        ),
      );
      await wait(tester, 3);
      expect(find.text('Which secrets service?'), findsOneWidget);
      return hosts;
    }

    _shot('which service the app uses', (tester) async {
      await choice(tester);
      await snap(tester, 'servicechoice', 'ask');
    });

    _shot('pairing with a service on another machine', (tester) async {
      await choice(tester);
      await tester.tap(find.byKey(const Key('tsm-service-choice-pair')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-remote-pair-address')),
        '10.8.0.9:47740',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-remote-pair-code')),
        '7-guitar-orbit',
      );
      await tester.pump();
      await snap(tester, 'servicechoice', 'pair');
    });

    _shot('a service paired: its words to compare', (tester) async {
      await choice(tester);
      await tester.tap(find.byKey(const Key('tsm-service-choice-pair')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-remote-pair-address')),
        '10.8.0.9:47740',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-remote-pair-code')),
        '7-guitar-orbit',
      );
      await tester.tap(find.byKey(const Key('tsm-remote-pair-go')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-remote-pair-not-same')), findsOneWidget);
      await snap(tester, 'servicechoice', 'pairwords');
    });

    /// The app over a service the check of who answers refuses with
    /// [refusal].
    Future<void> refused(
      WidgetTester tester,
      TomSecretsAdminException refusal,
    ) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      await pumpApp(
        tester,
        TomSecretsHost(
          service: FakeHost(service)..untrusted = refusal,
          preferences: TomSecretsMemoryPreferences(),
        ),
      );
      await wait(tester, 3);
    }

    _shot('a service the app has not met', (tester) async {
      await refused(
        tester,
        TomSecretsAdminException(
          'service_untrusted',
          'this service is not known here yet; its identity is: $_demoWords',
          details: const {'reason': 'unpinned', 'words': _demoWords},
        ),
      );
      expect(find.text('Is this your secrets service?'), findsOneWidget);
      await snap(tester, 'servicegate', 'unpinned');
    });

    _shot('the service\'s identity changed', (tester) async {
      await refused(
        tester,
        TomSecretsAdminException(
          'service_key_changed',
          'the service\'s identity key changed',
          details: const {'pinned': _demoWords, 'presented': _otherWords},
        ),
      );
      expect(find.text('The service\'s identity changed'), findsOneWidget);
      await snap(tester, 'servicegate', 'keychanged');
    });

    _shot('not your secrets service', (tester) async {
      await refused(
        tester,
        TomSecretsAdminException(
          'service_untrusted',
          'the admin endpoint is not this user\'s service: the process '
              'answering (pid 4711) runs as 1001, not as this user',
          details: const {'reason': 'peer_user'},
        ),
      );
      expect(find.text('This is not your secrets service'), findsOneWidget);
      await snap(tester, 'servicegate', 'untrusted');
    });

    _shot('the PIN undoes a lock', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..quickPinOn = true
        ..quickPin = _demoPin;
      await pumpApp(tester, hostOf(service));
      await wait(tester, 3);
      expect(find.byKey(const Key('tsm-unlock-pin')), findsOneWidget);
      await snap(tester, 'unlock', 'pin');
    });

    _shot('a PIN chosen after the unlock', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      await pumpApp(tester, hostOf(service));
      await tester.enterText(
        find.byKey(const Key('tsm-unlock-passphrase')),
        demoPassword,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock-pin-next')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock')));
      await wait(tester, 10);
      expect(find.text('Choose a PIN'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('tsm-pin-step')), _demoPin);
      await tester.enterText(
        find.byKey(const Key('tsm-pin-step-confirm')),
        _demoPin,
      );
      await tester.pump();
      await snap(tester, 'pin', 'choose');
    });

    _shot('the PIN once more after a restart', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..quickPinOn = true;
      await pumpApp(tester, hostOf(service));
      await unlock(tester);
      expect(find.byKey(const Key('tsm-pin-step-text')), findsOneWidget);
      await snap(tester, 'pin', 'rearm');
    });

    /// A machine that is not set up, its first run writing into [data].
    Future<TomSecretsHost> notSetUp(
      WidgetTester tester,
      Directory data, {
      Map<String, TomSecretsFirstRunAction> actions = const {},
      TomSecretsPairingDiscovery? discovery,
    }) async {
      final firstRun = TomSecretsFirstRun(
        dataDirectory: data.path,
        keychain: TomInMemorySecretStore(),
        argon2: _argon2,
      );
      final service = FakeService(
        await tester.runAsync(demoStores) ?? [],
        locked: true,
      );
      return TomSecretsHost(
        service: FakeHost(service, running: false, setup: firstRun),
        preferences: TomSecretsMemoryPreferences(),
        firstRunActions: actions,
        pairingDiscovery: discovery,
        pairingAddresses: discovery == null
            ? null
            : () async => [InternetAddress.loopbackIPv4],
      );
    }

    TomSecretsFirstRunModel wizard(WidgetTester tester) => tester
        .widget<TomSecretsFirstRunWizard>(find.byType(TomSecretsFirstRunWizard))
        .model;

    _shot('the first run: vault, protection, machine, done', (tester) async {
      final data = _scratch('first_run');
      await pumpApp(
        tester,
        await notSetUp(
          tester,
          data,
          actions: {
            TomSecretsFirstRunActions.import: (_) async {},
            TomSecretsFirstRunActions.pair: (_) async {},
          },
        ),
      );
      await wait(tester, 5);
      // The demo user's path on the screen; the scratch folder underneath.
      const shown = '$_demoData/vaults/primary.kdbx';
      await tester.enterText(find.byKey(const Key('tsm-fr-path')), shown);
      await tester.enterText(
        find.byKey(const Key('tsm-fr-password')),
        demoPassword,
      );
      await tester.enterText(
        find.byKey(const Key('tsm-fr-repeat')),
        demoPassword,
      );
      await tester.pump();
      await snap(tester, 'first-run', 'vault');

      await tester.tap(find.byKey(const Key('tsm-fr-next')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-fr-keyfile-switch')));
      await tester.pump();
      await snap(tester, 'first-run', 'protection');

      await tester.tap(find.byKey(const Key('tsm-fr-next')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('tsm-fr-host')), 'mbp');
      await tester.pump();
      await snap(tester, 'first-run', 'machine');

      final m = wizard(tester)..localPath = '${data.path}/vaults/primary.kdbx';
      await tester.tap(find.byKey(const Key('tsm-fr-setup')));
      // The setup derives the vault's key (Argon2id) and writes the files.
      for (
        var i = 0;
        i < 300 && find.byKey(const Key('tsm-fr-summary')).evaluate().isEmpty;
        i++
      ) {
        await wait(tester, 1);
      }
      expect(find.byKey(const Key('tsm-fr-summary')), findsOneWidget);
      m
        ..localPath = shown
        ..changed();
      await snap(tester, 'first-run', 'done');
    });

    _shot('the first run set up by pairing', (tester) async {
      final data = _scratch('first_run_pairing');
      final lan = FakePairingDiscovery();
      await pumpApp(tester, await notSetUp(tester, data, discovery: lan));
      await wait(tester, 5);
      final code = TomSecretsPairingCode.generate();
      final window = (await tester.runAsync(() async {
        final giver = TomSecretsTrust.create('mbp');
        final w = await TomSecretsPairingWindow.open(
          addresses: [InternetAddress.loopbackIPv4],
          allowLoopback: true,
          code: code,
          device: 'mbp',
          bundleFor: (_) async => TomSecretsPairingBundle(
            vaults: [
              TomSecretsPairingVault(
                name: 'primary',
                locator: 'file:$_demoData/vaults/primary.kdbx',
                primary: true,
                keyFile: TomSecretsKeyFile.generate().toBytes(),
              ),
              TomSecretsPairingVault(
                name: 'team',
                locator: 'github:al-the-bear/demo-vaults/team.kdbx.tsmx',
                primary: false,
                repositoryKey: TomSecretsRepositoryKey.generate().toBase64(),
              ),
            ],
            giverKeys: TomSecretsPairingPeerKeys(
              linkKey: (await giver.linkKey()).publicKey,
              approverKey: (await giver.approverKey()).publicKey,
              linkAddress: '10.8.0.7:47731',
            ),
            tokens: const [
              TomSecretsPairingToken(
                repository: 'al-the-bear/demo-vaults',
                token: 'github_pat_demo_for_this_desktop',
              ),
            ],
          ),
        );
        await lan.advertise(
          TomSecretsPairingAdvert(
            device: 'mbp',
            number: code.number,
            port: w.port,
            addresses: const ['127.0.0.1'],
          ),
        );
        return w;
      }))!;
      addTearDown(() => tester.runAsync(window.close));
      await tester.tap(find.byKey(const Key('tsm-fr-pair')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('tsm-fr-pair-code')),
        code.text,
      );
      await tester.enterText(
        find.byKey(const Key('tsm-fr-pair-host')),
        'newdesk',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-fr-pair-receive')));
      for (
        var i = 0;
        i < 50 &&
            find.byKey(const Key('tsm-fr-pair-received')).evaluate().isEmpty;
        i++
      ) {
        await wait(tester, 1);
      }
      expect(find.textContaining('Paired with mbp'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('tsm-fr-pair-password')),
        demoPassword,
      );
      await tester.pump();
      await snap(tester, 'first-run', 'pairing');
    });
  });

  group('2 vaults', () {
    Future<FakeService> browser(WidgetTester tester) async => unlocked(
      tester,
      service: FakeService(await tester.runAsync(_browserStores) ?? []),
    );

    Future<void> openEntry(WidgetTester tester, String title) async {
      final ref = session(tester).index.firstWhere((v) => v.title == title).ref;
      await tester.tap(find.byKey(Key('tsm-entry-$ref')));
      await tester.pumpAndSettle();
    }

    Future<void> list(WidgetTester tester) async {
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();
    }

    _shot('the tree', (tester) async {
      await browser(tester);
      await tester.tap(find.byKey(const Key('tsm-group-primary-Web')));
      await tester.pumpAndSettle();
      await openEntry(tester, 'Mail');
      await snap(tester, 'vaults', 'tree');
    });

    _shot('the app\'s own groups shown', (tester) async {
      await browser(tester);
      final s = session(tester);
      s.showProductGroups = true;
      await tester.pumpAndSettle();
      final own = s.browsable.firstWhere(
        (v) => v.groups.firstOrNull == tomSecretsProductGroup,
      );
      await tester.tap(
        find.byKey(Key('tsm-group-${own.ref.store}-${own.groups.last}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('tsm-entry-${own.ref}')));
      await tester.pumpAndSettle();
      await snap(tester, 'vaults', 'owngroups');
    });

    // [D] Several realms (protocol.md 6.15): the switcher in the rail and
    // the All realms view, the realm on every row.
    /// Two realms, both unlocked, with keys, grants, audit and devices of
    /// each, in the All realms view.
    Future<void> allRealms(WidgetTester tester) async {
      final service = FakeService(await tester.runAsync(_browserStores) ?? []);
      final stored = await tester.runAsync(
        () => demoVault('primary', 'work-demo-pw', (f) {
          addEntry(
            f,
            'Tickets',
            password: 'demo-tickets-pw',
            fields: {'UserName': 'demo', 'URL': 'https://tickets.example'},
          );
          addEntry(
            f,
            'Source code',
            password: 'demo-code-pw',
            fields: {'UserName': 'demo', 'URL': 'https://code.example'},
          );
          addEntry(
            f,
            'Mail',
            password: 'demo-work-mail-pw',
            fields: {'UserName': 'demo@work.example'},
          );
        }),
      );
      final work = FakeService(
        [FakeStore('primary', 'work-demo-pw', stored!)],
        locked: false,
        masterPassword: 'work-demo-pw',
      );
      final due = DateTime.utc(2026, 12, 30, 9);
      Map<String, Object?> token(String repository, int days) => {
        'kind': 'github_token',
        'key': 'github-token:$repository',
        'expiresAt': due.add(Duration(days: days)).toIso8601String(),
        'daysLeft': days + 3,
        'reminding': true,
      };
      service.keys = [token('al-the-bear/demo-vaults', 9)];
      work.keys = [
        token('acme/work-vaults', 2),
        {
          'kind': 'vault_keys',
          'key': 'vault-keys:primary',
          'vault': 'primary',
          'expiresAt': due.add(const Duration(days: 40)).toIso8601String(),
          'daysLeft': 43,
          'reminding': false,
        },
      ];
      work.grants
        ..clear()
        ..add({
          'id': 'g-w1',
          'host': 'workbox',
          'subject': 'exe /usr/bin/deploy',
          'secret': 'store primary',
          'decision': 'allow',
          'created': '2026-12-01T00:00:00Z',
          'accepted': true,
        });
      work.audit
        ..clear()
        ..add({
          'time': '2026-12-20T07:00:00Z',
          'host': 'workbox',
          'identity': {'kind': 'exe', 'exe': '/usr/bin/deploy'},
          'refs': ['primary/Tickets'],
          'outcome': 'allowed',
          'grantId': 'g-w1',
        });
      service.pairedDevices.addAll([
        TomSecretsDeviceRecord(
          device: 'bomber',
          platform: 'linux',
          paired: DateTime.utc(2026, 11, 20),
        ),
        TomSecretsDeviceRecord(
          device: 'demo-phone',
          platform: 'android',
          paired: DateTime.utc(2026, 12, 2),
        ),
      ]);
      work.pairedDevices.add(
        TomSecretsDeviceRecord(
          device: 'workbox',
          platform: 'linux',
          paired: DateTime.utc(2026, 12, 10),
          serverMode: true,
        ),
      );
      service.addRealm('work', work);
      await unlocked(tester, service: service);
      await tester.tap(find.byKey(const Key('tsm-realm-all')));
      await wait(tester, 10);
      await tester.pumpAndSettle();
    }

    _shot('the All realms view', (tester) async {
      await allRealms(tester);
      await snap(tester, 'vaults', 'allrealms');
    });

    for (final tab in ['keys', 'clients', 'pairing']) {
      _shot('the All realms view of $tab', (tester) async {
        await allRealms(tester);
        await tester.tap(find.byKey(Key('tsm-all-realms-$tab')));
        await wait(tester, 10);
        await tester.pumpAndSettle();
        await snap(tester, tab, 'allrealms');
      });
    }

    // [D] Joining a tsm server by invitation (protocol.md 6.19): the
    // server's words compared before the code is asked.
    _shot('the invitation\'s server words', (tester) async {
      final service = FakeService(await tester.runAsync(_browserStores) ?? [])
        ..inviteWords = 'apple bridge cloud dance eagle fable grape harbor';
      await unlocked(tester, service: service);
      await tester.tap(find.byKey(const Key('tsm-realm-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-realm-add-invitation')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-realm-add-link')),
        'tsm-invite:https://tsm.example.org/inv1?k=abcdefghijklmnop#secret',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-realm-add-name')),
        'acme',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-realm-add-check')));
      await wait(tester, 4);
      await tester.tap(find.byKey(const Key('tsm-realm-add-words-same')));
      await tester.pumpAndSettle();
      await snap(tester, 'realms', 'invitation');
    });

    // [D] A further realm made on the client's tsm server (protocol.md
    // 6.15, 6.18): the client's policy shown before anything is filled.
    _shot('a realm made on the server', (tester) async {
      final service = FakeService(await tester.runAsync(_browserStores) ?? []);
      service.addRealm(
        'acme',
        FakeService(await tester.runAsync(_browserStores) ?? [], locked: false),
        kind: 'tsm',
      );
      await unlocked(tester, service: service);
      await tester.tap(find.byKey(const Key('tsm-realm-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-realm-add-on-acme')));
      await wait(tester, 4);
      await tester.enterText(
        find.byKey(const Key('tsm-realm-add-name')),
        'team',
      );
      await tester.tap(find.byKey(const Key('tsm-realm-add-storage-github')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-realm-add-repository')),
        'acme-demo/vaults',
      );
      await tester.pumpAndSettle();
      await snap(tester, 'realms', 'onserver');
    });

    // [D] A realm's repository served through a tsm server (protocol.md
    // 6.20): adopted, this device through the server, another device still
    // direct (parallel access); then server only with the GitHub access to
    // revoke.
    for (final only in [false, true]) {
      _shot(
        'a realm served through a tsm server${only ? ': server only' : ''}',
        (tester) async {
          final service = FakeService(
            await tester.runAsync(_browserStores) ?? [],
          );
          service.addRealm(
            'acme',
            FakeService(
              await tester.runAsync(_browserStores) ?? [],
              locked: false,
            ),
            kind: 'tsm',
          );
          service.adoptCandidates.clear();
          service.adopted.add({
            'repository': 'al-the-bear/demo-vaults',
            'server': 'https://tsm.example.org',
            'client': 'acme',
            'realm': 'demo-vaults',
            'serverOnly': false,
            'viaServer': true,
            'storage': 'github',
          });
          await unlocked(tester, service: service);
          await tester.longPress(find.byKey(const Key('tsm-realm-default')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('tsm-realm-menu-serve')));
          await wait(tester, 4);
          if (only) {
            const key = 'al-the-bear-demo-vaults';
            await tester.tap(
              find.byKey(const Key('tsm-serve-server-only-$key-button')),
            );
            await wait(tester, 2);
            await tester.tap(
              find.byKey(const Key('tsm-serve-server-only-go-$key')),
            );
            await wait(tester, 4);
          }
          await tester.pumpAndSettle();
          await snap(tester, 'realms', only ? 'serveronly' : 'serve');
        },
      );
    }

    // [D] Inviting from the app: the link, then the code (never together).
    for (final step in ['invitelink', 'invitecode']) {
      _shot('the invitation handed over: $step', (tester) async {
        await unlocked(tester);
        unawaited(
          TomDialogs.showDialog<void>(
            context: tester.element(find.byType(TomSecretsMainShell)),
            builder: (_) => tomSecretsUiScope.runInScope(
              () => TomSecretsInvitationHandOverDialog(
                client: 'acme',
                invitation: const {
                  'link':
                      'tsm-invite:https://tsm.example.org/k3v9q2xw7m?'
                      'k=7f3c2a1b4d5e6f70#Zm9yIHRoZSBkZW1vIG9ubHk',
                  'code': '4815 1623',
                  'expires': '2027-01-03T09:00:00Z',
                  'words': 'apple bridge cloud dance eagle fable grape harbor',
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (step == 'invitecode') {
          await tester.tap(find.byKey(const Key('tsm-owner-hand-over-next')));
          await tester.pumpAndSettle();
        }
        await snap(tester, 'servers', step);
      });
    }

    _shot('the list with a login', (tester) async {
      await browser(tester);
      await list(tester);
      await openEntry(tester, 'Mail');
      await snap(tester, 'vaults', 'list');
    });

    for (final (title, state) in [
      ('Deploy key', 'sshkey'),
      ('Web certificate', 'certificate'),
      ('Release signing', 'pgpkey'),
    ]) {
      _shot('the entry $title', (tester) async {
        await browser(tester);
        await list(tester);
        await openEntry(tester, title);
        await snap(tester, 'entry', state);
      });
    }

    _shot('an attachment shown in the app', (tester) async {
      await unlocked(
        tester,
        service: FakeService(
          await tester.runAsync(() => _browserStores(attachment: true)) ?? [],
        ),
      );
      await list(tester);
      await openEntry(tester, 'Office VPN');
      final button = find.byKey(const Key('tsm-attachment-view-demo.ovpn'));
      final editor = find
          .descendant(
            of: find.byKey(const Key('tsm-entry-editor')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(button, 200, scrollable: editor);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-attachment-viewer')), findsOneWidget);
      await snap(tester, 'entry', 'attachment');
    });

    _shot('the one-time code read from a QR code', (tester) async {
      await unlocked(
        tester,
        service: FakeService(await tester.runAsync(_browserStores) ?? []),
        host: (s) => hostOf(s, files: _Files()),
      );
      await list(tester);
      await openEntry(tester, 'Mail');
      // The section's heading at the top, its field and button below.
      final editor = find
          .ancestor(
            of: find.byKey(const Key('tsm-otp-read-qr')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('tsm-otp-read-qr')),
        200,
        scrollable: editor,
      );
      await tester.drag(editor, const Offset(0, 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-otp-read-qr')));
      await tester.pumpAndSettle();
      await snap(tester, 'entry', 'readqr');
    });

    _shot('the generator', (tester) async {
      await browser(tester);
      await list(tester);
      await openEntry(tester, 'Mail');
      await tester.tap(find.byKey(const Key('tsm-generate')));
      await tester.pumpAndSettle();
      await snap(tester, 'generator', 'dialog');
    });

    _shot('new vault', (tester) async {
      await unlocked(tester);
      await tester.tap(find.byKey(const Key('tsm-new-vault')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-newvault-name')),
        'family',
      );
      await tester.pump();
      await snap(tester, 'newvault', 'dialog');
    });

    _shot('export', (tester) async {
      await unlocked(tester);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('tsm-vault-primary')),
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-vault-export-primary')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-export-format-csv')));
      await tester.pump();
      await snap(tester, 'export', 'dialog');
    });
  });

  group('3 overlays and environments', () {
    Future<void> system(WidgetTester tester) async {
      final demo = (await tester.runAsync(systemStores))!;
      await unlocked(
        tester,
        service: FakeService(demo.stores, unserved: [demo.staging]),
      );
    }

    _shot('the overlay editor', (tester) async {
      await system(tester);
      await tester.tap(find.byTooltip('List'));
      await tester.pumpAndSettle();
      final stripe = session(tester).index
          .firstWhere((v) => v.title == 'Stripe' && v.ref.store == 'primary');
      await tester.tap(find.byKey(Key('tsm-entry-${stripe.ref}')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('tsm-open-overlays')),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('tsm-entry-editor')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tap(tester, find.byKey(const Key('tsm-open-overlays')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-overlay-matrix')), findsOneWidget);
      await snap(tester, 'overlays', 'editor');
    });

    _shot('the environments', (tester) async {
      await system(tester);
      await go(tester, 'Environments');
      await tester.tap(find.byKey(const Key('tsm-env-open-staging')));
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-env-column-staging')), findsOneWidget);
      await snap(tester, 'environments', 'keys');
    });
  });

  group('4 clients and approvals', () {
    _shot('the Clients screen with a waiting approval', (tester) async {
      final service = await unlocked(tester);
      service.ask(_prompt('a-1'));
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-approval-later')));
      await wait(tester);
      await go(tester, 'Clients');
      expect(find.byKey(const Key('tsm-approval-a-1')), findsOneWidget);
      await snap(tester, 'clients', 'approvals');
    });

    /// A fleet's grants for the Grants view's screenshots: tsm get, a
    /// helper, a browser, programs, on three hosts, some old and unused.
    void fleetGrants(FakeService service) {
      final old = DateTime.utc(2025, 3, 1).toIso8601String();
      service.grants.addAll([
        for (final (id, host, subject, secret, used) in [
          (
            'g-11',
            'demo-host',
            'tsm-get /bin/zsh => /home/demo/bin/backup.sh => /opt/tom-secrets-manager/bin/tsm',
            'team/Api/Token',
            null,
          ),
          (
            'g-12',
            'build1',
            'tsm-get /bin/bash => /srv/ci/deploy.sh => /opt/tom-secrets-manager/bin/tsm',
            'team/Api/Token',
            null,
          ),
          (
            'g-13',
            'build1',
            'exe-from-chain /bin/bash => /usr/bin/git => /opt/tom-secrets-manager/bin/git-credential-tsm',
            'primary/Git/github.com',
            '2026-11-30T08:00:00Z',
          ),
          (
            'g-14',
            'build2',
            'tsm-get /bin/bash => /srv/ci/release.sh => /opt/tom-secrets-manager/bin/tsm',
            'store team',
            null,
          ),
        ])
          {
            'id': id,
            'host': host,
            'subject': subject,
            'secret': secret,
            'decision': 'allow',
            'created': old,
            'expires': '2026-12-20T00:00:00Z',
            'lastUsed': ?used,
            'accepted': true,
          },
      ]);
    }

    _shot('the grants, filtered by kind', (tester) async {
      final service = await unlocked(tester);
      fleetGrants(service);
      await go(tester, 'Clients');
      await tester.tap(find.text('Grants'));
      await tester.pumpAndSettle();
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-grants-chip-kind')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('tsm get').last);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-grants-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Device').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-grants-select-all')));
      await tester.pumpAndSettle();
      expect(find.text('Revoke 3 grants'), findsOneWidget);
      await snap(tester, 'clients', 'grants');
      await tester.tap(find.byKey(const Key('tsm-grants-revoke')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tsm-grants-revoke-confirm')),
        findsOneWidget,
      );
      await snap(tester, 'clients', 'grants-revoke');
    });

    _shot('the reminder of unused grants', (tester) async {
      final service = await unlocked(tester);
      fleetGrants(service);
      await go(tester, 'Clients');
      await wait(tester);
      expect(find.byKey(const Key('tsm-grants-stale')), findsOneWidget);
      await snap(tester, 'clients', 'grants-stale');
    });

    _shot('the requests waiting on a server', (tester) async {
      final service = await unlocked(tester);
      Map<String, Object?> published(
        String id,
        String exe,
        String ref,
        String code,
      ) => {
        'approvalId': id,
        'approvalCode': code,
        'since': '2026-12-04T10:00:00Z',
        'expires': '2026-12-04T10:15:00Z',
        'identity': {
          'kind': 'exe',
          'exe': exe,
          'exeHash': exe.endsWith('server')
              ? '3f2a9c1be04d7a55e1c0'
              : '8b61d0e4a7c2f9135d6e',
          'parent': {'exe': '/usr/lib/systemd/systemd'},
        },
        'refs': [ref],
      };
      service.pairedDevices.add(
        TomSecretsDeviceRecord(device: 'bomber', paired: DateTime.utc(2026)),
      );
      service.published['bomber'] = [
        published('a-1', '/opt/app/bin/server', 'fleet/Db/Main', 'K7QX2MBR4D'),
        published(
          'a-2',
          '/opt/app/bin/server',
          'fleet/Api/Token',
          'M4TQ8XWB2C',
        ),
        published(
          'a-3',
          '/opt/app/bin/worker',
          'fleet/Mail/Smtp',
          'R2VD6KQN7H',
        ),
      ];
      await go(tester, 'Clients');
      await tester.tap(find.text('Waiting on a server'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-watch-switch')));
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-watch-bomber-a-3')), findsOneWidget);
      await snap(tester, 'clients', 'watch');
    });

    _shot('the approval prompt', (tester) async {
      final service = await unlocked(tester);
      service.ask(_prompt('a-1'));
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-prompt')), findsOneWidget);
      await snap(tester, 'approval', 'prompt');
    });

    _shot('the approval prompt for development secrets', (tester) async {
      final service = await unlocked(tester);
      service.ask({
        ..._prompt('a-1'),
        'identity': {
          'kind': 'script',
          'exe': '/usr/bin/python3',
          'interpreter': '/usr/bin/python3',
          'script': '/home/demo/work/demo-app/manage.py',
          'args': ['runserver'],
          'cwd': '/home/demo/work/demo-app',
          'parent': {'exe': '/bin/zsh'},
        },
        'refs': ['dev/Db/Local'],
        'resolved': [
          {'store': 'dev', 'path': 'Db/Local', 'kind': 'login'},
        ],
        'development': ['injection-variables', 'folder-pin', 'folder-decision'],
      });
      await wait(tester);
      expect(find.byKey(const Key('tsm-approval-development')), findsOneWidget);
      await snap(tester, 'approval', 'development');
    });

    _shot('a new passkey asked for', (tester) async {
      final service = await unlocked(tester);
      service.ask({
        'approvalId': 'a-4',
        'host': 'demo-host',
        'identity': {
          'kind': 'exe',
          'exe': '/opt/tsm/bin/tsm-browser-host',
          'args': const <String>[],
          'cwd': '/',
          'parent': {'exe': '/usr/bin/firefox'},
        },
        'refs': const <String>[],
        'resolved': const <Object>[],
        'confirmOnly': true,
        'url': 'https://shop.example.com/signup',
        'passkeyCreate': {
          'rpId': 'shop.example.com',
          'userName': 'demo-user@example.com',
          'url': 'https://shop.example.com/signup',
        },
      });
      await wait(tester);
      expect(
        find.byKey(const Key('tsm-approval-passkey-create')),
        findsOneWidget,
      );
      await snap(tester, 'approval', 'passkey');
    });

    _shot('git asks for a login, confirmed at each use', (tester) async {
      final service = await unlocked(tester);
      service.ask({
        'approvalId': 'a-5',
        'host': 'demo-host',
        'helper': true,
        'identity': {
          'kind': 'exe',
          'exe':
              '/Applications/Tom Secrets Manager.app/Contents/Resources/'
              'tsm/bin/tsm',
          'args': ['credential', 'get'],
          'cwd': '/Users/demo/work/demo-app',
          'parent': {
            'exe': '/usr/bin/git',
            'parent': {'exe': '/bin/zsh'},
          },
        },
        'refs': ['primary/~01', 'primary/~02'],
        'resolved': [
          {'store': 'primary', 'path': 'Code/Git personal', 'kind': 'login'},
          {'store': 'primary', 'path': 'Code/Git work', 'kind': 'login'},
        ],
        'pick': [
          {
            'entryId': 'primary/~01',
            'title': 'Git personal',
            'userName': 'demo-user',
            'matchedUrl': 'https://git.example.com',
          },
          {
            'entryId': 'primary/~02',
            'title': 'Git work',
            'userName': 'demo-work',
            'matchedUrl': 'https://git.example.com/work',
          },
        ],
        'url': 'https://git.example.com/',
      });
      await wait(tester);
      expect(find.text('A tool asks for a login'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-approval-decision-confirm')));
      await tester.pump();
      expect(find.byKey(const Key('tsm-approval-chain')), findsOneWidget);
      await snap(tester, 'approval', 'helper');
    });

    _shot('the browser extension asks for logins', (tester) async {
      final service = await unlocked(tester);
      service.ask({
        'approvalId': 'a-6',
        'host': 'demo-host',
        'identity': {
          'kind': 'exe',
          'exe':
              '/Applications/Tom Secrets Manager.app/Contents/Resources/'
              'tsm/bin/tsm-browser-host',
          'args': ['chrome-extension://lcejninmlbnhfnpedlgjjfeelhbgmach/'],
          'cwd': '/',
          'parent': {
            'exe':
                '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
          },
          'browserExtension': 'chromium:lcejninmlbnhfnpedlgjjfeelhbgmach',
        },
        'refs': ['primary/~01'],
        'resolved': [
          {'store': 'primary', 'path': 'Web/Mail', 'kind': 'login'},
        ],
        'url': 'https://mail.example.com/login',
        'browser': true,
      });
      await wait(tester);
      expect(
        find.text('The browser extension asks for logins'),
        findsOneWidget,
      );
      await snap(tester, 'approval', 'browser');
    });

    _shot('another device asks to approve a device change', (tester) async {
      final service = await unlocked(tester);
      final key = (await tester.runAsync(
        () => TomSecretsSlotKeyPair.fromSecret(List.filled(32, 5)),
      ))!.publicKey;
      service.emit({
        'op': 'devicechange_needed',
        'approvalId': 'bigbeast/dc-1',
        'host': 'bigbeast',
        'change': {
          'id': 'dc-1',
          'action': 'slot',
          'outerKey': key.toBase64(),
          'device': 'laptop',
          'preparedBy': 'bigbeast',
          'created': '2026-11-30T12:00:00Z',
        },
      });
      await wait(tester);
      expect(find.byKey(const Key('tsm-devicechange-key-id')), findsOneWidget);
      await snap(tester, 'devicechange', 'prompt');
    });

    _shot('an approval code issued', (tester) async {
      await unlocked(tester);
      await go(tester, 'Clients');
      await tester.tap(find.text('Approval code'));
      await tester.pumpAndSettle();
      await wait(tester);
      await tester.enterText(find.byKey(const Key('tsm-code-host')), 'bomber');
      await tester.enterText(
        find.byKey(const Key('tsm-code-code')),
        'abcde fghij',
      );
      await tester.tap(find.byKey(const Key('tsm-code-issue')));
      await wait(tester);
      await snap(tester, 'approval', 'code');
    });
  });

  group('5 import, conflicts, proposals, health', () {
    _shot('the import preview', (tester) async {
      final files = _Files()
        ..disk['/Users/demo/Downloads/1password-export.csv'] =
            Uint8List.fromList(utf8.encode(_onePasswordCsv))
        ..next = '/Users/demo/Downloads/1password-export.csv';
      await unlocked(tester, host: (s) => hostOf(s, files: files));
      await go(tester, 'Import');
      await tester.tap(find.byKey(const Key('tsm-import-pick')));
      await wait(tester);
      await tester.tap(
        find.byKey(const Key('tsm-import-format-onePasswordCsv')),
      );
      await wait(tester);
      await tester.tap(find.byKey(const Key('tsm-import-preview')));
      await wait(tester);
      expect(find.text('3. Preview (nothing written yet)'), findsOneWidget);
      await snap(tester, 'import', 'preview');
    });

    _shot('a conflict', (tester) async {
      final demo = (await tester.runAsync(systemStores))!;
      await unlocked(
        tester,
        service: FakeService(demo.stores, unserved: [demo.staging]),
      );
      await go(tester, 'Conflicts');
      expect(find.byKey(const Key('tsm-conflict-list')), findsOneWidget);
      await snap(tester, 'conflicts', 'list');
    });

    _shot('an older file was put back', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      service.store('team')
        ..state = 'rolled_back'
        ..rollback = {'known': 5, 'found': 3};
      await unlocked(tester, service: service);
      await go(tester, 'Status');
      await tap(tester, find.byKey(const Key('tsm-status-rolled-back-team')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-rolled-back-question')), findsOneWidget);
      await snap(tester, 'rolledback', 'question');
    });

    _shot('the branch on GitHub was rewritten', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      final remote = await tester.runAsync(
        () => demoVault('team', 'team-demo-pw', (f) {
          addEntry(f, 'Api/Token', password: 'demo-api-token');
          addEntry(f, 'Rewritten meanwhile', password: 'demo-remote');
        }),
      );
      service.forcePush(
        'team',
        remote!,
        'f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0',
      );
      await unlocked(tester, service: service);
      final s = session(tester);
      final token = s.index.firstWhere((v) => v.title == 'Token');
      await tester.runAsync(() async {
        try {
          await s.updateEntry(
            token.ref,
            (e) => e.setString(
              KdbxKeyCommon.PASSWORD,
              ProtectedValue.fromString('demo-api-token-2'),
            ),
          );
        } on TomSecretsAdminException {
          // Refused: the branch was rewritten.
        }
      });
      await wait(tester);
      await go(tester, 'Status');
      await tap(tester, find.byKey(const Key('tsm-status-rewritten-team')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-rewritten-question')), findsOneWidget);
      await snap(tester, 'rewritten', 'question');
    });

    _shot('a proposal', (tester) async {
      final service = await unlocked(tester);
      service.emit({
        'op': 'proposal',
        'url': 'https://db.example/login?next=%2F',
        'title': 'Db sign-in',
        'userName': 'demo-user',
        'password': 'demo-db-pw-2',
      });
      await wait(tester);
      await go(tester, 'Proposals');
      await snap(tester, 'proposals', 'list');
    });

    _shot('the health report', (tester) async {
      const breached = 'letmein1';
      const strong = 'xK9#mQ2!vL7@pR4zW8nB3^jF6tY1';
      final primary = await tester.runAsync(
        () => demoVault('primary', demoPassword, (f) {
          addEntry(f, 'Mail', password: breached);
          addEntry(f, 'Shop', password: strong);
          addEntry(f, 'Forum', password: strong);
          final token = addEntry(
            f,
            'Token',
            password: 'demo-token',
            fields: {'tsm.type': 'api-token'},
          );
          token.times.expires.set(true);
          token.times.expiryTime.set(
            DateTime.now().toUtc().add(const Duration(days: 10)),
          );
        }),
      );
      final check = TomSecretsBreachCheck(
        client: MockClient((request) async {
          final hash = tomSecretsPasswordHash(breached);
          final prefix = request.url.pathSegments.last;
          return http.Response(
            prefix == hash.substring(0, 5)
                ? '${hash.substring(5)}:99\r\n'
                      'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA:0'
                : 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA:0',
            200,
          );
        }),
      );
      await unlocked(
        tester,
        service: FakeService([FakeStore('primary', demoPassword, primary!)]),
        host: (s) => hostOf(s, breachCheck: check),
      );
      await wait(tester, 5);
      await go(tester, 'Health');
      await snap(tester, 'health', 'report');
    });
  });

  group('6 keys', () {
    _shot('the keys', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..keys = [
          _key('approver_key', 'approver-key:demo-host', 400),
          _key('github_token', 'github-token:al-the-bear/demo-vaults', 5),
          _key('vault_keys', 'vault-keys:team', 200, vault: 'team'),
        ];
      await unlocked(tester, service: service);
      await go(tester, 'Keys');
      await snap(tester, 'keys', 'list');
    });

    _shot('rotating a vault\'s keys', (tester) async {
      await unlocked(
        tester,
        service: FakeService(await tester.runAsync(_listedStores) ?? []),
      );
      await go(tester, 'Keys', 5);
      await tap(tester, find.byKey(const Key('tsm-rotate-team')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-rotate')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tsm-rotate-password-on')));
      await tester.pump();
      await snap(tester, 'rotate', 'dialog');
    });

    _shot('signing in with GitHub', (tester) async {
      await unlocked(
        tester,
        host: (s) => hostOf(s, openUrl: (_) async => true),
      );
      await go(tester, 'Keys');
      // The Keys list builds lazily: scrolled to the sign-in.
      await tester.scrollUntilVisible(
        find.byKey(const Key('tsm-github-client-id')),
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('tsm-keys')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tap(tester, find.byKey(const Key('tsm-github-client-id')));
      await tester.enterText(
        find.byKey(const Key('tsm-github-client-id')),
        'Iv23demo',
      );
      await tap(tester, find.byKey(const Key('tsm-github-configure')));
      await wait(tester);
      await tap(tester, find.byKey(const Key('tsm-github-sign-in-button')));
      await wait(tester);
      expect(find.byKey(const Key('tsm-github-code')), findsOneWidget);
      await scrollToTop(tester, find.byKey(const Key('tsm-github-sign-in')));
      await snap(tester, 'github', 'signin');
    });

    _shot('renewing a GitHub token', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..keys = [
          _key('github_token', 'github-token:al-the-bear/demo-vaults', 5),
        ];
      await unlocked(
        tester,
        service: service,
        host: (s) => hostOf(s, openUrl: (_) async => true),
      );
      await go(tester, 'Keys', 5);
      await tester.tap(
        find.byKey(
          const Key('tsm-key-renew-github-token:al-the-bear/demo-vaults'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tsm-renew')), findsOneWidget);
      await snap(tester, 'token', 'renewal');
    });

    _shot('a guided rotation prepared', (tester) async {
      const team = 'github:al-the-bear/demo-vaults/team.kdbx';
      final stores = await tester.runAsync(() async {
        final primary = await demoVault('primary', demoPassword, (f) {
          addEntry(f, 'Db/Main', password: 'demo-db-pw');
          TomSecretsPrimaryVaults(f).put(
            TomSecretsVaultKeys(
              name: 'team',
              locator: team,
              password: 'team-demo-pw',
            ),
          );
          TomSecretsDeviceRecords(f).put(
            TomSecretsDeviceRecord(
              device: 'bomber',
              paired: DateTime.utc(2026, 11, 1),
            ),
          );
        });
        final stored = await demoVault('team', 'team-demo-pw', (f) {
          addEntry(f, 'Api/Token', password: 'demo-api-token');
        });
        return [
          FakeStore('primary', demoPassword, primary),
          FakeStore('team', 'team-demo-pw', stored, location: team),
        ];
      });
      await unlocked(tester, service: FakeService(stores!));
      await go(tester, 'Keys', 5);
      await tap(tester, find.byKey(const Key('tsm-guided-team')));
      await wait(tester, 2);
      await tester.tap(find.byKey(const Key('tsm-guided-go')));
      await wait(tester, 10);
      expect(find.byKey(const Key('tsm-guided-running-team')), findsOneWidget);
      await scrollToTop(
        tester,
        find.byKey(const Key('tsm-guided-running-team')),
      );
      await snap(tester, 'keys', 'guided');
    });

    _shot('a vault moved to per-device keys', (tester) async {
      const secrets = 'github:al-the-bear/demo-vaults/secrets.kdbx.tsmx';
      final repoKey = TomSecretsRepositoryKey.generate().toBase64();
      final service = (await tester.runAsync(() async {
        final self = await TomSecretsSlotKeyPair.generate();
        final other = await TomSecretsSlotKeyPair.generate();
        final primary = await demoVault('primary', demoPassword, (f) {
          addEntry(f, 'Db/Main', password: 'demo-db-pw');
          TomSecretsPrimaryVaults(f).put(
            TomSecretsVaultKeys(
              name: 'secrets',
              locator: secrets,
              password: 'secrets-demo-pw',
              outerKey: repoKey,
            ),
          );
        });
        final vault = tomSecretsNewVault(
          tomSecretsVaultCredentials(password: 'secrets-demo-pw'),
          'secrets',
          argon2: testArgon2,
        );
        addEntry(vault, 'Api/Key', password: 'demo-secrets-key');
        return FakeService([
            FakeStore('primary', demoPassword, primary),
            FakeStore(
              'secrets',
              'secrets-demo-pw',
              await tomSecretsEncodeStored(secrets, vault, outerKey: repoKey),
              location: secrets,
              outerKey: repoKey,
            ),
          ])
          ..selfSlot = self
          ..slotDevices = [self.publicKey, other.publicKey];
      }))!;
      await unlocked(
        tester,
        service: service,
        host: (s) => hostOf(s, files: _Files()),
      );
      await go(tester, 'Keys', 5);
      await tap(tester, find.byKey(const Key('tsm-device-keys-secrets')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tsm-device-keys-go')));
      await wait(tester, 15);
      expect(find.byKey(const Key('tsm-device-keys-done')), findsOneWidget);
      await snap(tester, 'perdevicekeys', 'done');
    });
  });

  group('7 pairing and sharing', () {
    _shot('the pairing window', (tester) async {
      final stores = await tester.runAsync(demoStores) ?? [];
      final giver = TomSecretsTrust.create('mbp');
      final keys = (await tester.runAsync(
        () async => TomSecretsPairingPeerKeys(
          linkKey: (await giver.linkKey()).publicKey,
          approverKey: (await giver.approverKey()).publicKey,
          linkAddress: '10.8.0.7:47731',
        ),
      ))!;
      final service = FakeService(stores)
        ..pairIdentity = {'device': 'mbp', ...keys.toJson()};
      await unlocked(
        tester,
        service: service,
        host: (s) => TomSecretsHost(
          service: FakeHost(s),
          preferences: TomSecretsMemoryPreferences(),
          breachCheck: _quietBreachCheck(),
          pairingAddresses: () async => [InternetAddress.loopbackIPv4],
          pairingAllowsLoopback: true,
          pairingDiscovery: FakePairingDiscovery(),
        ),
      );
      await go(tester, 'Pairing');
      await tester.tap(find.byKey(const Key('tsm-pair-open')));
      await wait(tester, 5);
      expect(find.byKey(const Key('tsm-pair-qr')), findsOneWidget);
      await snap(tester, 'pairing', 'window');
      // Locking closes the window.
      await tester.tap(find.byKey(const Key('tsm-lock')));
      await wait(tester, 5);
    });

    _shot('a paired device given its device key', (tester) async {
      final stores = await tester.runAsync(demoStores) ?? [];
      final key = (await tester.runAsync(TomSecretsSlotKeyPair.generate))!
          .publicKey;
      final service = FakeService(stores)..changeApprovers = ['bigbeast'];
      service.pairedDevices.add(
        TomSecretsDeviceRecord(
          device: 'laptop',
          paired: DateTime.utc(2026, 11, 2),
        ),
      );
      await unlocked(tester, service: service);
      await go(tester, 'Pairing');
      await tap(tester, find.byKey(const Key('tsm-paired-slot-laptop')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tsm-paired-slot-field')),
        key.toBase64(),
      );
      await tester.pump();
      expect(find.byKey(const Key('tsm-paired-slot')), findsOneWidget);
      await snap(tester, 'pairing', 'devicekey');
    });

    late TomSecretsMemberKey bob;
    late TomSecretsMemberKey carol;

    setUpAll(() async {
      bob = await TomSecretsMemberKey.generate();
      carol = await TomSecretsMemberKey.generate();
    });
    tearDownAll(() {
      bob.dispose();
      carol.dispose();
    });

    /// Unlocked, Sharing open (Alice's member key made), Bob and Carol
    /// in the directory.
    Future<FakeService> sharing(WidgetTester tester) async {
      final primary = await tester.runAsync(
        () => demoVault('primary', demoPassword, (f) {
          addEntry(
            f,
            'Servers/Box',
            password: 'demo-box-pw',
            fields: {'UserName': 'admin', 'URL': 'https://box.example.com'},
          );
        }),
      );
      final service = await unlocked(
        tester,
        service: FakeService([FakeStore('primary', demoPassword, primary!)]),
      );
      await go(tester, 'Sharing', 15);
      final s = session(tester);
      await tester.runAsync(() async {
        await s.setMemberName('Alice');
        await s.addMember(
          'Bob',
          bob.recipient,
          signingKey: tomSecretsSigningKeyId(
            (await tomSecretsMemberSigningKey(bob)).publicKey,
          ),
        );
        await s.addMember('Carol', carol.recipient);
      });
      await wait(tester, 5);
      return service;
    }

    /// The shared vault `crew` for Alice and Bob.
    Future<void> crew(WidgetTester tester) async {
      await tap(tester, find.byKey(const Key('tsm-shared-new')));
      await wait(tester, 2);
      await tester.enterText(
        find.byKey(const Key('tsm-shared-new-name')),
        'crew',
      );
      await tap(tester, find.byKey(const Key('tsm-shared-new-place')));
      await wait(tester, 2);
      await tap(tester, find.text('Beside my primary vault').last);
      await wait(tester, 2);
      await tap(
        tester,
        find.byKey(Key('tsm-shared-new-member-${bob.recipient.fingerprint}')),
      );
      await tester.pump();
      await tap(tester, find.byKey(const Key('tsm-shared-new-go')));
      await wait(tester, 15);
    }

    _shot('the member key', (tester) async {
      await sharing(tester);
      await snap(tester, 'sharing', 'memberkey');
    });

    _shot('the shared vaults', (tester) async {
      await sharing(tester);
      await crew(tester);
      await tap(tester, find.byKey(const Key('tsm-shared-crew')));
      await wait(tester, 10);
      await tester.pump(const Duration(seconds: 1));
      await scrollToTop(tester, find.byKey(const Key('tsm-shared-new')));
      await snap(tester, 'sharing', 'sharedvaults');
    });

    _shot('the relays', (tester) async {
      await sharing(tester);
      for (final r in [
        'github:al-the-bear/demo-vaults',
        'tsm:https://relay.example',
      ]) {
        await tap(tester, find.byKey(const Key('tsm-relay-add-text')));
        await tester.enterText(find.byKey(const Key('tsm-relay-add-text')), r);
        await tap(tester, find.byKey(const Key('tsm-relay-add')));
        await wait(tester, 2);
      }
      await scrollToTop(
        tester,
        find.byKey(const Key('tsm-relay-github:al-the-bear/demo-vaults')),
      );
      await snap(tester, 'relays', 'section');
    });

    _shot('sharing an entry', (tester) async {
      await sharing(tester);
      await crew(tester);
      await go(tester, 'Vaults', 5);
      final s = session(tester);
      s.toggleMarked(s.index.firstWhere((v) => v.title == 'Box').ref);
      await tester.pump();
      await tap(tester, find.byKey(const Key('tsm-share-marked')));
      await wait(tester, 2);
      expect(find.byKey(const Key('tsm-share-dialog')), findsOneWidget);
      await tap(
        tester,
        find.byKey(Key('tsm-share-member-${bob.recipient.fingerprint}')),
      );
      await tester.pump();
      await tap(tester, find.byKey(const Key('tsm-share-make')));
      await wait(tester, 15);
      expect(find.byKey(const Key('tsm-share-qr')), findsOneWidget);
      await snap(tester, 'share', 'dialog');
    });

    _shot('a share from the inbox', (tester) async {
      final service = await sharing(tester);
      await crew(tester);
      final s = session(tester);
      final alice = s.memberKeyRecipient!;
      final package = await tester.runAsync(
        () async => tomSecretsWriteShare(
          TomSecretsShare(
            created: DateTime.utc(2026, 11, 20),
            from: (name: 'Bob', fingerprint: bob.recipient.fingerprint),
            entries: [
              TomSecretsSharedEntry(
                fields: {
                  'Title': (value: 'Staging API key', protected: false),
                  'UserName': (value: 'demo-ci', protected: false),
                  'Password': (value: 'demo-staging-key', protected: true),
                },
              ),
            ],
          ),
          recipients: [alice],
          signer: await tomSecretsMemberSigningKey(bob),
        ),
      );
      final name = tomSecretsNewInboxName();
      service.inboxes['crew'] = {'${alice.fingerprint}/$name': package!};
      await tester.runAsync(s.checkInbox);
      await wait(tester, 5);
      expect(find.text('1 entry from Bob'), findsWidgets);
      await tap(tester, find.byKey(Key('tsm-inbox-open-$name')));
      await wait(tester, 2);
      expect(find.byKey(const Key('tsm-import-share-go')), findsOneWidget);
      await snap(tester, 'share', 'received');
    });
  });

  group('8 quick access, settings, status', () {
    _shot('quick access', (tester) async {
      final hotkeys = _Hotkeys();
      await unlocked(
        tester,
        service: FakeService(await tester.runAsync(_browserStores) ?? []),
        host: (s) => TomSecretsHost(
          service: FakeHost(s),
          preferences: TomSecretsMemoryPreferences(),
          breachCheck: _quietBreachCheck(),
          keyboard: _Keyboard(),
          hotkeys: hotkeys,
          window: _Window(),
          macOS: true,
        ),
      );
      hotkeys.registered['quick-access']!();
      await wait(tester, 4);
      expect(find.byKey(const Key('tsm-quick-access')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('tsm-quick-access-search')),
        'ma',
      );
      await tester.pump();
      await snap(tester, 'quickaccess', 'dialog');
    });

    _shot('the settings', (tester) async {
      await unlocked(tester, host: macHost);
      await go(tester, 'Settings');
      await snap(tester, 'settings', 'top');
    });

    _shot('the service this app uses, and the service on its own', (
      tester,
    ) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? []);
      final hosts = _Hosts(FakeHost(service), FakeHost(service));
      final preferences = TomSecretsMemoryPreferences();
      await tester.runAsync(
        () => preferences.write(
          TomSecretsServiceChoice.rememberedKey,
          TomSecretsServiceKind.inApp.name,
        ),
      );
      await pumpApp(
        tester,
        TomSecretsHost(
          service: hosts.inApp,
          serviceHosts: hosts,
          preferences: preferences,
          breachCheck: _quietBreachCheck(),
          serviceInstaller: const _Installer(),
        ),
      );
      await unlock(tester);
      await go(tester, 'Settings');
      await scrollToTop(tester, find.byKey(const Key('tsm-settings-cli')));
      expect(
        find.byKey(const Key('tsm-settings-service-install-state')),
        findsOneWidget,
      );
      await snap(tester, 'settings', 'service');
    });

    _shot('Settings › Unlock with a PIN', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..quickPinOn = true
        ..quickPin = _demoPin;
      await pumpApp(tester, macHost(service));
      await tester.enterText(find.byKey(const Key('tsm-unlock-pin')), _demoPin);
      await tester.pump();
      await tester.tap(find.byKey(const Key('tsm-unlock-with-pin')));
      await wait(tester, 10);
      await tester.pumpAndSettle();
      await go(tester, 'Settings');
      await scrollToTop(
        tester,
        find.byKey(const Key('tsm-settings-pin-state')),
      );
      await snap(tester, 'settings', 'unlock');
    });

    _shot('the integrations', (tester) async {
      final home = _scratch('integrations');
      final before = IOOverrides.current;
      IOOverrides.global = _DemoHome(home.path);
      addTearDown(() => IOOverrides.global = before);
      const tsm = '$_demoHome/Applications/Tom Secrets/bin/tsm';
      const browserHost =
          '$_demoHome/Applications/Tom Secrets/bin/tsm-browser-host';
      File(tsm)
        ..createSync(recursive: true)
        ..writeAsStringSync('demo');
      File(browserHost).writeAsStringSync('demo');
      Directory(
        TomSecretsBrowserHosts(
          home: _demoHome,
          hostExecutable: browserHost,
        ).profileFolder(TomSecretsBrowser.firefox),
      ).createSync(recursive: true);
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..agent = {'socket': '$_demoHome/.tsm/agent.sock'};
      await unlocked(
        tester,
        service: service,
        host: (s) => TomSecretsHost(
          service: FakeHost(s),
          preferences: TomSecretsMemoryPreferences(),
          breachCheck: _quietBreachCheck(),
          window: _Window(),
          integrationPaths: (
            home: _demoHome,
            tsmExecutable: tsm,
            browserHostExecutable: browserHost,
          ),
          windowsPasskeys: _WindowsPasskeys(),
        ),
      );
      await go(tester, 'Settings');
      await tap(tester, find.byKey(const Key('tsm-integration-ssh')));
      await wait(tester);
      await tap(tester, find.byKey(const Key('tsm-integration-aws')));
      await wait(tester);
      await tester.enterText(
        find.byKey(const Key('tsm-integration-aws-name')),
        'ci',
      );
      await tester.enterText(
        find.byKey(const Key('tsm-integration-aws-ref')),
        'team/Cloud/AWS ci',
      );
      await tester.tap(find.byKey(const Key('tsm-integration-aws-add')));
      await wait(tester);
      expect(
        find.byKey(const Key('tsm-integration-aws-profile-ci')),
        findsOneWidget,
      );
      await scrollToTop(
        tester,
        find.byKey(const Key('tsm-settings-integrations')),
      );
      await snap(tester, 'settings', 'integrations');
    });

    _shot('Password AutoFill', (tester) async {
      await unlocked(tester, host: (s) => macHost(s, autofill: _Autofill()));
      await go(tester, 'Settings');
      await scrollToTop(tester, find.byKey(const Key('tsm-settings-autofill')));
      await snap(tester, 'settings', 'autofill');
    });

    for (final (state, status) in [
      ('notadded', TomSecretsWindowsPasskeysStatus.notRegistered),
      ('off', TomSecretsWindowsPasskeysStatus.disabled),
      ('on', TomSecretsWindowsPasskeysStatus.enabled),
    ]) {
      _shot('Windows passkeys ($state)', (tester) async {
        await unlocked(
          tester,
          service: FakeService(await tester.runAsync(_passkeyStores) ?? []),
          host: (s) => windowsHost(s, _WindowsPasskeysAt(status)),
        );
        await go(tester, 'Settings');
        await scrollToTop(
          tester,
          find.byKey(const Key('tsm-settings-windows-passkeys')),
        );
        expect(
          find.byKey(
            Key(
              status == TomSecretsWindowsPasskeysStatus.notRegistered
                  ? 'tsm-windows-passkeys-register'
                  : 'tsm-windows-passkeys-unregister',
            ),
          ),
          findsOneWidget,
        );
        await snap(tester, 'settings', 'winpasskeys-$state');
      });
    }

    _shot('the status report', (tester) async {
      final service = FakeService(await tester.runAsync(demoStores) ?? [])
        ..links = [
          {
            'device': 'bigbeast',
            'role': 'host',
            'state': 'connected',
            'via': 'address',
          },
          {
            'device': 'server1',
            'role': 'approver',
            'state': 'connected',
            'via': 'relay',
          },
        ];
      await unlocked(tester, service: service);
      await go(tester, 'Status');
      await snap(tester, 'status', 'report');
    });
  });

  // The golden baseline before the text move (tsm_i18n1): every rail
  // screen scrolled through, the entry editor of each entry type, the
  // dialogs, the approval prompts of each kind, the overlay editor and the
  // gate screens, at 1280 x 800 and 1920 x 1080, light and dark. Written as
  // PNG files to `tom_secrets_build/golden_baseline/desktop/<size>-<theme>/`
  // with --update-goldens, or to the folder TSM_BASELINE_DIR names (the
  // compare tool, `tom_secrets_build/tool/compare_baseline.dart`).
  group('baseline', () {
    final baselineDir =
        Platform.environment['TSM_BASELINE_DIR'] ??
        '../tom_secrets_build/golden_baseline';
    final skip =
        _skip && (Platform.environment['TSM_BASELINE_DIR'] ?? '').isEmpty;

    void baseline(String description, WidgetTesterCallback body) =>
        testWidgets(description, body, skip: skip);

    /// The app over [service] at [size] in [theme], with the desktop's
    /// ports and a demo home for the integrations.
    Future<void> baselineApp(
      WidgetTester tester,
      Size size,
      Brightness theme,
      FakeHost host,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.platformBrightnessTestValue = theme;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final home = _scratch('baseline');
      final before = IOOverrides.current;
      IOOverrides.global = _DemoHome(home.path);
      addTearDown(() => IOOverrides.global = before);
      const tsm = '$_demoHome/Applications/Tom Secrets/bin/tsm';
      const browserHost =
          '$_demoHome/Applications/Tom Secrets/bin/tsm-browser-host';
      File(tsm)
        ..createSync(recursive: true)
        ..writeAsStringSync('demo');
      File(browserHost).writeAsStringSync('demo');
      await tester.pumpWidget(inPackage(() => const SizedBox()));
      await tester.pumpWidget(
        inPackage(
          () => RepaintBoundary(
            key: const Key('tsm-screenshot'),
            child: TomSecretsApp(
              host: TomSecretsHost(
                service: host,
                preferences: TomSecretsMemoryPreferences(),
                breachCheck: _quietBreachCheck(),
                qrSources: const _QrSources(),
                window: _Window(),
                captureGuard: _CaptureGuard(),
                windowsPasskeys: _WindowsPasskeys(),
                integrationPaths: (
                  home: _demoHome,
                  tsmExecutable: tsm,
                  browserHostExecutable: browserHost,
                ),
              ),
            ),
          ),
        ),
      );
      await wait(tester, 2);
    }

    Future<FakeService> baselineUnlocked(
      WidgetTester tester,
      Size size,
      Brightness theme, {
      FakeService? service,
    }) async {
      final s =
          service ??
          (FakeService(
            await tester.runAsync(() => _browserStores(fixedKeys: true)) ?? [],
          )..agent = {'socket': '$_demoHome/.tsm/agent.sock'});
      await baselineApp(tester, size, theme, FakeHost(s));
      await unlock(tester);
      return s;
    }

    /// Writes the screen as `<dir>/desktop/<variant>/<name>.png`.
    Future<void> keep(WidgetTester tester, String variant, String name) async {
      await wait(tester, 2);
      await tester.pumpAndSettle();
      for (final m in tester.stateList<ScaffoldMessengerState>(
        find.byType(ScaffoldMessenger),
      )) {
        m.clearSnackBars();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$variant $name');
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('tsm-screenshot')),
      );
      await tester.runAsync(
        () => tomSecretsWriteScreenshotPng(
          boundary,
          '$baselineDir/desktop/$variant/$name.png',
          1,
        ),
      );
    }

    /// Writes [name] page by page down the largest scrollable (under
    /// [scope]): `<name>-1`, `<name>-2`, ...
    Future<void> keepScrolled(
      WidgetTester tester,
      String variant,
      String name, {
      Finder? scope,
    }) async {
      final scrollables =
          (scope == null
                  ? find.byType(Scrollable)
                  : find.descendant(
                      of: scope,
                      matching: find.byType(Scrollable),
                    ))
              .evaluate()
              .where(
                (e) =>
                    ((e as StatefulElement).state as ScrollableState)
                        .position
                        .axis ==
                    Axis.vertical,
              )
              .toList()
            ..sort((a, b) {
              final sa = (a.renderObject! as RenderBox).size;
              final sb = (b.renderObject! as RenderBox).size;
              return (sb.width * sb.height).compareTo(sa.width * sa.height);
            });
      var page = 1;
      await keep(tester, variant, '$name-${page++}');
      final main = scrollables.firstOrNull;
      if (main == null) return;
      final position =
          ((main as StatefulElement).state as ScrollableState).position;
      for (
        var i = 0;
        i < 30 && position.pixels < position.maxScrollExtent;
        i++
      ) {
        position.jumpTo(
          (position.pixels + position.viewportDimension * 0.8).clamp(
            0,
            position.maxScrollExtent,
          ),
        );
        await tester.pumpAndSettle();
        await keep(tester, variant, '$name-${page++}');
      }
    }

    const screens = [
      'Vaults',
      'Environments',
      'Conflicts',
      'Clients',
      'Proposals',
      'Health',
      'Keys',
      'Pairing',
      'Sharing',
      'Import',
      'Settings',
      'Status',
    ];

    /// The entries of `_browserStores`, one per entry type the editor
    /// edits (the member key and member entries live in the hidden sharing
    /// group and have no editor of their own).
    const entries = {
      'login': 'Mail',
      'api-token': 'Bot',
      'note': 'Recovery codes',
      'ssh-key': 'Deploy key',
      'certificate': 'Web certificate',
      'pgp-key': 'Release signing',
    };

    String slug(String label) => label.toLowerCase().replaceAll(' ', '-');

    for (final size in const [Size(1280, 800), Size(1920, 1080)]) {
      for (final theme in Brightness.values) {
        final variant =
            '${size.width.toInt()}x${size.height.toInt()}-${theme.name}';

        baseline('$variant: every rail screen, scrolled through', (
          tester,
        ) async {
          await baselineUnlocked(tester, size, theme);
          for (final screen in screens) {
            await go(tester, screen);
            await keepScrolled(tester, variant, 'screen-${slug(screen)}');
          }
        });

        baseline('$variant: the entry editor of each entry type', (
          tester,
        ) async {
          await baselineUnlocked(tester, size, theme);
          await tester.tap(find.byTooltip('List'));
          await tester.pumpAndSettle();
          for (final MapEntry(key: type, value: title) in entries.entries) {
            final ref = session(tester).index
                .firstWhere((v) => v.title == title)
                .ref;
            await tap(tester, find.byKey(Key('tsm-entry-$ref')));
            await tester.pumpAndSettle();
            await keepScrolled(
              tester,
              variant,
              'entry-$type',
              scope: find.byKey(const Key('tsm-entry-editor')),
            );
          }
        });

        baseline('$variant: the dialogs', (tester) async {
          await baselineUnlocked(tester, size, theme);
          final context = tester.element(find.byType(TomSecretsMainShell));
          final s = context.read<TomSecretsSession>();
          final mail = s.index.firstWhere((e) => e.title == 'Mail').ref;
          final dialogs = <String, void Function()>{
            'new-vault': () => unawaited(tomSecretsShowNewVaultDialog(context)),
            'export': () => unawaited(
              tomSecretsShowExportDialog(context, store: 'primary'),
            ),
            'rotate': () =>
                unawaited(tomSecretsShowRotateDialog(context, 'primary')),
            'share': () =>
                unawaited(tomSecretsShowShareDialog(context, [mail])),
            'import-share': () =>
                unawaited(tomSecretsShowImportShareDialog(context)),
            'renew-token': () => unawaited(
              tomSecretsShowRenewTokenDialog(context, 'demo-owner/demo-vault'),
            ),
            'set-pin': () => unawaited(tomSecretsSetPinDialog(context)),
            'remove-vault': () =>
                unawaited(tomSecretsRemoveVaultDialog(context, s.vaults.last)),
            'open-vault': () =>
                unawaited(tomSecretsUnlockStoreDialog(context, 'team')),
          };
          for (final MapEntry(key: name, value: open) in dialogs.entries) {
            open();
            await tester.pumpAndSettle();
            await wait(tester, 2);
            final dialog = find.byType(Dialog);
            expect(dialog, findsWidgets, reason: name);
            await keepScrolled(
              tester,
              variant,
              'dialog-$name',
              scope: dialog.first,
            );
            Navigator.of(tester.element(dialog.first)).pop();
            await tester.pumpAndSettle();
          }
        });

        baseline('$variant: the approval prompts of each kind', (tester) async {
          final key = (await tester.runAsync(
            () => TomSecretsSlotKeyPair.fromSecret(List.filled(32, 5)),
          ))!.publicKey;
          final prompts = <String, Map<String, Object?>>{
            'program': _prompt('a-1'),
            'development': {
              ..._prompt('a-2'),
              'identity': {
                'kind': 'script',
                'exe': '/usr/bin/python3',
                'interpreter': '/usr/bin/python3',
                'script': '/home/demo/work/demo-app/manage.py',
                'args': ['runserver'],
                'cwd': '/home/demo/work/demo-app',
                'parent': {'exe': '/bin/zsh'},
              },
              'refs': ['dev/Db/Local'],
              'resolved': [
                {'store': 'dev', 'path': 'Db/Local', 'kind': 'login'},
              ],
              'development': [
                'injection-variables',
                'folder-pin',
                'folder-decision',
              ],
            },
            'passkey': {
              'approvalId': 'a-4',
              'host': 'demo-host',
              'identity': {
                'kind': 'exe',
                'exe': '/opt/tsm/bin/tsm-browser-host',
                'args': const <String>[],
                'cwd': '/',
                'parent': {'exe': '/usr/bin/firefox'},
              },
              'refs': const <String>[],
              'resolved': const <Object>[],
              'confirmOnly': true,
              'url': 'https://shop.example.com/signup',
              'passkeyCreate': {
                'rpId': 'shop.example.com',
                'userName': 'demo-user@example.com',
                'url': 'https://shop.example.com/signup',
              },
            },
            'helper': {
              'approvalId': 'a-5',
              'host': 'demo-host',
              'helper': true,
              'identity': {
                'kind': 'exe',
                'exe': '/opt/tsm/bin/tsm',
                'args': ['credential', 'get'],
                'cwd': '/home/demo/work/demo-app',
                'parent': {
                  'exe': '/usr/bin/git',
                  'parent': {'exe': '/bin/zsh'},
                },
              },
              'refs': ['primary/~01', 'primary/~02'],
              'resolved': [
                {
                  'store': 'primary',
                  'path': 'Code/Git personal',
                  'kind': 'login',
                },
                {'store': 'primary', 'path': 'Code/Git work', 'kind': 'login'},
              ],
              'pick': [
                {
                  'entryId': 'primary/~01',
                  'title': 'Git personal',
                  'userName': 'demo-user',
                  'matchedUrl': 'https://git.example.com',
                },
                {
                  'entryId': 'primary/~02',
                  'title': 'Git work',
                  'userName': 'demo-work',
                  'matchedUrl': 'https://git.example.com/work',
                },
              ],
              'url': 'https://git.example.com/',
            },
            'browser': {
              'approvalId': 'a-6',
              'host': 'demo-host',
              'identity': {
                'kind': 'exe',
                'exe': '/opt/tsm/bin/tsm-browser-host',
                'args': [
                  'chrome-extension://lcejninmlbnhfnpedlgjjfeelhbgmach/',
                ],
                'cwd': '/',
                'parent': {'exe': '/opt/google/chrome/chrome'},
                'browserExtension': 'chromium:lcejninmlbnhfnpedlgjjfeelhbgmach',
              },
              'refs': ['primary/~01'],
              'resolved': [
                {'store': 'primary', 'path': 'Web/Mail', 'kind': 'login'},
              ],
              'url': 'https://mail.example.com/login',
              'browser': true,
            },
          };
          for (final MapEntry(key: name, value: prompt) in prompts.entries) {
            final service = await baselineUnlocked(tester, size, theme);
            service.ask(prompt);
            await wait(tester);
            expect(
              find.byKey(const Key('tsm-approval-prompt')),
              findsOneWidget,
              reason: name,
            );
            await keep(tester, variant, 'prompt-$name');
          }
          // Another device asks to approve a device change.
          final service = await baselineUnlocked(tester, size, theme);
          service.emit({
            'op': 'devicechange_needed',
            'approvalId': 'bigbeast/dc-1',
            'host': 'bigbeast',
            'change': {
              'id': 'dc-1',
              'action': 'slot',
              'outerKey': key.toBase64(),
              'device': 'laptop',
              'preparedBy': 'bigbeast',
              'created': '2026-11-30T12:00:00Z',
            },
          });
          await wait(tester);
          await keep(tester, variant, 'prompt-devicechange');
        });

        baseline('$variant: the overlay editor', (tester) async {
          final demo = (await tester.runAsync(systemStores))!;
          await baselineUnlocked(
            tester,
            size,
            theme,
            service: FakeService(demo.stores, unserved: [demo.staging]),
          );
          await tester.tap(find.byTooltip('List'));
          await tester.pumpAndSettle();
          final stripe = session(tester).index.firstWhere(
            (v) => v.title == 'Stripe' && v.ref.store == 'primary',
          );
          await tester.tap(find.byKey(Key('tsm-entry-${stripe.ref}')));
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.byKey(const Key('tsm-open-overlays')),
            200,
            scrollable: find
                .descendant(
                  of: find.byKey(const Key('tsm-entry-editor')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tap(tester, find.byKey(const Key('tsm-open-overlays')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('tsm-overlay-matrix')), findsOneWidget);
          await keep(tester, variant, 'overlay-editor');
        });

        baseline('$variant: the gate screens', (tester) async {
          final service = FakeService(
            await tester.runAsync(() => _browserStores(fixedKeys: true)) ?? [],
          );
          await baselineApp(tester, size, theme, FakeHost(service));
          await keep(tester, variant, 'gate-unlock');
          await baselineApp(
            tester,
            size,
            theme,
            FakeHost(service)..claimNeeded = true,
          );
          await keep(tester, variant, 'gate-take-over');
          await baselineApp(
            tester,
            size,
            theme,
            FakeHost(service, running: false),
          );
          await keep(tester, variant, 'gate-not-running');
        });
      }
    }
  });
}

/// The desktop's QR sources, so the entry editor shows "Read a QR code…".
final class _QrSources implements TomSecretsQrSources {
  const _QrSources();

  @override
  bool get canCaptureScreen => true;

  @override
  Future<TomSecretsQrImage?> clipboardImage() async => null;

  @override
  Future<TomSecretsQrImage?> captureScreen() async => null;
}
