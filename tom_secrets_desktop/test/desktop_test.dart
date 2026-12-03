// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop pieces that need no window: one instance per user, the
/// device's preferences file, the capture guard per platform, the tray icon
/// assets.
library;

import 'dart:convert';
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

  test('a second launch brings the first one to the front and ends', () async {
    final port = File('${dir.path}/app.port');
    final activated = <String?>[];
    final first = await TomSecretsSingleInstance.claim(
      port,
      onActivate: activated.add,
    );
    expect(first, isNotNull);
    final second = await TomSecretsSingleInstance.claim(
      port,
      onActivate: (_) => fail('the second instance is not the one'),
    );
    expect(second, isNull);
    // A launch from the browser host names the entry to show.
    final third = await TomSecretsSingleInstance.claim(
      port,
      onActivate: (_) => fail('the third instance is not the one'),
      entry: 'team/~0123456789abcdef0123456789abcdef',
    );
    expect(third, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(activated, [null, 'team/~0123456789abcdef0123456789abcdef']);
    await first!.close();
    expect(port.existsSync(), isFalse);
    final after = await TomSecretsSingleInstance.claim(
      port,
      onActivate: (_) {},
    );
    expect(after, isNotNull, reason: 'the first one is gone');
    await after!.close();
  });

  test('the channel is the user\'s alone: app.port holds a token only the '
      'data directory protects; a stranger without it neither raises the '
      'window nor names an entry; whatever answers on a stale port does not '
      'stop the start (tsm_vuln6)', () async {
    final port = File('${dir.path}/app.port');
    final activated = <String?>[];
    final first = await TomSecretsSingleInstance.claim(
      port,
      onActivate: activated.add,
    );
    addTearDown(() => first?.close());
    final fields = port.readAsStringSync().trim().split(' ');
    expect(fields, hasLength(2), reason: 'the port and the token');
    if (!Platform.isWindows) {
      expect(port.statSync().mode & 0x1ff, 0x180);
    }
    // A stranger who reads the port but not the token.
    Future<List<String>> talk(List<String> lines) async {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        int.parse(fields.first),
      );
      for (final l in lines) {
        s.writeln(l);
      }
      await s.flush();
      final got = await s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList()
          .timeout(const Duration(seconds: 5));
      s.destroy();
      return got;
    }

    expect(await talk(['activate']), isEmpty);
    expect(await talk(['activate team/~0123']), isEmpty);
    final answered = await talk(['hello abc', 'activate forged team/~0123']);
    expect(answered.single, startsWith('server '));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(activated, isEmpty);
    await first!.close();

    // A stale app.port naming a port someone else answers on, with any
    // token: the launch becomes the instance.
    final squatter = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(squatter.close);
    squatter.listen((s) {
      s.writeln('server forged nonce');
      s.writeln('ok');
    });
    port.writeAsStringSync('${squatter.port} some-token\n');
    final instance = await TomSecretsSingleInstance.claim(
      port,
      onActivate: (_) {},
    );
    expect(instance, isNotNull);
    expect(port.readAsStringSync(), isNot(contains('${squatter.port} ')));
    await instance!.close();
  });

  test('a stale port file does not stop the start', () async {
    final port = File('${dir.path}/app.port')..writeAsStringSync('1\n');
    final instance = await TomSecretsSingleInstance.claim(
      port,
      onActivate: (_) {},
    );
    expect(instance, isNotNull);
    await instance!.close();
  });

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
