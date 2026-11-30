/// The standalone rules on a fixture repository: a path dependency that
/// leaves the repository, a `pubspec_overrides.yaml`, a workspace path in a
/// document; what stays inside the repository passes.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';
import 'package:tom_secrets_testkit/tom_secrets_testkit.dart';

void main() {
  test('the three rules, and what passes them', () {
    final root = secretsScratchDir('standalone');
    // Its pubspecs would be analysed with the package.
    addTearDown(() => root.deleteSync(recursive: true));
    secretsWriteFile(root, 'repo/a/pubspec.yaml', '''
name: a
dependencies:
  b:
    path: ../b
  other:
    path: ../../elsewhere/other
  hosted: ^1.0.0
dev_dependencies:
  tool:
    path: ../../tool
''');
    secretsWriteFile(root, 'repo/b/pubspec.yaml', 'name: b\n');
    secretsWriteFile(root, 'repo/b/pubspec_overrides.yaml', 'x: 1\n');
    secretsWriteFile(
      root,
      'repo/README.md',
      'Build it.\nSee _ai/quests/x for the design.\n',
    );
    secretsWriteFile(root, 'repo/doc/ok.md', 'my_ai/ is not a marker\n');
    secretsWriteFile(root, 'repo/a/lib/x.png', '_ai/ in a binary');
    final problems = secretsStandaloneProblems(
      role: 'apps',
      root: '${root.path}/repo',
      files: [
        'a/pubspec.yaml',
        'b/pubspec.yaml',
        'b/pubspec_overrides.yaml',
        'README.md',
        'doc/ok.md',
        'a/lib/x.png',
      ],
    );
    expect(problems.keys, {
      'apps:a/pubspec.yaml',
      'apps:b/pubspec_overrides.yaml',
      'apps:README.md',
    });
    expect(problems['apps:a/pubspec.yaml'], [
      'other (../../elsewhere/other) by path from outside the repository',
      'tool (../../tool) by path from outside the repository',
    ]);
    expect(problems['apps:b/pubspec_overrides.yaml'], [
      'a pubspec_overrides.yaml',
    ]);
    expect(problems['apps:README.md'], [
      'line 2 names the workspace\'s AI state folder',
    ]);
  });

  test('every exception names its todo or its reason', () {
    for (final MapEntry(:key, :value) in secretsStandaloneExceptions.entries) {
      expect(key, matches(RegExp(r'^(apps|secrets_manager|secrets_clients):')));
      expect(value, isNotEmpty);
    }
  });

  group('the tracked files', () {
    bool hasGit() {
      try {
        return Process.runSync('git', ['--version']).exitCode == 0;
      } on ProcessException {
        return false;
      }
    }

    void git(String dir, List<String> args) {
      final r = Process.runSync('git', args, workingDirectory: dir);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    }

    test('a copy without git of its own inside another repository is '
        'walked, not answered for by the repository around it', () {
      if (!hasGit()) {
        markTestSkipped('no git here');
        return;
      }
      final outer = secretsScratchDir('tracked_outer');
      git(outer.path, ['init', '-q']);
      secretsWriteFile(outer, '.gitignore', 'copy/\n');
      final copy = Directory(p.join(outer.path, 'copy'))..createSync();
      secretsWriteFile(copy, 'pkg/lib/a.dart', '// a\n');
      secretsWriteFile(copy, 'pkg/README.md', 'r\n');
      secretsWriteFile(copy, 'pkg/build/out.txt', 'build output\n');
      expect(secretsTrackedFiles(copy.path), [
        'pkg/README.md',
        'pkg/lib/a.dart',
      ]);
    });

    test('a repository of its own: git\'s list of its tracked files', () {
      if (!hasGit()) {
        markTestSkipped('no git here');
        return;
      }
      final repo = secretsScratchDir('tracked_repo');
      git(repo.path, ['init', '-q']);
      secretsWriteFile(repo, 'lib/a.dart', '// a\n');
      secretsWriteFile(repo, 'untracked.md', 'u\n');
      git(repo.path, ['add', 'lib/a.dart']);
      expect(secretsTrackedFiles(repo.path), ['lib/a.dart']);
    });
  });
}
