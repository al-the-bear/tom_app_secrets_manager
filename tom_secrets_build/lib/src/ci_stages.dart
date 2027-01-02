/// The stages of the Tom Secrets Manager's CI and what each does. The run
/// around them — the lock, the logs, the summary line — is
/// `package:tom_build_base/ci.dart`'s.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_build_base/ci.dart';

import 'android_store.dart';
import 'ci_workspace.dart';
import 'deb.dart';
import 'deb_container.dart';
import 'deploy_checks.dart';
import 'images.dart';
import 'ios_store.dart';
import 'licence_boundary.dart';
import 'macos_extensions.dart';
import 'macos_dist.dart';
import 'msix.dart';
import 'release.dart';
import 'user_keychain.dart';

/// The stages, in the order `:all` runs them. The build stages of the desktop
/// app join when `tom_secrets_app` exists.
const List<String> secretsCiStages = [
  'analyze',
  'test',
  'integration',
  'keychain',
  'licences',
  'conformance',
  'standalone',
  'resources',
  'docs',
  'release',
  'macos-dist',
  'store',
  'deb',
  'deb-container',
  'mobile',
  'ios-store',
  'relay',
  'system',
  'credential',
  'conformance-root',
  'object',
  'gcs',
  'localstack',
  'lambda',
  'compose',
  'helm',
  'node-image',
  'node-kind',
  'docker-host',
  'enclave-key',
  'enclave',
  'signing',
];

/// The stages `:all` leaves out: the releases, the macOS distribution and
/// the relay's image are built when one is made; the system install's check and the conformance
/// suite as root need Docker.
const Set<String> secretsCiStagesNotInAll = {
  'release',
  'macos-dist',
  'store',
  'deb',
  'deb-container',
  'mobile',
  'ios-store',
  'relay',
  'system',
  'credential',
  'conformance-root',
  'object',
  'gcs',
  'localstack',
  'lambda',
  'compose',
  'helm',
  'node-image',
  'node-kind',
  'docker-host',
  'enclave-key',
  'enclave',
  'signing',
};

/// The variable naming the Docker-in-Docker image of `:docker-host`.
const String secretsDockerHostDindVariable = 'TSM_DOCKER_HOST_DIND';

/// The Docker-in-Docker image `:docker-host`'s test host runs.
const String secretsDockerHostDindDefault = 'docker:29-dind';

/// The image the system install is checked in: Debian with the Dart SDK.
const String secretsSystemCheckImage = 'dart:stable';

/// One-line descriptions, shared by `--help` and the README.
const Map<String, String> secretsCiStageDescriptions = {
  'analyze':
      'pub get + analyze (infos fatal) in every package of the three '
      'repositories; npm ci + npm run build in every npm package; '
      'cargo clippy in every Cargo package; cmake configure and build '
      '(warnings as errors) in every CMake project; javac (lint, warnings '
      'fatal) in '
      'every Maven project that links only the JDK or has its '
      'dependencies.lock (against the jars mvn fetches); go vet in every Go '
      'module that '
      'requires nothing or has its go.sum; compileall in every '
      'Python package (a locked one in its venv with its lock installed); '
      'on macOS '
      'the AutoFill provider\'s extension target compiled (unsigned)',
  'test':
      'every package suite, strictly serial, one full log per package '
      '(the licence-boundary check is :licences\', the integration suites '
      ':integration\'); npm test in every npm package; cargo test in every '
      'Cargo package; ctest in every CMake project; the AllTests of every '
      'such Maven project; go test in '
      'every Go '
      'module with tests; unittest in every Python package; on macOS swift '
      'test '
      'of the AutoFill provider\'s core',
  'integration':
      'the integration suites against the real service (test tag '
      'integration): the service built as a binary, started and driven by '
      'tsm and the Dart client',
  'keychain':
      'after the suites: on macOS no keychain item of the service '
      '(tsm.service-identity.*, tsm.keys.service.*) of a data directory but '
      'the user\'s own is left in the login keychain (security '
      'dump-keychain, attributes only): a test that starts the service '
      'removes its items; on Windows and Linux the user\'s own items '
      '(tom-secrets-manager/*, names and dates only) are as they were '
      'before the suites, and the scratch items of tests '
      '(tom-secrets-manager.<16 hex>/*) are deleted',
  'licences':
      'pub get in every package, then the licence-boundary check: no '
      'copyleft licence in any closure, KDBX only through tom_secrets_core; '
      'the npm and Cargo closures from their locks; the Go modules\' '
      'linked closures from their go.sum; the Python projects\' closures '
      'from their requirements.lock, installed into their venv; the Maven '
      'projects\' jars against their dependencies.lock, fetched by mvn; '
      'Maven and '
      'Python projects that link nothing beyond their platform; every other '
      'non-Dart manifest is red until its closure is checked',
  'conformance':
      'the client conformance suite (tom_secrets_clients/conformance): the '
      'reference table current, the coverage gate, every runner against every '
      'case table of the service it speaks (the client libraries against the '
      'fake secrets service, the function libraries against the fake gateway '
      'and KMS), a runner without its toolchain red',
  'standalone':
      'the standalone check over the three repositories\' tracked files: no '
      'path dependency into another repository, no pubspec_overrides.yaml, no '
      'path of the maintainers\' workspace in code or documents, but the '
      'exceptions on record',
  'resources':
      'the apps\' assembled resource files current: buildkit :tom-resources '
      '--check in tom_secrets_app and tom_secrets_mobile (the texts and the '
      'authorization file each app assembles from the packages it mounts, '
      'i18n.md and ui_authorization.md); the release, mobile, deb, store and '
      'ios-store stages assemble them before they build',
  'docs':
      'the documentation check (node tool/check_docs.mjs in tom_secrets_build, '
      'after npm ci): over tom_secrets_manager/doc and the user guides of the '
      'service, the relay, the app, the mobile app, the browser extension, '
      'the passkey plugin, the build and tsm, every '
      'diagram\'s Mermaid '
      'source renders '
      '(@mermaid-js/mermaid-cli), its exported SVG and PNG are there and '
      'current, every relative link resolves, no line is over 80 characters; '
      'the Medium articles of the overview, the password manager and the '
      'server secrets current (tool/export_article.mjs --check); the scenario '
      'documentation (tool/scenarios.dart --check: every scenario of the '
      'catalogue documented once in its family document, its generated '
      'parts current, the index listing every family, every scenario '
      'reached by the questions); and the configuration reference '
      '(tool/check_configuration.mjs): every '
      'environment variable and setting key the three repositories read is in '
      'tom_secrets_manager/doc/configuration.md',
  'release':
      'the release for this platform (not part of :all): the service bundle, '
      'tsm, the browser host, the app built with them in its tsm folder (on '
      'macOS signed with the team\'s Developer ID Application identity, '
      'without it ad hoc with a warning), the app and tools-only '
      'archives, on Windows the signed and timestamped MSIX with its public '
      'signing certificate, and the browser extension\'s store packages with SHA256SUMS in '
      'tom_secrets_build/release/<version>/, and '
      'a smoke run of the assembled tsm and service on a demo installation',
  'signing':
      'the signing check (not part of :all; signs nothing): on macOS the '
      'team\'s Developer ID Application and Developer ID Installer '
      'identities in the keychain (TSM_TEAM_ID, TSM_MACOS_SIGNING_IDENTITY, '
      'TSM_MACOS_INSTALLER_IDENTITY), each with its team and expiry (a '
      'warning within 60 days), and the notarisation credentials '
      '(notarytool history answers; TSM_NOTARY_PROFILE or the API key); on '
      'Windows the certificate TSM_WINDOWS_SIGNING names: it opens with its '
      'password, holds its private key, is for code signing, is the '
      'publisher, its expiry, whether this machine trusts it, and that its '
      'timestamp server answers; red when one is missing or not valid',
  'macos-dist':
      'the macOS distribution of the release :release built (not part of '
      ':all; macOS only, after :release): the app signed with the team\'s '
      'Developer ID Application identity (hardened runtime, '
      'Release.entitlements, every nested binary of tsm/bin signed '
      'inside-out; with the team\'s Developer ID profiles TSM macOS App '
      'DevID, TSM macOS AutoFill DevID and TSM macOS Safari DevID '
      '(TSM_MACOS_APP_PROFILE, TSM_MACOS_AUTOFILL_PROFILE, '
      'TSM_MACOS_SAFARI_PROFILE) the AutoFill provider and the Safari Web '
      'Extension built for the team and embedded, each left out with a '
      'warning without its profile), its self-check of its own service, notarised and '
      'stapled, in a DMG signed, notarised and stapled; tsm, the service '
      'and the browser host as a .pkg signed with the Developer ID '
      'Installer identity (into /usr/local/tom-secrets-manager, no '
      'scripts), notarised and stapled; spctl --assess and stapler '
      'validate of all three; the zips made again from the signed code; '
      'the Homebrew casks in release/<version>/homebrew/Casks; '
      'SHA256SUMS. TSM_TEAM_ID, TSM_MACOS_SIGNING_IDENTITY, '
      'TSM_MACOS_INSTALLER_IDENTITY and TSM_NOTARY_PROFILE choose the '
      'identities and the notarisation profile; without the profile '
      'variable, the API key of :ios-store (TSM_ASC_KEY_ID, '
      'TSM_ASC_ISSUER_ID, TSM_ASC_KEY_PATH) when set',
  'store':
      'the Microsoft Store package of the release :release built (not part '
      'of :all; Windows only, after :release): the assembled app with tsm, '
      'the service, the browser host and the passkey plugin packed under '
      'the Store\'s identity (PeterKyaw.TomSecretsManager, its publisher '
      'and display name; runFullTrust and the plugin\'s COM server kept), '
      'unsigned (the Store signs it), as '
      'release/<version>/store/tom_secrets_manager-<version>-<platform>.msix '
      'and the .msixupload Partner Center takes',
  'deb':
      'the Debian packages of the release :release built (not part of '
      ':all; Linux only, after :release; dpkg-dev, rsync, file, patchelf): '
      'tom-secrets-service (tsm, the service, the browser host, a systemd '
      'user unit, not enabled) and tom-secrets-manager (the desktop app, its '
      '.desktop file and icons; Depends on the service package of the same '
      'version), both under /usr/lib/tom-secrets-manager, as '
      'release/<version>/deb/<package>_<version>-<revision>_<arch>.deb '
      '(TSM_DEB_REVISION, default 1); lintian, when installed, must pass '
      'without an error or a warning',
  'deb-container':
      'the Linux release and its Debian packages built in a throwaway '
      'Ubuntu 24.04 container (not part of :all; any host with Docker; '
      'linux/Dockerfile.deb): the apps\' resource files checked here first '
      '(buildkit :tom-resources --check; the container has no resourcekit), '
      'the image built for TSM_DEB_ARCH (amd64 or arm64, default this '
      'machine\'s), the working trees of the three repositories copied in '
      'without build output, :release :deb run there (TSM_DEB_REVISION), '
      'the packages copied to release/<version>/deb/ and the container\'s '
      'logs to release/<version>/testlog/; the builder image the rebuild '
      'replaced removed by its id',
  'mobile':
      'the mobile app\'s Android release (not part of :all): the APK and the '
      'app bundle for Google Play, both signed with the key '
      'TSM_ANDROID_SIGNING names (Play App Signing uses the same key), '
      'checked to carry the same certificate; '
      'tom_secrets_mobile-<version>-android.apk beside the release archives, '
      'in SHA256SUMS, and -android.aab beside it for the Play upload; iOS '
      'is :ios-store\'s',
  'ios-store':
      'the mobile app\'s iOS/iPadOS store build (not part of :all; macOS '
      'only): flutter build ipa of tom_secrets_mobile with its App Store '
      'export options (team 76GL2352WM, the profile "TSM iOS AppStore"), '
      'version and build number from its pubspec, validated and uploaded to '
      'App Store Connect (xcrun altool) for TestFlight; the API key named by '
      'TSM_ASC_KEY_ID, TSM_ASC_ISSUER_ID and TSM_ASC_KEY_PATH',
  'relay':
      'the tsm server\'s container image (not part of :all): docker build '
      'of tom_secrets_relay (its Dockerfile: the AOT bundle on scratch), '
      'tagged tom_secrets_relay:<version> and '
      '$secretsServerImageRepository:<version>, with the SBOM of its locked '
      'Dart closure (SPDX JSON, syft in its image) in '
      'release/server-<version>/, and checked with tsm doctor --image (no '
      'key, key file or token baked in); pushing and signing '
      'are the pipeline publish-images, a person\'s step; needs a running '
      'Docker',
  'system':
      'the Linux system install checked as root in a throwaway container '
      '(not part of :all; tool/system_install_check.sh in the image '
      '$secretsSystemCheckImage): the service and tsm built from the working '
      'tree, `tsm install --system`, three demo users (their identity keys '
      'out of their reach, the group dropped, LD_PRELOAD ignored, a key '
      'from before the install signing the new one), uninstall; needs a '
      'running Docker',
  'credential':
      'the unattended start with the master password as a systemd '
      'credential sealed to the host key, on a real systemd in a throwaway '
      'privileged container (not part of :all; '
      'tool/sealed_credential_check.sh in the image '
      '$secretsSystemCheckImage, its log sealed_credential_check.log): the '
      'service and tsm built from the working tree, `tsm install --system`, '
      'a demo user, `systemd-creds encrypt --with-key=host`, the unit the tsm '
      'guide shows started (unlocked where the user\'s own tsm finds it, the '
      'credential gone once the start finished, the service stopped with '
      'the unit) and started again; needs a running Docker',
  'conformance-root':
      'the conformance suite as root in a throwaway Linux container (not '
      'part of :all; tool/conformance_root_check.sh in the image '
      '$secretsSystemCheckImage): every runner over every table, with the '
      'cases that need a second user (a runtime directory or client.sock of '
      'another user, a service answering as another user: protocol.md 3.3); '
      'needs a running Docker',
  'object':
      'the tsm server\'s object storage against MinIO and its store on '
      'PostgreSQL, each in a throwaway container (not part of :all; '
      'testkit :test --profile object in tom_secrets_relay): the buckets '
      'tsm-ci (versioned) and '
      'tsm-ci-plain, then tom_secrets_relay\'s store tests on PostgreSQL '
      '(test/store_database_test.dart, test/store_test.dart) and '
      'test/object_storage_test.dart (a missing bucket and wrong '
      'credentials refused at the start, the versioning warning, two '
      'clients apart by prefix, two server instances as processes of their '
      'own on one database and one bucket); needs a running Docker',
  'localstack':
      'tsm sync into AWS Secrets Manager and Parameter Store (L-D) against '
      'LocalStack in a throwaway container (not part of :all; '
      'testkit :test --profile localstack in tsm): tsm\'s '
      'test/cloud_sync_localstack_test.dart, the service in the test\'s '
      'process planning, a production secret refused until the cloud-sync '
      'exception, then written tagged, updated and deleted; needs a running '
      'Docker',
  'lambda':
      'the Lambda extension in the AWS Lambda Runtime Interface Emulator '
      '(public.ecr.aws/lambda/provided:al2023; not part of :all): '
      'tsm-lambda-extension and a test function built static for Linux, a '
      'fake gateway and a fake AWS KMS on this machine; the function reads '
      'a value through the extension from the gateway and from a bundle, '
      'and each source\'s cold start is measured '
      '(clients/go/serverless/internal/extension/rie_test.go, '
      'TSM_LAMBDA_RIE_RUNS cold starts, default 3); needs a running Docker',
  'gcs':
      'the tsm server\'s object storage with credentials: gcp against a GCS '
      'emulator (fake-gcs-server) in a throwaway container (not part of '
      ':all; testkit :test --profile gcs in tom_secrets_relay): '
      'tom_secrets_relay\'s '
      'test/object_storage_test.dart with the workload\'s token from a '
      'metadata server in the test (a missing bucket refused at the start, '
      'the versioning warning, a vault stored with no key kept, two '
      'instances on one bucket of which only one wins a write); needs a '
      'running Docker',
  'compose':
      'the tsm server\'s Docker Compose kit (not part of :all): the image '
      'built as :relay builds it, the kit (its configuration, ports, MinIO '
      'user and tokens made for the run) '
      'with MinIO started under a project of its own, then '
      'tom_secrets_relay\'s test/deploy_smoke_test.dart against it (a client '
      'invited, its first realm in the bucket, the primary written and read '
      'back, a backup); the project and its volumes removed; needs a '
      'running Docker',
  'helm':
      'the tsm server\'s Helm chart (not part of :all): helm lint --strict '
      '(Helm from its image, HELM_IMAGE), the plain manifests '
      'equal to the chart\'s rendering (TSM_HELM_WRITE=1 writes them), the '
      'cloud examples and the update path rendered (the '
      'DaemonSet and the gateway one at a time, preStop, grace period), '
      'the image built as :relay builds it '
      'and the chart installed into a throwaway kind cluster, then '
      'test/deploy_smoke_test.dart through a port-forward; the cluster '
      'deleted, red or green; needs a running Docker, kind and kubectl',
  'node-image':
      'the node service\'s image for Kubernetes (not part of :all): the '
      'build context assembled in .dart_tool/node-image/context, '
      'tom-secrets-node built from the checked-out '
      'tom_secrets_service, tom_secrets_core, tom_secrets_age and tsm for '
      'linux/amd64 and linux/arm64 (the other architecture under QEMU), '
      'each checked (tsm and the service run, the entrypoint refuses a '
      'state on the container\'s own layer, and on a volume or meant '
      'ephemeral without a bootstrap ends at once), then tsm doctor --image '
      'finds nothing '
      'baked in; the host\'s image tagged '
      '$secretsNodeImageRepository:<version>, the earlier versions\' '
      'images removed by name; needs a running Docker',
  'enclave':
      'the Nitro enclave image (not part of :all): '
      'tom-secrets-enclave built twice without the cache from the '
      'checked-out tom_secrets_service and each turned into an EIF with '
      'nitro-cli in a container (no Nitro host needed), signed with the '
      'enclave signing key (TSM_ENCLAVE_SIGNING, default ~/.tom/enclave; '
      ':enclave-key makes it); fails unless both builds '
      'have the same PCR0 to PCR2 and PCR8; writes '
      'release/enclave-<version>/tom-secrets-enclave-<version>-<arch>.eif, '
      'enclave.pcrs.json and SHA256SUMS, checked with nitro-cli '
      'describe-eif (the measurements, a valid signature); the EIF is of '
      'this machine\'s architecture; needs a running Docker',
  'enclave-key':
      'the enclave signing key (not part of :all; macOS and Linux): an '
      'ECDSA P-384 key and a self-signed certificate (three years) in '
      'TSM_ENCLAVE_SIGNING or ~/.tom/enclave (0700; key.pem 0600, cert.pem '
      '0644), made with openssl; an existing key is never replaced, since '
      'PCR8, the hash of its certificate, would change with it',
  'node-kind':
      'the node service end to end (not part of :all): the image '
      ':node-image builds and a variant '
      'with another digest loaded into a throwaway kind cluster, then '
      'tom_secrets_service\'s test/node_kind_test.dart: this machine '
      'approves the server group with a Kubernetes E4 policy of kind\'s '
      'issuer, the chart\'s DaemonSet enrolls and becomes ready, a granted '
      'pod reads a secret, another service account and another image are '
      'refused; images pushed to a registry beside the cluster and signed '
      'by a test Sigstore: one grant by image signature serves both images '
      'its identity signed and refuses another identity\'s and an unsigned '
      'one; with the Secrets Store CSI driver installed from its chart, '
      'a granted pod mounts its value as a file, another account\'s mount '
      'is refused and the driver\'s rotation brings a changed value into '
      'the mount (K-B); the pod stops on SIGTERM; then '
      'test/sidecar_kind_test.dart: the chart\'s sidecar example enrolls '
      'per pod and its application reads its secret, the start timed, a '
      'member gone stale removed (K-C); then test/sync_kind_test.dart: the '
      'chart\'s sync controller writes labelled Secrets, a production secret '
      'only under the approvers\' exception, updated and removed (K-D); '
      'then test/group_update_kind_test.dart in a second cluster of three '
      'workers: the DaemonSet updated from the previous node image to this '
      'one node by node, the state migrated, the members\' versions in the '
      'group file, every node serving (TSM_NODE_KIND_PREVIOUS, skipped '
      'when it is not on this machine); the clusters, the registry, the '
      'variants and the folder removed, red or green (TSM_NODE_KIND_KEEP=1 '
      'keeps a red run\'s cluster); needs a running Docker, kind, '
      'kubectl and the CSI driver\'s chart and images online',
  'docker-host':
      'the Docker host\'s service end to end (not part of :all): the image '
      ':node-image builds, run as a Compose service on a throwaway '
      'Docker-in-Docker test host (TSM_DOCKER_HOST_DIND, default '
      '$secretsDockerHostDindDefault), then tom_secrets_service\'s '
      'test/docker_host_test.dart: this machine approves the server group, '
      'the host\'s service enrolls with a token (E3), a Tom server over '
      'tom_secrets_provider resolves secret:local: as its Compose service '
      'under a grant pinned to its image, another service is refused, the '
      'test host is restarted and the server resolves again with nothing '
      'typed, another image is refused (D-A); the test host and the '
      'folder removed (TSM_DOCKER_HOST_KEEP=1 keeps the host); needs a '
      'running Docker and pub.dev online',
  'all':
      'every stage above but :release, :macos-dist, :store, :deb, :mobile, '
      ':ios-store, '
      ':relay, :system, :credential, :conformance-root, :object, :gcs, '
      ':localstack, :lambda, :compose, :helm, :node-image and :node-kind, '
      'in '
      'that '
      'order, '
      'continuing past a red',
};

