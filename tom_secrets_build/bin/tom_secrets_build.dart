/// `tom_secrets_build` — the manually driven CI of the Tom Secrets Manager,
/// started by the project's pipeline:
///
/// ```bash
/// buildkit :pipeline ci                     # :all
/// buildkit :pipeline ci -- :test :licences  # the stages named
/// buildkit :pipeline ci -- --help           # the stages and options
/// ```
///
/// (`dart run bin/tom_secrets_build.dart <stages>` in this folder does the
/// same.) The run is handed over to the Flutter SDK's Dart when another
/// `dart` started it ([secretsCiHandOverDart]); `dart run` itself runs
/// `pub get` when the pubspec changed.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  final dart = secretsCiHandOverDart();
  if (dart != null) {
    exitCode = await _handOver(dart, args);
    return;
  }
  // runToCompletion sets the exit code and never calls exit(), so the summary
  // line written by the run is flushed and stays the last line of output.
  await secretsCiRunner().runToCompletion(args);
}

/// Runs this program again under [dart], in this package's folder, with the
/// same arguments and the terminal; answers its exit code.
Future<int> _handOver(String dart, List<String> args) async {
  final lib = await Isolate.resolvePackageUri(
    Uri.parse('package:tom_secrets_build/'),
  );
  final root = p.dirname(p.normalize(lib!.toFilePath()));
  final process = await Process.start(
    dart,
    ['run', p.join('bin', 'tom_secrets_build.dart'), ...args],
    workingDirectory: root,
    environment: {secretsCiSdkDartVariable: '1'},
    mode: ProcessStartMode.inheritStdio,
  );
  return process.exitCode;
}
