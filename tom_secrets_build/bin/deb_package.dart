/// Builds the Debian packages of a Linux release (`buildkit :pipeline ci -- :deb`): the JSON
/// file [args] names holds `SecretsDebInputs`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: deb_package.dart <inputs.json>');
    exitCode = 2;
    return;
  }
  final inputs = SecretsDebInputs.fromJson(
    (jsonDecode(File(args.single).readAsStringSync()) as Map)
        .cast<String, Object?>(),
  );
  await secretsBuildDebs(inputs, log: stdout.writeln);
}
