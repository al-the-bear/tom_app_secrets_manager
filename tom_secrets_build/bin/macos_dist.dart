/// One phase of the macOS distribution (`buildkit :pipeline ci -- :macos-dist`): the JSON file
/// the first argument names holds `SecretsMacDistInputs`, the second names
/// the phase (`SecretsMacDistPhase`), a third is the phase's argument.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  final phase = args.length < 2
      ? null
      : SecretsMacDistPhase.values.where((v) => v.name == args[1]).firstOrNull;
  if (phase == null) {
    stderr.writeln(
      'usage: macos_dist.dart <inputs.json> '
      '<${SecretsMacDistPhase.values.map((v) => v.name).join('|')}> [arg]',
    );
    exitCode = 2;
    return;
  }
  final inputs = SecretsMacDistInputs.fromJson(
    (jsonDecode(File(args.first).readAsStringSync()) as Map)
        .cast<String, Object?>(),
  );
  await secretsMacDistribute(
    inputs,
    phase,
    arg: args.length > 2 ? args[2] : null,
    log: stdout.writeln,
  );
}
