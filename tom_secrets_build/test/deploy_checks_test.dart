import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('tsm_deploy_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the Compose run: the kit copied, the .env of this run, the tokens '
      'made, the per-address limits raised', () {
    final kit = Directory(p.join(tmp.path, 'kit'))..createSync();
    for (final f in secretsComposeKitFiles) {
      File(p.join(kit.path, f)).writeAsStringSync(
        f.endsWith('.yaml') &&
                f != 'docker-compose.yml' &&
                f != 'docker-compose.minio.yml'
            ? 'relay:\n  tokens:\n    team: $secretsKitTokenPlaceholder\n'
            : 'services: {}\n',
      );
    }
    final work = p.join(tmp.path, 'work');
    final lines = secretsWriteComposeRun(
      kit: kit.path,
      work: work,
      image: 'ghcr.io/x/server:1.2.3',
      port: 4100,
      relayPort: 4101,
      random: Random(1),
    );
    final env = File(p.join(work, '.env')).readAsStringSync();
    expect(env, contains('TSM_SERVER_IMAGE=ghcr.io/x/server:1.2.3\n'));
    expect(env, contains('TSM_PORT=4100\n'));
    expect(env, contains('TSM_RELAY_PORT=4101\n'));
    expect(env, matches(RegExp(r'TSM_MINIO_USER=tsmsmoke[0-9a-f]{8}\n')));
    expect(env, matches(RegExp(r'TSM_MINIO_PASSWORD=[0-9a-f]{48}\n')));
    for (final f in ['server.yaml', 'server.object.yaml', 'relay.yaml']) {
      final text = File(p.join(work, f)).readAsStringSync();
      expect(text, isNot(contains(secretsKitTokenPlaceholder)), reason: f);
      expect(text, matches(RegExp(r'team: [0-9a-f]{48}')), reason: f);
    }
    expect(
      File(p.join(work, 'server.object.yaml')).readAsStringSync(),
      startsWith('relay:\n  dos: {perSecond: 1000,'),
    );
    expect(
      File(p.join(work, 'server.yaml')).readAsStringSync(),
      isNot(contains('dos:')),
    );
    expect(lines.join('\n'), isNot(contains(RegExp('[0-9a-f]{24}'))));
  });

  test('the plain manifests: the header and the rendering, one newline', () {
    expect(
      secretsPlainManifests('---\nkind: Service\n\n'),
      '$secretsPlainManifestsHeader---\nkind: Service\n',
    );
    final committed = File(
      p.join(
        '..',
        'tom_secrets_relay',
        'deploy',
        'kubernetes',
        'tom-secrets-server.yaml',
      ),
    );
    if (committed.existsSync()) {
      expect(
        committed.readAsStringSync(),
        startsWith(secretsPlainManifestsHeader),
      );
    }
  });

  test('the update path: every expectation and two grace periods', () {
    final good = [
      ...secretsUpdatePathExpectations,
      'terminationGracePeriodSeconds: 30',
      'terminationGracePeriodSeconds: 30',
    ].join('\n');
    expect(secretsUpdatePathProblems(good), isEmpty);
    expect(secretsUpdatePathProblems(good.replaceFirst('sleep 5', '')), [
      'the update path lacks: sleep 5',
    ]);
    expect(
      secretsUpdatePathProblems(
        good.replaceFirst('terminationGracePeriodSeconds: 30', ''),
      ),
      ['a grace period of 30 s on both'],
    );
  });

  test('the chart values of a :helm run and the owner key', () {
    final values = secretsHelmRunValues(
      'ghcr.io/al-the-bear/tom-secrets-server:0.29.0',
      'age1owner',
      Random(2),
    );
    expect(
      values,
      startsWith(
        'image: {repository: ghcr.io/al-the-bear/tom-secrets-server, '
        'tag: "0.29.0", pullPolicy: Never}\n',
      ),
    );
    expect(values, contains('owner: {publicKey: "age1owner"}'));
    expect(values, matches(RegExp(r'tokens: \{smoke: "[0-9a-f]{48}"\}')));
    expect(secretsOwnerPublicKey('x\npublic key  age1abc\n'), 'age1abc');
    expect(secretsOwnerPublicKey('nothing'), isNull);
  });

  test('the kind configurations and containerd\'s registry host', () {
    expect(secretsNodeKindConfig('/s'), contains('hostPath: /s'));
    expect(
      secretsNodeKindConfig('/s'),
      contains('config_path = "/etc/containerd/certs.d"'),
    );
    final update = secretsNodeUpdateKindConfig('/u');
    expect('role: worker'.allMatches(update), hasLength(3));
    expect(update, contains('{hostPath: /u, containerPath: /u}'));
    expect(
      secretsContainerdRegistryHost('reg:5000'),
      "mkdir -p '/etc/containerd/certs.d/reg:5000' && "
      "printf '[host.\"http://reg:5000\"]\\n' > "
      "'/etc/containerd/certs.d/reg:5000/hosts.toml'",
    );
  });

  test('settings: the variable, else the default', () {
    expect(secretsSetting('X', 'd', {}), 'd');
    expect(secretsSetting('X', 'd', {'X': ' v '}), 'v');
    expect(secretsRandomHex(4, Random(3)), hasLength(8));
  });

  test('waiting for /ready and a free port', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      r.response
        ..statusCode = r.uri.path == '/ready' ? 200 : 404
        ..write('ok');
      await r.response.close();
    });
    expect(await secretsWaitReady('http://127.0.0.1:${server.port}'), 'ok');
    await server.close(force: true);
    expect(await secretsFreePort(), greaterThan(0));
  });
}
