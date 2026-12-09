// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop pieces that need no window: the device's preferences file, the capture guard per platform, the tray icon
/// assets.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('tsmd'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the preferences are kept in a file of their own', () async {
    final file = File('${dir.path}/app-preferences.json');
    final prefs = await TomSecretsFilePreferences.open(file);
    expect(prefs.read('view.layout'), isNull);
    await prefs.write('view.layout', 'list');
    final again = await TomSecretsFilePreferences.open(file);
    expect(again.read('view.layout'), 'list');
    await again.write('view.layout', null);
    expect(
      (await TomSecretsFilePreferences.open(file)).read('view.layout'),
      isNull,
    );
    file.writeAsStringSync('not json');
    expect((await TomSecretsFilePreferences.open(file)).read('x'), isNull);
  });

  test('the capture guard: macOS and Windows through the channel, Linux '
      'cannot', () async {
    final calls = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(tomSecretsCaptureChannel, (call) async {
          calls.add(call.arguments);
          return true;
        });
    final mac = TomSecretsPlatformCaptureGuard(operatingSystem: 'macos');
    expect(mac.supported, isTrue);
    expect(await mac.setExcluded(true), isTrue);
    expect(await mac.setExcluded(false), isTrue);
    expect(calls, [true, false]);
    final linux = TomSecretsPlatformCaptureGuard(operatingSystem: 'linux');
    expect(linux.supported, isFalse);
    expect(await linux.setExcluded(true), isFalse);
    expect(calls, hasLength(2));
  });

  test('a capture call the platform does not answer is not done', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          tomSecretsCaptureChannel,
          (call) async => throw PlatformException(code: 'x'),
        );
    final windows = TomSecretsPlatformCaptureGuard(operatingSystem: 'windows');
    expect(await windows.setExcluded(true), isFalse);
  });

  test('every tray icon is an asset of the package', () {
    for (final state in TomSecretsTrayState.values) {
      final path = tomSecretsTrayIcon(state);
      expect(path, startsWith('packages/tom_secrets_desktop/assets/tray/'));
      final file = File(path.replaceFirst('packages/tom_secrets_desktop/', ''));
      expect(file.existsSync(), isTrue, reason: path);
    }
  });

  test('start at login on Linux: an XDG autostart entry starting the app '
      'hidden, written and removed', () async {
    final item = TomSecretsDesktopLoginItem(
      appName: 'Tom Secrets Manager',
      appPath: '/opt/tsm/tom_secrets_app',
      operatingSystem: 'linux',
      environment: {'XDG_CONFIG_HOME': dir.path},
    );
    expect(await item.isEnabled(), isFalse);
    await item.setEnabled(true);
    final entry = File('${dir.path}/autostart/Tom Secrets Manager.desktop');
    expect(
      entry.readAsStringSync(),
      contains('Exec="/opt/tsm/tom_secrets_app" --hidden'),
    );
    expect(await item.isEnabled(), isTrue);
    await item.setEnabled(false);
    expect(entry.existsSync(), isFalse);
    expect(await item.isEnabled(), isFalse);
  });

  test(
    'the session channel: screenLocked and sleep as events; the OS '
    'unlock is Touch ID on macOS, Windows Hello on Windows, none on Linux',
    () async {
      final events = TomSecretsDesktopSessionEvents();
      final seen = <TomSecretsSessionEvent>[];
      final sub = events.events.listen(seen.add);
      for (final e in ['screenLocked', 'sleep', 'unknown']) {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              tomSecretsSessionChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('event', e),
              ),
              (_) {},
            );
      }
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, [
        TomSecretsSessionEvent.screenLocked,
        TomSecretsSessionEvent.sleep,
      ]);
      expect(
        tomSecretsDesktopOsUnlock(operatingSystem: 'macos')!.label,
        'Touch ID',
      );
      expect(
        tomSecretsDesktopOsUnlock(operatingSystem: 'windows')!.label,
        'Windows Hello',
      );
      expect(tomSecretsDesktopOsUnlock(operatingSystem: 'linux'), isNull);
    },
  );
}
