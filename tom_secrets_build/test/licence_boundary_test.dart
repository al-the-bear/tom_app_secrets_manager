/// The licence-boundary check over every package of the product's three
/// repositories, as each resolves now: no copyleft licence in any closure,
/// KDBX only through tom_secrets_core (DP-29, DP-203).
///
/// Run by `:licences` after `pub get` in every package; `:test` leaves it out
/// (tag `licence-boundary`), because it reads every package's resolution.
@Tags(['licence-boundary'])
library;

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final workspace = SecretsCiWorkspace.find();

  test('the three repositories are checked out', () {
    expect(workspace.missingRepositories(), isEmpty);
  });

  final packages = workspace.discoverPackages();
  test('the product has packages to check', () {
    expect(packages, isNotEmpty);
  });

  // An exception still in force is printed on every run and must still be
  // needed: a package that no longer links the excepted dependency is red.
  for (final pkg in packages) {
    final name = pkg.name.split('/').last;
    for (final MapEntry(key: dependency, value: reason)
        in (secretsLicenceExceptions[name] ?? const <String, String>{})
            .entries) {
      test('${pkg.name} carries $dependency by exception', () {
        print('exception: ${pkg.name} links $dependency — $reason');
        expect(
          secretsLinkedNames(pkg.directory),
          contains(dependency),
          reason: 'the exception is no longer needed: remove it',
        );
      });
    }
  }

  // A Go module that requires nothing has the standard library (BSD-3) as its
  // whole closure; one with requirements is red in `:licences` already.
  for (final manifest in workspace.foreignManifests()) {
    if (workspace.isStandardLibraryGoModule(manifest)) {
      test('$manifest requires only the Go standard library', () {
        expect(
          workspace.uncheckedForeignManifests(),
          isNot(contains(manifest)),
        );
      });
    }
  }

  // A Python project that requires nothing has the standard library
  // (PSF-2.0) as its whole closure: its own licence is checked, and that it
  // still requires nothing. A locked one's closure is read from its venv
  // (`:licences` installed the lock): every requirement pinned, every pinned
  // distribution with a permissive licence file.
  for (final manifest in workspace.foreignManifests()) {
    if (workspace.isStandardLibraryPythonProject(manifest) ||
        workspace.isLockedPythonProject(manifest)) {
      test(manifest, () {
        expect(
          secretsPythonProblems(workspace.repositoryDir(p.dirname(manifest))),
          isEmpty,
        );
      });
    }
  }

  // A Maven project whose dependencies are all test-scoped has the JDK as
  // its whole closure: its own licence is checked, and that it still links
  // nothing. A locked one's jars are checked as Maven fetched them
  // (`:licences` fetches them): the versions and hashes of its lock, a
  // permissive licence file in each, nothing pulled in unpinned.
  for (final manifest in workspace.foreignManifests()) {
    if (workspace.isJdkOnlyMavenProject(manifest) ||
        workspace.isLockedMavenProject(manifest)) {
      test(manifest, () {
        expect(
          secretsMavenProblems(workspace.repositoryDir(p.dirname(manifest))),
          isEmpty,
        );
      });
    }
  }

  // A Cargo package with its lock: its own licence and, for every crate it
  // links (not the dev dependencies), the declared SPDX expression and the
  // licence file, from `cargo metadata` (`:licences` fetched the lock).
  for (final manifest in workspace.foreignManifests()) {
    if (workspace.isLockedCargoManifest(manifest)) {
      test(manifest, () {
        expect(
          secretsCargoProblems(workspace.repositoryDir(p.dirname(manifest))),
          isEmpty,
        );
      });
    }
  }

  // A Go module with its go.sum: its own licence and, for every module its
  // packages link (not its tests'), a permissive licence file
  // (`:licences` downloaded them).
  for (final manifest in workspace.foreignManifests()) {
    if (workspace.isLockedGoModule(manifest)) {
      test(manifest, () {
        expect(
          secretsGoProblems(workspace.repositoryDir(p.dirname(manifest))),
          isEmpty,
        );
      });
    }
  }

  // An npm package with its lock: its own licence and the licences of its
  // closure (the lock's packages but the dev ones), as installed by npm ci.
  for (final manifest in workspace.foreignManifests()) {
    if (workspace.isLockedNpmManifest(manifest)) {
      test(manifest, () {
        expect(
          secretsNpmProblems(workspace.repositoryDir(p.dirname(manifest))),
          isEmpty,
        );
      });
    }
  }

  for (final pkg in packages) {
    test(pkg.name, () {
      expect(
        secretsBoundaryProblems(
          pkg.directory,
          workspace.roleOf(workspace.repositoryOf(pkg)),
        ),
        isEmpty,
      );
    });
  }
}
