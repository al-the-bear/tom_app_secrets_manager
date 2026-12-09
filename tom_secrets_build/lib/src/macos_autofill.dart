// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The macOS AutoFill provider in the team-signed distribution
/// (part-os-integration, DP-50, DP-176; `ci.sh :macos-dist`).
///
/// The provider `TomSecretsAutofill.appex` needs entitlements only the
/// team's provisioning profiles grant (the AutoFill credential provider, the
/// App Group, the keychain access group), so it is embedded in the
/// distribution alone: `:macos-dist` builds it for the team
/// (`TSM_TEAM_ID=<team>`, unsigned), puts it into the app's `PlugIns`,
/// embeds the two Developer ID profiles (the app's and the provider's), sets
/// the app's group keys in its `Info.plist` and signs both with the
/// entitlements the profiles allow. Every other build (`:release`, a Mac
/// without the team) has no provider and runs as before.
///
/// The profiles are found by name among the installed ones:
/// [secretsMacAppProfileVariable] (default [secretsDefaultMacAppProfile])
/// and [secretsMacAutofillProfileVariable] (default
/// [secretsDefaultMacAutofillProfile]).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The environment variable naming the app's Developer ID provisioning
/// profile (its name in the Apple Developer account).
const String secretsMacAppProfileVariable = 'TSM_MACOS_APP_PROFILE';

/// The environment variable naming the AutoFill provider's profile.
const String secretsMacAutofillProfileVariable = 'TSM_MACOS_AUTOFILL_PROFILE';

/// The app's profile when [secretsMacAppProfileVariable] is not set.
const String secretsDefaultMacAppProfile = 'TSM macOS App DevID';

/// The provider's profile when [secretsMacAutofillProfileVariable] is not
/// set.
const String secretsDefaultMacAutofillProfile = 'TSM macOS AutoFill DevID';

/// The provider's bundle in the app (`Contents/PlugIns/…`).
const String secretsMacAutofillAppex = 'TomSecretsAutofill.appex';

/// The entitlement that makes an app an AutoFill credential provider.
const String secretsAutofillEntitlement =
    'com.apple.developer.authentication-services.autofill-credential-provider';

/// An installed provisioning profile, as far as the signing needs it.
final class SecretsMacProfile {
  /// A profile.
  const SecretsMacProfile({
    required this.path,
    required this.name,
    required this.teamId,
    required this.expires,
    required this.entitlements,
  });

  /// From JSON.
  factory SecretsMacProfile.fromJson(Map<String, Object?> json) =>
      SecretsMacProfile(
        path: json['path']! as String,
        name: json['name']! as String,
        teamId: json['teamId']! as String,
        expires: DateTime.parse(json['expires']! as String),
        entitlements: (json['entitlements']! as Map).cast<String, Object?>(),
      );

  /// Its file.
  final String path;

  /// Its name.
  final String name;

  /// Its team.
  final String teamId;

  /// When it expires.
  final DateTime expires;

  /// The entitlements it grants.
  final Map<String, Object?> entitlements;

  /// The application identifier it is for (`<team>.<bundle id>`).
  String get applicationIdentifier =>
      '${entitlements['com.apple.application-identifier']}';

  /// The App Groups it grants (patterns like `<team>.*` included).
  List<String> get appGroups =>
      _strings('com.apple.security.application-groups');

  /// The keychain access groups it grants.
  List<String> get keychainGroups => _strings('keychain-access-groups');

  /// Whether it grants [entitlement] as `true`.
  bool grants(String entitlement) => entitlements[entitlement] == true;

  List<String> _strings(String key) => [
    for (final v in (entitlements[key] as List?) ?? const []) '$v',
  ];

  /// As JSON.
  Map<String, Object?> toJson() => {
    'path': path,
    'name': name,
    'teamId': teamId,
    'expires': expires.toUtc().toIso8601String(),
    'entitlements': entitlements,
  };
}

/// Whether [value] is granted by one of [patterns] (exact, or `prefix.*`).
bool secretsMacProfileAllows(List<String> patterns, String value) =>
    patterns.any(
      (g) =>
          g == value ||
          (g.endsWith('*') && value.startsWith(g.substring(0, g.length - 1))),
    );