/// The documents `:docs` checks: the documentation set of
/// `tom_secrets_manager` (`doc/`) and the user guides of the service and
/// the relay (their operators' guides), the desktop app, the mobile app,
/// the browser extension, the Windows passkey plugin, this build (its
/// maintainer's guide) and `tsm`.
List<String> secretsDocsRoots(SecretsCiWorkspace workspace) => [
  p.join(workspace.managerRoot, 'doc'),
  p.join(workspace.managerRoot, 'tom_secrets_service', 'doc', 'user_guide.md'),
  p.join(workspace.repoRoot, 'tom_secrets_relay', 'doc', 'user_guide.md'),
  p.join(workspace.repoRoot, 'tom_secrets_app', 'doc', 'user_guide.md'),
  p.join(workspace.repoRoot, 'tom_secrets_mobile', 'doc', 'user_guide.md'),
  p.join(workspace.repoRoot, 'tom_secrets_browser', 'doc', 'user_guide.md'),
  p.join(
    workspace.repoRoot,
    'tom_secrets_passkey_plugin',
    'doc',
    'user_guide.md',
  ),
  p.join(workspace.repoRoot, 'tom_secrets_build', 'doc', 'user_guide.md'),
  p.join(
    workspace.clientsRoot,
    'clients',
    'dart',
    'tsm',
    'doc',
    'tsm_user_guide.md',
  ),
];

/// The configuration reference the completeness check holds to the code.
String secretsConfigurationReference(SecretsCiWorkspace workspace) =>
    p.join(workspace.managerRoot, 'doc', 'configuration.md');

/// The test tag of the licence-boundary check, run by `:licences` only.
const String secretsCiBoundaryTag = 'licence-boundary';

/// The test tag of the integration suites, run by `:integration` only.
const String secretsCiIntegrationTag = 'integration';

/// The test tag of the standalone check, run by `:standalone` only.
const String secretsCiStandaloneTag = 'standalone';

/// The test tag of the keychain check, run by `:keychain` only.
const String secretsCiKeychainTag = 'keychain';

/// The keychain test `:keychain` runs in this package.
const String secretsCiKeychainTest = 'test/keychain_test.dart';

/// The test tag of the documentation's screenshots, made by hand with
/// `flutter test --tags screenshots --update-goldens`; `:test` leaves it out.
const String secretsCiScreenshotsTag = 'screenshots';

/// The test tag of the golden baseline (`test/golden/`), run by its test
/// profiles only; `:test` leaves it out.
const String secretsCiGoldenTag = 'golden';

/// The standalone test `:standalone` runs in this package.
const String secretsCiStandaloneTest = 'test/standalone_test.dart';

/// The licence-boundary test `:licences` runs in this package.
const String secretsCiBoundaryTest = 'test/licence_boundary_test.dart';

/// The run of [stages] for [workspace], its logs in
/// `tom_secrets_build/testlog/<timestamp>/`.
CiRun secretsCiRun({
  required SecretsCiWorkspace workspace,
  required StringSink console,
}) => CiRun(
  toolName: 'tom_secrets_build',
  repositoryRoot: workspace.repoRoot,
  lockPath: workspace.flutterLockPath(),
  logRoot: p.join(workspace.buildPackageDir, 'testlog'),
  stageDescriptions: secretsCiStageDescriptions,
  console: console,
  runStage: SecretsCiStages(workspace).run,
);

/// What each of [secretsCiStages] does, over [workspace].
class SecretsCiStages {
  SecretsCiStages(this.workspace);

  final SecretsCiWorkspace workspace;

  /// The user's own OS keychain items (Windows, Linux) before the first
  /// stage of the run, which `:keychain` compares with (tsm_do16b).
  SecretsKeychainSnapshot? _userKeychainBefore;

  /// Whether a stage that starts the service (tests, integration, the
  /// release smoke run) ran before `:keychain`.
  bool _startedService = false;

  bool _snapshotTaken = false;

