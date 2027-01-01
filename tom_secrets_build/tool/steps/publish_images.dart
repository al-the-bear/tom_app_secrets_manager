// Publishes a container image of the Tom Secrets Manager to ghcr.io, a
// person's step; a D4rt step script of this package's pipeline
// `publish-images`:
//
//     buildkit -p SECBUILD :pipeline publish-images -- node [--dry-run]
//     buildkit -p SECBUILD :pipeline publish-images -- server [--dry-run]
//
// - node: the node service's image (K-A, protocol.md 6.29), versioned as the
//   secrets service it carries, built from the context `:node-image`
//   assembles (bin/node_image_context.dart), to
//   ghcr.io/al-the-bear/tom-secrets-node; run after `:node-image` and
//   `:node-kind` are green.
// - server: the tsm server's image, versioned as tom_secrets_relay, built
//   from the apps' repository with tom_secrets_relay/Dockerfile, to
//   ghcr.io/al-the-bear/tom-secrets-server, with the SBOM `:relay` wrote
//   attested; run after `:relay`, `:compose` and `:helm` are green.
//
// Each is built for linux/amd64 and linux/arm64 with docker buildx (a
// builder of the docker-container driver, made once as tsm-publish; the
// other architecture runs under QEMU, which takes a while), pushed as
// <version> and latest, and signed by its digest with cosign (its image
// COSIGN_IMAGE; the key COSIGN_KEY, default ~/.tom/cosign/cosign.key, its
// password COSIGN_PASSWORD), recorded in the public transparency log. The
// registry token is GHCR_TOKEN (a classic token with write:packages): never
// an argument and never printed. docker login reads it on its standard
// input; cosign from a Docker configuration file of this run, mounted read
// only and deleted at the end. release/<node|server>-<version>/ keeps the
// build's metadata and digest.txt.
//
// --dry-run prints every command it would run and pushes nothing: it logs
// in to nothing and signs nothing, and builds the same index without
// pushing it, so it names the digest the publish would push.
//
// Verifying (anyone, with the public key cosign.pub of the release):
//   cosign verify --key cosign.pub <repository>:<version>
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_aibuild_base/scripting.dart';

const String owner = 'al-the-bear';
const String builder = 'tsm-publish';

StepContext? context;

void say(String line) => context!.log(line);

/// A command as it is printed: the arguments quoted where they hold a space.
String shown(String executable, List<String> args) => [
  executable,
  for (final a in args) a.contains(' ') ? "'$a'" : a,
].join(' ');

/// Runs [executable], its output passed through; throws when it fails.
Future<void> run(
  String what,
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  say('\$ ${shown(executable, args)}');
  final r = await Process.run(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
  );
  final out = '${r.stdout}${r.stderr}'.trimRight();
  if (out.isNotEmpty) say(out);
  if (r.exitCode != 0) throw StateError('$what failed (exit ${r.exitCode})');
}

/// The version of a pubspec.
String versionOf(String pubspec) {
  final m = RegExp(
    r'^version: *([^\s]+)',
    multiLine: true,
  ).firstMatch(File(pubspec).readAsStringSync());
  if (m == null) throw StateError('no version in $pubspec');
  return m.group(1)!;
}

/// The two other repositories where the CI finds them
/// (bin/repository_roots.dart), or where TSM_MANAGER_ROOT names it.
Future<String> managerRoot(String build) async {
  final env = Platform.environment;
  final named = env['TSM_MANAGER_ROOT'] ?? '';
  if (named.isNotEmpty) return named;
  final r = await Process.run('dart', [
    'run',
    'bin/repository_roots.dart',
  ], workingDirectory: build);
  if (r.exitCode != 0) throw StateError('repository_roots: ${r.stderr}');
  final m = RegExp(r"^manager='(.*)'$", multiLine: true).firstMatch('${r.stdout}');
  if (m == null) throw StateError('repository_roots named no manager');
  return m.group(1)!.replaceAll("'\\''", "'");
}

