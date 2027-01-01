/// The Debian build in a throwaway Ubuntu 24.04 container
/// (`buildkit :pipeline ci -- :deb-container`): what the stage runs on this
/// machine (the image, the container, the copies in and out) as commands the
/// CI logs. Inside the container the CI itself runs (`:release :deb`).
library;

import 'dart:io';

import 'package:tom_build_base/ci.dart';

/// Names the container's architecture, `amd64` or `arm64` (default: this
/// machine's).
const String secretsDebArchVariable = 'TSM_DEB_ARCH';

/// The architectures the container builds for.
const List<String> secretsDebArchs = ['amd64', 'arm64'];

/// The architecture to build for: [secretsDebArchVariable] when set, else
/// the one of [platform] (`secretsReleasePlatform`'s, e.g. `macos-arm64`).
/// Throws [ArgumentError] for a value that is not amd64 or arm64.
String secretsDebContainerArch(
  String platform, {
  Map<String, String>? environment,
}) {
  final named = (environment ?? Platform.environment)[secretsDebArchVariable]
      ?.trim();
  if (named != null && named.isNotEmpty) {
    if (!secretsDebArchs.contains(named)) {
      throw ArgumentError(
        'the architecture is amd64 or arm64, not $named '
        '($secretsDebArchVariable)',
      );
    }
    return named;
  }
  return platform.endsWith('x64') ? 'amd64' : 'arm64';
}

/// The builder image of [arch].
String secretsDebBuildImage(String arch) => 'tom-secrets-deb-build:$arch';

/// The folder the three repositories are copied to in the container, under
/// their GitHub names (the CI's side-by-side layout).
const String secretsDebContainerSource = '/src';

/// The apps' repository in the container.
const String secretsDebContainerApp =
    '$secretsDebContainerSource/tom_app_secrets_manager';

/// What is left out of a copy: build output, tool state and git metadata.
const List<String> secretsDebCopyExcludes = [
  '._*',
  '.dart_tool',
  'build',
  'testlog',
  'node_modules',
  'release',
  'ztmp',
  '.git',
];

/// The mount points of the three working trees (read only) and the output.
const Map<String, String> secretsDebContainerTrees = {
  '/mnt/app': 'tom_app_secrets_manager',
  '/mnt/manager': 'tom_secrets_manager',
  '/mnt/clients': 'tom_secrets_clients',
};

/// Where the release folder of the version is mounted in the container.
const String secretsDebContainerOut = '/mnt/out';

/// `docker run`: the container [name] kept running on [image] for [arch],
/// the working trees mounted read only, [outDir] (the release's version
/// folder) writable.
CiCommand secretsDebContainerStart({
  required String name,
  required String image,
  required String arch,
  required String app,
  required String manager,
  required String clients,
  required String outDir,
  required String workingDirectory,
}) => CiCommand('docker', [
  'run',
  '-d',
  '--rm',
  '--name',
  name,
  '--platform',
  'linux/$arch',
  '-v',
  '$app:/mnt/app:ro',
  '-v',
  '$manager:/mnt/manager:ro',
  '-v',
  '$clients:/mnt/clients:ro',
  '-v',
  '$outDir:$secretsDebContainerOut',
  image,
  'sleep',
  'infinity',
], workingDirectory: workingDirectory);

/// The shell line, run in the container, that copies the mounted trees to
/// [secretsDebContainerSource] without build output and gives each an empty
/// git repository (the CI reads git metadata: the standalone check).
String secretsDebCopyInScript() {
  final excludes = [for (final e in secretsDebCopyExcludes) "--exclude='$e'"]
      .join(' ');
  return [
    for (final MapEntry(key: mount, value: name)
        in secretsDebContainerTrees.entries)
      'mkdir -p $secretsDebContainerSource/$name && '
          'tar -C $mount $excludes -cf - . | '
          'tar -C $secretsDebContainerSource/$name -xf - && '
          'git -C $secretsDebContainerSource/$name init -q',
  ].join(' && ');
}

/// The shell line, run in the container, that copies the packages of
/// [version] and the CI's logs to the mounted release folder, owned by
/// [owner] (`uid:gid` of this machine's user; null leaves them as written).
/// Runs after a red build too: the logs say why.
String secretsDebCopyOutScript(String version, {String? owner}) {
  const build = '$secretsDebContainerApp/tom_secrets_build';
  return [
    'mkdir -p $secretsDebContainerOut/deb',
    'status=0',
    'if [ -d $build/release/$version/deb ]; then '
        'cp -a $build/release/$version/deb/. $secretsDebContainerOut/deb/; fi',
    'if [ -d $build/testlog ]; then '
        'cp -a $build/testlog $secretsDebContainerOut/ || status=1; fi',
    if (owner != null)
      'chown -R $owner $secretsDebContainerOut/deb '
          '$secretsDebContainerOut/testlog 2>/dev/null',
    'ls -l $secretsDebContainerOut/deb',
    'exit \$status',
  ].join('; ');
}

/// The image id [reference] names now; null when there is none
/// (`tool/image_cleanup.sh`'s `tsm_image_id`).
String? secretsImageId(String reference) {
  final r = Process.runSync('docker', [
    'image',
    'inspect',
    '-f',
    '{{.Id}}',
    reference,
  ]);
  final id = '${r.stdout}'.trim();
  return r.exitCode == 0 && id.isNotEmpty ? id : null;
}

/// After a rebuild of [reference] under the same tag: removes the image the
/// tag named before ([old]) once no other name keeps it; a container using
/// it keeps it too (`docker rmi` without `-f` refuses). Never a prune.
/// Answers the line to print, or null when nothing was removed.
String? secretsDropReplacedImage(String? old, String reference) {
  if (old == null || old == secretsImageId(reference)) return null;
  final tags = Process.runSync('docker', [
    'image',
    'inspect',
    '-f',
    '{{join .RepoTags " "}}',
    old,
  ]);
  if ('${tags.stdout}'.trim().isNotEmpty) return null;
  final rmi = Process.runSync('docker', ['rmi', old]);
  if (rmi.exitCode != 0) return null;
  final short = old.startsWith('sha256:') ? old.substring(7) : old;
  return 'removed the image $reference replaced '
      '(${short.substring(0, short.length < 12 ? short.length : 12)})';
}

/// `uid:gid` of this machine's user, for the files the container writes
/// into a mounted folder; null on Windows or when `id` is not there.
String? secretsHostOwner() {
  if (Platform.isWindows) return null;
  try {
    final u = Process.runSync('id', ['-u']);
    final g = Process.runSync('id', ['-g']);
    if (u.exitCode != 0 || g.exitCode != 0) return null;
    return '${'${u.stdout}'.trim()}:${'${g.stdout}'.trim()}';
  } on ProcessException {
    return null;
  }
}
