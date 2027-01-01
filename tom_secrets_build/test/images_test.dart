/// The image helpers (lib/src/images.dart) against a fake `docker` that
/// records its calls: an image build removes the images it replaces by
/// name, never by a prune, and leaves alone what it keeps, `latest`, and an
/// image still tagged elsewhere; the build contexts, the enclave's record
/// and its checks.
@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  late Directory tmp;
  late String log;
  late String docker;

  /// A fake docker: `image ls <repo>` prints [tags], `image inspect` prints
  /// [ids] by reference and [repoTags] by id; every call is logged.
  void fakeDocker({
    List<String> tags = const [],
    Map<String, String> ids = const {},
    Map<String, String> repoTags = const {},
  }) {
    final cases = StringBuffer();
    for (final e in ids.entries) {
      cases.writeln('    "${e.key}") echo "${e.value}" ;;');
    }
    final tagCases = StringBuffer();
    for (final e in repoTags.entries) {
      tagCases.writeln('    "${e.key}") echo "${e.value}" ;;');
    }
    docker = p.join(tmp.path, 'docker');
    File(docker)
      ..writeAsStringSync('''#!/bin/bash
echo "\$*" >> "$log"
case "\$1 \$2" in
  "image ls") printf '%s\\n' ${tags.map((t) => "'$t'").join(' ')} ;;
  "image inspect")
    ref="\${@: -1}"
    if [ "\$4" = '{{.Id}}' ]; then
      case "\$ref" in
$cases        *) exit 1 ;;
      esac
    else
      case "\$ref" in
$tagCases        *) echo "" ;;
      esac
    fi ;;
esac
exit 0
''')
      ..createSync();
    Process.runSync('chmod', ['+x', docker]);
  }

  List<String> calls() =>
      File(log).existsSync() ? File(log).readAsLinesSync() : const <String>[];
  List<String> removals() => calls().where((c) => c.startsWith('rmi')).toList();

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tsm_images_');
    log = p.join(tmp.path, 'docker.log');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('secretsDropOtherTags removes the other versions by name, keeps the '
      'kept tags, latest and untagged images', () {
    fakeDocker(tags: ['0.30.0', '0.29.0', '0.28.1', 'latest', '<none>']);
    final lines = secretsDropOtherTags('tom_secrets_relay', [
      '0.30.0',
    ], docker: docker);
    expect(removals(), [
      'rmi tom_secrets_relay:0.29.0',
      'rmi tom_secrets_relay:0.28.1',
    ]);
    expect(lines, hasLength(2));
    expect(calls().where((c) => c.contains('prune')), isEmpty);
    expect(removals().where((c) => c.split(' ').contains('-f')), isEmpty);
  });

  test('secretsDropReplacedImage removes the image a rebuild replaced, by '
      'id', () {
    fakeDocker(ids: {'tom-secrets-deb-build:arm64': 'sha256:new'});
    final line = secretsDropReplacedImage(
      'sha256:old',
      'tom-secrets-deb-build:arm64',
      docker: docker,
    );
    expect(removals(), ['rmi sha256:old']);
    expect(line, contains('tom-secrets-deb-build:arm64'));
  });

  test('secretsDropReplacedImage keeps it when the build gave the same '
      'image, when there was none, and when another name still tags it', () {
    fakeDocker(
      ids: {'img:a': 'sha256:same'},
      repoTags: {'sha256:old': 'other:1'},
    );
    expect(
      secretsDropReplacedImage('sha256:same', 'img:a', docker: docker),
      isNull,
    );
    expect(secretsDropReplacedImage(null, 'img:a', docker: docker), isNull);
    expect(secretsDropReplacedImage('', 'img:a', docker: docker), isNull);
    expect(
      secretsDropReplacedImage('sha256:old', 'img:a', docker: docker),
      isNull,
    );
    expect(removals(), isEmpty);
  });

  test('secretsImageId: the id, or null when there is none', () {
    fakeDocker(ids: {'img:a': 'sha256:abc'});
    expect(secretsImageId('img:a', docker: docker), 'sha256:abc');
    expect(secretsImageId('img:b', docker: docker), isNull);
  });

  test('the relay stage removes the other versions under both names', () {
    fakeDocker(tags: ['0.30.0', '0.29.0']);
    secretsReplacedRelayImages('0.30.0', docker: docker);
    expect(removals(), [
      'rmi tom_secrets_relay:0.29.0',
      'rmi $secretsServerImageRepository:0.29.0',
    ]);
  });

  test('a build context takes the tracked and new files, not test/, doc/ '
      'and example/, nor ignored ones, with their modes', () {
    final pkg = Directory(p.join(tmp.path, 'pkg'))..createSync();
    void write(String f, [String mode = '644']) {
      File(p.join(pkg.path, f))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(f);
      Process.runSync('chmod', [mode, p.join(pkg.path, f)]);
    }

    write('pubspec.yaml');
    write('lib/a.dart');
    write('bin/run.sh', '755');
    write('test/a_test.dart');
    write('doc/a.md');
    write('example/a.dart');
    write('.gitignore');
    write('build/out.txt');
    File(p.join(pkg.path, '.gitignore')).writeAsStringSync('build/\n');
    Process.runSync('git', ['init', '-q'], workingDirectory: pkg.path);
    Process.runSync('git', [
      'add',
      'pubspec.yaml',
      'lib',
    ], workingDirectory: pkg.path);
    final node = Directory(p.join(tmp.path, 'node'))..createSync();
    File(p.join(node.path, 'Dockerfile')).writeAsStringSync('FROM x');
    final context = p.join(tmp.path, 'context');
    Directory(context).createSync();
    File(p.join(context, 'stale')).writeAsStringSync('old');

    secretsWriteImageContext(
      context,
      packages: {'pkg': pkg.path},
      folders: {'node': node.path},
    );
    final files = [
      for (final e in Directory(context).listSync(recursive: true))
        if (e is File) p.relative(e.path, from: context),
    ]..sort();
    expect(files, [
      'node/Dockerfile',
      'pkg/.gitignore',
      'pkg/bin/run.sh',
      'pkg/lib/a.dart',
      'pkg/pubspec.yaml',
    ]);
    expect(
      File(p.join(context, 'pkg', 'bin', 'run.sh')).statSync().modeString(),
      'rwxr-xr-x',
    );
  });

  test('the enclave record: the PCRs by number in lower case, keys sorted, '
      'and SHA256SUMS over the EIF and the record', () {
    final out = tmp.path;
    File(p.join(out, 'e.eif')).writeAsStringSync('eif');
    final record = secretsWriteEnclaveRecord(
      measurements: {
        'HashAlgorithm': 'Sha384 { ... }',
        'PCR0': 'AA',
        'PCR8': 'BB',
        'PCR1': 'cc',
      },
      out: out,
      eif: 'e.eif',
      version: '0.1.0',
      arch: 'arm64',
    );
    final eifSum = sha256.convert(utf8.encode('eif')).toString();
    final json = File(p.join(out, 'enclave.pcrs.json')).readAsStringSync();
    expect(json, '''{
  "arch": "arm64",
  "eif": "e.eif",
  "eifSha256": "$eifSum",
  "hashAlgorithm": "Sha384 { ... }",
  "pcrs": {
    "0": "aa",
    "1": "cc",
    "8": "bb"
  },
  "version": "0.1.0"
}
''');
    expect(
      File(p.join(out, 'SHA256SUMS')).readAsStringSync(),
      '$eifSum  e.eif\n'
      '${sha256.convert(utf8.encode(json))}  enclave.pcrs.json\n',
    );
    expect(
      secretsDescribeProblems({
        'Measurements': {'PCR0': 'AA', 'PCR1': 'CC', 'PCR8': 'bb'},
        'IsSigned': true,
        'SignatureCheck': true,
      }, record),
      isEmpty,
    );
    expect(
      secretsDescribeProblems({
        'Measurements': {'PCR0': 'AB', 'PCR1': 'CC', 'PCR8': 'bb'},
        'IsSigned': true,
        'SignatureCheck': false,
      }, record),
      hasLength(2),
    );
  });

  test('two builds are reproducible when PCR0 to PCR2 and PCR8 agree', () {
    final a = {'PCR0': 'a', 'PCR1': 'b', 'PCR2': 'c', 'PCR8': 'd', 'PCR3': 'x'};
    expect(secretsPcrDifferences(a, {...a, 'PCR3': 'y'}), isEmpty);
    expect(secretsPcrDifferences(a, {...a, 'PCR2': 'z'}), ['PCR2: c / z']);
  });

  test('the architectures: Docker\'s and nitro-cli\'s names', () {
    expect(secretsHostDockerArch(Abi.macosArm64), 'arm64');
    expect(secretsHostDockerArch(Abi.linuxX64), 'amd64');
    expect(secretsEnclaveArch(Abi.linuxArm64), 'arm64');
    expect(secretsEnclaveArch(Abi.linuxX64), 'x86_64');
  });

  test('the signing key is made once and never replaced', () async {
    final dir = p.join(tmp.path, 'enclave');
    final made = await secretsMakeEnclaveSigningKey(dir);
    expect(made, contains('the enclave signing key'));
    final key = File(p.join(dir, 'key.pem'));
    final before = key.readAsStringSync();
    expect(key.statSync().modeString(), 'rw-------');
    expect(Directory(dir).statSync().modeString(), 'rwx------');
    expect(await secretsMakeEnclaveSigningKey(dir), contains('kept'));
    expect(key.readAsStringSync(), before);
  });
}