  /// Runs [stage] as steps of [run].
  Future<void> run(CiRun run, String stage) async {
    if (!_snapshotTaken) {
      _snapshotTaken = true;
      _userKeychainBefore = Platform.isMacOS
          ? null
          : secretsUserKeychainItems();
    }
    if (const {'test', 'integration', 'release'}.contains(stage)) {
      _startedService = true;
    }
    for (final missing in workspace.missingRepositories()) {
      run.fail(
        stage,
        missing,
        '$stage.missing.${missing.replaceAll('/', '.')}.log',
        'repository $missing is not checked out under '
            '${workspace.workspaceRoot}',
      );
    }
    final packages = workspace.discoverPackages();
    switch (stage) {
      case 'analyze':
        for (final pkg in packages) {
          await run.step(stage, pkg.name, 'analyze.${pkg.logName}.log', [
            run.tool(pkg, ['pub', 'get']),
            pkg.isFlutter
                ? run.tool(pkg, ['analyze'])
                : run.tool(pkg, ['analyze', '--fatal-infos']),
          ], needsFlutter: pkg.isFlutter);
        }
        for (final dir in workspace.npmPackageDirs()) {
          final name = workspace.relative(dir);
          await run.step(stage, name, 'analyze.${_npmLogName(name)}.log', [
            _npm(['ci'], dir),
            // tsc with the package's strict settings is its analyzer.
            _npm(['run', 'build'], dir),
          ]);
        }
        for (final dir in workspace.cargoPackageDirs()) {
          final name = workspace.relative(dir);
          // clippy with every feature, warnings fatal, is the analyzer.
          await run.step(stage, name, 'analyze.${_cargoLogName(name)}.log', [
            _cargo(const [
              'clippy',
              '--all-features',
              '--all-targets',
              '--locked',
              '--',
              '-D',
              'warnings',
            ], dir),
          ]);
        }
        for (final dir in workspace.cmakeProjectDirs()) {
          final name = workspace.relative(dir);
          // Configured and built with warnings as errors: the compiler is
          // the analyzer.
          await run.step(stage, name, 'analyze.${_cmakeLogName(name)}.log', [
            CiCommand('cmake', [
              '-S',
              '.',
              '-B',
              _cmakeBuildDir,
              '-DCMAKE_BUILD_TYPE=Debug',
              '-DCMAKE_COMPILE_WARNING_AS_ERROR=ON',
              ..._cmakeClientSource,
            ], workingDirectory: dir),
            CiCommand('cmake', const [
              '--build',
              _cmakeBuildDir,
              '--config',
              'Debug',
            ], workingDirectory: dir),
          ]);
        }
        for (final dir in workspace.javaPackageDirs()) {
          final name = workspace.relative(dir);
          // javac with every lint, warnings fatal, at the release the pom
          // names, is the analyzer; a locked project against the jars Maven
          // fetches for it.
          final locked = _isLockedMaven(dir);
          await run.step(stage, name, 'analyze.${_javaLogName(name)}.log', [
            if (locked) _mavenFetch(dir),
            secretsJavac(
              dir,
              const ['src/main/java'],
              'classes',
              classpath: locked ? _mavenClasspath : null,
            ),
          ]);
        }
        for (final dir in workspace.goModuleDirs()) {
          final name = workspace.relative(dir);
          await run.step(stage, name, 'analyze.${_goLogName(name)}.log', [
            CiCommand('go', const ['vet', './...'], workingDirectory: dir),
          ]);
        }
        for (final dir in workspace.pythonPackageDirs()) {
          final name = workspace.relative(dir);
          // Byte-compiling every module is the syntax check; a package of
          // the standard library alone needs nothing installed, a locked
          // one is compiled in its venv with its closure.
          final locked = _isLockedPython(dir);
          await run.step(stage, name, 'analyze.${_pythonLogName(name)}.log', [
            if (locked) ..._pythonVenvInstall(dir),
            locked
                ? CiCommand(secretsPythonVenvPython(dir), const [
                    '-m',
                    'compileall',
                    '-q',
                    'src',
                    'tests',
                  ], workingDirectory: dir)
                : _python(['-m', 'compileall', '-q', 'src', 'tests'], dir),
          ]);
        }
        if (Platform.isMacOS) {
          await _extensionTargetBuild(
            run,
            stage,
            target: 'TomSecretsAutofill',
            label: 'TomSecretsAutofill (macOS AutoFill provider)',
            log: 'analyze.autofill.log',
            out: 'autofill',
          );
          // The Safari extension carries the extension's Safari build,
          // which the npm step above made (dist/safari).
          await _extensionTargetBuild(
            run,
            stage,
            target: 'TomSecretsSafari',
            label: 'TomSecretsSafari (Safari Web Extension)',
            log: 'analyze.safari.log',
            out: 'safari',
          );
        }
      case 'test':
        for (final pkg in packages) {
          final noSuite = secretsCiNoSuiteReason(pkg.directory);
          if (noSuite != null) {
            run.skip(stage, pkg.name, '${pkg.logName}.log', noSuite);
            continue;
          }
          final excluded = ciTestTagsOf(pkg.directory, const [
            secretsCiBoundaryTag,
            secretsCiIntegrationTag,
            secretsCiStandaloneTag,
            secretsCiKeychainTag,
            secretsCiScreenshotsTag,
            secretsCiGoldenTag,
          ]);
          await run.step(
            stage,
            pkg.name,
            '${pkg.logName}.log',
            [
              run.tool(pkg, [
                'test',
                if (excluded.isNotEmpty) ...[
                  '--exclude-tags',
                  excluded.join(','),
                ],
              ], env: secretsCiTestEnvironment(workspace, pkg.name)),
            ],
            needsFlutter: pkg.isFlutter,
            counts: true,
          );
        }
        for (final dir in workspace.npmPackageDirs()) {
          final name = workspace.relative(dir);
          await run.step(stage, name, '${_npmLogName(name)}.log', [
            _npm(['ci'], dir),
            _npm(['test'], dir),
          ]);
        }
        for (final dir in workspace.cargoPackageDirs()) {
          final name = workspace.relative(dir);
          await run.step(stage, name, '${_cargoLogName(name)}.log', [
            _cargo(const ['test', '--all-features', '--locked'], dir),
          ]);
        }
        for (final dir in workspace.cmakeProjectDirs()) {
          final name = workspace.relative(dir);
          // Built by :analyze; built again here so :test runs on its own.
          await run.step(stage, name, '${_cmakeLogName(name)}.log', [
            CiCommand('cmake', [
              '-S',
              '.',
              '-B',
              _cmakeBuildDir,
              '-DCMAKE_BUILD_TYPE=Debug',
              '-DCMAKE_COMPILE_WARNING_AS_ERROR=ON',
              ..._cmakeClientSource,
            ], workingDirectory: dir),
            CiCommand('cmake', const [
              '--build',
              _cmakeBuildDir,
              '--config',
              'Debug',
            ], workingDirectory: dir),
            CiCommand('ctest', const [
              '--test-dir',
              _cmakeBuildDir,
              '-C',
              'Debug',
              '--output-on-failure',
            ], workingDirectory: dir),
          ]);
        }
        for (final dir in workspace.javaPackageDirs()) {
          final name = workspace.relative(dir);
          final main = secretsJavaTestMain(dir);
          if (main == null) {
            run.skip(stage, name, '${_javaLogName(name)}.log', 'no AllTests');
            continue;
          }
          final locked = _isLockedMaven(dir);
          await run.step(stage, name, '${_javaLogName(name)}.log', [
            if (locked) _mavenFetch(dir),
            secretsJavac(
              dir,
              const ['src/main/java', 'src/test/java'],
              'test-classes',
              classpath: locked ? _mavenClasspath : null,
            ),
            CiCommand('java', [
              '-cp',
              [
                p.join('build', 'ci', 'test-classes'),
                if (locked) _mavenClasspath,
              ].join(Platform.isWindows ? ';' : ':'),
              main,
            ], workingDirectory: dir),
          ]);
        }
        for (final dir in workspace.goModuleDirs()) {
          final name = workspace.relative(dir);
          // A module without _test.go files (a tool run with go run) has
          // no suite; go test would only report that.
          final hasTests = Directory(dir)
              .listSync(recursive: true)
              .any((e) => e is File && e.path.endsWith('_test.go'));
          if (!hasTests) {
            run.skip(stage, name, '${_goLogName(name)}.log', 'no _test.go');
            continue;
          }
          await run.step(stage, name, '${_goLogName(name)}.log', [
            CiCommand('go', const [
              'test',
              '-count=1',
              './...',
            ], workingDirectory: dir),
          ]);
        }
        for (final dir in workspace.pythonPackageDirs()) {
          final name = workspace.relative(dir);
          if (!Directory(p.join(dir, 'tests')).existsSync()) {
            run.skip(stage, name, '${_pythonLogName(name)}.log', 'no tests/');
            continue;
          }
          final locked = _isLockedPython(dir);
          const unittest = ['-m', 'unittest', 'discover', '-s', 'tests', '-v'];
          await run.step(stage, name, '${_pythonLogName(name)}.log', [
            if (locked) ..._pythonVenvInstall(dir),
            locked
                ? CiCommand(
                    secretsPythonVenvPython(dir),
                    unittest,
                    workingDirectory: dir,
                    environment: const {'PYTHONPATH': 'src'},
                  )
                : _python(unittest, dir, environment: {'PYTHONPATH': 'src'}),
          ]);
        }
        if (Platform.isMacOS) {
          // The AutoFill provider's core (DP-50): CryptoKit and XCTest.
          final kit = p.join(_appMacos, 'TomSecretsAutofillKit');
          await run.step(stage, workspace.relative(kit), 'autofill_kit.log', [
            CiCommand('swift', const ['test'], workingDirectory: kit),
          ]);
          // The Safari extension's handler core: the bridge to the host.
          final safariKit = p.join(_appMacos, 'TomSecretsSafariKit');
          await run.step(
            stage,
            workspace.relative(safariKit),
            'safari_kit.log',
            [
              CiCommand('swift', const ['test'], workingDirectory: safariKit),
            ],
          );
        }
      case 'integration':
        for (final pkg in packages) {
          if (ciTestTagsOf(pkg.directory, const [
            secretsCiIntegrationTag,
          ]).isEmpty) {
            continue;
          }
          await run.step(
            stage,
            pkg.name,
            'integration.${pkg.logName}.log',
            [
              run.tool(pkg, ['test', '--tags', secretsCiIntegrationTag]),
            ],
            needsFlutter: pkg.isFlutter,
            counts: true,
          );
        }
      case 'licences':
        for (final manifest in workspace.uncheckedForeignManifests()) {
          run.fail(
            stage,
            manifest,
            'licences.manifest.${manifest.replaceAll('/', '.')}.log',
            p.basename(manifest) == 'package.json'
                ? 'no package-lock.json beside it: the npm closure check '
                      'reads the lock — run npm install and commit it'
                : p.basename(manifest) == 'pom.xml'
                ? 'it links dependencies and has no dependencies.lock: the '
                      'Maven closure check reads the lock (each jar\'s '
                      'version and SHA-256)'
                : p.basename(manifest) == 'Cargo.toml'
                ? 'no Cargo.lock beside it: the Cargo closure check reads '
                      'the lock — run cargo generate-lockfile and commit it'
                : p.basename(manifest) == 'go.mod'
                ? 'no go.sum beside it: the Go closure check needs the '
                      'module\'s checksums — run go mod tidy and commit it'
                : p.basename(manifest) == 'pyproject.toml'
                ? 'it declares requirements and has no requirements.lock: '
                      'the Python closure check installs the lock and reads '
                      'its distributions — pin the closure with hashes'
                : 'no closure check reads '
                      '${secretsCiForeignManifests[p.basename(manifest)]} '
                      'manifests yet — add one to the licence-boundary check',
          );
        }
        await run.step(stage, 'pub get', 'licences.pub-get.log', [
          for (final pkg in packages) run.tool(pkg, ['pub', 'get']),
        ], needsFlutter: packages.any((pkg) => pkg.isFlutter));
        final build = CiPackage(
          name: 'tom_secrets_build',
          directory: workspace.buildPackageDir,
          isFlutter: false,
        );
        for (final dir in workspace.npmPackageDirs()) {
          // The closure and the direct dev dependencies are classified by
          // their installed licence files; a package that has neither needs
          // no install (and no npm).
          final dev = secretsNpmDevDependencies(dir).isNotEmpty;
          if (!secretsNpmLinksAnything(dir) && !dev) continue;
          final name = workspace.relative(dir);
          await run.step(
            stage,
            '$name npm ci',
            'licences.npm-ci.${_npmLogName(name)}.log',
            [
              _npm(['ci', if (!dev) '--omit=dev'], dir),
            ],
          );
        }
        for (final dir in workspace.cargoPackageDirs()) {
          // The check reads every linked crate's manifest and licence
          // files: fetched from the lock first.
          final name = workspace.relative(dir);
          await run.step(
            stage,
            '$name cargo fetch',
            'licences.cargo-fetch.${_cargoLogName(name)}.log',
            [
              _cargo(const ['fetch', '--locked'], dir),
            ],
          );
        }
        for (final dir in workspace.javaPackageDirs()) {
          // The check reads the locked jars as Maven fetches them.
          if (!_isLockedMaven(dir)) continue;
          final name = workspace.relative(dir);
          await run.step(
            stage,
            '$name mvn dependency:copy-dependencies',
            'licences.mvn-fetch.${_javaLogName(name)}.log',
            [_mavenFetch(dir)],
          );
        }
        for (final dir in workspace.pythonPackageDirs()) {
          // The check reads the locked distributions' licence files as
          // installed: the lock goes into the project's venv first.
          if (!_isLockedPython(dir)) continue;
          final name = workspace.relative(dir);
          await run.step(
            stage,
            '$name pip install',
            'licences.pip-install.${_pythonLogName(name)}.log',
            _pythonVenvInstall(dir),
          );
        }
        for (final dir in workspace.lockedGoModuleDirs()) {
          // The check reads every linked module's licence files: downloaded
          // by their checksums first.
          final name = workspace.relative(dir);
          await run.step(
            stage,
            '$name go mod download',
            'licences.go-download.${_goLogName(name)}.log',
            [
              CiCommand('go', const ['mod', 'download'], workingDirectory: dir),
            ],
          );
        }
        await run.step(stage, 'licence boundary', 'licences.boundary.log', [
          run.tool(build, [
            'test',
            '--tags',
            secretsCiBoundaryTag,
            secretsCiBoundaryTest,
          ]),
        ], counts: true);
      case 'conformance':
        final clients = workspace.clientsRoot;
        await run.step(stage, 'conformance', 'conformance.log', [
          CiCommand(
            Platform.isWindows ? 'py' : 'python3',
            [
              if (Platform.isWindows) '-3',
              p.join('conformance', 'tool', 'conformance.py'),
              'all',
            ],
            workingDirectory: clients,
            // The suite builds the fake service and the runners with the
            // same dart the other stages use.
            environment: {
              if (p.isAbsolute(run.dart))
                'PATH':
                    '${p.dirname(run.dart)}'
                    '${Platform.isWindows ? ';' : ':'}'
                    '${Platform.environment['PATH'] ?? ''}',
            },
          ),
        ]);
      case 'keychain':
        if (!Platform.isMacOS) {
          _checkUserKeychain(run, stage);
          break;
        }
        await run.step(stage, 'keychain', 'keychain.log', [
          run.tool(_buildPackage, ['pub', 'get']),
          run.tool(_buildPackage, [
            'test',
            '--tags',
            secretsCiKeychainTag,
            secretsCiKeychainTest,
          ]),
        ], counts: true);
      case 'standalone':
        await run.step(stage, 'standalone', 'standalone.log', [
          run.tool(_buildPackage, ['pub', 'get']),
          run.tool(_buildPackage, [
            'test',
            '--tags',
            secretsCiStandaloneTag,
            secretsCiStandaloneTest,
          ]),
        ], counts: true);
      case 'resources':
        await run.step(stage, 'resources', 'resources.log', [
          for (final app in _resourceApps)
            _tomResources(run, p.join(workspace.repoRoot, app), check: true),
        ], needsFlutter: true);
      case 'docs':
        await run.step(stage, 'docs', 'docs.log', [
          _npm(['ci'], workspace.buildPackageDir),
          CiCommand('node', [
            p.join('tool', 'check_docs.mjs'),
            ...secretsDocsRoots(workspace),
          ], workingDirectory: workspace.buildPackageDir),
          CiCommand('node', [
            p.join('tool', 'export_article.mjs'),
            '--check',
            p.join(workspace.managerRoot, 'doc'),
          ], workingDirectory: workspace.buildPackageDir),
          run.tool(_buildPackage, [
            'run',
            p.join('tool', 'scenarios.dart'),
            '--check',
          ]),
          CiCommand('node', [
            p.join('tool', 'check_configuration.mjs'),
            secretsConfigurationReference(workspace),
            workspace.managerRoot,
            workspace.clientsRoot,
            workspace.repoRoot,
          ], workingDirectory: workspace.buildPackageDir),
        ]);
      case 'release':
        await _release(run);
      case 'macos-dist':
        await _macosDist(run);
      case 'store':
        await _store(run);
      case 'deb':
        await _deb(run);
      case 'deb-container':
        await _debContainer(run);
      case 'mobile':
        await _mobile(run);
      case 'ios-store':
        await _iosStore(run);
      case 'relay':
        await _relayImage(run);
      case 'system':
        await _systemInstall(run);
      case 'credential':
        await _sealedCredential(run);
      case 'conformance-root':
        await _conformanceRoot(run);
      case 'object':
        await _objectStorage(run);
      case 'gcs':
        await _gcsStorage(run);
      case 'localstack':
        await _localstackSync(run);
      case 'lambda':
        await _lambdaEmulator(run);
      case 'compose':
        await _composeKit(run);
      case 'helm':
        await _helmChart(run);
      case 'node-image':
        await _nodeImage(run);
      case 'node-kind':
        await _nodeKind(run);
      case 'docker-host':
        await _dockerHost(run);
      case 'enclave-key':
        await _enclaveKey(run);
      case 'enclave':
        await _enclaveImage(run);
      case 'signing':
        await _signing(run);
      default:
        throw ArgumentError.value(stage, 'stage', 'not a stage');
    }
  }
}

extension on SecretsCiStages {
  CiPackage get _buildPackage => CiPackage(
    name: 'tom_secrets_build',
    directory: workspace.buildPackageDir,
    isFlutter: false,
  );

  /// The app's macOS folder (the Xcode project, the AutoFill provider).
  String get _appMacos =>
      p.join(workspace.repoRoot, 'tom_secrets_app', 'macos');

  /// `:keychain` on Windows and Linux: the user's own items are as the
  /// snapshot before the first stage found them, and the scratch items
  /// tests leave are deleted.
  void _checkUserKeychain(CiRun run, String stage) {
    const log = 'keychain.log';
    final before = _userKeychainBefore;
    final after = secretsUserKeychainItems();
    if (before == null || after == null) {
      run.skip(
        stage,
        'keychain',
        log,
        'this session reaches no OS keychain (Linux without a D-Bus '
            'session or secret-tool, Windows over SSH)',
      );
      return;
    }
    if (!_startedService) {
      run.skip(
        stage,
        'keychain',
        log,
        'no stage that starts the service ran before it (test, '
            'integration, release)',
      );
      return;
    }
    final scratch = secretsDeleteScratchKeychainItems();
    final changes = secretsKeychainChanges(before, after);
    final report = [
      'the user\'s own items before: ${before.length}, after: '
          '${after.length}',
      ...changes,
      for (final t in scratch) 'scratch item deleted: $t',
    ].join('\n');
    if (changes.isNotEmpty) {
      run.fail(stage, 'keychain', log, report);
      return;
    }
    final logPath = p.join(run.runDir, log);
    File(logPath).writeAsStringSync('$report\n');
    final detail =
        '${after.length} own items unchanged'
        '${scratch.isEmpty ? '' : ', ${scratch.length} scratch items deleted'}';
    run.outcomes.add(
      CiOutcome(
        stage: stage,
        subject: 'keychain',
        ok: true,
        logPath: logPath,
        detail: detail,
      ),
    );
    run.console.writeln('[keychain] green $detail');
  }

  /// An app extension target of the macOS app (the AutoFill provider, the
  /// Safari Web Extension) compiled, unsigned (their entitlements need the
  /// team; the team-signed build embeds them): Flutter's generated Swift
  /// package first, which the Xcode project resolves.
  Future<void> _extensionTargetBuild(
    CiRun run,
    String stage, {
    required String target,
    required String label,
    required String log,
    required String out,
    List<String> settings = const [],
  }) async {
    final app = CiPackage(
      name: workspace.relative(p.join(workspace.repoRoot, 'tom_secrets_app')),
      directory: p.join(workspace.repoRoot, 'tom_secrets_app'),
      isFlutter: true,
    );
    final symroot = p.join(app.directory, 'build', out);
    await run.step(
      stage,
      label,
      log,
      [
        run.tool(app, ['build', 'macos', '--config-only']),
        CiCommand('xcodebuild', [
          '-project',
          'Runner.xcodeproj',
          '-target',
          target,
          '-configuration',
          'Release',
          'CODE_SIGNING_ALLOWED=NO',
          'SYMROOT=$symroot',
          ...settings,
          'build',
        ], workingDirectory: _appMacos),
      ],
      needsFlutter: true,
      produces: p.join(
        symroot,
        'Release',
        '$target.appex',
        'Contents',
        'Info.plist',
      ),
    );
  }

  /// The relay server's container image, tagged with its version (part-relay,
  /// DP-67): `docker build` of the package, whose Dockerfile builds the AOT
  /// bundle and puts it on `scratch`.
  /// The system install's check in a throwaway container (as root there,
  /// never on this machine).
  Future<void> _systemInstall(CiRun run) async {
    const stage = 'system';
    await run.step(stage, 'container', 'system.container.log', [
      CiCommand('docker', [
        'run',
        '--rm',
        '-v',
        '${workspace.managerRoot}:/mnt/manager:ro',
        '-v',
        '${workspace.clientsRoot}:/mnt/clients:ro',
        '-v',
        '${p.join(workspace.buildPackageDir, 'tool')}:/mnt/tool:ro',
        secretsSystemCheckImage,
        'bash',
        '/mnt/tool/system_install_check.sh',
      ], workingDirectory: workspace.buildPackageDir),
    ]);
  }

  /// The unattended start from a sealed systemd credential, in a throwaway
  /// privileged container whose first process becomes systemd (never on
  /// this machine); the check's own log is written into the run's folder.
  Future<void> _sealedCredential(CiRun run) async {
    const stage = 'credential';
    await run.step(stage, 'container', 'credential.container.log', [
      CiCommand('docker', [
        'run',
        '--rm',
        '--privileged',
        '--cgroupns=private',
        '--tmpfs',
        '/run',
        '--tmpfs',
        '/run/lock',
        '-v',
        '${workspace.managerRoot}:/mnt/manager:ro',
        '-v',
        '${workspace.clientsRoot}:/mnt/clients:ro',
        '-v',
        '${p.join(workspace.buildPackageDir, 'tool')}:/mnt/tool:ro',
        '-v',
        '${run.runDir}:/mnt/out',
        secretsSystemCheckImage,
        'bash',
        '/mnt/tool/sealed_credential_check.sh',
      ], workingDirectory: workspace.buildPackageDir),
    ]);
  }

