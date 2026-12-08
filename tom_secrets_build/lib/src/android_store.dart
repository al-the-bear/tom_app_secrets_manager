/// The Android store build of `:mobile`: beside the APK for `tom_binaries`
/// the app bundle (AAB) for Google Play, both signed with the key
/// `TSM_ANDROID_SIGNING` names. Play App Signing uses that same key, so the
/// APK and the app Play delivers update each other; the stage checks that
/// the APK and the AAB carry the same certificate.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// The Android app bundle's file name in a release folder (for Google Play,
/// not published in `tom_binaries`).
String secretsMobileAabName(String version) =>
    'tom_secrets_mobile-$version-android.aab';

/// Where `flutter build appbundle --release` leaves the bundle of the
/// package at [mobile].
String secretsBuiltAab(String mobile) => p.join(
  mobile,
  'build',
  'app',
  'outputs',
  'bundle',
  'release',
  'app-release.aab',
);

/// The SHA-256 fingerprints (lowercase hex, no separators) of the signing
/// certificates in [output] of `keytool -printcert -jarfile` (`SHA256:
/// AA:BB:…`) or `apksigner verify --print-certs` (`… certificate SHA-256
/// digest: aabb…`).
Set<String> secretsCertificateDigests(String output) => {
  for (final m in RegExp(
    r'SHA-?256(?: digest)?:\s*([0-9A-Fa-f:]{64,95})',
  ).allMatches(output))
    m.group(1)!.replaceAll(':', '').toLowerCase(),
};

/// The Android SDK of the package at [mobile]: `sdk.dir` of its
/// `android/local.properties` (Flutter writes it), else `ANDROID_HOME`,
/// else `ANDROID_SDK_ROOT`; null when none is known.
String? secretsAndroidSdk(String mobile, Map<String, String> environment) {
  final local = File(p.join(mobile, 'android', 'local.properties'));
  if (local.existsSync()) {
    for (final line in local.readAsLinesSync()) {
      if (line.startsWith('sdk.dir=')) {
        return line.substring('sdk.dir='.length).replaceAll(r'\:', ':');
      }
    }
  }
  return environment['ANDROID_HOME'] ?? environment['ANDROID_SDK_ROOT'];
}

/// `apksigner` of the newest build-tools in [sdk], or null.
String? secretsApksigner(String sdk) {
  final tools = Directory(p.join(sdk, 'build-tools'));
  if (!tools.existsSync()) return null;
  final versions = [
    for (final d in tools.listSync())
      if (d is Directory) p.basename(d.path),
  ]..sort(_compareVersions);
  for (final v in versions.reversed) {
    final exe = p.join(
      tools.path,
      v,
      Platform.isWindows ? 'apksigner.bat' : 'apksigner',
    );
    if (File(exe).existsSync()) return exe;
  }
  return null;
}

int _compareVersions(String a, String b) {
  final x = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
  final y = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return x.length.compareTo(y.length);
}

/// Why the APK's and the AAB's certificates ([apk], [aab]) do not match,
/// or null when both carry the same one.
String? secretsSameSignerProblem(Set<String> apk, Set<String> aab) {
  if (apk.isEmpty) return 'the APK\'s certificate could not be read';
  if (aab.isEmpty) return 'the AAB\'s certificate could not be read';
  if (apk.length == 1 && aab.length == 1 && apk.first == aab.first) {
    return null;
  }
  return 'the APK (${apk.join(', ')}) and the AAB (${aab.join(', ')}) are '
      'signed with different certificates: an install of one would not '
      'update the other';
}
