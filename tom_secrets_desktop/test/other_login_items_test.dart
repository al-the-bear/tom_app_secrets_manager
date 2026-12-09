// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The login items of the product's other builds (part-app, "Tray and menu
/// bar"): found in the user's Background Task Management records on macOS
/// (the product's bundle ids at another path; an older build switched off
/// in System Settings, a build that knows --remove-login-item started with
/// it), in the autostart entry naming another executable on Linux. Demo
/// paths only.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

const _installedApp = '/Applications/Tom Secrets Manager.app';
const _oldBuild =
    '/Users/demo/al_the_bear_old/tom_secrets_app/build/macos/Build/Products/'
    'Release/tom_secrets_app.app';
const _newerBuild = '/Users/demo/Builds/Tom Secrets Manager.app';

/// A `sfltool dumpbtm` with the user's block (501) holding the installed
/// app, an old build of the old bundle id, a newer build, another app; and
/// another user's block with the product too.
String _dump() => '''
========================
 Records for UID 0 : FFFFEEEE-DDDD-CCCC-BBBB-AAAA00000000
========================

 Items:

 #1:
                 UUID: 1
                 Name: tom_secrets_app
           Identifier: 2.com.althebear.tomSecretsApp
                  URL: file:///Users/root/elsewhere/tom_secrets_app.app/
    Bundle Identifier: com.althebear.tomSecretsApp

========================
 Records for UID 501 : 729E1309-0917-4267-A188-5D25B414AF9D
========================

 Items:

 #1:
                 UUID: 2
                 Name: Tom Secrets Manager
           Identifier: 2.de.kyaw.tomSecretsApp
                  URL: file:///Applications/Tom%20Secrets%20Manager.app/
    Bundle Identifier: de.kyaw.tomSecretsApp

 #2:
                 UUID: 3
                 Name: tom_secrets_app
          Disposition: [enabled, allowed, visible, notified] (0xb)
           Identifier: 2.com.althebear.tomSecretsApp
                  URL: file://$_oldBuild/
    Bundle Identifier: com.althebear.tomSecretsApp

 #3:
                 UUID: 4
                 Name: Tom Secrets Manager
           Identifier: 2.de.kyaw.tomSecretsApp
                  URL: file:///Users/demo/Builds/Tom%20Secrets%20Manager.app/
    Bundle Identifier: de.kyaw.tomSecretsApp

 #4:
                 UUID: 5
                 Name: Other
                  URL: file:///Applications/Other.app/
    Bundle Identifier: com.example.other

========================
 Records for UID 502 : 411BB151-1307-4EFC-A537-617925EC2C61
========================

 Items:

 #1:
                  URL: file:///Users/someone/tom_secrets_app.app/
    Bundle Identifier: com.althebear.tomSecretsApp
''';

