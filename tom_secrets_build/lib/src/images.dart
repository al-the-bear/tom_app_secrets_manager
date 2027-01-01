/// The container images the CI builds: what an image build removes once it
/// has succeeded, the build contexts of the node and enclave images, the
/// enclave's measurements and its signing key. The stages `:relay`,
/// `:deb-container`, `:node-image`, `:enclave` and `:enclave-key`
/// (`ci_stages.dart`) run them.
///
/// Every removal names the image: never `docker image prune` or
/// `docker system prune`, which also take images pulled by digest. A plain
/// `docker rmi` (no `-f`) refuses an image a container uses, and that
/// refusal is kept: the image stays.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// The image id [reference] names now; null when there is none.
String? secretsImageId(String reference, {String docker = 'docker'}) {
  final r = Process.runSync(docker, [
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
/// tag named before ([old], from [secretsImageId] before the build) once no
/// other name keeps it. Nothing when the build gave the same image or there
/// was none. Answers the line to print, or null when nothing was removed.
String? secretsDropReplacedImage(
  String? old,
  String reference, {
  String docker = 'docker',
}) {
  if (old == null || old.isEmpty) return null;
  if (old == secretsImageId(reference, docker: docker)) return null;
  final tags = Process.runSync(docker, [
    'image',
    'inspect',
    '-f',
    '{{join .RepoTags " "}}',
    old,
  ]);
  // Still tagged under another name: that name keeps it.
  if ('${tags.stdout}'.trim().isNotEmpty) return null;
  final rmi = Process.runSync(docker, ['rmi', old]);
  if (rmi.exitCode != 0) return null;
  final short = old.startsWith('sha256:') ? old.substring(7) : old;
  return 'removed the image $reference replaced '
      '(${short.substring(0, short.length < 12 ? short.length : 12)})';
}

/// Removes every `<repository>:<tag>` on this machine except [kept] (and
/// `latest`): the earlier versions a new version replaces. Answers a line
/// per image removed.
List<String> secretsDropOtherTags(
  String repository,
  List<String> kept, {
  String docker = 'docker',
}) {
  final ls = Process.runSync(docker, [
    'image',
    'ls',
    repository,
    '--format',
    '{{.Tag}}',
  ]);
  if (ls.exitCode != 0) return const [];
  final removed = <String>[];
  for (final tag in '${ls.stdout}'.split('\n').map((t) => t.trim())) {
    if (tag.isEmpty || tag == '<none>' || tag == 'latest') continue;
    if (kept.contains(tag)) continue;
    final rmi = Process.runSync(docker, ['rmi', '$repository:$tag']);
    if (rmi.exitCode == 0) removed.add('removed $repository:$tag (replaced)');
  }
  return removed;
}

/// The files of [dir] a build context takes: tracked and new (not ignored)
/// ones, without `test/`, `doc/` and `example/`, relative to [dir].
List<String> secretsContextFiles(String dir) {
  final r = Process.runSync('git', [
    'ls-files',
    '-co',
    '--exclude-standard',
  ], workingDirectory: dir);
  if (r.exitCode != 0) {
    throw StateError('listing $dir failed: ${r.stderr}'.trim());
  }
  return [
    for (final f in '${r.stdout}'.split('\n'))
      if (f.isNotEmpty &&
          !f.startsWith('test/') &&
          !f.startsWith('doc/') &&
          !f.startsWith('example/') &&
          File(p.join(dir, f)).existsSync())
        f,
  ];
}

/// Copies [files] (relative to [from]) into [to], their modes kept.
void _copyFiles(String from, String to, Iterable<String> files) {
  for (final f in files) {
    final target = File(p.join(to, f));
    target.parent.createSync(recursive: true);
    File(p.join(from, f)).copySync(target.path);
  }
}

/// Copies the folder [from] into [to] whole.
void _copyFolder(String from, String to) {
  final root = Directory(from);
  _copyFiles(from, to, [
    for (final e in root.listSync(recursive: true))
      if (e is File) p.relative(e.path, from: from),
  ]);
}

/// Empties [context] and fills it with the tracked files of each of
/// [packages] (name → folder, into `<context>/<name>/`) and the folders of
/// [folders] (name → folder, copied whole). Answers a line per part.
List<String> secretsWriteImageContext(
  String context, {
  required Map<String, String> packages,
  Map<String, String> folders = const {},
}) {
  final dir = Directory(context);
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final lines = <String>[];
  for (final MapEntry(key: name, value: from) in packages.entries) {
    final files = secretsContextFiles(from);
    _copyFiles(from, p.join(context, name), files);
    lines.add('$name: ${files.length} files from $from');
  }
  for (final MapEntry(key: name, value: from) in folders.entries) {
    _copyFolder(from, p.join(context, name));
    lines.add('$name: copied from $from');
  }
  return lines;
}

/// The node image's build context: tom_secrets_service, its path
/// dependencies tom_secrets_core and tom_secrets_age, tsm, and `node/`
/// (its Dockerfile and entrypoint).
List<String> secretsWriteNodeImageContext(
  String context, {
  required String managerRoot,
  required String tsmDir,
  required String buildPackageDir,
}) => secretsWriteImageContext(
  context,
  packages: {
    'tom_secrets_service': p.join(managerRoot, 'tom_secrets_service'),
    'tom_secrets_core': p.join(managerRoot, 'tom_secrets_core'),
    'tom_secrets_age': p.join(managerRoot, 'tom_secrets_age'),
    'tsm': tsmDir,
  },
  folders: {'node': p.join(buildPackageDir, 'node')},
);

/// The enclave image's build context: tom_secrets_service and `enclave/`.
List<String> secretsWriteEnclaveImageContext(
  String context, {
  required String managerRoot,
  required String buildPackageDir,
}) => secretsWriteImageContext(
  context,
  packages: {'tom_secrets_service': p.join(managerRoot, 'tom_secrets_service')},
  folders: {'enclave': p.join(buildPackageDir, 'enclave')},
);

/// The node image's labels (OCI annotations) for [version].
List<String> secretsNodeImageLabels(String version) => [
  for (final l in [
    'org.opencontainers.image.source='
        'https://github.com/al-the-bear/tom_app_secrets_manager',
    'org.opencontainers.image.title=tom-secrets-node',
    "org.opencontainers.image.description=The Tom Secrets Manager's node "
        'service for Kubernetes',
    'org.opencontainers.image.version=$version',
    'org.opencontainers.image.licenses=BSD-3-Clause',
  ]) ...['--label', l],
];

/// This machine's Docker architecture (`amd64`, `arm64`), [abi] for tests.
String secretsHostDockerArch([Abi? abi]) {
  final a = abi ?? Abi.current();
  return a == Abi.macosArm64 || a == Abi.linuxArm64 || a == Abi.windowsArm64
      ? 'arm64'
      : 'amd64';
}

/// The enclave's architecture as nitro-cli names it (`arm64`, `x86_64`).
String secretsEnclaveArch([Abi? abi]) =>
    secretsHostDockerArch(abi) == 'arm64' ? 'arm64' : 'x86_64';

/// nitro-cli's image, built from `enclave/Dockerfile.nitro-cli`.
const String secretsNitroCliImage = 'tom-secrets-nitro-cli:1.5.4';

/// Names the enclave signing key's folder (default `~/.tom/enclave`).
const String secretsEnclaveSigningVariable = 'TSM_ENCLAVE_SIGNING';

/// The enclave signing key's folder: [secretsEnclaveSigningVariable], else
/// `~/.tom/enclave`.
String secretsEnclaveSigningDir([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final named = env[secretsEnclaveSigningVariable]?.trim() ?? '';
  if (named.isNotEmpty) return named;
  return p.join(env['HOME'] ?? env['USERPROFILE'] ?? '', '.tom', 'enclave');
}

/// The PCRs two builds of the same source must share.
const List<String> secretsReproduciblePcrs = ['PCR0', 'PCR1', 'PCR2', 'PCR8'];

/// nitro-cli's `Measurements` of a `build-enclave` or `describe-eif` answer.
Map<String, Object?> secretsMeasurements(String json) =>
    (jsonDecode(json) as Map<String, Object?>)['Measurements']!
        as Map<String, Object?>;

/// The PCRs of [secretsReproduciblePcrs] that differ between two builds,
/// with both values; empty when the build is reproducible.
List<String> secretsPcrDifferences(
  Map<String, Object?> a,
  Map<String, Object?> b,
) => [
  for (final pcr in secretsReproduciblePcrs)
    if (a[pcr] != b[pcr]) '$pcr: ${a[pcr]} / ${b[pcr]}',
];

/// Writes `enclave.pcrs.json` (`{arch, eif, eifSha256, hashAlgorithm, pcrs,
/// version}`, the PCRs by number in lower case, keys sorted) and
/// `SHA256SUMS` over the EIF and it into [out], where the EIF [eif] lies.
/// Answers the record.
Map<String, Object?> secretsWriteEnclaveRecord({
  required Map<String, Object?> measurements,
  required String out,
  required String eif,
  required String version,
  required String arch,
}) {
  final digest = sha256
      .convert(File(p.join(out, eif)).readAsBytesSync())
      .toString();
  final pcrs = SplayTreeMap<String, Object?>();
  for (final MapEntry(:key, :value) in measurements.entries) {
    if (key.startsWith('PCR')) {
      pcrs[key.substring(3)] = '$value'.toLowerCase();
    }
  }
  final record = SplayTreeMap<String, Object?>.from({
    'version': version,
    'arch': arch,
    'eif': eif,
    'eifSha256': digest,
    'hashAlgorithm': measurements['HashAlgorithm'] ?? '',
    'pcrs': pcrs,
  });
  final json = '${const JsonEncoder.withIndent('  ').convert(record)}\n';
  final recordFile = File(p.join(out, 'enclave.pcrs.json'))
    ..writeAsStringSync(json);
  final sums = sha256.convert(recordFile.readAsBytesSync()).toString();
  File(p.join(out, 'SHA256SUMS'))
      .writeAsStringSync('$digest  $eif\n$sums  enclave.pcrs.json\n');
  return record;
}

/// What `describe-eif` answers against [record]: the PCRs that differ and
/// whether the signature verifies; empty when both hold.
List<String> secretsDescribeProblems(
  Map<String, Object?> described,
  Map<String, Object?> record,
) {
  final have = <String, String>{
    for (final MapEntry(:key, :value)
        in (described['Measurements']! as Map<String, Object?>).entries)
      if (key.startsWith('PCR')) key.substring(3): '$value'.toLowerCase(),
  };
  final want = record['pcrs']! as Map<String, Object?>;
  return [
    for (final MapEntry(:key, :value) in want.entries)
      if (have[key] != value) 'describe-eif names another PCR$key',
    if (described['IsSigned'] != true || described['SignatureCheck'] != true)
      "the EIF's signature does not verify",
  ];
}

/// Makes the enclave signing key in [dir] unless `key.pem` is there: an
/// ECDSA P-384 key and a self-signed certificate (three years), `key.pem`
/// 0600 and `cert.pem` 0644 in a folder only this user opens (0700). An
/// existing key is never replaced: PCR8, the hash of its certificate, would
/// change with it. Answers what it did; throws when openssl fails.
Future<String> secretsMakeEnclaveSigningKey(String dir) async {
  final folder = Directory(dir)..createSync(recursive: true);
  await _chmod('700', folder.path);
  final key = p.join(dir, 'key.pem');
  final cert = p.join(dir, 'cert.pem');
  if (File(key).existsSync()) {
    return '$key exists: kept (a new key changes PCR8)';
  }
  Future<void> openssl(List<String> args) async {
    final r = await Process.run('openssl', args);
    if (r.exitCode != 0) {
      throw StateError('openssl ${args.first} failed: ${r.stderr}'.trim());
    }
  }

  await openssl([
    'ecparam',
    '-name',
    'secp384r1',
    '-genkey',
    '-noout',
    '-out',
    key,
  ]);
  await openssl([
    'req',
    '-new',
    '-x509',
    '-key',
    key,
    '-out',
    cert,
    '-days',
    '1095',
    '-subj',
    '/CN=Tom Secrets Manager enclave image',
    '-sha384',
  ]);
  await _chmod('600', key);
  await _chmod('644', cert);
  return 'the enclave signing key: $key, its certificate $cert';
}

Future<void> _chmod(String mode, String path) async {
  if (Platform.isWindows) return;
  final r = await Process.run('chmod', [mode, path]);
  if (r.exitCode != 0) throw StateError('chmod $mode $path: ${r.stderr}');
}

/// Where `:node-image` assembles the node image's build context (the publish
/// script builds from it too).
String secretsNodeImageContextDir(String buildPackageDir) =>
    p.join(buildPackageDir, '.dart_tool', 'node-image', 'context');

/// `docker run --rm --platform linux/<arch> <args>`, its standard input
/// closed; answers the exit code and the output (both streams).
Future<(int, String)> _dockerRun(
  String arch,
  List<String> args, {
  String docker = 'docker',
}) async {
  final process = await Process.start(docker, [
    'run',
    '--rm',
    '--platform',
    'linux/$arch',
    ...args,
  ]);
  await process.stdin.close();
  final out = StringBuffer();
  await Future.wait([
    process.stdout.transform(systemEncoding.decoder).forEach(out.write),
    process.stderr.transform(systemEncoding.decoder).forEach(out.write),
  ]);
  return (await process.exitCode, out.toString());
}

/// The checks of a built node image [tag] for [arch]: tsm and the service
/// run, the entrypoint refuses a state on the container's own layer, and
/// meant ephemeral or on a volume it ends at once without a bootstrap.
/// Answers a line per check; throws at the first that fails.
Future<List<String>> secretsCheckNodeImage(
  String tag,
  String arch, {
  String docker = 'docker',
}) async {
  final lines = <String>[];
  var (code, out) = await _dockerRun(arch, [
    '--entrypoint',
    'tsm',
    tag,
    '--version',
  ], docker: docker);
  if (!RegExp(r'^tsm v', multiLine: true).hasMatch(out)) {
    throw StateError('tsm does not run in $tag:\n$out');
  }
  lines.add('tsm runs: ${out.trim().split('\n').first}');
  (code, out) = await _dockerRun(arch, [
    '--entrypoint',
    '/app/bin/tom_secrets_service',
    tag,
  ], docker: docker);
  if (!out.contains('"code":"handover"')) {
    throw StateError('the service does not run in $tag:\n$out');
  }
  lines.add('the service runs');
  // The state on the container's own layer: refused before anything starts
  // (protocol.md 6.31).
  (code, out) = await _dockerRun(arch, [tag], docker: docker);
  if (code == 0 || !out.contains('state_ephemeral')) {
    throw StateError(
      'the entrypoint with its state on the container layer (exit $code):\n$out',
    );
  }
  lines.add('a state on the container layer: refused');
  // Meant (cattle), or on a volume: on to the start, which has no bootstrap.
  final volume = 'tsm-node-check-$pid';
  try {
    for (final how in [
      ['-e', 'TSM_STATE_EPHEMERAL=1'],
      ['--tmpfs', '/var/lib/tsm', '-e', 'TSM_STATE_EPHEMERAL=1'],
      ['-v', '$volume:/var/lib/tsm'],
    ]) {
      (code, out) = await _dockerRun(arch, [...how, tag], docker: docker);
      if (code == 0 || !out.contains('no bootstrap file')) {
        throw StateError(
          'the entrypoint without a bootstrap (${how.join(' ')}, exit '
          '$code):\n$out',
        );
      }
      lines.add('${how.join(' ')}: ends without a bootstrap');
    }
  } finally {
    Process.runSync(docker, ['volume', 'rm', volume]);
  }
  final size = Process.runSync(docker, [
    'image',
    'inspect',
    '-f',
    '{{.Size}}',
    tag,
  ]);
  lines.add('checked: $tag (${'${size.stdout}'.trim()} bytes)');
  return lines;
}

/// The EIF of the enclave image [tag]: nitro-cli's `build-enclave` in its
/// container (through the Docker socket), signed with the key in
/// [signing]; the EIF written to `<work>/<eif>`, nitro-cli's measurements
/// (its output) to `<work>/<measurements>`. Answers the measurements' lines.
Future<List<String>> secretsBuildEif({
  required String tag,
  required String work,
  required String signing,
  required String eif,
  required String measurements,
  String docker = 'docker',
}) async {
  final r = await Process.run(docker, [
    'run',
    '--rm',
    '-v',
    '/var/run/docker.sock:/var/run/docker.sock',
    '-v',
    '$work:/work',
    '-v',
    '$signing:/signing:ro',
    '-e',
    'NITRO_CLI_ARTIFACTS=/tmp/nitro',
    secretsNitroCliImage,
    'build-enclave',
    '--docker-uri',
    tag,
    '--output-file',
    '/work/$eif',
    '--signing-certificate',
    '/signing/cert.pem',
    '--private-key',
    '/signing/key.pem',
  ]);
  File(p.join(work, measurements)).writeAsStringSync('${r.stdout}');
  if (r.exitCode != 0) {
    throw StateError('nitro-cli build-enclave failed:\n${r.stderr}');
  }
  return [...'${r.stderr}'.trim().split('\n'), '${r.stdout}'.trim()];
}
