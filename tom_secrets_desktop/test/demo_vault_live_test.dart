// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// "Try the demo vault" against the real GitHub and the real service (store
// publishing, D8): the token read from the public vault, a demo vault of
// the user's own written into al-the-bear/tom_tsm_demo_vault, the machine
// set up with it by the First run, the service started in this process,
// unlocked with the public password, the vault served from GitHub; then
// left ("Leave the demo vault"): the setup moved aside and a vault of the
// user's own set up by a new First run. Runs
// only with TSM_LIVE_DEMO_VAULT=1 (it writes to the public repository);
// the vault it writes is deleted again.
@TestOn('vm')
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show TomSecretsBootstrap, TomSecretsService, TomSecretsServiceConfig;
import 'package:tom_core_storage/settings.dart' show TomInMemorySecretStore;
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart'
    show tomSecretsBootstrapOf, tomSecretsSetDemoAside;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';
import 'support/active_idle.dart';

void main() {
  final live = Platform.environment['TSM_LIVE_DEMO_VAULT'] == '1';

  test(
    'the token from the public vault, an own demo vault written, set '
    'up, unlocked and served from GitHub',
    () async {
      final token = await tomSecretsDemoVaultToken();
      final own = await tomSecretsCreateDemoVault(
        token: token,
        device: 'live-test',
      );
      final locator =
          TomSecretsVaultLocator.parse(own) as TomSecretsGitHubLocator;
      addTearDown(() => _delete(locator, token));
      expect(tomSecretsIsDemoVault(own), isTrue);

      final dir = Directory.systemTemp.createTempSync('tsmdemo');
      addTearDown(() => dir.deleteSync(recursive: true));
      final staged = TomSecretsStagedSecretStore(available: () async => true);
      final firstRun = TomSecretsFirstRun(
        dataDirectory: '${dir.path}/data',
        keychain: staged,
      );
      final check = await firstRun.checkGitHub(
        owner: locator.owner,
        repository: locator.repository,
        token: token,
      );
      expect(check.defaultBranch, 'main');
      await firstRun.run(
        TomSecretsFirstRunSetup(
          primary: locator,
          create: false,
          masterPassword: tomSecretsDemoVaultPassword,
          githubToken: token,
          deviceKey: TomSecretsDeviceKeyMode.keyfile,
          host: 'live-test',
        ),
      );
      final transport = Platform.isWindows
          ? TomSecretsTransport.tcp
          : TomSecretsTransport.unix;
      final adminKey = tomSecretsRandomBytes();
      final service = await TomSecretsService.launch(
        TomSecretsServiceConfig(
          idleSource: const ActiveUserIdle(),
          runtime: TomSecretsRuntime('${dir.path}/run', transport: transport),
          bootstrap: await TomSecretsBootstrap.read(firstRun.bootstrapPath),
          adminKey: adminKey,
          keychain: TomInMemorySecretStore(),
        ),
      );
      addTearDown(service.stop);
      TomSecretsServiceTrust.fallbackIdentity = TomSecretsIdentityTrust(
        pins: TomSecretsMemoryPins(),
        crypto: const TomSecretsPqcIdentityCrypto(),
        pinOnFirstUse: true,
      );
      final admin = await TomSecretsAdminClient.connect(
        TomSecretsRuntime('${dir.path}/run', transport: transport),
        adminKey,
      );
      addTearDown(admin.close);
      await admin.request('keychain.take', {'secrets': staged.entries});
      await admin.unlock(tomSecretsDemoVaultPassword);
      final status = await admin.request('status');
      expect(status['locked'], isFalse);
      final store = (status['stores'] as List).cast<Map>().single;
      expect(store['state'], 'current');
      expect(store['source'], 'github');

      // "Leave the demo vault": the service stopped, the setup moved aside,
      // and the First run sets a vault of the user's own up there.
      await admin.close();
      await service.stop();
      final data = '${dir.path}/data';
      final aside = await tomSecretsSetDemoAside(dataDirectory: data);
      expect(File('$aside/bootstrap.yaml').existsSync(), isTrue);
      expect(File(firstRun.bootstrapPath).existsSync(), isFalse);
      final own2 = TomSecretsFirstRun(
        dataDirectory: data,
        keychain: TomSecretsStagedSecretStore(available: () async => true),
      );
      final result = await own2.run(
        TomSecretsFirstRunSetup(
          primary: TomSecretsVaultLocator.parse(
            'file:${dir.path}/own/primary.kdbx',
          ),
          create: true,
          masterPassword: 'live-own-demo-pw',
          deviceKey: TomSecretsDeviceKeyMode.keyfile,
          host: 'live-test',
        ),
      );
      expect(result.created, isTrue);
      expect(tomSecretsBootstrapOf(data).primary, startsWith('file:'));
    },
    skip: live
        ? false
        : 'TSM_LIVE_DEMO_VAULT=1 writes to the public demo '
              'repository',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

/// Deletes the demo vault the test wrote.
Future<void> _delete(TomSecretsGitHubLocator locator, String token) async {
  final url = Uri.parse(
    'https://api.github.com/repos/${locator.repositorySlug}/contents/'
    '${locator.path}',
  );
  final headers = {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
  };
  final got = await http.get(url, headers: headers);
  final sha = (jsonDecode(got.body) as Map)['sha'];
  if (sha is! String) return;
  await http.delete(
    url,
    headers: headers,
    body: jsonEncode({'message': 'live test: removed', 'sha': sha}),
  );
}