  /// The Linux release and its Debian packages built in a throwaway Ubuntu
  /// 24.04 container for one architecture ([secretsDebArchVariable]), from
  /// the working trees of the three repositories; the packages and the
  /// container's logs copied to `release/<version>/`. The apps' resource
  /// files are checked here first: the container has no resourcekit.
  Future<void> _debContainer(CiRun run) async {
    const stage = 'deb-container';
    final String arch;
    try {
      arch = secretsDebContainerArch(secretsReleasePlatform());
    } on ArgumentError catch (e) {
      run.fail(stage, 'arch', 'deb-container.log', '${e.message}');
      return;
    }
    final build = workspace.buildPackageDir;
    await run.step(stage, 'resources', 'deb-container.resources.log', [
      for (final app in _resourceApps)
        _tomResources(run, p.join(workspace.repoRoot, app), check: true),
    ], needsFlutter: true);
    if (!run.outcomes.last.ok) return;

    final image = secretsDebBuildImage(arch);
    final replaced = secretsImageId(image);
    await run.step(stage, 'image', 'deb-container.image.log', [
      CiCommand('docker', [
        'build',
        '-q',
        '--pull',
        '--platform',
        'linux/$arch',
        '-t',
        image,
        '-f',
        p.join(build, 'linux', 'Dockerfile.deb'),
        p.join(build, 'linux'),
      ], workingDirectory: build),
    ]);
    if (!run.outcomes.last.ok) return;
    final dropped = secretsDropReplacedImage(replaced, image);
    if (dropped != null) run.console.writeln('    $dropped');

    final version = secretsPubspecVersion(
      p.join(workspace.repoRoot, 'tom_secrets_app', 'pubspec.yaml'),
    );
    final outDir = p.join(build, 'release', version);
    Directory(p.join(outDir, 'deb')).createSync(recursive: true);
    final name = 'tsm-deb-build-$pid';
    try {
      await run.step(stage, 'container', 'deb-container.start.log', [
        secretsDebContainerStart(
          name: name,
          image: image,
          arch: arch,
          app: workspace.repoRoot,
          manager: workspace.managerRoot,
          clients: workspace.clientsRoot,
          outDir: outDir,
          workingDirectory: build,
        ),
        CiCommand('docker', [
          'exec',
          name,
          'sh',
          '-c',
          secretsDebCopyInScript(),
        ], workingDirectory: build),
      ]);
      if (!run.outcomes.last.ok) return;
      final revision =
          Platform.environment[secretsDebRevisionVariable]?.trim() ?? '';
      await run.step(stage, 'build', 'deb-container.build.log', [
        CiCommand('docker', [
          'exec',
          '-e',
          '$secretsDebRevisionVariable=${revision.isEmpty ? '1' : revision}',
          '-e',
          '$secretsResourcesCheckedVariable=1',
          '-w',
          '$secretsDebContainerApp/tom_secrets_build',
          name,
          'dart',
          'run',
          p.posix.join('bin', 'tom_secrets_build.dart'),
          ':release',
          ':deb',
        ], workingDirectory: build),
      ]);
      await run.step(stage, 'copy-out', 'deb-container.copy_out.log', [
        CiCommand('docker', [
          'exec',
          name,
          'sh',
          '-c',
          secretsDebCopyOutScript(version, owner: secretsHostOwner()),
        ], workingDirectory: build),
      ]);
    } finally {
      Process.runSync('docker', ['rm', '-f', name]);
    }
  }

  /// The conformance suite as root in a throwaway container, where the
  /// cases that need a second user run (never on this machine).
  Future<void> _conformanceRoot(CiRun run) async {
    const stage = 'conformance-root';
    await run.step(stage, 'container', 'conformance-root.container.log', [
      CiCommand('docker', [
        'run',
        '--rm',
        '-v',
        '${workspace.clientsRoot}:/mnt/clients:ro',
        '-v',
        '${p.join(workspace.buildPackageDir, 'tool')}:/mnt/tool:ro',
        secretsSystemCheckImage,
        'bash',
        '/mnt/tool/conformance_root_check.sh',
      ], workingDirectory: workspace.buildPackageDir),
    ]);
  }

  /// The tsm server's `object` storage against MinIO and its store on
  /// PostgreSQL, in throwaway containers (never real cloud storage): the
  /// test profile `object` of tom_secrets_relay's buildkit.yaml.
  Future<void> _objectStorage(CiRun run) async {
    const stage = 'object';
    await run.step(stage, 'minio', 'object.minio.log', [
      _testProfile(p.join(workspace.repoRoot, 'tom_secrets_relay'), 'object'),
    ]);
  }

  /// The tsm server's `object` storage with its Google Cloud workload
  /// identity against a GCS emulator in a throwaway container (never real
  /// cloud storage): the test profile `gcs` of tom_secrets_relay.
  Future<void> _gcsStorage(CiRun run) async {
    const stage = 'gcs';
    await run.step(stage, 'emulator', 'gcs.emulator.log', [
      _testProfile(p.join(workspace.repoRoot, 'tom_secrets_relay'), 'gcs'),
    ]);
  }

  /// `tsm sync` into AWS Secrets Manager and Parameter Store against
  /// LocalStack in a throwaway container (never a real AWS account): the
  /// test profile `localstack` of tsm.
  Future<void> _localstackSync(CiRun run) async {
    const stage = 'localstack';
    await run.step(stage, 'sync', 'localstack.sync.log', [
      _testProfile(
        p.join(workspace.clientsRoot, 'clients', 'dart', 'tsm'),
        'localstack',
      ),
    ]);
  }

  /// `testkit :test --profile <profile>` in [package]: the profile's
  /// services started, its tests run, the services removed. `--baseline`
  /// makes the package's tracking file in a fresh checkout, which has none.
  CiCommand _testProfile(String package, String profile) => CiCommand(
    'testkit',
    [':test', '--baseline', '--profile', profile],
    workingDirectory: package,
  );

  /// The Lambda extension in the AWS Lambda Runtime Interface Emulator,
  /// against a fake gateway and a fake AWS KMS (never a real account).
  Future<void> _lambdaEmulator(CiRun run) async {
    const stage = 'lambda';
    await run.step(stage, 'emulator', 'lambda.emulator.log', [
      CiCommand(
        'go',
        const [
          'test',
          '-count=1',
          '-v',
          '-run',
          'TestLambdaEmulator',
          './internal/extension/',
        ],
        workingDirectory: p.join(
          workspace.clientsRoot,
          'clients',
          'go',
          'serverless',
        ),
        environment: const {'TSM_LAMBDA_RIE': '1'},
      ),
    ]);
  }

  /// The tsm server's image, tagged for ghcr, with its SBOM.
  Future<void> _relayImage(CiRun run) async {
    const stage = 'relay';
    final relay = p.join(workspace.repoRoot, 'tom_secrets_relay');
    final version = secretsPubspecVersion(p.join(relay, 'pubspec.yaml'));
    final out = p.join(workspace.buildPackageDir, 'release', 'server-$version');
    Directory(out).createSync(recursive: true);
    await run.step(stage, 'image', 'relay.image.log', [
      // The repository's root is the context: the relay and its path
      // dependency tom_secrets_relay_api (Dockerfile.dockerignore).
      CiCommand('docker', [
        'build',
        '--pull',
        '-f',
        p.join('tom_secrets_relay', 'Dockerfile'),
        '-t',
        secretsRelayImageTag(version),
        '-t',
        secretsServerImage(version),
        for (final MapEntry(:key, :value) in secretsServerImageLabels(
          version,
        ).entries) ...['--label', '$key=$value'],
        '.',
      ], workingDirectory: workspace.repoRoot),
    ]);
    // No key, key file, token or bundle baked into the image (protocol.md
    // 6.27): tsm doctor --image exports its file system into the build's
    // scratch folder and fails the stage on a finding.
    final tsmDir = p.join(workspace.clientsRoot, 'clients', 'dart', 'tsm');
    final tsmPackage = CiPackage(
      name: workspace.relative(tsmDir),
      directory: tsmDir,
      isFlutter: false,
    );
    final scratch = p.join(workspace.buildPackageDir, 'ztmp');
    Directory(scratch).createSync(recursive: true);
    final check = run.tool(tsmPackage, [
      'run',
      'bin/tsm.dart',
      'doctor',
      '--image',
      secretsServerImage(version),
    ]);
    await run.step(stage, 'image-check', 'relay.image_check.log', [
      run.tool(tsmPackage, ['pub', 'get']),
      CiCommand(
        check.executable,
        check.arguments,
        workingDirectory: check.workingDirectory,
        environment: {...check.environment, 'TMPDIR': scratch},
      ),
    ]);
    // The image passed its check: the earlier versions' images go.
    await _dartStep(
      run,
      stage,
      'image-cleanup',
      'relay.image_cleanup.log',
      () => secretsReplacedRelayImages(version),
    );
    // The SBOM of what the executable is compiled from: the locked Dart
    // closure (an AOT binary on scratch carries no package metadata a
    // scanner could read).
    await run.step(stage, 'sbom', 'relay.sbom.log', [
      CiCommand('docker', [
        'run',
        '--rm',
        '-v',
        '$relay:/src:ro',
        '-v',
        '$out:/out',
        secretsSyftImage,
        'scan',
        'dir:/src',
        '--source-name',
        'tom-secrets-server',
        '--source-version',
        version,
        '--exclude',
        './.dart_tool/**',
        '-o',
        'spdx-json=/out/${secretsServerSbomFile(version)}',
      ], workingDirectory: workspace.buildPackageDir),
    ]);
  }

  /// The Compose kit (tom_secrets_relay/deploy/compose) started as a user
  /// would, with MinIO, from the image `:relay` builds; then the relay's
  /// deploy smoke test against it. The project and its volumes are removed
  /// at the end, red or green.
  Future<void> _composeKit(CiRun run) async {
    const stage = 'compose';
    final relay = p.join(workspace.repoRoot, 'tom_secrets_relay');
    final version = secretsPubspecVersion(p.join(relay, 'pubspec.yaml'));
    await _relayImage(run);
    final project = 'tsm-smoke-$pid';
    final work = p.join(relay, '.dart_tool', 'compose-smoke-$pid');
    final compose = ['compose', '-p', project];
    late int port;
    try {
      if (!await _dartStep(run, stage, 'kit', 'compose.kit.log', () async {
        port = await secretsFreePort();
        return secretsWriteComposeRun(
          kit: p.join(relay, 'deploy', 'compose'),
          work: work,
          image: secretsServerImage(version),
          port: port,
          relayPort: await secretsFreePort(),
        );
      })) {
        return;
      }
      // The plain kit and the tunnel profile.
      await run.step(stage, 'config', 'compose.config.log', [
        CiCommand('docker', [...compose, 'config'], workingDirectory: work),
        CiCommand('docker', [
          ...compose,
          '--profile',
          'tunnel',
          'config',
        ], workingDirectory: work),
      ]);
      if (!run.outcomes.last.ok) return;
      await run.step(stage, 'up', 'compose.up.log', [
        CiCommand('docker', [
          ...compose,
          ...secretsComposeFiles,
          'up',
          '-d',
          '--wait',
        ], workingDirectory: work),
      ]);
      if (!run.outcomes.last.ok) {
        await _diagnose(run, 'compose.up.diagnostics.log', [
          [
            'docker',
            ...compose,
            ...secretsComposeFiles,
            'logs',
            '--tail',
            '80',
          ],
        ], workingDirectory: work);
        return;
      }
      final url = 'http://127.0.0.1:$port';
      if (!await _dartStep(
        run,
        stage,
        'ready',
        'compose.ready.log',
        () async => [await secretsWaitReady(url, attempts: 1)],
      )) {
        return;
      }
      // The owner key out of the volume.
      await run.step(stage, 'keys', 'compose.keys.log', [
        CiCommand('docker', [
          ...compose,
          'cp',
          'server:/data/store/keys',
          p.join(work, 'keys'),
        ], workingDirectory: work),
      ]);
      if (!run.outcomes.last.ok) return;
      await run.step(stage, 'smoke', 'compose.smoke.log', [
        CiCommand(
          run.dart,
          ['test', 'test/deploy_smoke_test.dart', '--reporter', 'expanded'],
          workingDirectory: relay,
          environment: {
            'TSM_SMOKE_URL': url,
            'TSM_SMOKE_KEYS': p.join(work, 'keys'),
            'TSM_SMOKE_STORAGE': 'object',
          },
        ),
      ], counts: true);
      if (!run.outcomes.last.ok) {
        await _diagnose(run, 'compose.smoke.diagnostics.log', [
          [
            'docker',
            ...compose,
            ...secretsComposeFiles,
            'logs',
            '--tail',
            '80',
            'server',
          ],
        ], workingDirectory: work);
      }
    } finally {
      if (Directory(work).existsSync()) {
        Process.runSync('docker', [
          ...compose,
          ...secretsComposeFiles,
          'down',
          '-v',
        ], workingDirectory: work);
        Directory(work).deleteSync(recursive: true);
      }
    }
  }

  /// The Helm chart (tom_secrets_relay/deploy/helm): linted, the plain
  /// manifests equal to its rendering (`TSM_HELM_WRITE=1` writes them), the
  /// cloud examples and the update path rendered, then installed into a
  /// throwaway kind cluster from the image `:relay` builds, with the relay's
  /// deploy smoke test through a port-forward. The cluster is deleted at the
  /// end, red or green.
  Future<void> _helmChart(CiRun run) async {
    const stage = 'helm';
    final relay = p.join(workspace.repoRoot, 'tom_secrets_relay');
    final version = secretsPubspecVersion(p.join(relay, 'pubspec.yaml'));
    await _relayImage(run);
    final image = secretsServerImage(version);
    final helmImage = secretsSetting(
      secretsHelmImageVariable,
      secretsHelmImageDefault,
    );
    final chart = p.join(relay, 'deploy', 'helm', 'tom-secrets-server');
    final manifests = p.join(
      relay,
      'deploy',
      'kubernetes',
      'tom-secrets-server.yaml',
    );
    final cluster = 'tsm-helm-$pid';
    final work = p.join(relay, '.dart_tool', 'helm-kind-$pid');
    final kubeconfig = p.join(work, 'kubeconfig');
    final kube = {'KUBECONFIG': kubeconfig};
    List<String> helm(List<String> args, {String mount = ''}) => [
      'run',
      '--rm',
      '-v',
      '$chart:/chart:ro',
      if (mount.isNotEmpty) ...['-v', mount],
      helmImage,
      ...args,
    ];
    Process? portForward;
    try {
      Directory(work).createSync(recursive: true);
      await run.step(stage, 'lint', 'helm.lint.log', [
        CiCommand(
          'docker',
          helm(['lint', '--strict', '/chart']),
          workingDirectory: relay,
        ),
      ]);
      if (!run.outcomes.last.ok) return;
      if (!await _dartStep(
        run,
        stage,
        'manifests',
        'helm.manifests.log',
        () async {
          final rendered = secretsPlainManifests(
            await secretsRunOrThrow(
              'helm template',
              'docker',
              helm(['template', 'tsm', '/chart', '--namespace', 'tsm']),
            ),
          );
          if (Platform.environment[secretsHelmWriteVariable] == '1') {
            File(manifests)
              ..parent.createSync(recursive: true)
              ..writeAsStringSync(rendered);
            return ['written: $manifests'];
          }
          if (!File(manifests).existsSync() ||
              File(manifests).readAsStringSync() != rendered) {
            throw StateError(
              "$manifests is not the chart's rendering "
              '(run with $secretsHelmWriteVariable=1)',
            );
          }
          return ["$manifests is the chart's rendering"];
        },
      )) {
        return;
      }
      if (!await _dartStep(
        run,
        stage,
        'cloud-examples',
        'helm.cloud.log',
        () async {
          final lines = <String>[];
          final cloud = Directory(p.join(relay, 'deploy', 'cloud'));
          final values = [
            for (final e in cloud.listSync(recursive: true))
              if (e is File &&
                  p.basename(e.path).startsWith('values-') &&
                  e.path.endsWith('.yaml') &&
                  p.dirname(p.dirname(e.path)) == cloud.path)
                e.path,
          ]..sort();
          for (final v in values) {
            await secretsRunOrThrow(
              'helm template -f ${p.relative(v, from: relay)}',
              'docker',
              helm([
                'template',
                'tsm',
                '/chart',
                '-f',
                '/v/${p.basename(v)}',
              ], mount: '${p.dirname(v)}:/v:ro'),
            );
            lines.add('renders: ${p.relative(v, from: relay)}');
          }
          return lines;
        },
      )) {
        return;
      }
      if (!await _dartStep(
        run,
        stage,
        'update-path',
        'helm.update.log',
        () async {
          final rendered = await secretsRunOrThrow(
            'helm template with the node service and the gateway',
            'docker',
            helm([
              'template',
              'tsm',
              '/chart',
              '--namespace',
              'tsm',
              ...secretsUpdatePathSets,
            ]),
          );
          final problems = secretsUpdatePathProblems(rendered);
          if (problems.isNotEmpty) throw StateError(problems.join('; '));
          return ["renders: the DaemonSet's and the gateway's update path"];
        },
      )) {
        return;
      }
      late String publicKey;
      if (!await _dartStep(
        run,
        stage,
        'owner-key',
        'helm.owner_key.log',
        () async {
          Directory(p.join(work, 'keys')).createSync(recursive: true);
          final out = await secretsRunOrThrow('owner keygen', run.dart, [
            'run',
            'bin/tom_secrets_relay.dart',
            'owner',
            'keygen',
            p.join(work, 'keys', 'owner-key.json'),
          ], workingDirectory: relay);
          final key = secretsOwnerPublicKey(out);
          if (key == null) {
            throw StateError('owner keygen printed no public key');
          }
          publicKey = key;
          return ['the owner key of this run: ${p.join(work, 'keys')}'];
        },
      )) {
        return;
      }
      await run.step(stage, 'cluster', 'helm.cluster.log', [
        CiCommand('kind', [
          'create',
          'cluster',
          '--name',
          cluster,
          '--kubeconfig',
          kubeconfig,
          '--wait',
          '180s',
        ], workingDirectory: work),
        CiCommand('kind', [
          'load',
          'docker-image',
          image,
          '--name',
          cluster,
        ], workingDirectory: work),
        CiCommand(
          'kubectl',
          ['create', 'namespace', 'tsm'],
          workingDirectory: work,
          environment: kube,
        ),
      ]);
      if (!run.outcomes.last.ok) return;
      if (!await _dartStep(run, stage, 'render', 'helm.render.log', () async {
        final chartCopy = p.join(work, 'chart');
        await secretsRunOrThrow('cp', 'cp', ['-R', chart, chartCopy]);
        File(p.join(work, 'values.yaml'))
            .writeAsStringSync(secretsHelmRunValues(image, publicKey));
        final rendered = await secretsRunOrThrow('helm template', 'docker', [
          'run',
          '--rm',
          '-v',
          '$work:/work:ro',
          helmImage,
          'template',
          'tsm',
          '/work/chart',
          '--namespace',
          'tsm',
          '-f',
          '/work/values.yaml',
        ]);
        File(p.join(work, 'install.yaml')).writeAsStringSync(rendered);
        return ["the chart rendered with the run's values"];
      })) {
        return;
      }
      await run.step(stage, 'install', 'helm.install.log', [
        CiCommand(
          'kubectl',
          ['-n', 'tsm', 'apply', '-f', p.join(work, 'install.yaml')],
          workingDirectory: work,
          environment: kube,
        ),
        CiCommand(
          'kubectl',
          [
            '-n',
            'tsm',
            'rollout',
            'status',
            'statefulset/tsm-tom-secrets-server',
            '--timeout=240s',
          ],
          workingDirectory: work,
          environment: kube,
        ),
      ]);
      if (!run.outcomes.last.ok) {
        await _diagnose(run, 'helm.install.diagnostics.log', [
          [
            'kubectl',
            '-n',
            'tsm',
            'describe',
            'pod',
            '-l',
            'app.kubernetes.io/instance=tsm',
          ],
          [
            'kubectl',
            '-n',
            'tsm',
            'logs',
            '-l',
            'app.kubernetes.io/instance=tsm',
            '--tail=40',
          ],
        ], environment: kube);
        return;
      }
      final port = await secretsFreePort();
      final url = 'http://127.0.0.1:$port';
      if (!await _dartStep(
        run,
        stage,
        'port-forward',
        'helm.port_forward.log',
        () async {
          portForward = await Process.start('kubectl', [
            '-n',
            'tsm',
            'port-forward',
            'svc/tsm-tom-secrets-server',
            '$port:47910',
          ], environment: kube);
          unawaited(portForward!.stdout.drain<void>());
          unawaited(portForward!.stderr.drain<void>());
          return [await secretsWaitReady(url)];
        },
      )) {
        return;
      }
      await run.step(stage, 'smoke', 'helm.smoke.log', [
        CiCommand(
          run.dart,
          ['test', 'test/deploy_smoke_test.dart', '--reporter', 'expanded'],
          workingDirectory: relay,
          environment: {
            'TSM_SMOKE_URL': url,
            'TSM_SMOKE_KEYS': p.join(work, 'keys'),
            'TSM_SMOKE_STORAGE': 'local',
          },
        ),
      ], counts: true);
      if (!run.outcomes.last.ok) {
        await _diagnose(run, 'helm.smoke.diagnostics.log', [
          [
            'kubectl',
            '-n',
            'tsm',
            'logs',
            '-l',
            'app.kubernetes.io/instance=tsm',
            '--tail=60',
          ],
        ], environment: kube);
      }
    } finally {
      portForward?.kill();
      Process.runSync('kind', [
        'delete',
        'cluster',
        '--name',
        cluster,
        '--kubeconfig',
        kubeconfig,
      ]);
      if (Directory(work).existsSync()) {
        Directory(work).deleteSync(recursive: true);
      }
    }
  }

