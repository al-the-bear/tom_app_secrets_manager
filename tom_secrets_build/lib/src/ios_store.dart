/// The iOS/iPadOS store build (`buildkit :pipeline ci -- :ios-store`): `flutter build ipa` of
/// `tom_secrets_mobile` with its App Store export options (team 76GL2352WM,
/// the profile "TSM iOS AppStore"), validated and uploaded to App Store
/// Connect with `xcrun altool` under an App Store Connect API key, which
/// TestFlight then offers to the internal testers. The key is named by the
/// environment and never kept in a repository.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// The environment variable naming the App Store Connect API key's id.
const String secretsAscKeyIdVariable = 'TSM_ASC_KEY_ID';

/// The environment variable naming the API key's issuer id.
const String secretsAscIssuerIdVariable = 'TSM_ASC_ISSUER_ID';

/// The environment variable naming the API key's file
/// (`AuthKey_<key id>.p8`), outside every repository.
const String secretsAscKeyPathVariable = 'TSM_ASC_KEY_PATH';

/// The App Store Connect API key the upload signs in with.
class SecretsAscKey {
  /// The key.
  const SecretsAscKey({
    required this.keyId,
    required this.issuerId,
    required this.keyPath,
  });

  /// The key id.
  final String keyId;

  /// The issuer id.
  final String issuerId;

  /// The `AuthKey_<keyId>.p8` file.
  final String keyPath;

  /// The environment `altool` finds the key file by: the folder holding it
  /// (`API_PRIVATE_KEYS_DIR`; altool looks the file up by its name).
  Map<String, String> get environment => {
    'API_PRIVATE_KEYS_DIR': p.dirname(keyPath),
  };
}

/// The key named by [environment], or why there is none: the three
/// variables set, the file there and named `AuthKey_<key id>.p8` (the only
/// name altool takes).
({SecretsAscKey? key, String? problem}) secretsAscKeyOf(
  Map<String, String> environment,
) {
  String? value(String name) {
    final v = environment[name]?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  final keyId = value(secretsAscKeyIdVariable);
  final issuer = value(secretsAscIssuerIdVariable);
  final path = value(secretsAscKeyPathVariable);
  final missing = [
    if (keyId == null) secretsAscKeyIdVariable,
    if (issuer == null) secretsAscIssuerIdVariable,
    if (path == null) secretsAscKeyPathVariable,
  ];
  if (missing.isNotEmpty) {
    return (
      key: null,
      problem:
          '${missing.join(', ')} not set: the App Store Connect API key '
          '(its id, its issuer id, and its AuthKey_<key id>.p8 file outside '
          'the repositories)',
    );
  }
  if (p.basename(path!) != 'AuthKey_$keyId.p8') {
    return (
      key: null,
      problem:
          '$secretsAscKeyPathVariable must name a file AuthKey_$keyId.p8 '
          '(altool finds the key by that name), not ${p.basename(path)}',
    );
  }
  if (!File(path).existsSync()) {
    return (key: null, problem: '$secretsAscKeyPathVariable: no file $path');
  }
  return (
    key: SecretsAscKey(keyId: keyId!, issuerId: issuer!, keyPath: path),
    problem: null,
  );
}

/// The `altool` arguments that validate ([upload] false) or upload the
/// IPA [ipa] with [key].
List<String> secretsAltoolArgs(
  String ipa,
  SecretsAscKey key, {
  required bool upload,
}) => [
  'altool',
  upload ? '--upload-app' : '--validate-app',
  '--file',
  ipa,
  '--type',
  'ios',
  '--apiKey',
  key.keyId,
  '--apiIssuer',
  key.issuerId,
];

/// Why `altool`'s [output] is not a success, or null. altool exits 0
/// whether it succeeded or not; its verdict is the line `VERIFY SUCCEEDED`,
/// `UPLOAD SUCCEEDED` (or `… FAILED with <n> errors`) and its `ERROR:`
/// lines.
String? secretsAltoolProblem(String output) {
  final failed = RegExp(r'(VERIFY|UPLOAD) FAILED[^\n]*').firstMatch(output);
  final succeeded = RegExp(r'(VERIFY|UPLOAD) SUCCEEDED').hasMatch(output);
  if (failed == null && succeeded) return null;
  final reasons = [
    for (final m in RegExp(r'ERROR: \[[^\]]*\] (.+)').allMatches(output))
      m.group(1)!.trim(),
  ];
  return [failed?.group(0) ?? 'altool gave no verdict', ...reasons].join('\n');
}

/// The export options of the store build, in `tom_secrets_mobile`.
const String secretsIosExportOptions = 'ios/ExportOptions.plist';

/// Where `flutter build ipa` leaves the IPA of the package at [mobile].
String secretsIosIpa(String mobile) =>
    p.join(mobile, 'build', 'ios', 'ipa', 'tom_secrets_mobile.ipa');