/// The folders macOS keeps installed provisioning profiles in.
List<String> secretsMacProfileFolders([Map<String, String>? environment]) {
  final home = (environment ?? Platform.environment)['HOME'] ?? '';
  return [
    p.join(
      home,
      'Library',
      'Developer',
      'Xcode',
      'UserData',
      'Provisioning Profiles',
    ),
    p.join(home, 'Library', 'MobileDevice', 'Provisioning Profiles'),
  ];
}

/// Reads the provisioning profile [path] (`security cms -D`); null when it
/// cannot be read.
Future<SecretsMacProfile?> secretsReadMacProfile(String path) async {
  final decoded = await Process.run('security', [
    'cms',
    '-D',
    '-i',
    path,
  ], stdoutEncoding: null);
  if (decoded.exitCode != 0) return null;
  final bytes = decoded.stdout as List<int>;
  // One field at a time: a profile holds dates, which JSON cannot.
  Future<String?> plutil(List<String> args, List<int> input) async {
    final plutil = await Process.start('plutil', args);
    plutil.stdin.add(input);
    await plutil.stdin.close();
    final out = await plutil.stdout.transform(utf8.decoder).join();
    await plutil.stderr.drain<void>();
    return await plutil.exitCode == 0 ? out.trim() : null;
  }

  Future<String?> extract(String key) =>
      plutil(['-extract', key, 'raw', '-o', '-', '-'], bytes);

  final name = await extract('Name');
  final team = await extract('TeamIdentifier.0');
  final expires = DateTime.tryParse(await extract('ExpirationDate') ?? '');
  // `-extract … json` refuses a document holding dates anywhere: the
  // entitlements are taken out as XML first, then converted.
  final xml = await plutil([
    '-extract',
    'Entitlements',
    'xml1',
    '-o',
    '-',
    '-',
  ], bytes);
  final entitlements = xml == null
      ? null
      : await plutil(['-convert', 'json', '-o', '-', '-'], utf8.encode(xml));
  if (name == null || team == null || expires == null || entitlements == null) {
    return null;
  }
  return SecretsMacProfile(
    path: path,
    name: name,
    teamId: team,
    expires: expires,
    entitlements: (jsonDecode(entitlements) as Map).cast<String, Object?>(),
  );
}

/// The installed macOS profile named [name] of [teamId] that expires last
/// and has not expired at [now]; null when there is none.
Future<SecretsMacProfile?> secretsFindMacProfile(
  String name,
  String teamId, {
  DateTime? now,
  List<String>? folders,
}) async {
  final at = now ?? DateTime.now().toUtc();
  SecretsMacProfile? best;
  for (final folder in folders ?? secretsMacProfileFolders()) {
    final dir = Directory(folder);
    if (!dir.existsSync()) continue;
    for (final f in dir.listSync()) {
      if (f is! File || !f.path.endsWith('.provisionprofile')) continue;
      final profile = await secretsReadMacProfile(f.path);
      if (profile == null ||
          profile.name != name ||
          profile.teamId != teamId ||
          !profile.expires.isAfter(at)) {
        continue;
      }
      if (best == null || profile.expires.isAfter(best.expires)) {
        best = profile;
      }
    }
  }
  return best;
}

/// What the distribution embeds for the AutoFill provider.
final class SecretsMacAutofill {
  /// The provider [appex] built for the team, its [profile], the app's
  /// [appProfile], and the groups both use.
  const SecretsMacAutofill({
    required this.appex,
    required this.profile,
    required this.appProfile,
    required this.appGroup,
    required this.keychainGroup,
  });

  /// From JSON.
  factory SecretsMacAutofill.fromJson(Map<String, Object?> json) =>
      SecretsMacAutofill(
        appex: json['appex']! as String,
        profile: SecretsMacProfile.fromJson(
          (json['profile']! as Map).cast<String, Object?>(),
        ),
        appProfile: SecretsMacProfile.fromJson(
          (json['appProfile']! as Map).cast<String, Object?>(),
        ),
        appGroup: json['appGroup']! as String,
        keychainGroup: json['keychainGroup']! as String,
      );

  /// `TomSecretsAutofill.appex`, built for the team and unsigned.
  final String appex;

