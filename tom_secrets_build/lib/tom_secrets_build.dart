/// Manually driven CI for the Tom Secrets Manager.
///
/// The stages ([secretsCiStages]) and what each does ([SecretsCiStages]),
/// the package discovery over the product's three repositories
/// ([SecretsCiWorkspace]), the licence-boundary rules
/// ([secretsBoundaryProblems]) and the command line ([secretsCiRunner]). The
/// run itself — the flutter lock, the streamed, kept-in-full child logs and
/// the one summary line — is `package:tom_build_base/ci.dart`'s. The project's
/// buildkit pipeline `ci` starts `bin/tom_secrets_build.dart`
/// (`buildkit :pipeline ci -- <stages>`).
library;

export 'src/baseline.dart';
export 'src/android_store.dart';
export 'src/ci_stages.dart';
export 'src/ci_tool.dart';
export 'src/chart_versions.dart';
export 'src/ci_sdk.dart';
export 'src/ci_workspace.dart';
export 'src/deb.dart';
export 'src/deploy_checks.dart';
export 'src/golden.dart';
export 'src/images.dart';
export 'src/ios_store.dart';
export 'src/keychain_leftovers.dart';
export 'src/licence_boundary.dart';
export 'src/macos_extensions.dart';
export 'src/macos_dist.dart';
export 'src/msix.dart';
export 'src/release.dart';
export 'src/scenario_catalogue.dart';
export 'src/scenario_docs.dart';
export 'src/signing.dart';
export 'src/standalone.dart';