void main() {
  test('the dump: the user\'s block only, each item\'s path and bundle id',
      () {
    final items = tomSecretsParseLoginItems(_dump(), uid: 501);
    expect(items, [
      (path: _installedApp, bundleId: 'de.kyaw.tomSecretsApp'),
      (path: _oldBuild, bundleId: 'com.althebear.tomSecretsApp'),
      (path: _newerBuild, bundleId: 'de.kyaw.tomSecretsApp'),
      (path: '/Applications/Other.app', bundleId: 'com.example.other'),
    ]);
    expect(tomSecretsParseLoginItems(_dump()), hasLength(6));
  });

  test('versions: dotted numbers, a suffix ignored', () {
    expect(tomSecretsVersionAtLeast('0.1.36', '0.1.36'), isTrue);
    expect(tomSecretsVersionAtLeast('0.1.40+2', '0.1.36'), isTrue);
    expect(tomSecretsVersionAtLeast('0.2.0', '0.1.36'), isTrue);
    expect(tomSecretsVersionAtLeast('0.1.33', '0.1.36'), isFalse);
    expect(tomSecretsVersionAtLeast('0.1', '0.1.36'), isFalse);
  });

  group('macOS', () {
    late List<List<String>> ran;
    late bool newerRemoved;

    TomSecretsOtherLoginItems items() => TomSecretsOtherLoginItems(
      appName: 'Tom Secrets Manager',
      ownPath: '$_installedApp/Contents/MacOS/Tom Secrets Manager',
      operatingSystem: 'macos',
      uid: 501,
      run: (executable, arguments) async {
        ran.add([executable, ...arguments]);
        String out = '';
        if (executable == 'sfltool') {
          out = newerRemoved
              ? _dump().replaceAll(
                  'URL: file:///Users/demo/Builds/Tom%20Secrets%20Manager.app/',
                  'URL: file:///gone/',
                )
              : _dump();
        } else if (executable == 'plutil') {
          final plist = arguments.last;
          final key = arguments[1];
          if (plist.startsWith(_oldBuild)) {
            out = {'CFBundleShortVersionString': '0.1.33'}[key] ?? '';
          } else if (plist.startsWith(_newerBuild)) {
            out = {
                  'CFBundleShortVersionString': '0.1.37',
                  'CFBundleExecutable': 'Tom Secrets Manager',
                }[key] ??
                '';
          }
        } else if (executable.endsWith('/Contents/MacOS/Tom Secrets Manager') &&
            arguments.single == tomSecretsRemoveLoginItemArgument) {
          newerRemoved = true;
        }
        // plutil fails for a key the bundle does not have.
        final failed = executable == 'plutil' && out.isEmpty;
        return ProcessResult(0, failed ? 1 : 0, out, '');
      },
    );

    setUp(() {
      ran = [];
      newerRemoved = false;
    });

    test('the product\'s other builds are found, this one and other apps not; '
        'a build before --remove-login-item is for System Settings', () async {
      final found = await items().find();
      expect(found, [
        const TomSecretsStaleLoginItem(
          path: _oldBuild,
          version: '0.1.33',
          removable: false,
        ),
        const TomSecretsStaleLoginItem(path: _newerBuild, version: '0.1.37'),
      ]);
    });

    test('a build that knows it is started with --remove-login-item and is '
        'gone then; an older one is not started; Login Items is opened',
        () async {
      final login = items();
      final found = await login.find();
      expect(await login.remove(found.first), isFalse);
      expect(
        ran.where((r) => r.first.contains(_oldBuild)),
        isEmpty,
        reason: 'an older build would just start',
      );
      expect(await login.remove(found.last), isTrue);
      expect(
        ran,
        contains(
          equals([
            '$_newerBuild/Contents/MacOS/Tom Secrets Manager',
            tomSecretsRemoveLoginItemArgument,
          ]),
        ),
      );
      expect(await login.openSettings(), isTrue);
      expect(ran.last, [
        'open',
        'x-apple.systempreferences:com.apple.LoginItems-Settings.extension',
      ]);
    });
  });

  group('Linux', () {
    late Directory home;

    setUp(() => home = Directory.systemTemp.createTempSync('tsmhome'));
    tearDown(() => home.deleteSync(recursive: true));

    TomSecretsOtherLoginItems items(String own) => TomSecretsOtherLoginItems(
      appName: 'Tom Secrets Manager',
      ownPath: own,
      operatingSystem: 'linux',
      environment: {'HOME': home.path},
    );

    test('the autostart entry of another executable is offered and removed; '
        'this one\'s is not offered', () async {
      final old = TomSecretsDesktopLoginItem(
        appName: 'Tom Secrets Manager',
        appPath: '/home/demo/old-build/tom_secrets_app',
        operatingSystem: 'linux',
        environment: {'HOME': home.path},
      );
      await old.setEnabled(true);
      final login = items('/opt/tom-secrets-manager/tom_secrets_app');
      final found = await login.find();
      expect(found, [
        const TomSecretsStaleLoginItem(
          path: '/home/demo/old-build/tom_secrets_app',
        ),
      ]);
      expect(await login.remove(found.single), isTrue);
      expect(await login.find(), isEmpty);
      expect(await old.isEnabled(), isFalse);
      expect(await login.openSettings(), isFalse);

      await old.setEnabled(true);
      expect(
        await items('/home/demo/old-build/tom_secrets_app').find(),
        isEmpty,
        reason: 'its own entry',
      );
    });
  });
}