  /// The node service's image (K-A), for both architectures: the build
  /// context assembled, each image built and checked, the host's tagged as
  /// the published name, the versions it replaces removed, then nothing
  /// baked in.
  Future<void> _nodeImage(CiRun run) async {
    const stage = 'node-image';
    final version = _nodeImageVersion;
    final tsmDir = p.join(workspace.clientsRoot, 'clients', 'dart', 'tsm');
    final context = secretsNodeImageContextDir(workspace.buildPackageDir);
    if (!await _dartStep(
      run,
      stage,
      'context',
      'node.context.log',
      () => secretsWriteNodeImageContext(
        context,
        managerRoot: workspace.managerRoot,
        tsmDir: tsmDir,
        buildPackageDir: workspace.buildPackageDir,
      ),
    )) {
      return;
    }
    final host = secretsHostDockerArch();
    for (final arch in [host, host == 'arm64' ? 'amd64' : 'arm64']) {
      final tag = 'tom-secrets-node:$version-$arch';
      await run.step(stage, 'build-$arch', 'node.build_$arch.log', [
        CiCommand('docker', [
          'build',
          '--platform',
          'linux/$arch',
          '-f',
          p.join(context, 'node', 'Dockerfile'),
          ...secretsNodeImageLabels(version),
          '-t',
          tag,
          context,
        ], workingDirectory: workspace.buildPackageDir),
      ]);
      if (!run.outcomes.last.ok) return;
      if (!await _dartStep(
        run,
        stage,
        'check-$arch',
        'node.check_$arch.log',
        () => secretsCheckNodeImage(tag, arch),
      )) {
        return;
      }
    }
    await run.step(stage, 'tag', 'node.tag.log', [
      CiCommand('docker', [
        'tag',
        'tom-secrets-node:$version-$host',
        secretsNodeImage(version),
      ], workingDirectory: workspace.buildPackageDir),
    ]);
    if (!run.outcomes.last.ok) return;
    // The earlier versions' images this one replaces, by name.
    await _dartStep(
      run,
      stage,
      'image-cleanup',
      'node.image_cleanup.log',
      () => [
        ...secretsDropOtherTags('tom-secrets-node', [
          '$version-amd64',
          '$version-arm64',
        ]),
        ...secretsDropOtherTags(secretsNodeImageRepository, [version]),
      ],
    );
    // No key, key file, token or bundle baked into the image (protocol.md
    // 6.27), as for the tsm server's.
    final tsmPackage = CiPackage(
      name: workspace.relative(tsmDir),
      directory: tsmDir,
      isFlutter: false,
    );
    final scratch = p.join(workspace.buildPackageDir, 'ztmp');
    Directory(scratch).createSync(recursive: true);
    final check = run.tool(tsmPackage, [
      'run',
      'bin/tsm.dart',
      'doctor',
      '--image',
      secretsNodeImage(version),
    ]);
    await run.step(stage, 'image-check', 'node.image_check.log', [
      run.tool(tsmPackage, ['pub', 'get']),
      CiCommand(
        check.executable,
        check.arguments,
        workingDirectory: check.workingDirectory,
        environment: {...check.environment, 'TMPDIR': scratch},
      ),
    ]);
  }

  /// The Nitro enclave image (security.md, Measured key release): built
  /// twice without the cache, each into an EIF with nitro-cli in a
  /// container, the builds' PCRs compared (reproducible), the EIF and its
  /// measurements beside the release, checked with describe-eif.
  Future<void> _enclaveImage(CiRun run) async {
    const stage = 'enclave';
    final version = _nodeImageVersion;
    final build = workspace.buildPackageDir;
    final signing = secretsEnclaveSigningDir();
    for (final f in ['key.pem', 'cert.pem']) {
      if (!File(p.join(signing, f)).existsSync()) {
        run.fail(
          stage,
          'signing-key',
          'enclave.signing_key.log',
          'no ${p.join(signing, f)}: make the enclave signing key with '
              'buildkit :pipeline ci -- :enclave-key (or set '
              '$secretsEnclaveSigningVariable)',
        );
        return;
      }
    }
    final context = p.join(build, '.dart_tool', 'enclave', 'context');
    final out = p.join(build, 'release', 'enclave-$version');
    final work = p.join(context, 'eif');
    if (!await _dartStep(run, stage, 'context', 'enclave.context.log', () {
      final lines = secretsWriteEnclaveImageContext(
        context,
        managerRoot: workspace.managerRoot,
        buildPackageDir: build,
      );
      Directory(work).createSync(recursive: true);
      Directory(out).createSync(recursive: true);
      return lines;
    })) {
      return;
    }
    if (secretsImageId(secretsNitroCliImage) == null) {
      await run.step(stage, 'nitro-cli', 'enclave.nitro_cli.log', [
        CiCommand('docker', [
          'build',
          '-t',
          secretsNitroCliImage,
          '-f',
          p.join(build, 'enclave', 'Dockerfile.nitro-cli'),
          p.join(build, 'enclave'),
        ], workingDirectory: build),
      ]);
      if (!run.outcomes.last.ok) return;
    }
    for (final n in [1, 2]) {
      final tag = 'tom-secrets-enclave:$version-build$n';
      await run.step(stage, 'build-$n', 'enclave.build_$n.log', [
        CiCommand('docker', [
          'build',
          '--no-cache',
          '-f',
          p.join(context, 'enclave', 'Dockerfile'),
          '--label',
          'org.opencontainers.image.version=$version',
          '-t',
          tag,
          context,
        ], workingDirectory: build),
      ]);
      if (!run.outcomes.last.ok) return;
      if (!await _dartStep(
        run,
        stage,
        'eif-$n',
        'enclave.eif_$n.log',
        () => secretsBuildEif(
          tag: tag,
          work: work,
          signing: signing,
          eif: 'enclave$n.eif',
          measurements: 'measurements$n.json',
        ),
      )) {
        return;
      }
    }
    if (!await _dartStep(run, stage, 'reproducible', 'enclave.pcrs.log', () {
      final a = secretsMeasurements(
        File(p.join(work, 'measurements1.json')).readAsStringSync(),
      );
      final b = secretsMeasurements(
        File(p.join(work, 'measurements2.json')).readAsStringSync(),
      );
      final differ = secretsPcrDifferences(a, b);
      if (differ.isNotEmpty) {
        throw StateError(
          'differs between two builds of the same source: '
          '${differ.join('; ')}',
        );
      }
      return [
        for (final pcr in secretsReproduciblePcrs)
          '$pcr ${'${a[pcr]}'.substring(0, 24)}... the same',
      ];
    })) {
      return;
    }
    final arch = secretsEnclaveArch();
    final eif = 'tom-secrets-enclave-$version-$arch.eif';
    late Map<String, Object?> record;
    if (!await _dartStep(run, stage, 'release', 'enclave.release.log', () {
      File(p.join(work, 'enclave1.eif')).copySync(p.join(out, eif));
      // Build 1 lives on as <version>; the earlier versions' images go, by
      // name.
      Process.runSync('docker', [
        'tag',
        'tom-secrets-enclave:$version-build1',
        'tom-secrets-enclave:$version',
      ]);
      Process.runSync('docker', [
        'rmi',
        '-f',
        'tom-secrets-enclave:$version-build2',
      ]);
      Process.runSync('docker', ['rmi', 'tom-secrets-enclave:$version-build1']);
      final removed = secretsDropOtherTags('tom-secrets-enclave', [version]);
      record = secretsWriteEnclaveRecord(
        measurements: secretsMeasurements(
          File(p.join(work, 'measurements1.json')).readAsStringSync(),
        ),
        out: out,
        eif: eif,
        version: version,
        arch: arch,
      );
      return [...removed, 'wrote $eif, enclave.pcrs.json, SHA256SUMS in $out'];
    })) {
      return;
    }
    await _dartStep(run, stage, 'describe', 'enclave.describe.log', () async {
      final r = await Process.run('docker', [
        'run',
        '--rm',
        '-v',
        '$out:/out:ro',
        secretsNitroCliImage,
        'describe-eif',
        '--eif-path',
        '/out/$eif',
      ]);
      if (r.exitCode != 0) {
        throw StateError('describe-eif failed: ${r.stderr}'.trim());
      }
      final problems = secretsDescribeProblems(
        jsonDecode('${r.stdout}') as Map<String, Object?>,
        record,
      );
      if (problems.isNotEmpty) throw StateError(problems.join('; '));
      return [
        'measurements and signature checked',
        'enclave image $version ($arch) built',
      ];
    });
  }

  /// The enclave signing key, made once and never replaced.
  Future<void> _enclaveKey(CiRun run) async {
    const stage = 'enclave-key';
    if (Platform.isWindows) {
      run.skip(
        stage,
        'key',
        'enclave_key.log',
        'the key file\'s modes are set with chmod: make it on macOS or Linux',
      );
      return;
    }
    await _dartStep(
      run,
      stage,
      'key',
      'enclave_key.log',
      () async => [
        await secretsMakeEnclaveSigningKey(secretsEnclaveSigningDir()),
      ],
    );
  }

  /// The node service (K-A, protocol.md 6.29) end to end in throwaway kind
  /// clusters: the image `:node-image` builds and a variant of it with
  /// another digest, a folder shared with the cluster's node, a registry
  /// beside the cluster holding the image under four tags, then the
  /// service's kind tests (the node service, the CSI provider, the
  /// sidecar, sync), and in a second cluster with three workers the rolling
  /// update from the previous node image. Clusters, registry, images and
  /// folder go at the end, red or green (`TSM_NODE_KIND_KEEP=1` keeps a red
  /// run's cluster).
  /// The Docker host's service end to end (D-A, protocol.md 6.34).
  Future<void> _dockerHost(CiRun run) async {
    const stage = 'docker-host';
    await _nodeImage(run);
    if (!run.outcomes.last.ok) return;
    final image = secretsNodeImage(_nodeImageVersion);
    final service = p.join(workspace.managerRoot, 'tom_secrets_service');
    final work = p.join(
      Directory(service).resolveSymbolicLinksSync(),
      '.dart_tool',
      'docker-host-$pid',
    );
    final share = p.join(work, 'share');
    try {
      Directory(share).createSync(recursive: true);
      await run.step(stage, 'tests', 'docker_host.tests.log', [
        CiCommand(
          run.dart,
          ['test', 'test/docker_host_test.dart', '--reporter', 'expanded'],
          workingDirectory: service,
          environment: {
            'TSM_DOCKER_HOST_IMAGE': image,
            'TSM_DOCKER_HOST_SHARE': share,
            'TSM_DOCKER_HOST_DIND': secretsSetting(
              secretsDockerHostDindVariable,
              secretsDockerHostDindDefault,
            ),
          },
        ),
      ], counts: true);
    } finally {
      if (Platform.environment['TSM_DOCKER_HOST_KEEP'] != '1') {
        try {
          Directory(work).deleteSync(recursive: true);
        } on FileSystemException {
          // A file the test host's root wrote: removed with its folder by
          // the next run's clean-up of .dart_tool.
        }
      }
    }
  }

