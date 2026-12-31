/// tool/image_cleanup.sh against a fake `docker` that records its calls: an
/// image build removes the images it replaces by name, never by a prune,
/// and leaves alone what it keeps, `latest`, and an image still tagged
/// elsewhere.
@TestOn('mac-os || linux')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  late Directory tmp;
  late String log;
  final helper = p.absolute('tool', 'image_cleanup.sh');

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
    final bin = Directory(p.join(tmp.path, 'bin'))..createSync();
    File(p.join(bin.path, 'docker'))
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
    Process.runSync('chmod', ['+x', p.join(bin.path, 'docker')]);
  }

  ProcessResult run(String script) => Process.runSync(
    'bash',
    ['-c', '. "$helper"; $script'],
    environment: {
      'PATH': '${p.join(tmp.path, 'bin')}:${Platform.environment['PATH']}',
    },
  );

  List<String> calls() =>
      File(log).existsSync() ? File(log).readAsLinesSync() : const <String>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tsm_image_cleanup_');
    log = p.join(tmp.path, 'docker.log');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('tsm_drop_other_tags removes the other versions by name, keeps the '
      'kept tags, latest and untagged images', () {
    fakeDocker(tags: ['0.30.0', '0.29.0', '0.28.1', 'latest', '<none>']);
    final r = run('tsm_drop_other_tags tom_secrets_relay 0.30.0');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final rmi = calls().where((c) => c.startsWith('rmi')).toList();
    expect(rmi, [
      'rmi tom_secrets_relay:0.29.0',
      'rmi tom_secrets_relay:0.28.1',
    ]);
    expect(calls().where((c) => c.contains('prune')), isEmpty);
    expect(
      calls().where((c) => c.startsWith('rmi') && c.split(' ').contains('-f')),
      isEmpty,
    );
  });

  test('tsm_drop_replaced removes the image a rebuild replaced, by id', () {
    fakeDocker(ids: {'tom-secrets-deb-build:arm64': 'sha256:new'});
    final r = run('tsm_drop_replaced sha256:old tom-secrets-deb-build:arm64');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(calls().where((c) => c.startsWith('rmi')), ['rmi sha256:old']);
  });

  test('tsm_drop_replaced keeps it when the build gave the same image, '
      'when there was none, and when another name still tags it', () {
    fakeDocker(
      ids: {'img:a': 'sha256:same'},
      repoTags: {'sha256:old': 'other:1'},
    );
    expect(run('tsm_drop_replaced sha256:same img:a').exitCode, 0);
    expect(run('tsm_drop_replaced "" img:a').exitCode, 0);
    expect(run('tsm_drop_replaced sha256:old img:a').exitCode, 0);
    expect(calls().where((c) => c.startsWith('rmi')), isEmpty);
  });

  test('the relay stage removes the other versions under both names', () {
    fakeDocker(tags: ['0.30.0', '0.29.0']);
    final command = secretsReplacedRelayImages('0.30.0', p.absolute('.'));
    expect(command.executable, 'bash');
    final r = Process.runSync(
      command.executable,
      command.arguments,
      workingDirectory: command.workingDirectory,
      environment: {
        'PATH': '${p.join(tmp.path, 'bin')}:${Platform.environment['PATH']}',
      },
    );
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(calls().where((c) => c.startsWith('rmi')), [
      'rmi tom_secrets_relay:0.29.0',
      'rmi $secretsServerImageRepository:0.29.0',
    ]);
  });
}