/// The OCI labels of the image.
List<String> labels(String title, String version) => [
  for (final l in [
    'org.opencontainers.image.source=https://github.com/$owner/tom_app_secrets_manager',
    'org.opencontainers.image.title=$title',
    'org.opencontainers.image.version=$version',
    'org.opencontainers.image.licenses=BSD-3-Clause',
  ]) ...['--label', l],
];

/// A Docker configuration holding the registry token for ghcr.io, in a
/// folder only this user opens; answers its file. Written for cosign's
/// container, deleted at the end.
File dockerConfig(String dir, String token) {
  Directory(dir).createSync(recursive: true);
  if (!Platform.isWindows) Process.runSync('chmod', ['700', dir]);
  final file = File(p.join(dir, 'config.json'));
  final auth = base64.encode(utf8.encode('$owner:$token'));
  file.writeAsStringSync(jsonEncode({
    'auths': {
      'ghcr.io': {'auth': auth},
    },
  }));
  if (!Platform.isWindows) Process.runSync('chmod', ['600', file.path]);
  return file;
}

Future<void> step(StepContext c) async {
  context = c;
  final args = c.args;
  final dryRun = args.contains('--dry-run');
  final which = args.where((a) => a != '--dry-run').toList();
  if (which.length != 1 || !['node', 'server'].contains(which.first)) {
    throw ArgumentError(
      'usage: buildkit -p SECBUILD :pipeline publish-images -- '
      'node|server [--dry-run]',
    );
  }
  final node = which.first == 'node';
  final build = c.folder;
  final repoRoot = p.dirname(build);
  final env = Platform.environment;
  final key = env['COSIGN_KEY'] ??
      p.join(env['HOME'] ?? '', '.tom', 'cosign', 'cosign.key');
  final cosignImage =
      env['COSIGN_IMAGE'] ?? 'ghcr.io/sigstore/cosign/cosign:v2.4.1';
  final token = env['GHCR_TOKEN'] ?? '';
  if (!dryRun) {
    if (token.isEmpty) {
      throw StateError('GHCR_TOKEN holds the registry token (write:packages)');
    }
    if ((env['COSIGN_PASSWORD'] ?? '').isEmpty) {
      throw StateError('COSIGN_PASSWORD holds the password of the signing key');
    }
  }
  if (!File(key).existsSync()) {
    throw StateError('no signing key at $key (cosign generate-key-pair)');
  }

  late String version;
  late String repository;
  late String out;
  late String dockerfile;
  late String buildContext;
  late String title;
  String? sbom;
  if (node) {
    final manager = await managerRoot(build);
    version = versionOf(p.join(manager, 'tom_secrets_service', 'pubspec.yaml'));
    repository = 'ghcr.io/$owner/tom-secrets-node';
    title = 'tom-secrets-node';
    out = p.join(build, 'release', 'node-$version');
    buildContext = p.join(build, '.dart_tool', 'node-image', 'context');
    dockerfile = p.join(buildContext, 'node', 'Dockerfile');
  } else {
    version = versionOf(p.join(repoRoot, 'tom_secrets_relay', 'pubspec.yaml'));
    repository = 'ghcr.io/$owner/tom-secrets-server';
    title = 'tom-secrets-server';
    out = p.join(build, 'release', 'server-$version');
    buildContext = repoRoot;
    dockerfile = 'tom_secrets_relay/Dockerfile';
    sbom = p.join(out, 'tom-secrets-server-$version.spdx.json');
    if (!File(sbom).existsSync()) {
      throw StateError(
        'no SBOM at $sbom: run buildkit :pipeline ci -- :relay first',
      );
    }
  }
  Directory(out).createSync(recursive: true);
  final metadata = p.join(out, dryRun ? 'dry-run-metadata.json' : 'build-metadata.json');
  say('== ${dryRun ? 'dry run: ' : ''}$repository:$version (amd64, arm64)');

  if (node) {
    say('== the build context (as :node-image assembles it)');
    await run('the node context', 'dart', [
      'run',
      'bin/node_image_context.dart',
      buildContext,
    ], workingDirectory: build);
  }

  if (dryRun) {
    say('\$ docker login ghcr.io -u $owner --password-stdin   (GHCR_TOKEN on its input; not run)');
  } else {
    say('== log in to ghcr.io');
    say('\$ docker login ghcr.io -u $owner --password-stdin   (GHCR_TOKEN on its input)');
    // The token reaches docker on its standard input, never as an argument.
    final r = await Process.run('sh', [
      '-c',
      'printf %s "\$GHCR_TOKEN" | docker login ghcr.io -u $owner --password-stdin',
    ]);
    if (r.exitCode != 0) throw StateError('docker login failed: ${r.stderr}');
  }

  final inspect = await Process.run('docker', ['buildx', 'inspect', builder]);
  if (inspect.exitCode != 0) {
    await run('the buildx builder', 'docker', [
      'buildx',
      'create',
      '--name',
      builder,
      '--driver',
      'docker-container',
    ]);
  }
  say('== ${dryRun ? 'build (not pushed)' : 'build and push'}');
  await run('docker buildx build', 'docker', [
    'buildx',
    'build',
    '--builder',
    builder,
    '--pull',
    '--platform',
    'linux/amd64,linux/arm64',
    '-f',
    dockerfile,
    ...labels(title, version),
    '-t',
    '$repository:$version',
    '-t',
    '$repository:latest',
    '--metadata-file',
    metadata,
    if (dryRun) ...['--output', 'type=image,push=false'] else '--push',
    buildContext,
  ], workingDirectory: node ? build : repoRoot);
  final digest = (jsonDecode(File(metadata).readAsStringSync())
      as Map<String, Object?>)['containerimage.digest'];
  if (digest is! String || digest.isEmpty) {
    throw StateError('no digest in $metadata');
  }
  final reference = '$repository@$digest';
  say('${dryRun ? 'would push' : 'pushed'} $reference');

  final work = p.join(
    build,
    '.dart_tool',
    'publish-${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    final config = dryRun
        ? File(p.join(work, 'config.json'))
        : dockerConfig(work, token);
    List<String> cosign(List<String> command) => [
      'run',
      '--rm',
      '-e',
      'COSIGN_PASSWORD',
      '-e',
      'DOCKER_CONFIG=/docker-config',
      '-v',
      '${config.path}:/docker-config/config.json:ro',
      '-v',
      '$key:/keys/cosign.key:ro',
      if (sbom != null) ...['-v', '${p.dirname(sbom)}:/sbom:ro'],
      cosignImage,
      ...command,
    ];
    final sign = cosign(['sign', '--yes', '--key', '/keys/cosign.key', reference]);
    final attest = sbom == null
        ? null
        : cosign([
            'attest',
            '--yes',
            '--key',
            '/keys/cosign.key',
            '--type',
            'spdxjson',
            '--predicate',
            '/sbom/${p.basename(sbom)}',
            reference,
          ]);
    if (dryRun) {
      say('\$ ${shown('docker', sign)}   (not run)');
      if (attest != null) say('\$ ${shown('docker', attest)}   (not run)');
      say('DRY RUN: $reference would be pushed and signed'
          '${sbom != null ? ', its SBOM attested' : ''}');
      return;
    }
    say('== sign');
    await run('cosign sign', 'docker', sign);
    if (attest != null) {
      say('== attest the SBOM');
      await run('cosign attest', 'docker', attest);
    }
  } finally {
    final dir = Directory(work);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
  File(p.join(out, 'digest.txt')).writeAsStringSync('$reference\n');
  say('PUBLISHED: $reference (signed${sbom != null ? ', SBOM attested' : ''})');
  if (node) {
    say('pin it in the chart with nodeService.image.digest=$digest');
  }
}
