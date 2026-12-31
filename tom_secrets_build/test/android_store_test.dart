/// The Android store build's pure parts (`buildkit :pipeline ci -- :mobile`): the certificate
/// digests read from keytool and apksigner, the same-signer check, the SDK
/// and apksigner lookup, the file names.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';
import 'package:tom_secrets_testkit/tom_secrets_testkit.dart';

void main() {
  const digest =
      'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';
  final colons = [
    for (var i = 0; i < digest.length; i += 2) digest.substring(i, i + 2),
  ].join(':').toUpperCase();

  test('the digests of keytool and apksigner read the same; matching and '
      'differing signers', () {
    final aab = secretsCertificateDigests(
      'Signer #1:\n\nCertificate #1:\nOwner: CN=Demo\n'
      'Certificate fingerprints:\n\t SHA1: 00:11\n\t SHA256: $colons\n',
    );
    final apk = secretsCertificateDigests(
      'Signer #1 certificate DN: CN=Demo\n'
      'Signer #1 certificate SHA-256 digest: $digest\n'
      'Signer #1 certificate SHA-1 digest: 0011\n',
    );
    expect(aab, {digest});
    expect(apk, {digest});
    expect(secretsSameSignerProblem(apk, aab), isNull);
    expect(
      secretsSameSignerProblem(apk, {'f' * 64}),
      contains('different certificates'),
    );
    expect(secretsSameSignerProblem({}, aab), contains('APK'));
    expect(secretsSameSignerProblem(apk, {}), contains('AAB'));
  });

  test('the SDK from local.properties; the newest apksigner', () {
    final root = secretsScratchDir('android_sdk');
    final sdk = p.join(root.path, 'sdk');
    // The build-tools' script: apksigner.bat on Windows.
    final apksigner = Platform.isWindows ? 'apksigner.bat' : 'apksigner';
    secretsWriteFile(root, 'mobile/android/local.properties', 'sdk.dir=$sdk\n');
    secretsWriteFile(root, 'sdk/build-tools/35.0.0/$apksigner', '');
    secretsWriteFile(root, 'sdk/build-tools/36.1.0/$apksigner', '');
    secretsWriteFile(root, 'sdk/build-tools/36.0.0/$apksigner', '');
    expect(secretsAndroidSdk(p.join(root.path, 'mobile'), const {}), sdk);
    expect(
      secretsAndroidSdk(p.join(root.path, 'none'), const {'ANDROID_HOME': 'h'}),
      'h',
    );
    expect(
      secretsApksigner(sdk),
      p.join(sdk, 'build-tools', '36.1.0', apksigner),
    );
    expect(
      secretsMobileAabName('0.1.0'),
      'tom_secrets_mobile-0.1.0-android.aab',
    );
  });
}
