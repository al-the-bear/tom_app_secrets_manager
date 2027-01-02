// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Invitation links opened by the OS (protocol.md 6.19): the link found
/// among the arguments; a plain Linux install's handler entry written once
/// and made the default with xdg-mime; nothing written where the install
/// registers the scheme (the deb, an MSIX package); the macOS channel's
/// links, taken at the start and pushed later. Demo data only.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';

const _link =
    'tsm-invite:https://tsm.example.org/inv1?k=abcdefghijklmnop#demo-secret';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the link among the arguments', () {
    expect(tomSecretsInviteLinkArgument(['--hidden', _link]), _link);
    expect(tomSecretsInviteLinkArgument(['--hidden']), isNull);
    const entry = 'tsm-entry:team/~00112233445566778899aabbccddeeff';
    expect(tomSecretsEntryLinkArgument(['--hidden', _link, entry]), entry);
    expect(tomSecretsEntryLinkArgument([_link]), isNull);
  });

  test('Linux, a plain install: the handler entry written and made the '
      'default once; the deb and an MSIX package register it themselves', () async {
    final dir = Directory.systemTemp.createTempSync('tsm_links');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ran = <List<String>>[];
    TomSecretsLinkRegistration registration(String path) =>
        TomSecretsLinkRegistration(
          appId: 'de.kyaw.tomSecretsApp',
          appPath: path,
          operatingSystem: 'linux',
          environment: {'HOME': dir.path},
          run: (cmd, args) async {
            ran.add([cmd, ...args]);
            return ProcessResult(0, 0, '', '');
          },
        );
    final plain = registration('/home/demo/tsm/tom_secrets_app');
    expect(await plain.ensure(), isTrue);
    final entry = File(
      '${dir.path}/.local/share/applications/de.kyaw.tomSecretsApp-links.desktop',
    ).readAsStringSync();
    expect(entry, contains('Exec="/home/demo/tsm/tom_secrets_app" %u'));
    expect(
      entry,
      contains(
        'MimeType=x-scheme-handler/tsm-invite;x-scheme-handler/tsm-entry;',
      ),
    );
    expect(ran, [
      [
        'xdg-mime',
        'default',
        'de.kyaw.tomSecretsApp-links.desktop',
        'x-scheme-handler/tsm-invite',
        'x-scheme-handler/tsm-entry',
      ],
    ]);
    expect(await plain.ensure(), isFalse, reason: 'already registered');
    expect(ran, hasLength(1));
    expect(
      await registration('/usr/lib/tom-secrets-manager/tom_secrets_app')
          .ensure(),
      isFalse,
    );
    final msix = TomSecretsLinkRegistration(
      appId: 'de.kyaw.tomSecretsApp',
      appPath: r'C:\Program Files\WindowsApps\PeterKyaw\tom_secrets_app.exe',
      operatingSystem: 'windows',
    );
    expect(msix.registeredByInstall, isTrue);
    expect(
      TomSecretsLinkRegistration(
        appId: 'x',
        appPath: r'C:\Users\demo\tsm\tom_secrets_app.exe',
        operatingSystem: 'windows',
      ).windowsCommand,
      r'"C:\Users\demo\tsm\tom_secrets_app.exe" "%1"',
    );
  });

  test(
    'macOS: the links that came before are taken, later ones pushed',
    () async {
      const channel = MethodChannel('test/links');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'take') return [_link];
        return null;
      });
      final got = <String>[];
      await TomSecretsDesktopLinks.listen(
        got.add,
        operatingSystem: 'macos',
        channel: channel,
      );
      expect(got, [_link]);
      await messenger.handlePlatformMessage(
        'test/links',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('link', 'tsm-invite:https://tsm.example.org/inv2?k=x#y'),
        ),
        (_) {},
      );
      expect(got, hasLength(2));
      // Elsewhere the link is the argument: nothing is asked.
      final others = <String>[];
      await TomSecretsDesktopLinks.listen(others.add, operatingSystem: 'linux');
      expect(others, isEmpty);
    },
  );
}
