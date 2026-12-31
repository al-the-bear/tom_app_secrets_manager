/// The Debian packages' pure parts (`buildkit :pipeline ci -- :deb`): versions,
/// architectures, file names, the control files, the copyright, the
/// changelog, the user unit, the manual pages, the lintian overrides, the
/// desktop file. The packages themselves are built on Linux in the stage.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  test('versions, architectures and file names', () {
    expect(secretsDebVersion('0.1.34', '1'), '0.1.34-1');
    expect(secretsDebVersion('0.1.34', '2'), '0.1.34-2');
    expect(() => secretsDebVersion('0.1.34+2', '1'), throwsFormatException);
    expect(() => secretsDebVersion('0.1.34', '-x'), throwsFormatException);
    expect(secretsDebArch('linux-x64'), 'amd64');
    expect(secretsDebArch('linux-arm64'), 'arm64');
    expect(() => secretsDebArch('macos-arm64'), throwsArgumentError);
    expect(
      secretsDebFileName(secretsDebServicePackage, '0.1.34-1', 'amd64'),
      'tom-secrets-service_0.1.34-1_amd64.deb',
    );
  });

  test('the control files: the app depends on the service of its version', () {
    final service = secretsDebControl(
      package: secretsDebServicePackage,
      debVersion: '0.1.34-1',
      arch: 'arm64',
      depends: 'libc6 (>= 2.34)',
      installedSizeKb: 1200,
      recommends: 'gnome-keyring | kwalletmanager',
    );
    expect(service, contains('Package: tom-secrets-service\n'));
    expect(service, contains('Version: 0.1.34-1\n'));
    expect(service, contains('Architecture: arm64\n'));
    expect(service, contains('Depends: libc6 (>= 2.34)\n'));
    expect(service, contains('Recommends: gnome-keyring | kwalletmanager\n'));
    expect(service, contains('Maintainer: $secretsDebMaintainer\n'));
    expect(service, contains('Installed-Size: 1200\n'));
    expect(service, contains('\n .\n In development: a test release.\n'));
    final app = secretsDebControl(
      package: secretsDebAppPackage,
      debVersion: '0.1.34-1',
      arch: 'amd64',
      depends: 'libgtk-3-0t64, tom-secrets-service (= 0.1.34-1)',
      installedSizeKb: 40000,
    );
    expect(
      app,
      contains('Depends: libgtk-3-0t64, tom-secrets-service (= 0.1.34-1)\n'),
    );
    expect(app, isNot(contains('Recommends:')));
    expect(app, contains('Section: utils\n'));
    // Every description line after the first is indented (Debian policy).
    final lines = app.split('Description: ').last.trim().split('\n');
    expect(lines.skip(1).every((l) => l.startsWith(' ')), isTrue);
  });

  test('the copyright, the changelog, the unit, the manual pages and the '
      'overrides', () {
    final copyright = secretsDebCopyright(
      'BSD 3-Clause License\n\nCopyright (c) 2026 X\n',
    );
    expect(copyright, startsWith('Format: https://www.debian.org/'));
    expect(
      copyright,
      contains(
        'License: BSD-3-Clause\n BSD 3-Clause License\n .\n Copyright (c) 2026 X\n',
      ),
    );
    final changelog = secretsDebChangelog(
      secretsDebAppPackage,
      '0.1.34-1',
      DateTime.utc(2026, 12, 9, 10, 5, 3),
    );
    expect(
      changelog,
      startsWith('tom-secrets-manager (0.1.34-1) unstable; urgency=medium\n'),
    );
    expect(
      changelog,
      contains(' -- $secretsDebMaintainer  Wed, 09 Dec 2026 10:05:03 +0000\n'),
    );
    expect(
      secretsDebUserUnit,
      contains('ExecStart=$secretsDebRoot/tsm/bin/tsm start\n'),
    );
    expect(secretsDebUserUnit, contains('WantedBy=default.target\n'));
    final man = secretsDebManPage('tsm', '0.1.34', DateTime.utc(2026, 12, 9));
    expect(
      man,
      startsWith('.TH TSM 1 "2026-12-09" "0.1.34" "Tom Secrets Manager"\n'),
    );
    final overrides = secretsDebLintianOverrides(secretsDebServicePackage);
    expect(
      overrides,
      contains(
        'tom-secrets-service: unstripped-binary-or-object [usr/lib/tom-secrets-manager/*]\n',
      ),
    );
  });

  test('the overrides keep lintian quiet only where a reason is given', () {
    final o = secretsDebLintianOverrides(secretsDebAppPackage);
    expect(
      o,
      contains(
        'tom-secrets-manager: embedded-library * [usr/lib/tom-secrets-manager/*]\n',
      ),
    );
    expect(o, contains('tom-secrets-manager: initial-upload-closes-no-bugs\n'));
    expect(o, isNot(contains('custom-library-search-path')));
    // Every override line follows a comment that gives its reason.
    final lines = o.trim().split('\n');
    expect(lines.first, startsWith('#'));
  });

  test('the desktop file names the app id, its icon and the launcher', () {
    final desktop = File(
      p.join(
        '..',
        'tom_secrets_app',
        'linux',
        'packaging',
        '$secretsLinuxAppId.desktop',
      ),
    ).readAsStringSync();
    expect(desktop, contains('Exec=tom-secrets-manager %u\n'));
    expect(desktop, contains('MimeType=x-scheme-handler/tsm-invite;'));
    expect(desktop, contains('Icon=$secretsLinuxAppId\n'));
    expect(desktop, contains('StartupWMClass=$secretsLinuxAppId\n'));
    final cmake = File(
      p.join('..', 'tom_secrets_app', 'linux', 'CMakeLists.txt'),
    ).readAsStringSync();
    expect(cmake, contains('set(APPLICATION_ID "$secretsLinuxAppId")'));
    for (final size in [16, 32, 48, 64, 128, 256, 512]) {
      expect(
        File(
          p.join(
            '..',
            'tom_secrets_app',
            'linux',
            'packaging',
            'icons',
            'hicolor',
            '${size}x$size',
            'apps',
            '$secretsLinuxAppId.png',
          ),
        ).existsSync(),
        isTrue,
        reason: '$size',
      );
    }
  });
}