  /// The provider's profile.
  final SecretsMacProfile profile;

  /// The app's profile.
  final SecretsMacProfile appProfile;

  /// The App Group the snapshot lives in (`TSMAutofillAppGroup`).
  final String appGroup;

  /// The keychain access group of the snapshot's key.
  final String keychainGroup;

  /// As JSON.
  Map<String, Object?> toJson() => {
    'appex': appex,
    'profile': profile.toJson(),
    'appProfile': appProfile.toJson(),
    'appGroup': appGroup,
    'keychainGroup': keychainGroup,
  };
}

/// Why [profile] cannot sign the code it is for with [appGroup] and
/// [keychainGroup] (and the AutoFill entitlement when [autofill]), or null.
String? secretsMacProfileProblem(
  SecretsMacProfile profile, {
  required String appGroup,
  required String keychainGroup,
  bool autofill = false,
}) {
  if (!secretsMacProfileAllows(profile.appGroups, appGroup)) {
    return '${profile.name} does not grant the App Group $appGroup';
  }
  if (!secretsMacProfileAllows(profile.keychainGroups, keychainGroup)) {
    return '${profile.name} does not grant the keychain group $keychainGroup';
  }
  if (autofill && !profile.grants(secretsAutofillEntitlement)) {
    return '${profile.name} does not grant the AutoFill credential provider';
  }
  return null;
}

/// The provider's entitlements: sandboxed, the AutoFill credential provider,
/// the App Group and the keychain group, its application identifier and
/// team from [profile].
Map<String, Object?> secretsAutofillEntitlements(
  SecretsMacProfile profile, {
  required String appGroup,
  required String keychainGroup,
}) => {
  'com.apple.security.app-sandbox': true,
  secretsAutofillEntitlement: true,
  'com.apple.security.application-groups': [appGroup],
  'keychain-access-groups': [keychainGroup],
  'com.apple.application-identifier': profile.applicationIdentifier,
  'com.apple.developer.team-identifier': profile.teamId,
};

/// The app's entitlements with the provider: [base] (`Release.entitlements`)
/// with the App Group and the keychain group it shares with the provider,
/// its application identifier and team from [profile], and the AutoFill
/// credential provider when [profile] grants it (the app writes the
/// QuickType identities).
Map<String, Object?> secretsAppEntitlementsWithAutofill(
  Map<String, Object?> base,
  SecretsMacProfile profile, {
  required String appGroup,
  required String keychainGroup,
}) => {
  ...base,
  'com.apple.security.application-groups': [appGroup],
  'keychain-access-groups': [keychainGroup],
  'com.apple.application-identifier': profile.applicationIdentifier,
  'com.apple.developer.team-identifier': profile.teamId,
  if (profile.grants(secretsAutofillEntitlement))
    secretsAutofillEntitlement: true,
};

String _xml(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// [entitlements] as an XML property list (booleans, strings and lists of
/// strings), keys sorted.
String secretsEntitlementsPlist(Map<String, Object?> entitlements) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
      '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    )
    ..writeln('<plist version="1.0">')
    ..writeln('<dict>');
  for (final key in entitlements.keys.toList()..sort()) {
    b.writeln('\t<key>${_xml(key)}</key>');
    final v = entitlements[key];
    if (v is bool) {
      b.writeln('\t<${v ? 'true' : 'false'}/>');
    } else if (v is List) {
      b.writeln('\t<array>');
      for (final e in v) {
        b.writeln('\t\t<string>${_xml('$e')}</string>');
      }
      b.writeln('\t</array>');
    } else {
      b.writeln('\t<string>${_xml('$v')}</string>');
    }
  }
  b
    ..writeln('</dict>')
    ..writeln('</plist>');
  return b.toString();
}

/// The property list [path] as JSON (`plutil`).
Future<Map<String, Object?>> secretsReadPlist(String path) async {
  final r = await Process.run('plutil', ['-convert', 'json', '-o', '-', path]);
  if (r.exitCode != 0) {
    throw ProcessException('plutil', [path], '${r.stderr}', r.exitCode);
  }
  return (jsonDecode('${r.stdout}') as Map).cast<String, Object?>();
}
