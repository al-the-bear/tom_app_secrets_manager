/// The tsm server's deployment checks (`:compose`, `:helm`) and the node
/// service's (`:node-kind`): what the stages of `ci_stages.dart` prepare and
/// check in Dart around their `docker`, `kind`, `kubectl` and `dart test`
/// commands. Demo data only: passwords and tokens are made for each run.
library;

import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// Names Helm's image (default [secretsHelmImageDefault]).
const String secretsHelmImageVariable = 'HELM_IMAGE';

/// Helm's image, run for every `helm` command.
const String secretsHelmImageDefault = 'alpine/helm:3.16.4';

/// Names skopeo's image, which copies the test images into the registry
/// beside the node service's cluster.
const String secretsSkopeoImageVariable = 'SKOPEO_IMAGE';

/// skopeo's image by default.
const String secretsSkopeoImageDefault = 'quay.io/skopeo/stable:v1.25.1';

/// Names socat's image, the registry's forwarder on this machine's loopback.
const String secretsSocatImageVariable = 'SOCAT_IMAGE';

/// socat's image by default.
const String secretsSocatImageDefault = 'alpine/socat:1.8.0.3';

/// `1`: `:helm` writes the plain manifests from the chart instead of
/// checking them.
const String secretsHelmWriteVariable = 'TSM_HELM_WRITE';

/// `1`: a red `:node-kind` run keeps its cluster for a look.
const String secretsNodeKindKeepVariable = 'TSM_NODE_KIND_KEEP';

/// The previous node image the rolling update starts from.
const String secretsNodeKindPreviousVariable = 'TSM_NODE_KIND_PREVIOUS';

/// [secretsNodeKindPreviousVariable] by default.
const String secretsNodeKindPreviousDefault =
    'ghcr.io/al-the-bear/tom-secrets-node:0.96.0';

/// [name] of [environment], else [fallback].
String secretsSetting(
  String name,
  String fallback, [
  Map<String, String>? environment,
]) {
  final v = (environment ?? Platform.environment)[name]?.trim() ?? '';
  return v.isEmpty ? fallback : v;
}