  Future<void> _nodeKind(CiRun run) async {
    const stage = 'node-kind';
    await _nodeImage(run);
    if (!run.outcomes.last.ok) return;
    final image = secretsNodeImage(_nodeImageVersion);
    final service = p.join(workspace.managerRoot, 'tom_secrets_service');
    final chart = p.join(
      workspace.repoRoot,
      'tom_secrets_relay',
      'deploy',
      'helm',
      'tom-secrets-server',
    );
    final helmImage = secretsSetting(
      secretsHelmImageVariable,
      secretsHelmImageDefault,
    );
    final skopeoImage = secretsSetting(
      secretsSkopeoImageVariable,
      secretsSkopeoImageDefault,
    );
    final socatImage = secretsSetting(
      secretsSocatImageVariable,
      secretsSocatImageDefault,
    );
    final previous = secretsSetting(
      secretsNodeKindPreviousVariable,
      secretsNodeKindPreviousDefault,
    );
    final cluster = 'tsm-node-$pid';
    final updateCluster = 'tsm-update-$pid';
    final registry = 'tsm-registry-$pid';
    final other = '${image.substring(0, image.lastIndexOf(':'))}:other-$pid';
    final variants = [
      for (final t in ['a', 'b', 'c', 'd']) 'tsm-node-kind-$pid:$t',
    ];
    final work = p.join(
      Directory(service).resolveSymbolicLinksSync(),
      '.dart_tool',
      'node-kind-$pid',
    );
    final share = p.join(work, 'share');
    final kubeconfig = p.join(work, 'kubeconfig');
    final updateKubeconfig = p.join(work, 'kubeconfig-update');
    final kube = {'KUBECONFIG': kubeconfig};
    CiCommand docker(List<String> args) =>
        CiCommand('docker', args, workingDirectory: work);
    var keep = false;
    try {
      Directory(share).createSync(recursive: true);
      await run.step(stage, 'lint', 'node_kind.lint.log', [
        docker([
          'run',
          '--rm',
          '-v',
          '$chart:/chart:ro',
          helmImage,
          'lint',
          '--strict',
          '/chart',
        ]),
      ]);
      if (!run.outcomes.last.ok) return;
      late String registryPort;
      if (!await _dartStep(
        run,
        stage,
        'images',
        'node_kind.images.log',
        () async {
          // A variant with another digest, and the image under four tags.
          Future<void> variant(String tag, String label) async {
            final build = await Process.start('docker', [
              'build',
              '-q',
              '-t',
              tag,
              '-',
            ]);
            build.stdin.write('FROM $image\nLABEL org.tom.variant=$label\n');
            await build.stdin.close();
            final err = build.stderr.transform(systemEncoding.decoder).join();
            await build.stdout.drain<void>();
            if (await build.exitCode != 0) {
              throw StateError('the variant $tag: ${await err}');
            }
          }

          await variant(other, 'other');
          for (final (i, t) in ['a', 'b', 'c', 'd'].indexed) {
            await variant(variants[i], t);
          }
          return [other, ...variants];
        },
      )) {
        return;
      }
      // registry:2 without authentication on a network of the run; the
      // cluster reaches it as <registry>:5000 on kind's network, this machine
      // through a forwarder on its loopback (a container on kind's network
      // loses its published ports on Docker Desktop, so the registry
      // publishes none).
      await run.step(stage, 'registry', 'node_kind.registry.log', [
        docker(['network', 'create', registry]),
        docker([
          'run',
          '-d',
          '--name',
          registry,
          '--network',
          registry,
          'registry:2',
        ]),
        docker([
          'run',
          '-d',
          '--name',
          '$registry-fwd',
          '--network',
          registry,
          '-p',
          '127.0.0.1::5000',
          socatImage,
          'tcp-listen:5000,fork,reuseaddr',
          'tcp:$registry:5000',
        ]),
      ]);
      if (!run.outcomes.last.ok) return;
      if (!await _dartStep(
        run,
        stage,
        'cluster-config',
        'node_kind.config.log',
        () async {
          final mapped = await secretsRunOrThrow('docker port', 'docker', [
            'port',
            '$registry-fwd',
            '5000/tcp',
          ]);
          registryPort = mapped.trim().split('\n').first.split(':').last;
          File(p.join(work, 'kind.yaml'))
              .writeAsStringSync(secretsNodeKindConfig(share));
          return [
            'the registry on 127.0.0.1:$registryPort',
            'kind.yaml written',
          ];
        },
      )) {
        return;
      }
      // The run's own kubeconfig: the user's current context stays.
      await run.step(stage, 'cluster', 'node_kind.cluster.log', [
        CiCommand('kind', [
          'create',
          'cluster',
          '--name',
          cluster,
          '--config',
          p.join(work, 'kind.yaml'),
          '--kubeconfig',
          kubeconfig,
          '--wait',
          '180s',
        ], workingDirectory: work),
        for (final i in [image, other])
          CiCommand('kind', [
            'load',
            'docker-image',
            i,
            '--name',
            cluster,
          ], workingDirectory: work),
        // The registry on kind's network, pulled from over plain HTTP.
        docker(['network', 'connect', 'kind', registry]),
      ]);
      if (!run.outcomes.last.ok) return;
      if (!await _dartStep(
        run,
        stage,
        'registry-hosts',
        'node_kind.hosts.log',
        () async {
          final nodes = await secretsRunOrThrow('kind get nodes', 'kind', [
            'get',
            'nodes',
            '--name',
            cluster,
          ]);
          final lines = <String>[];
          for (final node in nodes.split('\n').map((n) => n.trim())) {
            if (node.isEmpty) continue;
            await secretsRunOrThrow(
              'containerd\'s registry host on $node',
              'docker',
              [
                'exec',
                node,
                'sh',
                '-c',
                secretsContainerdRegistryHost('$registry:5000'),
              ],
            );
            lines.add('$node pulls from $registry:5000 over HTTP');
          }
          return lines;
        },
      )) {
        return;
      }
      // The image under four tags, copied in by skopeo on kind's network
      // (Docker Desktop's daemon runs in a VM and cannot push to this
      // machine's loopback).
      await run.step(stage, 'push', 'node_kind.push.log', [
        for (final (i, t) in ['a', 'b', 'c', 'd'].indexed) ...[
          docker(['save', variants[i], '-o', p.join(work, 'push-$t.tar')]),
          docker([
            'run',
            '--rm',
            '--network',
            'kind',
            '-v',
            '$work:/w:ro',
            skopeoImage,
            'copy',
            '-q',
            '--dest-tls-verify=false',
            'docker-archive:/w/push-$t.tar',
            'docker://$registry:5000/tsm-node:$t',
          ]),
        ],
      ]);
      if (!run.outcomes.last.ok) return;
      await run.step(stage, 'tests', 'node_kind.tests.log', [
        CiCommand(
          run.dart,
          [
            'test',
            'test/node_kind_test.dart',
            'test/sidecar_kind_test.dart',
            'test/sync_kind_test.dart',
            '-j',
            '1',
            '--reporter',
            'expanded',
          ],
          workingDirectory: service,
          environment: {
            ...kube,
            'TSM_NODE_KIND_IMAGE': image,
            'TSM_NODE_KIND_OTHER_IMAGE': other,
            'TSM_NODE_KIND_SHARE': share,
            'TSM_NODE_KIND_CHART': chart,
            'TSM_NODE_KIND_REGISTRY': '127.0.0.1:$registryPort',
            'TSM_NODE_KIND_CLUSTER_REGISTRY': '$registry:5000',
            secretsHelmImageVariable: helmImage,
          },
        ),
      ], counts: true);
      if (!run.outcomes.last.ok) {
        keep = true;
        await _diagnose(run, 'node_kind.tests.diagnostics.log', [
          [
            'kubectl',
            '-n',
            'tsm',
            'describe',
            'pod',
            '-l',
            'app.kubernetes.io/component=node-service',
          ],
          [
            'kubectl',
            '-n',
            'tsm',
            'logs',
            '-l',
            'app.kubernetes.io/component=node-service',
            '--tail=80',
          ],
          [
            'kubectl',
            '-n',
            'tsm',
            'exec',
            'ds/tsm-tom-secrets-server-node',
            '--',
            'tail',
            '-n',
            '60',
            '/var/lib/tsm/service.log',
          ],
          [
            'kubectl',
            '-n',
            'apps-sc',
            'describe',
            'pod',
            '-l',
            'app.kubernetes.io/component=sidecar-example',
          ],
          [
            'kubectl',
            '-n',
            'apps-sc',
            'logs',
            '-l',
            'app.kubernetes.io/component=sidecar-example',
            '--all-containers',
            '--tail=60',
          ],
          [
            'kubectl',
            '-n',
            'tsm-sync',
            'logs',
            '-l',
            'app.kubernetes.io/component=sync',
            '--tail=60',
          ],
        ], environment: kube);
        return;
      }
      // The rolling update (protocol.md 6.31): a second cluster with three
      // workers, the DaemonSet updated from the previous node image.
      if (secretsImageId(previous) == null) {
        run.skip(
          stage,
          'update',
          'node_kind.update.log',
          'no previous node image $previous '
              '($secretsNodeKindPreviousVariable names one)',
        );
        return;
      }
      final updateShare = p.join(work, 'ushare');
      Directory(updateShare).createSync(recursive: true);
      File(p.join(work, 'kind-update.yaml'))
          .writeAsStringSync(secretsNodeUpdateKindConfig(updateShare));
      await run.step(stage, 'update-cluster', 'node_kind.update_cluster.log', [
        CiCommand('kind', [
          'create',
          'cluster',
          '--name',
          updateCluster,
          '--config',
          p.join(work, 'kind-update.yaml'),
          '--kubeconfig',
          updateKubeconfig,
          '--wait',
          '240s',
        ], workingDirectory: work),
        for (final i in [image, previous])
          CiCommand('kind', [
            'load',
            'docker-image',
            i,
            '--name',
            updateCluster,
          ], workingDirectory: work),
      ]);
      if (!run.outcomes.last.ok) return;
      await run.step(stage, 'update', 'node_kind.update.log', [
        CiCommand(
          run.dart,
          [
            'test',
            'test/group_update_kind_test.dart',
            '--reporter',
            'expanded',
          ],
          workingDirectory: service,
          environment: {
            'KUBECONFIG': updateKubeconfig,
            'TSM_NODE_UPDATE_KIND_PREVIOUS': previous,
            'TSM_NODE_UPDATE_KIND_IMAGE': image,
            'TSM_NODE_KIND_SHARE': updateShare,
            'TSM_NODE_KIND_CHART': chart,
            secretsHelmImageVariable: helmImage,
          },
        ),
      ], counts: true);
      if (!run.outcomes.last.ok) {
        keep = true;
        await _diagnose(
          run,
          'node_kind.update.diagnostics.log',
          [
            [
              'kubectl',
              '-n',
              'tsm',
              'logs',
              '-l',
              'app.kubernetes.io/component=node-service',
              '--tail=60',
              '--prefix',
            ],
          ],
          environment: {'KUBECONFIG': updateKubeconfig},
        );
      }
    } finally {
      if (keep && Platform.environment[secretsNodeKindKeepVariable] == '1') {
        run.console.writeln(
          '    kept: kind cluster $cluster, KUBECONFIG=$kubeconfig',
        );
      } else {
        for (final (c, k) in [
          (cluster, kubeconfig),
          (updateCluster, updateKubeconfig),
        ]) {
          Process.runSync('kind', [
            'delete',
            'cluster',
            '--name',
            c,
            '--kubeconfig',
            k,
          ]);
        }
        Process.runSync('docker', ['rm', '-fv', registry, '$registry-fwd']);
        Process.runSync('docker', ['network', 'rm', registry]);
        Process.runSync('docker', ['rmi', other, ...variants]);
        if (Directory(work).existsSync()) {
          Directory(work).deleteSync(recursive: true);
        }
      }
    }
  }

