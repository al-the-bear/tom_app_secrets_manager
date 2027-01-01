import 'package:test/test.dart';
import 'package:tom_secrets_build/src/deb_container.dart';

void main() {
  group('secretsDebContainerArch', () {
    test('follows the host without the variable', () {
      expect(secretsDebContainerArch('macos-arm64', environment: {}), 'arm64');
      expect(secretsDebContainerArch('linux-x64', environment: {}), 'amd64');
      expect(secretsDebContainerArch('windows-x64', environment: {}), 'amd64');
    });

    test('takes TSM_DEB_ARCH', () {
      expect(
        secretsDebContainerArch(
          'macos-arm64',
          environment: {secretsDebArchVariable: 'amd64'},
        ),
        'amd64',
      );
    });

    test('refuses another architecture', () {
      expect(
        () => secretsDebContainerArch(
          'linux-x64',
          environment: {secretsDebArchVariable: 'riscv64'},
        ),
        throwsArgumentError,
      );
    });
  });

  test('the container mounts the trees read only and the output writable', () {
    final c = secretsDebContainerStart(
      name: 'n',
      image: secretsDebBuildImage('arm64'),
      arch: 'arm64',
      app: '/a',
      manager: '/m',
      clients: '/c',
      outDir: '/o',
      workingDirectory: '/w',
    );
    expect(c.executable, 'docker');
    expect(c.arguments, containsAllInOrder(['--platform', 'linux/arm64']));
    expect(
      c.arguments,
      containsAll([
        '/a:/mnt/app:ro',
        '/m:/mnt/manager:ro',
        '/c:/mnt/clients:ro',
        '/o:$secretsDebContainerOut',
        'tom-secrets-deb-build:arm64',
      ]),
    );
  });

  test('the copy in leaves build output out and inits each repository', () {
    final script = secretsDebCopyInScript();
    for (final name in secretsDebContainerTrees.values) {
      expect(script, contains('git -C /src/$name init -q'));
    }
    for (final e in secretsDebCopyExcludes) {
      expect(script, contains("--exclude='$e'"));
    }
  });

  test('the copy out hands the files to the host user', () {
    expect(
      secretsDebCopyOutScript('0.1.2', owner: '501:20'),
      allOf(contains('release/0.1.2/deb/.'), contains('chown -R 501:20')),
    );
    expect(secretsDebCopyOutScript('0.1.2'), isNot(contains('chown')));
  });
}
