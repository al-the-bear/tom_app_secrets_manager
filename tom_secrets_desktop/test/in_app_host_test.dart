// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's own service (protocol.md 6.7) through the desktop's hosts: the
/// real service started as the app's child process, which opens no
/// endpoint; attaching again answers its one channel; its identity pinned
/// from its status line; closing the channel ends it. The kinds offered and
/// whether the machine is set up. Demo keys only.
@TestOn('mac-os || linux')
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart'
    show KdbxArgon2, KdbxArgon2Type;
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show tomSecretsProcessInfo;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

const _password = 'primary-demo-pw';

void main() {
  late Directory dir;
  late Map<String, String> env;
  late TomSecretsDesktopServiceHost machine;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('tsm_in_app');
    final primary = tomSecretsNewVault(
      tomSecretsVaultCredentials(password: _password),
      'primary',
      argon2: const KdbxArgon2(
        type: KdbxArgon2Type.argon2id,
        memory: 19 << 20,
        iterations: 2,
      ),
    );
    File('${dir.path}/primary.kdbx').writeAsBytesSync(await primary.save());
    Directory('${dir.path}/data').createSync();
    File('${dir.path}/data/bootstrap.yaml').writeAsStringSync(
      'primary: file:${dir.path}/primary.kdbx\n'
      'device_key: keyfile\n'
      'identity_key: file\n'
      'runtime_dir: ${dir.path}/run\n'
      'host: demo-host\n'
      // This test process is the app here.
      'admin_executables:\n'
      '  - "${tomSecretsProcessInfo(pid)!.exe}"\n',
    );
    // The service of the package this test depends on, run from its
    // source: the test process starts it, as the app starts its own.
    final dart = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/dart';
    final script = File('${dir.path}/tom_secrets_service')
      ..writeAsStringSync(
        '#!/bin/sh\n'
        'cd "${Directory.current.path}"\n'
        'exec "$dart" run tom_secrets_service:tom_secrets_service\n',
      );
    Process.runSync('chmod', ['755', script.path]);
    env = {
      ...Platform.environment,
      'TSM_RUNTIME_DIR': '${dir.path}/run',
      'TSM_DATA_DIR': '${dir.path}/data',
      'TSM_SERVICE': script.path,
      'TSM_CONFIG_DIR': '${dir.path}/config',
    };
    machine = inPackage(() => TomSecretsDesktopServiceHost(environment: env));
  });

  tearDown(() {
    // The app's own service kept its items for this data directory in the
    // login keychain (macOS): removed with it.
    tomSecretsDeleteDataDirectoryKeychainItems('${dir.path}/data');
    dir.deleteSync(recursive: true);
  });

  test('the kinds: the app\'s own service first; a machine with a bootstrap '
      'is set up', () async {
    final hosts = TomSecretsDesktopServiceHosts(machine);
    expect(hosts.kinds, [
      TomSecretsServiceKind.inApp,
      TomSecretsServiceKind.local,
    ]);
    expect(await hosts.isSetUp(), isTrue);
    expect(hosts.hostFor(TomSecretsServiceKind.local), same(machine));
    File('${dir.path}/data/bootstrap.yaml').deleteSync();
    expect(await hosts.isSetUp(), isFalse);
    expect(await hosts.inApp.start(), isA<TomSecretsNotSetUp>());
  });

  test(
    'started as the app\'s child: no endpoint, the identity pinned, the '
    'same channel again, unlocked over it; closing it ends the service',
    () async {
      final host = TomSecretsDesktopServiceHosts(machine).inApp;
      final attached = await host.start();
      expect(attached, isA<TomSecretsAttached>(), reason: '$attached');
      final channel = (attached as TomSecretsAttached).channel;
      final runtime = machine.runtime;
      expect(await runtime.inAppRunning(), isTrue);
      expect(File(runtime.infoFile).existsSync(), isFalse);
      expect(File(runtime.adminSocket).existsSync(), isFalse);

      final status = await channel.request('status');
      expect(status['inApp'], isTrue);
      final words = (status['identity'] as Map)['words'];
      final pinned = await tomSecretsPinsFor(
        machine.pins,
        machine.identityTrust.host,
        runtime.directory,
      );
      expect(pinned.single.source, TomSecretsPinSource.start);
      expect(tomSecretsIdentityWords(pinned.single.key), words);

      final again = await host.attach();
      expect((again as TomSecretsAttached).channel, same(channel));

      await channel.request('unlock', {'password': _password});
      expect((await channel.request('status'))['locked'], isFalse);

      await channel.close();
      for (var i = 0; i < 100 && await runtime.inAppRunning(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await runtime.inAppRunning(), isFalse);
    },
  );

  test('the self-check takes the app\'s own service, not TSM_SERVICE, and '
      'names one it cannot find', () async {
    final missing = await inPackage(
      () => tomSecretsCheckInAppService(
        '${dir.path}/data',
        environment: {...env, 'TSM_SERVICE': '${dir.path}/ignored'},
      ),
    );
    expect(missing['started'], isFalse);
    expect(missing['answer'], contains('No service executable'));
  });
}
