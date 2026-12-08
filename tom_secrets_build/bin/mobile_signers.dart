/// Checks that the APK and the AAB `:mobile` built carry the same signing
/// certificate (`apksigner` for the APK, `keytool` for the AAB): the APK
/// installed from `tom_binaries` and the app Google Play delivers (Play App
/// Signing with the same key) then update each other.
library;

import 'dart:io';

import 'package:tom_secrets_build/tom_secrets_build.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln('usage: mobile_signers.dart <mobile package> <apk> <aab>');
    exitCode = 2;
    return;
  }
  final [mobile, apk, aab] = args;
  final sdk = secretsAndroidSdk(mobile, Platform.environment);
  final apksigner = sdk == null ? null : secretsApksigner(sdk);
  if (apksigner == null) {
    stderr.writeln('no apksigner: no Android SDK build-tools found');
    exitCode = 1;
    return;
  }
  final a = await Process.run(apksigner, ['verify', '--print-certs', apk]);
  final b = await Process.run('keytool', ['-printcert', '-jarfile', aab]);
  final apkCerts = secretsCertificateDigests('${a.stdout}');
  final aabCerts = secretsCertificateDigests('${b.stdout}');
  stdout.writeln('APK: ${apkCerts.join(', ')}');
  stdout.writeln('AAB: ${aabCerts.join(', ')}');
  final problem = a.exitCode != 0
      ? 'apksigner refused the APK: ${a.stdout}${a.stderr}'
      : secretsSameSignerProblem(apkCerts, aabCerts);
  if (problem != null) {
    stderr.writeln(problem);
    exitCode = 1;
  } else {
    stdout.writeln('the same certificate');
  }
}
