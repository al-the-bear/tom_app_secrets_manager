/// One altool call of the iOS store build (`buildkit :pipeline ci -- :ios-store`): `validate`
/// or `upload` of the IPA the second argument names, with the App Store
/// Connect API key the environment names. Red when altool's verdict is not
/// a success: altool itself exits 0 either way.
library;

import 'dart:io';

import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2 || !const {'validate', 'upload'}.contains(args[0])) {
    stderr.writeln('usage: ios_store.dart <validate|upload> <ipa>');
    exitCode = 2;
    return;
  }
  final found = secretsAscKeyOf(Platform.environment);
  if (found.key == null) {
    stderr.writeln(found.problem);
    exitCode = 1;
    return;
  }
  final key = found.key!;
  final r = await Process.run(
    'xcrun',
    secretsAltoolArgs(args[1], key, upload: args[0] == 'upload'),
    environment: key.environment,
  );
  final output = '${r.stdout}${r.stderr}';
  stdout.write(output);
  final problem = r.exitCode != 0
      ? 'altool exited ${r.exitCode}'
      : secretsAltoolProblem(output);
  if (problem != null) {
    stderr.writeln(problem);
    exitCode = 1;
  }
}