/// [bytes] random bytes as lower-case hex (`openssl rand -hex`).
String secretsRandomHex(int bytes, [Random? random]) {
  final r = random ?? Random.secure();
  return [
    for (var i = 0; i < bytes; i++)
      r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// A free TCP port on the loopback.
Future<int> secretsFreePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// Waits until `<url>/ready` answers 2xx, at most [attempts] seconds;
/// answers its body, or throws.
Future<String> secretsWaitReady(String url, {int attempts = 30}) async {
  final client = HttpClient();
  try {
    Object? last;
    for (var i = 0; i < attempts; i++) {
      try {
        final request = await client.getUrl(Uri.parse('$url/ready'));
        final response = await request.close();
        final body = await response.transform(systemEncoding.decoder).join();
        if (response.statusCode >= 200 && response.statusCode < 300) {
          return body;
        }
        last = 'HTTP ${response.statusCode}: $body';
      } on Object catch (e) {
        last = e;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    throw StateError('$url/ready did not answer: $last');
  } finally {
    client.close(force: true);
  }
}

/// The kit's files a run copies (`tom_secrets_relay/deploy/compose`).
const List<String> secretsComposeKitFiles = [
  'docker-compose.yml',
  'docker-compose.minio.yml',
  'server.yaml',
  'server.object.yaml',
  'relay.yaml',
];

/// The placeholder of a token in the kit's configuration files.
const String secretsKitTokenPlaceholder = 'replace-with-openssl-rand-hex-24';

/// The Compose files a run starts: the kit and MinIO beside it.
const List<String> secretsComposeFiles = [
  '-f',
  'docker-compose.yml',
  '-f',
  'docker-compose.minio.yml',
];

/// The run's copy of the Compose kit in [work]: the kit's files, the `.env`
/// naming [image], the loopback ports [port] and [relayPort], a MinIO user
/// and password and tokens made for this run, and the per-address limits
/// raised in its `server.object.yaml` (the test makes its requests in a
/// burst from one address; the kit keeps the defaults). Answers a line per
/// part, never a secret.
List<String> secretsWriteComposeRun({
  required String kit,
  required String work,
  required String image,
  required int port,
  required int relayPort,
  Random? random,
}) {
  Directory(work).createSync(recursive: true);
  for (final f in secretsComposeKitFiles) {
    File(p.join(kit, f)).copySync(p.join(work, f));
  }
  File(p.join(work, '.env')).writeAsStringSync(
    'TSM_SERVER_IMAGE=$image\n'
    'TSM_SERVER_CONFIG=server.object.yaml\n'
    'TSM_BIND=127.0.0.1\n'
    'TSM_PORT=$port\n'
    'TSM_RELAY_PORT=$relayPort\n'
    'TSM_MINIO_USER=tsmsmoke${secretsRandomHex(4, random)}\n'
    'TSM_MINIO_PASSWORD=${secretsRandomHex(24, random)}\n'
    'TSM_BUCKET=tsm-server\n',
  );
  for (final f in ['server.yaml', 'server.object.yaml', 'relay.yaml']) {
    final file = File(p.join(work, f));
    file.writeAsStringSync(
      file.readAsStringSync().replaceAll(
        secretsKitTokenPlaceholder,
        secretsRandomHex(24, random),
      ),
    );
  }
  final object = File(p.join(work, 'server.object.yaml'));
  object.writeAsStringSync(secretsRaiseDosLimits(object.readAsStringSync()));
  return [
    'the kit copied into $work',
    'the server image $image on 127.0.0.1:$port (relay $relayPort)',
    'a MinIO user, its password and the tokens made for this run',
    'the per-address limits raised in server.object.yaml',
  ];
}

/// [config] with the per-address limits raised under its `relay:` key.
String secretsRaiseDosLimits(String config) => config.replaceFirst(
  'relay:\n',
  'relay:\n  dos: {perSecond: 1000, perMinute: 100000, perDay: 1000000}\n',
);

/// The header of the plain manifests the chart is rendered into.
const String secretsPlainManifestsHeader =
    '# The tsm server as plain Kubernetes manifests: the Helm chart\n'
    '# (deploy/helm/tom-secrets-server) rendered with its defaults as\n'
    '# release "tsm" in namespace "tsm". Generated by\n'
    '# buildkit :pipeline ci -- :helm with TSM_HELM_WRITE=1 (tom_secrets_build);\n'
    '# do not edit.\n'
    '# Set the instance token and publicUrl in the Secret before applying.\n';

/// The plain manifests: [secretsPlainManifestsHeader] and the output of
/// `helm template tsm` over the chart with `--namespace tsm` ([rendered]),
/// ending in one newline.
String secretsPlainManifests(String rendered) =>
    '$secretsPlainManifestsHeader${rendered.trimRight()}\n';

/// What the update path's rendering (the node service and the gateway
/// enabled) must hold (protocol.md 6.31): the DaemonSet one node at a time,
/// the gateway one member at a time, each draining in its preStop.
const List<String> secretsUpdatePathExpectations = [
  'kind: DaemonSet',
  'maxUnavailable: 1',
  'maxSurge: 1',
  'maxUnavailable: 0',
  'rm -f /run/tsm/client.sock; sleep 2',
  'sleep 5',
  'command: [tsm, status, --ready]',
];

/// What the update path's [rendered] manifests lack: the expectations and a
/// grace period of 30 s on both the DaemonSet and the gateway.
List<String> secretsUpdatePathProblems(String rendered) => [
  for (final e in secretsUpdatePathExpectations)
    if (!rendered.contains(e)) 'the update path lacks: $e',
  if ('terminationGracePeriodSeconds: 30'.allMatches(rendered).length != 2)
    'a grace period of 30 s on both',
];

/// The `--set` arguments of the update path's rendering.
const List<String> secretsUpdatePathSets = [
  '--set',
  'nodeService.enabled=true',
  '--set',
  'nodeService.cluster=demo',
  '--set',
  'nodeService.bundle.existingSecret=bundle',
  '--set',
  'gateway.enabled=true',
  '--set',
  'gateway.bundle.existingSecret=bundle',
  '--set',
  'gateway.trust.rules[0].platform=kubernetes',
];

/// The chart's values of a `:helm` run: [image] (`<repository>:<tag>`, never
/// pulled), the owner's [publicKey], an instance token made for this run and
/// the per-address limits raised.
String secretsHelmRunValues(String image, String publicKey, [Random? random]) {
  final i = image.lastIndexOf(':');
  return 'image: {repository: ${image.substring(0, i)}, '
      'tag: "${image.substring(i + 1)}", pullPolicy: Never}\n'
      'config:\n'
      '  owner: {publicKey: "$publicKey"}\n'
      '  relay:\n'
      '    tokens: {smoke: "${secretsRandomHex(24, random)}"}\n'
      '    publicUrl: https://tsm.example.org\n'
      "    # One address makes the test's requests in a burst.\n"
      '    dos: {perSecond: 1000, perMinute: 100000, perDay: 1000000}\n'
      'persistence: {dataSize: 1Gi, backupsSize: 1Gi}\n';
}

/// The public key `owner keygen` prints (`public key  <key>`), or null.
String? secretsOwnerPublicKey(String output) {
  for (final line in output.split('\n')) {
    if (line.startsWith('public key  ')) {
      final key = line.substring('public key  '.length).trim();
      if (key.isNotEmpty) return key;
    }
  }
  return null;
}

/// The node service's kind cluster: one control plane with [share] mounted
/// at the same path, containerd reading registry hosts from
/// `/etc/containerd/certs.d`.
String secretsNodeKindConfig(String share) =>
    'kind: Cluster\n'
    'apiVersion: kind.x-k8s.io/v1alpha4\n'
    'containerdConfigPatches:\n'
    '  - |-\n'
    '    [plugins."io.containerd.grpc.v1.cri".registry]\n'
    '      config_path = "/etc/containerd/certs.d"\n'
    'nodes:\n'
    '  - role: control-plane\n'
    '    extraMounts:\n'
    '      - hostPath: $share\n'
    '        containerPath: $share\n';

/// The rolling update's cluster: a control plane and three workers with
/// [share] mounted at the same path.
String secretsNodeUpdateKindConfig(String share) =>
    'kind: Cluster\n'
    'apiVersion: kind.x-k8s.io/v1alpha4\n'
    'nodes:\n'
    '  - role: control-plane\n'
    '${[for (var i = 0; i < 3; i++) '  - role: worker\n    extraMounts: [{hostPath: $share, containerPath: $share}]\n'].join()}';

/// The shell line, run in a kind node, that makes containerd pull from
/// [registry] (`<name>:5000`) over plain HTTP.
String secretsContainerdRegistryHost(String registry) =>
    "mkdir -p '/etc/containerd/certs.d/$registry' && "
    "printf '[host.\"http://$registry\"]\\n' > "
    "'/etc/containerd/certs.d/$registry/hosts.toml'";

/// Runs [executable] and answers its output (both streams), or throws with
/// it when it fails.
Future<String> secretsRunOrThrow(
  String what,
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final r = await Process.run(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
  );
  final out = '${r.stdout}';
  if (r.exitCode != 0) {
    throw StateError('$what failed (exit ${r.exitCode}): ${r.stderr}'.trim());
  }
  return out;
}

/// Runs each command of [commands] and answers their outputs, a failing one
/// included: the diagnostics of a red run.
Future<List<String>> secretsDiagnostics(
  List<List<String>> commands, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final lines = <String>[];
  for (final c in commands) {
    lines.add('\$ ${c.join(' ')}');
    try {
      final r = await Process.run(
        c.first,
        c.sublist(1),
        workingDirectory: workingDirectory,
        environment: environment,
      );
      lines.add('${r.stdout}${r.stderr}'.trimRight());
    } on ProcessException catch (e) {
      lines.add('could not be started: ${e.message}');
    }
  }
  return lines;
}
