/// The Microsoft Store package (`buildkit :pipeline ci -- :store`): the assembled app folder
/// (the first argument) packed with the manifest and assets of the
/// packaging folder (the second) under the Store's identity, unsigned, in
/// the layout folder (the third) for the version and platform given, and
/// wrapped as the `.msixupload` Partner Center takes, both in the output
/// folder (the last).
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  if (args.length != 6) {
    stderr.writeln(
      'usage: store_package.dart <app folder> <packaging folder> <layout> '
      '<version> <platform> <out folder>',
    );
    exitCode = 2;
    return;
  }
  final [app, packaging, layout, version, platform, out] = args;
  final msix = await secretsPackMsix(
    appDistribution: app,
    packagingDir: packaging,
    layoutDir: layout,
    version: version,
    platform: platform,
    identity: secretsStoreIdentity,
    signing: null,
    outDir: out,
  );
  final upload = await secretsMsixUpload(
    msix,
    p.join(out, secretsMsixUploadName(version, platform)),
  );
  stdout.writeln(
    'packed ${p.basename(msix)} and ${p.basename(upload)} as '
    '${secretsStoreIdentity.familyName} (unsigned, for the Store)',
  );
}