  /// Writes the output of [commands] (a red step's diagnostics: logs, pod
  /// descriptions) into the run's log [logName], and names it.
  Future<void> _diagnose(
    CiRun run,
    String logName,
    List<List<String>> commands, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final lines = await secretsDiagnostics(
      commands,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    final path = p.join(run.runDir, logName);
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('${lines.join('\n')}\n');
    run.console.writeln('    diagnostics: ${run.relative(path)}');
  }

  /// The node image's version: the secrets service's it carries.
  String get _nodeImageVersion => secretsPubspecVersion(
    p.join(workspace.managerRoot, 'tom_secrets_service', 'pubspec.yaml'),
  );

  /// The C client a CMake project fetches (`FetchContent` of
  /// `tom_secrets_clients`, the passkey plugin's) taken from the
  /// checked-out repository, so the CI builds what it tests.
  List<String> get _cmakeClientSource => [
    '-DFETCHCONTENT_SOURCE_DIR_TSM_C=${workspace.clientsRoot}',
  ];

  /// The mobile app's Android release: the signed APK beside the archives.
  Future<void> _mobile(CiRun run) async {
    const stage = 'mobile';
    final mobile = p.join(workspace.repoRoot, 'tom_secrets_mobile');
    await _assemble(run, stage, mobile);
    final version = secretsPubspecVersion(p.join(mobile, 'pubspec.yaml'));
    final signing = Platform.environment[secretsAndroidSigningVariable];
    final problem = secretsAndroidSigningProblem(signing);
    if (problem != null) {
      run.fail(stage, 'signing', 'mobile.signing.log', problem);
      return;
    }
    final app = CiPackage(
      name: workspace.relative(mobile),
      directory: mobile,
      isFlutter: true,
    );
    final built = p.join(
      mobile,
      'build',
      'app',
      'outputs',
      'flutter-apk',
      'app-release.apk',
    );
    await run.step(
      stage,
      'apk',
      'mobile.apk.log',
      [
        run.tool(app, ['pub', 'get']),
        run.tool(app, ['build', 'apk', '--release']),
      ],
      needsFlutter: true,
      produces: built,
    );
    if (!File(built).existsSync()) return;
    // The app bundle for Google Play, with the same key (Play App Signing
    // uses it too), so the APK and the app Play delivers update each other.
    final bundle = secretsBuiltAab(mobile);
    await run.step(
      stage,
      'aab',
      'mobile.aab.log',
      [
        run.tool(app, ['build', 'appbundle', '--release']),
      ],
      needsFlutter: true,
      produces: bundle,
    );
    if (!File(bundle).existsSync()) return;
    await run.step(stage, 'signers', 'mobile.signers.log', [
      run.tool(_buildPackage, [
        'run',
        'bin/mobile_signers.dart',
        mobile,
        built,
        bundle,
      ]),
    ]);
    if (!run.outcomes.last.ok) return;
    final outDir = p.join(workspace.buildPackageDir, 'release', version);
    Directory(outDir).createSync(recursive: true);
    File(built).copySync(p.join(outDir, secretsMobileApkName(version)));
    File(bundle).copySync(p.join(outDir, secretsMobileAabName(version)));
    secretsWriteSums(outDir);
  }

  /// The release for this platform: the parts, the assembly, a smoke run.
  Future<void> _release(CiRun run) async {
    const stage = 'release';
    final platform = secretsReleasePlatform();
    final windows = platform.startsWith('windows');
    final exe = windows ? '.exe' : '';
    final appPackage = p.join(workspace.repoRoot, 'tom_secrets_app');
    await _assemble(run, stage, appPackage);
    final version = secretsPubspecVersion(p.join(appPackage, 'pubspec.yaml'));
    final releaseRoot = p.join(workspace.buildPackageDir, 'release');
    final outDir = p.join(releaseRoot, version);
    final work = p.join(releaseRoot, 'work-$platform');
    Directory(outDir).createSync(recursive: true);
    Directory(work).createSync(recursive: true);

    CiPackage package(String dir, {bool flutter = false}) => CiPackage(
      name: workspace.relative(dir),
      directory: dir,
      isFlutter: flutter,
    );

    final service = package(
      p.join(workspace.managerRoot, 'tom_secrets_service'),
    );
    final serviceBundle = p.join(work, 'service', 'bundle');
    await run.step(stage, 'service', 'release.service.log', [
      run.tool(service, ['pub', 'get']),
      run.tool(service, [
        'build',
        'cli',
        '--target',
        'bin/tom_secrets_service.dart',
        '-o',
        p.join(work, 'service'),
      ]),
    ], produces: p.join(serviceBundle, 'bin', 'tom_secrets_service$exe'));

    final tsmPackage = package(
      p.join(workspace.clientsRoot, 'clients', 'dart', 'tsm'),
    );
    // `dart build cli`: tsm's closure has build hooks (tom_pqc, through
    // tom_secrets_provider), which `dart compile exe` refuses.
    final tsm = p.join(work, 'tsm', 'bundle', 'bin', 'tsm$exe');
    await run.step(stage, 'tsm', 'release.tsm.log', [
      run.tool(tsmPackage, ['pub', 'get']),
      run.tool(tsmPackage, [
        'build',
        'cli',
        '--target',
        'bin/tsm.dart',
        '-o',
        p.join(work, 'tsm'),
      ]),
    ], produces: tsm);

    final browserPackage = package(
      p.join(workspace.repoRoot, 'tom_secrets_browser'),
    );
    final browserHost = p.join(work, 'browser', 'tsm-browser-host$exe');
    Directory(p.dirname(browserHost)).createSync(recursive: true);
    await run.step(stage, 'browser host', 'release.browser_host.log', [
      run.tool(browserPackage, ['pub', 'get']),
      run.tool(browserPackage, [
        'compile',
        'exe',
        'bin/tsm_browser_host.dart',
        '-o',
        browserHost,
      ]),
    ], produces: browserHost);

    // The browser extension's store packages (the same on every platform):
    // the Chromium ZIP and the Firefox ZIP Mozilla signs (part-browser,
    // DP-204), beside the archives.
    final extension = p.join(
      workspace.repoRoot,
      'tom_secrets_browser',
      'extension',
    );
    final extensionPackages = p.join(extension, 'dist', 'packages');
    await run.step(
      stage,
      'browser extension',
      'release.browser_extension.log',
      [
        _npm(['ci'], extension),
        _npm(['run', 'build'], extension),
      ],
      produces: p.join(
        extensionPackages,
        secretsExtensionPackageName(
          secretsExtensionVersion(extension),
          'chromium',
        ),
      ),
    );

    // Windows: the passkey plugin (C++, CMake) beside the service in the
    // app's package, and the signed MSIX it registers from
    // (part-os-integration, DP-120).
    String? passkeyPlugin;
    String? serviceHost;
    String? windowsSigning;
    if (windows) {
      // The service host (C, CMake): the Windows service a system install
      // runs the service under (`tsm install --system`).
      final hostDir = p.join(workspace.managerRoot, 'tom_secrets_service_host');
      final hostBuild = p.join(work, 'service_host');
      serviceHost = p.join(
        hostBuild,
        'Release',
        'tom-secrets-service-host.exe',
      );
      await run.step(stage, 'service host', 'release.service_host.log', [
        CiCommand('cmake', [
          '-S',
          '.',
          '-B',
          hostBuild,
          '-DTSM_WERROR=ON',
        ], workingDirectory: hostDir),
        CiCommand('cmake', [
          '--build',
          hostBuild,
          '--config',
          'Release',
        ], workingDirectory: hostDir),
      ], produces: serviceHost);
      final pluginDir = p.join(
        workspace.repoRoot,
        'tom_secrets_passkey_plugin',
      );
      final pluginBuild = p.join(work, 'passkey_plugin');
      passkeyPlugin = p.join(pluginBuild, 'Release', 'tsm-passkey-plugin.exe');
      await run.step(stage, 'passkey plugin', 'release.passkey_plugin.log', [
        CiCommand('cmake', [
          '-S',
          '.',
          '-B',
          pluginBuild,
          '-DTSM_PLUGIN_BUILD_TESTS=OFF',
          ..._cmakeClientSource,
        ], workingDirectory: pluginDir),
        CiCommand('cmake', [
          '--build',
          pluginBuild,
          '--config',
          'Release',
        ], workingDirectory: pluginDir),
      ], produces: passkeyPlugin);
      windowsSigning = Platform.environment[secretsWindowsSigningVariable];
      final problem = secretsWindowsSigningProblem(windowsSigning);
      if (problem != null) {
        run.fail(stage, 'msix signing', 'release.msix.log', problem);
        windowsSigning = null;
      }
    }

    // macOS: the team's Developer ID Application identity when this machine
    // holds it; else ad hoc, said as a warning (a contributor without the
    // team still builds).
    String? macSigningIdentity;
    if (Platform.isMacOS) {
      final ids = await secretsMacIdentitiesOf(Platform.environment);
      macSigningIdentity = ids.app;
      run.console.writeln(
        ids.app == null
            ? '[$stage] warning: no Developer ID Application identity of '
                  'team ${ids.team} in the keychain: the app and its tools '
                  'are signed ad hoc (buildkit :pipeline ci -- :signing says what is missing)'
            : '[$stage] signing with ${ids.app}',
      );
    }

    final app = package(appPackage, flutter: true);
    final built = secretsBuiltApp(appPackage, platform);
    await run.step(
      stage,
      'app',
      'release.app.log',
      [
        run.tool(app, ['pub', 'get']),
        run.tool(app, ['build', platform.split('-').first, '--release']),
      ],
      needsFlutter: true,
      produces: secretsBuiltAppExecutable(built, platform),
    );

    final inputs = SecretsReleaseInputs(
      version: version,
      platform: platform,
      app: built,
      serviceBundle: serviceBundle,
      tsm: tsm,
      browserHost: browserHost,
      passkeyPlugin: passkeyPlugin,
      serviceHost: serviceHost,
      msixPackaging: windows
          ? p.join(appPackage, 'windows', 'packaging')
          : null,
      windowsSigning: windowsSigning,
      macSigningIdentity: macSigningIdentity,
      licenceFiles: [
        p.join(workspace.repoRoot, 'LICENSE'),
        p.join(workspace.repoRoot, 'THIRD_PARTY.md'),
      ],
      notices: secretsPqcNotices(service.directory),
      outDir: outDir,
    );
    final inputsFile = File(p.join(work, 'inputs.json'))
      ..writeAsStringSync(jsonEncode(inputs.toJson()));
    await run.step(stage, 'assemble', 'release.assemble.log', [
      run.tool(_buildPackage, [
        'run',
        'bin/assemble_release.dart',
        inputsFile.path,
      ]),
    ], produces: p.join(outDir, secretsAppArchiveName(version, platform)));
    if (Directory(extensionPackages).existsSync()) {
      secretsCopyExtensionPackages(extensionPackages, outDir);
    }

    // The smoke run's installation is in the system's temporary folder: a
    // Unix socket path is limited to 104 bytes on macOS, which a path in the
    // repository exceeds (as for the service's own tests).
    final demo = Directory.systemTemp.createTempSync('tsmrel');
    try {
      final desktop = package(
        p.join(workspace.repoRoot, 'tom_secrets_desktop'),
      );
      await run.step(stage, 'smoke', 'release.smoke.log', [
        run.tool(desktop, ['run', 'tool/demo_installation.dart', demo.path]),
        run.tool(_buildPackage, [
          'run',
          'bin/smoke_release.dart',
          secretsAppToolsBin(outDir, platform),
          demo.path,
          secretsReleaseSmokePassword,
        ]),
      ]);
    } finally {
      demo.deleteSync(recursive: true);
    }
  }
}

/// The apps that assemble resource files (`tom-resources:` in their
/// `buildkit.yaml`), relative to the apps' repository.
const List<String> _resourceApps = ['tom_secrets_app', 'tom_secrets_mobile'];

/// `buildkit :tom-resources` in [app] ([check]: `--check`, writing nothing
/// and failing when a committed file differs from a fresh assembly), with
/// the run's Flutter SDK first on the PATH: buildkit finds dart and flutter
/// there.
CiCommand _tomResources(CiRun run, String app, {bool check = false}) {
  final flutter = run.flutter;
  final path = Platform.environment['PATH'] ?? '';
  return CiCommand(
    'buildkit',
    [':tom-resources', if (check) '--check'],
    workingDirectory: app,
    environment: {
      if (flutter != null)
        'PATH': '${p.dirname(flutter)}${Platform.isWindows ? ';' : ':'}$path',
    },
  );
}

/// Set to `1` (the stage `:deb-container` does): the resource files were
/// checked as current (`buildkit :tom-resources --check`) before this run,
/// in the working trees it builds from, so a release stage leaves them as
/// committed and skips its resources step. The build container has no
/// resourcekit, the tool that assembles them.
const String secretsResourcesCheckedVariable = 'TSM_RESOURCES_CHECKED';

extension on SecretsCiStages {
  /// Assembles [app]'s resource files before [stage] builds it, unless
  /// [secretsResourcesCheckedVariable] says they were checked already.
  Future<void> _assemble(CiRun run, String stage, String app) async {
    if (Platform.environment[secretsResourcesCheckedVariable] == '1') {
      run.skip(
        stage,
        'resources',
        '$stage.resources.log',
        'checked as current before the build '
            '($secretsResourcesCheckedVariable=1)',
      );
      return;
    }
    await run.step(stage, 'resources', '$stage.resources.log', [
      _tomResources(run, app),
    ], needsFlutter: true);
  }

  /// The Debian packages of the Linux release `:release` assembled, and
  /// lintian over them when it is installed.
  Future<void> _deb(CiRun run) async {
    const stage = 'deb';
    final platform = secretsReleasePlatform();
    if (!platform.startsWith('linux')) {
      run.skip(stage, 'deb', 'deb.log', 'Linux only');
      return;
    }
    final appPackage = p.join(workspace.repoRoot, 'tom_secrets_app');
    await _assemble(run, stage, appPackage);
    final version = secretsPubspecVersion(p.join(appPackage, 'pubspec.yaml'));
    final releaseRoot = p.join(workspace.buildPackageDir, 'release');
    final outDir = p.join(releaseRoot, version);
    final stageDir = p.join(outDir, 'stage-$platform');
    final app = p.join(stageDir, 'app', secretsAppFolderName);
    final tools = p.join(
      stageDir,
      'tools',
      'tom_secrets_tsm-$version-$platform',
    );
    if (!Directory(app).existsSync() || !Directory(tools).existsSync()) {
      run.fail(
        stage,
        'release',
        'deb.log',
        'no assembled release of $version in '
            '${workspace.relative(outDir)}: run buildkit :pipeline ci -- :release first',
      );
      return;
    }
    final revision =
        Platform.environment[secretsDebRevisionVariable]?.trim().isNotEmpty ==
            true
        ? Platform.environment[secretsDebRevisionVariable]!.trim()
        : '1';
    final packaging = p.join(appPackage, 'linux', 'packaging');
    final inputs = SecretsDebInputs(
      version: version,
      revision: revision,
      platform: platform,
      app: app,
      tools: tools,
      desktopFile: p.join(packaging, '$secretsLinuxAppId.desktop'),
      icons: p.join(packaging, 'icons'),
      licence: p.join(workspace.repoRoot, 'LICENSE'),
      thirdParty: p.join(workspace.repoRoot, 'THIRD_PARTY.md'),
      notices: p.join(tools, 'licenses'),
      work: p.join(releaseRoot, 'work-$platform-deb'),
      outDir: p.join(outDir, 'deb'),
      date: DateTime.now(),
    );
    final inputsFile = File(p.join(releaseRoot, 'deb_inputs.json'))
      ..writeAsStringSync(jsonEncode(inputs.toJson()));
    final debs = [
      for (final package in [secretsDebServicePackage, secretsDebAppPackage])
        p.join(
          inputs.outDir,
          secretsDebFileName(package, inputs.debVersion, inputs.arch),
        ),
    ];
    await run.step(stage, 'packages', 'deb.packages.log', [
      run.tool(_buildPackage, ['run', 'bin/deb_package.dart', inputsFile.path]),
    ], produces: debs.last);
    if (!run.outcomes.last.ok) return;
    final lintian = await Process.run('which', ['lintian']);
    if (lintian.exitCode != 0) {
      run.skip(stage, 'lintian', 'deb.lintian.log', 'lintian not installed');
      return;
    }
    await run.step(stage, 'lintian', 'deb.lintian.log', [
      CiCommand('lintian', [
        '--fail-on',
        'error,warning',
        '--no-tag-display-limit',
        '--info',
        ...debs,
      ], workingDirectory: workspace.buildPackageDir),
    ]);
  }

  /// The Microsoft Store package of the release `:release` assembled: the
  /// same app folder under the Store's identity, unsigned, and its upload.
  Future<void> _store(CiRun run) async {
    const stage = 'store';
    final platform = secretsReleasePlatform();
    if (!platform.startsWith('windows')) {
      run.skip(stage, 'store', 'store.log', 'Windows only');
      return;
    }
    final appPackage = p.join(workspace.repoRoot, 'tom_secrets_app');
    await _assemble(run, stage, appPackage);
    final version = secretsPubspecVersion(p.join(appPackage, 'pubspec.yaml'));
    final outDir = p.join(workspace.buildPackageDir, 'release', version);
    final app = p.join(outDir, 'stage-$platform', 'app', secretsAppFolderName);
    if (!Directory(app).existsSync()) {
      run.fail(
        stage,
        'release',
        'store.log',
        'no assembled app of $version in ${workspace.relative(outDir)}: run '
            'buildkit :pipeline ci -- :release first',
      );
      return;
    }
    final storeDir = p.join(outDir, 'store');
    await run.step(stage, 'package', 'store.package.log', [
      run.tool(_buildPackage, [
        'run',
        'bin/store_package.dart',
        app,
        p.join(appPackage, 'windows', 'packaging'),
        p.join(outDir, 'stage-$platform', 'store-layout'),
        version,
        platform,
        storeDir,
      ]),
    ], produces: p.join(storeDir, secretsMsixUploadName(version, platform)));
  }

  /// The mobile app's store build for iOS/iPadOS, uploaded for TestFlight:
  /// the IPA, its validation, the upload; each a step, stopping at a red.
  Future<void> _iosStore(CiRun run) async {
    const stage = 'ios-store';
    if (!Platform.isMacOS) {
      run.skip(stage, 'ios-store', 'ios_store.log', 'macOS only');
      return;
    }
    final found = secretsAscKeyOf(Platform.environment);
    if (found.key == null) {
      run.fail(stage, 'key', 'ios_store.key.log', found.problem!);
      return;
    }
    // The key is checked here, before the build; bin/ios_store.dart reads
    // it from the same environment for altool.
    final mobile = p.join(workspace.repoRoot, 'tom_secrets_mobile');
    await _assemble(run, stage, mobile);
    final app = CiPackage(
      name: workspace.relative(mobile),
      directory: mobile,
      isFlutter: true,
    );
    final ipa = secretsIosIpa(mobile);
    final old = File(ipa);
    if (old.existsSync()) old.deleteSync();
    await run.step(
      stage,
      'ipa',
      'ios_store.ipa.log',
      [
        run.tool(app, ['pub', 'get']),
        run.tool(app, [
          'build',
          'ipa',
          '--release',
          '--export-options-plist=$secretsIosExportOptions',
        ]),
      ],
      needsFlutter: true,
      produces: ipa,
    );
    if (!run.outcomes.last.ok) return;
    CiCommand altool({required bool upload}) => run.tool(_buildPackage, [
      'run',
      'bin/ios_store.dart',
      upload ? 'upload' : 'validate',
      ipa,
    ]);
    await run.step(stage, 'validate', 'ios_store.validate.log', [
      altool(upload: false),
    ]);
    if (!run.outcomes.last.ok) return;
    await run.step(stage, 'upload', 'ios_store.upload.log', [
      altool(upload: true),
    ]);
  }

  /// The signing check: the identities this platform's release signs with,
  /// found and valid (`bin/signing_check.dart`).
  Future<void> _signing(CiRun run) async {
    const stage = 'signing';
    final platform = Platform.isMacOS
        ? 'macos'
        : Platform.isWindows
        ? 'windows'
        : null;
    if (platform == null) {
      run.skip(stage, stage, 'signing.log', 'macOS and Windows only');
      return;
    }
    await run.step(stage, platform, 'signing.$platform.log', [
      run.tool(_buildPackage, ['run', 'bin/signing_check.dart', platform]),
    ]);
  }

  /// The app's extensions for the team-signed distribution (the AutoFill
  /// provider, the Safari Web Extension), each built for [team] (its groups
  /// resolved, unsigned) with its Developer ID profile; an extension whose
  /// profile is missing or does not grant what it needs is left out, said as
  /// a warning; null when none is left or the app's own profile is missing.
  Future<SecretsMacExtensions?> _teamExtensions(
    CiRun run,
    String stage,
    String team,
  ) async {
    void warn(String what) => run.console.writeln('[$stage] warning: $what');
    final env = Platform.environment;
    String named(String variable, String fallback) =>
        env[variable]?.trim().isNotEmpty == true
        ? env[variable]!.trim()
        : fallback;
    final appProfileName = named(
      secretsMacAppProfileVariable,
      secretsDefaultMacAppProfile,
    );
    final appProfile = await secretsFindMacProfile(appProfileName, team);
    if (appProfile == null) {
      warn(
        'the app\'s extensions are left out: no installed, valid Developer ID '
        'profile "$appProfileName" of team $team',
      );
      return null;
    }
    final app = p.join(workspace.repoRoot, 'tom_secrets_app');
    final built = <SecretsMacExtension>[];
    String? appGroup;
    String? keychainGroup;
    for (final kind in SecretsMacExtensionKind.values) {
      final profileName = named(kind.profileVariable, kind.defaultProfile);
      final profile = await secretsFindMacProfile(profileName, team);
      if (profile == null) {
        warn(
          '${kind.label} is left out: no installed, valid Developer ID '
          'profile "$profileName" of team $team',
        );
        continue;
      }
      if (kind == SecretsMacExtensionKind.safari) {
        // The target copies the browser extension's Safari build in.
        final extension = p.join(
          workspace.repoRoot,
          'tom_secrets_browser',
          'extension',
        );
        await run.step(stage, 'safari build', 'macos_dist.safari_npm.log', [
          _npm(['ci'], extension),
          _npm(['run', 'build'], extension),
        ], produces: p.join(extension, 'dist', 'safari', 'manifest.json'));
        if (!run.outcomes.last.ok) {
          warn('${kind.label} is left out: the extension\'s build failed');
          continue;
        }
      }
      await _extensionTargetBuild(
        run,
        stage,
        target: kind.target,
        label: kind.name,
        log: 'macos_dist.${kind.name}.log',
        out: '${kind.name}-team',
        settings: ['TSM_TEAM_ID=$team'],
      );
      if (!run.outcomes.last.ok) {
        warn('${kind.label} is left out: its build failed');
        continue;
      }
      final appex = p.join(
        app,
        'build',
        '${kind.name}-team',
        'Release',
        kind.appex,
      );
      final info = await secretsReadPlist(
        p.join(appex, 'Contents', 'Info.plist'),
      );
      final autofill = kind == SecretsMacExtensionKind.autofill;
      final group =
          '${info[autofill ? 'TSMAutofillAppGroup' : 'TSMAppGroup'] ?? ''}';
      final keychain = autofill
          ? '${info['TSMAutofillKeychainGroup'] ?? ''}'
          : null;
      final problem =
          (appGroup != null && group != appGroup
              ? '${kind.label} names the App Group $group, not $appGroup'
              : null) ??
          secretsMacProfileProblem(
            profile,
            appGroup: group,
            keychainGroup: keychain,
            autofill: autofill,
          ) ??
          secretsMacProfileProblem(
            appProfile,
            appGroup: group,
            keychainGroup: keychain,
          );
      if (problem != null) {
        warn('${kind.label} is left out: $problem');
        continue;
      }
      appGroup = group;
      if (autofill) {
        keychainGroup = keychain;
        if (!appProfile.grants(secretsAutofillEntitlement)) {
          warn(
            '${appProfile.name} does not grant the AutoFill credential '
            'provider: the app cannot write QuickType identities',
          );
        }
      }
      built.add(
        SecretsMacExtension(kind: kind, appex: appex, profile: profile),
      );
    }
    if (built.isEmpty) return null;
    return SecretsMacExtensions(
      extensions: built,
      appProfile: appProfile,
      appGroup: appGroup!,
      keychainGroup: keychainGroup,
    );
  }

