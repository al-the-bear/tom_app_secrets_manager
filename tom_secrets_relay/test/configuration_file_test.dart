// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The relay's configuration read as the executable reads it: a YAML file
// installed as the server's configuration resources, `tom_core_server`'s
// keys at the top, the relay's under `relay:`, arguments laid over them.

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

void main() {
  setUpAll(RelayHarness.initialise);

  test('the relay section of a configuration file', () async {
    final dir = await Directory.systemTemp.createTemp('relay_config');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/relay.yaml')
      ..writeAsStringSync('''
port: 47955
relay:
  mode: open
  tokens:
    team-a: team-a-token-0123456789
  allow: [10.0.0.0/8]
  storage: ${dir.path}/data
  dos:
    perSecond: 3
    blockHours: [1, 2]
  mailbox:
    maxExpiryDays: 7
''');
    tomSecretsRelayInstallConfiguration(TomYaml.loadYamlFile(file.path));
    addTearDown(() => tomSecretsRelayInstallConfiguration({}));
    final configuration = TomSecretsRelayServerConfiguration(['port=47956']);
    expect(configuration.port, 47956, reason: 'an argument wins');
    final relay = configuration.relaySettings;
    expect(relay.mode, TomSecretsRelayMode.open);
    expect(relay.tokenName('team-a-token-0123456789'), 'team-a');
    expect(relay.allow, ['10.0.0.0/8']);
    expect(relay.storageDirectory, '${dir.path}/data');
    expect(relay.requestsPerSecond, 3);
    expect(relay.blockDuration(2), const Duration(hours: 2));
    expect(relay.maxExpiry, const Duration(days: 7));
    // The relay's sections and its `config=` are no unknown settings of the
    // server's configuration (a start with one would be refused).
    expect(
      configuration.unknownSettings(
        configurationFile: TomServerConfigResourceProvider.getServerConfig()
            .resources
            .cast<String, dynamic>(),
        commandLine: const ['config=relay.yaml', 'port=47956'],
      ),
      isEmpty,
    );
  });

  test('relay.example.yaml reads, its examples commented out', () {
    tomSecretsRelayInstallConfiguration(
      TomYaml.loadYamlFile('relay.example.yaml'),
    );
    addTearDown(() => tomSecretsRelayInstallConfiguration({}));
    final configuration = TomSecretsRelayServerConfiguration(const []);
    expect(configuration.storeSettings.kms, isNull);
    expect(configuration.storeSettings.ownerKeys, isNull);
    expect(configuration.storeSettings.object, isNull);
  });

  test('owner keys with a threshold and keys.kms (protocol.md 6.26)', () async {
    final dir = await Directory.systemTemp.createTemp('relay_config');
    addTearDown(() => dir.delete(recursive: true));
    final a = base64.encode(List.filled(1984, 1));
    final b = base64.encode(List.filled(1984, 2));
    final file = File('${dir.path}/relay.yaml')
      ..writeAsStringSync('''
owner:
  keys:
    - label: operator
      publicKey: $a
    - label: client
      publicKey: $b
  threshold: 2
keys:
  kms: gcp:projects/acme/locations/europe-west3/keyRings/tsm/cryptoKeys/server
  kmsEndpoint: https://cloudkms.googleapis.com/
''');
    tomSecretsRelayInstallConfiguration(TomYaml.loadYamlFile(file.path));
    addTearDown(() => tomSecretsRelayInstallConfiguration({}));
    final store = TomSecretsRelayServerConfiguration(const []).storeSettings;
    expect(store.ownerKeys!.threshold, 2);
    expect(store.ownerKeys!.keys.map((k) => k.label), ['operator', 'client']);
    expect(store.kms!.provider, TomSecretsKmsProvider.gcp);
    expect(store.kms!.endpoint, Uri.parse('https://cloudkms.googleapis.com/'));
    expect(
      () => TomSecretsStoreConfig.fromMaps(
        owner: {
          'keys': [
            {'label': 'operator', 'publicKey': a},
          ],
          'threshold': 2,
        },
      ),
      throwsA(
        isA<TomSecretsRelayConfigException>().having(
          (e) => e.key,
          'key',
          'owner.threshold',
        ),
      ),
    );
  });

  test('without a file every relay default holds', () {
    tomSecretsRelayInstallConfiguration({});
    final configuration = TomSecretsRelayServerConfiguration([]);
    expect(configuration.port, tomSecretsRelayDefaultPort);
    expect(configuration.relaySettings.mode, TomSecretsRelayMode.token);
    expect(configuration.noSsl, isTrue);
  });
}
