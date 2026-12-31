/// The Dart the CI runs under: the Flutter SDK's own, so every `dart` the
/// stages start is the Dart of the `flutter` they start.
///
/// `buildkit :pipeline ci` (tom_secrets_build's `buildkit.yaml`) starts
/// `dart run bin/tom_secrets_build.dart` with whatever `dart` the shell
/// finds; the entry point then hands the run over to the Flutter SDK's Dart
/// when it is another one.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_build_base/ci.dart' show ciFlutterExecutable;

/// Set in the environment of a run handed over to the Flutter SDK's Dart,
/// so that run never hands over again.
const String secretsCiSdkDartVariable = 'TSM_CI_SDK_DART';

/// The Dart executable of the Flutter SDK whose `flutter` is [flutter]
/// (`<flutter>/bin/flutter` → `<flutter>/bin/cache/dart-sdk/bin/dart`).
String secretsCiFlutterDart(String flutter, {bool? windows}) => p.join(
  p.dirname(flutter),
  'cache',
  'dart-sdk',
  'bin',
  (windows ?? Platform.isWindows) ? 'dart.exe' : 'dart',
);

/// The Dart to hand this run over to, or null to go on here: the Dart of
/// the Flutter SDK [ciFlutterExecutable] finds (`FLUTTER_ROOT`, else the SDK
/// of the running Dart, else `flutter` on `PATH`), when it exists and is
/// not the Dart running now ([running], `Platform.resolvedExecutable`:
/// compared by folder, since `dart run` runs the program in `dartvm` beside
/// `dart`). Null too when no Flutter SDK is found (the run goes on with the
/// Dart it has) and in a run already handed over.
String? secretsCiHandOverDart({
  String? running,
  String? flutter,
  Map<String, String>? environment,
  bool Function(String path)? exists,
}) {
  final env = environment ?? Platform.environment;
  if (env[secretsCiSdkDartVariable] == '1') return null;
  final found = flutter ?? ciFlutterExecutable(environment: env);
  if (found == null) return null;
  final dart = secretsCiFlutterDart(found);
  if (!(exists ?? (path) => File(path).existsSync())(dart)) return null;
  final here = p.dirname(running ?? Platform.resolvedExecutable);
  return p.equals(p.normalize(here), p.normalize(p.dirname(dart)))
      ? null
      : dart;
}