  /// The macOS distribution of the release `:release` built: one step per
  /// phase of `bin/macos_dist.dart`, stopping at the first red.
  Future<void> _macosDist(CiRun run) async {
    const stage = 'macos-dist';
    final platform = secretsReleasePlatform();
    if (!platform.startsWith('macos')) {
      run.skip(stage, 'macos-dist', 'macos_dist.log', 'macOS only');
      return;
    }
    final appPackage = p.join(workspace.repoRoot, 'tom_secrets_app');
    final version = secretsPubspecVersion(p.join(appPackage, 'pubspec.yaml'));
    final releaseRoot = p.join(workspace.buildPackageDir, 'release');
    final outDir = p.join(releaseRoot, version);
    final stageApp = p.join(
      outDir,
      'stage-$platform',
      'app',
      secretsMacAppName,
    );
    if (!Directory(stageApp).existsSync()) {
      run.fail(
        stage,
        'release',
        'macos_dist.log',
        'no assembled app of $version in ${workspace.relative(outDir)}: '
            'run buildkit :pipeline ci -- :release first',
      );
      return;
    }
    final found = await secretsMacSigningOf(Platform.environment);
    if (found.signing == null) {
      run.fail(stage, 'signing', 'macos_dist.log', found.problem!);
      return;
    }
    final extensions = await _teamExtensions(run, stage, found.signing!.teamId);
    final inputs = SecretsMacDistInputs(
      version: version,
      platform: platform,
      outDir: outDir,
      work: p.join(releaseRoot, 'work-$platform-dist'),
      appEntitlements: p.join(
        appPackage,
        'macos',
        'Runner',
        'Release.entitlements',
      ),
      signing: found.signing!,
      extensions: extensions,
    );
    final inputsFile = File(p.join(releaseRoot, 'macos_dist_inputs.json'))
      ..writeAsStringSync(jsonEncode(inputs.toJson()));
    CiCommand phase(SecretsMacDistPhase phase, [String? arg]) => run.tool(
      _buildPackage,
      ['run', 'bin/macos_dist.dart', inputsFile.path, phase.name, ?arg],
    );
    await run.step(
      stage,
      'sign',
      'macos_dist.sign.log',
      [phase(SecretsMacDistPhase.sign)],
      produces: p.join(
        inputs.app,
        'Contents',
        '_CodeSignature',
        'CodeResources',
      ),
    );
    if (!run.outcomes.last.ok) return;

    // The signed app starts its own service from its tools folder, and the
    // signed tools start and stop the service, both over a demo
    // installation in the system's temporary folder (a Unix socket path is
    // limited to 104 bytes on macOS).
    final demo = Directory.systemTemp.createTempSync('tsmdist');
    try {
      final desktop = CiPackage(
        name: workspace.relative(
          p.join(workspace.repoRoot, 'tom_secrets_desktop'),
        ),
        directory: p.join(workspace.repoRoot, 'tom_secrets_desktop'),
        isFlutter: false,
      );
      final appDemo = p.join(demo.path, 'app');
      final toolsDemo = p.join(demo.path, 'tools');
      await run.step(stage, 'check', 'macos_dist.check.log', [
        run.tool(desktop, ['run', 'tool/demo_installation.dart', appDemo]),
        CiCommand('sh', [
          '-c',
          'printf %s "\$1" > "\$2"',
          'sh',
          secretsReleaseSmokePassword,
          p.join(appDemo, 'data', 'check-password'),
        ], workingDirectory: workspace.buildPackageDir),
        phase(SecretsMacDistPhase.checkApp, appDemo),
        run.tool(desktop, ['run', 'tool/demo_installation.dart', toolsDemo]),
        run.tool(_buildPackage, [
          'run',
          'bin/smoke_release.dart',
          p.join(inputs.tools, 'bin'),
          toolsDemo,
          secretsReleaseSmokePassword,
        ]),
      ]);
    } finally {
      demo.deleteSync(recursive: true);
    }
    if (!run.outcomes.last.ok) return;
    await run.step(stage, 'notarize app', 'macos_dist.notarize_app.log', [
      phase(SecretsMacDistPhase.notarizeApp),
    ]);
    if (!run.outcomes.last.ok) return;
    await run.step(stage, 'dmg', 'macos_dist.dmg.log', [
      phase(SecretsMacDistPhase.dmg),
    ], produces: inputs.dmg);
    await run.step(stage, 'pkg', 'macos_dist.pkg.log', [
      phase(SecretsMacDistPhase.pkg),
    ], produces: inputs.pkg);
    if (!File(inputs.dmg).existsSync() || !File(inputs.pkg).existsSync()) {
      return;
    }
    await run.step(
      stage,
      'assess',
      'macos_dist.assess.log',
      [phase(SecretsMacDistPhase.finish)],
      produces: p.join(outDir, 'homebrew', 'Casks', '$secretsAppCaskToken.rb'),
    );
  }
}

/// The environment variable naming the Android signing properties file
/// (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`), read by the
/// mobile app's Gradle build.
const String secretsAndroidSigningVariable = 'TSM_ANDROID_SIGNING';

/// Why [path] (the variable's value) cannot sign a release, or null.
String? secretsAndroidSigningProblem(String? path) {
  if (path == null || path.isEmpty) {
    return '$secretsAndroidSigningVariable is not set: name the signing '
        'properties file (storeFile, storePassword, keyAlias, keyPassword); '
        'a release is never signed with the debug key';
  }
  final file = File(path);
  if (!file.existsSync()) {
    return '$secretsAndroidSigningVariable: no file $path';
  }
  final keys = {
    for (final line in file.readAsLinesSync())
      if (line.contains('=') && !line.trimLeft().startsWith('#'))
        line.substring(0, line.indexOf('=')).trim(),
  };
  final missing = [
    for (final k in const [
      'storeFile',
      'storePassword',
      'keyAlias',
      'keyPassword',
    ])
      if (!keys.contains(k)) k,
  ];
  return missing.isEmpty
      ? null
      : '$secretsAndroidSigningVariable: $path lacks ${missing.join(', ')}';
}

/// The demo master password of the smoke run's installation (the desktop
/// package's `tool/demo_installation.dart`; demo data only).
const String secretsReleaseSmokePassword = 'primary-demo-pw';

/// An npm command in [dir] (on Windows through the shell, as every CI
/// command, which finds `npm.cmd`).
/// **[D]** The environment of [package]'s tests: the service's `tsm:`
/// vault tests start a tsm server from this repository's
/// `tom_secrets_relay` (`TSM_RELAY_DIR`, protocol.md 6.16), on loopback.
Map<String, String> secretsCiTestEnvironment(
  SecretsCiWorkspace workspace,
  String package,
) => switch (p.basename(package)) {
  // The package as :test names it: its path relative to the workspace.
  'tom_secrets_service' => {
    'TSM_RELAY_DIR': p.join(workspace.repoRoot, 'tom_secrets_relay'),
  },
  _ => const {},
};

CiCommand _npm(List<String> args, String dir) =>
    CiCommand('npm', args, workingDirectory: dir);

String _npmLogName(String name) => 'npm.${name.replaceAll('/', '.')}';

/// A Python 3 command in [dir]: `py -3` on Windows (the launcher, where
/// `python3` is often missing), `python3` elsewhere.
CiCommand _python(
  List<String> args,
  String dir, {
  Map<String, String> environment = const {},
}) => CiCommand(
  Platform.isWindows ? 'py' : 'python3',
  [if (Platform.isWindows) '-3', ...args],
  workingDirectory: dir,
  environment: environment,
);

/// Whether the Python project in [dir] has its lock (it is then checked
/// and tested in its venv).
bool _isLockedPython(String dir) =>
    File(p.join(dir, secretsPythonLock)).existsSync();

/// The commands that make the venv of the locked Python project in [dir]
/// afresh and install its lock: wheels only, every hash checked.
List<CiCommand> _pythonVenvInstall(String dir) => [
  _python(['-m', 'venv', '--clear', secretsPythonVenv], dir),
  CiCommand(secretsPythonVenvPython(dir), const [
    '-m',
    'pip',
    'install',
    '--quiet',
    '--disable-pip-version-check',
    '--require-hashes',
    '--only-binary=:all:',
    '-r',
    secretsPythonLock,
  ], workingDirectory: dir),
];

/// The class of a Java project's tests: `src/test/java/**/AllTests.java`
/// as a class name (its tests are a plain main class), or null when it has
/// none.
String? secretsJavaTestMain(String projectDir) {
  final root = Directory(p.join(projectDir, 'src', 'test', 'java'));
  if (!root.existsSync()) return null;
  for (final entry in root.listSync(recursive: true)) {
    if (entry is File && p.basename(entry.path) == 'AllTests.java') {
      return p
          .withoutExtension(p.relative(entry.path, from: root.path))
          .replaceAll(RegExp(r'[/\\]'), '.');
    }
  }
  return null;
}

/// The release a Maven project compiles for (`maven.compiler.release`),
/// else 16 (the client's `UnixDomainSocketAddress`).
String secretsJavaRelease(String projectDir) {
  final pom = File(p.join(projectDir, 'pom.xml'));
  final release = pom.existsSync()
      ? RegExp(
          r'<maven\.compiler\.release>\s*(\d+)\s*</maven\.compiler\.release>',
        ).firstMatch(pom.readAsStringSync())?.group(1)
      : null;
  return release ?? '16';
}

/// javac over every `.java` file under [sources] (relative to [dir]) into
/// `build/ci/<out>`, with every lint and warnings fatal. The sources are
/// UTF-8, as the pom says (`project.build.sourceEncoding`): javac otherwise
/// reads them in the platform's code page (Windows: cp1252), which breaks
/// a non-ASCII character in them.
CiCommand secretsJavac(
  String dir,
  List<String> sources,
  String out, {
  String? classpath,
}) {
  final files = <String>[
    for (final source in sources)
      if (Directory(p.join(dir, source)).existsSync())
        for (final entry in Directory(
          p.join(dir, source),
        ).listSync(recursive: true))
          if (entry is File && entry.path.endsWith('.java'))
            p.relative(entry.path, from: dir),
  ]..sort();
  return CiCommand('javac', [
    '-encoding',
    'UTF-8',
    '--release',
    secretsJavaRelease(dir),
    '-Xlint:all',
    '-Werror',
    if (classpath != null) ...['-cp', classpath],
    '-d',
    p.join('build', 'ci', out),
    ...files,
  ], workingDirectory: dir);
}

/// Whether the Maven project in [dir] has its lock (it is then compiled and
/// tested against the jars Maven fetches for it).
bool _isLockedMaven(String dir) =>
    File(p.join(dir, secretsMavenLock)).existsSync();

/// The classpath of a locked Maven project's jars (javac and java expand
/// the `*` themselves).
final String _mavenClasspath = p.join(
  secretsMavenDepsDir.replaceAll('/', Platform.pathSeparator),
  '*',
);

/// Maven fetches the jars a locked project links (runtime scope, checksums
/// strict) into [secretsMavenDepsDir]; `:licences` checks them against the
/// lock.
CiCommand _mavenFetch(String dir) => CiCommand('mvn', const [
  '-q',
  '-B',
  '-C',
  'dependency:copy-dependencies',
  '-DincludeScope=runtime',
  '-DoutputDirectory=$secretsMavenDepsDir',
], workingDirectory: dir);

/// Where a CMake project is built by the stages, below the project.
const String _cmakeBuildDir = 'build/ci';

String _cmakeLogName(String name) => 'cmake.${name.replaceAll('/', '.')}';

String _javaLogName(String name) => 'java.${name.replaceAll('/', '.')}';

/// A cargo command in [dir].
CiCommand _cargo(List<String> args, String dir) =>
    CiCommand('cargo', args, workingDirectory: dir);

String _cargoLogName(String name) => 'cargo.${name.replaceAll('/', '.')}';

String _goLogName(String name) => 'go.${name.replaceAll('/', '.')}';

String _pythonLogName(String name) => 'python.${name.replaceAll('/', '.')}';

/// Why [packageDir] has no suite to run, or null when it has one: no
/// `test/` directory, or no `*_test.dart` in it.
String? secretsCiNoSuiteReason(String packageDir) {
  final dir = Directory(p.join(packageDir, 'test'));
  if (!dir.existsSync()) return 'no test/ directory';
  final hasTest = dir
      .listSync(recursive: true)
      .any((e) => e is File && e.path.endsWith('_test.dart'));
  return hasTest ? null : 'no *_test.dart under test/';
}

/// The tag `:relay` gives the relay server's image of [version].
String secretsRelayImageTag(String version) => 'tom_secrets_relay:$version';

/// The repository the tsm server's image is published to.
const String secretsServerImageRepository =
    'ghcr.io/al-the-bear/tom-secrets-server';

/// The published name of the tsm server's image of [version].
String secretsServerImage(String version) =>
    '$secretsServerImageRepository:$version';

/// Removes, by name, the relay server's images of other versions once
/// [version]'s is built: the earlier versions it replaces, under both names.
/// Answers a line per image removed.
List<String> secretsReplacedRelayImages(
  String version, {
  String docker = 'docker',
}) => [
  ...secretsDropOtherTags('tom_secrets_relay', [version], docker: docker),
  ...secretsDropOtherTags(secretsServerImageRepository, [
    version,
  ], docker: docker),
];

/// The repository the node service's image is published to (K-A).
const String secretsNodeImageRepository =
    'ghcr.io/al-the-bear/tom-secrets-node';

/// The published name of the node service's image of [version] (the
/// secrets service's version).
String secretsNodeImage(String version) =>
    '$secretsNodeImageRepository:$version';

/// The image's SBOM file (SPDX JSON) beside the release's other files.
String secretsServerSbomFile(String version) =>
    'tom-secrets-server-$version.spdx.json';

/// The image that writes the SBOM.
const String secretsSyftImage = 'anchore/syft:v1.18.1';

/// The OCI labels the image carries (ghcr links it to its repository).
Map<String, String> secretsServerImageLabels(String version) => {
  'org.opencontainers.image.source':
      'https://github.com/al-the-bear/tom_app_secrets_manager',
  'org.opencontainers.image.title': 'tom-secrets-server',
  'org.opencontainers.image.description':
      'The tsm server of the Tom Secrets Manager (relay and store)',
  'org.opencontainers.image.version': version,
  'org.opencontainers.image.licenses': 'BSD-3-Clause',
  'org.opencontainers.image.url': 'https://enterprise-flutter.dev',
};

/// Runs [action] (Dart work of a stage: assembling a context, checking an
/// image's output) as a step: its lines written to the log [logName] and
/// recorded green, or an exception recorded red with its message. Answers
/// whether it passed.
Future<bool> _dartStep(
  CiRun run,
  String stage,
  String subject,
  String logName,
  FutureOr<List<String>> Function() action,
) async {
  final logPath = p.join(run.runDir, logName);
  final label = subject == stage ? '[$stage]' : '[$stage] $subject';
  run.console.write('$label …');
  final watch = Stopwatch()..start();
  try {
    final lines = await action();
    File(logPath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(lines.map((l) => '$l\n').join());
    run.outcomes.add(
      CiOutcome(
        stage: stage,
        subject: subject,
        ok: true,
        logPath: logPath,
        elapsed: watch.elapsed,
      ),
    );
    run.console.writeln(' green (${formatCiDuration(watch.elapsed)})');
    return true;
  } on Object catch (e) {
    // A stage's own work failing is its step's red outcome, with the reason.
    run.console.writeln();
    run.fail(stage, subject, logName, '$e');
    return false;
  }
}
