/// The macOS distribution of a release (`buildkit :pipeline ci -- :macos-dist`, after
/// `:release`): the app signed with the team's Developer ID Application
/// identity under the hardened runtime, every nested binary inside-out,
/// notarised and stapled, in a DMG that is signed, notarised and stapled
/// too; `tsm`, the service and the browser host alone as a `.pkg` signed
/// with the Developer ID Installer identity, notarised and stapled; the
/// Homebrew casks of both. Gatekeeper's verdict (`spctl --assess`) and the
/// stapled tickets (`stapler validate`) are checked.
///
/// `bin/macos_dist.dart` runs one phase at a time ([SecretsMacDistPhase]),
/// so each is a step of its own in the stage's summary.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:tom_secrets_client/admin.dart'
    show tomSecretsDataDirectoryKeychainAccounts, tomSecretsKeychainService;

import 'ios_store.dart'
    show
        secretsAscIssuerIdVariable,
        secretsAscKeyIdVariable,
        secretsAscKeyPathVariable;
import 'macos_extensions.dart';
import 'release.dart';

/// The environment variable naming the Apple Developer team the signing
/// identities belong to.
const String secretsTeamIdVariable = 'TSM_TEAM_ID';

/// The team of the product's signing identities, when [secretsTeamIdVariable]
/// is not set.
const String secretsDefaultTeamId = '76GL2352WM';

/// The environment variable naming the Developer ID Application identity
/// (its full name in the keychain), instead of the one of the team found
/// there.
const String secretsMacSigningIdentityVariable = 'TSM_MACOS_SIGNING_IDENTITY';

/// The environment variable naming the Developer ID Installer identity,
/// instead of the one of the team found there.
const String secretsMacInstallerIdentityVariable =
    'TSM_MACOS_INSTALLER_IDENTITY';

/// The environment variable naming the `notarytool` keychain profile
/// (`xcrun notarytool store-credentials <profile>`).
const String secretsNotaryProfileVariable = 'TSM_NOTARY_PROFILE';

/// The notarisation profile, when [secretsNotaryProfileVariable] is not set.
const String secretsDefaultNotaryProfile = 'tsm-notary';

/// How `notarytool` is to authenticate, from [environment]: the keychain
/// profile [secretsNotaryProfileVariable] names when it is set; else the App
/// Store Connect API key of `:ios-store` when all three of its variables
/// are set (no keychain item needed: a shell without a window session
/// cannot write one); else the profile [secretsDefaultNotaryProfile]. The
/// arguments for `notarytool`, and how the messages name them.
({List<String> arguments, String label}) secretsNotaryAuth(
  Map<String, String> environment,
) {
  String? value(String name) {
    final v = environment[name]?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  final profile = value(secretsNotaryProfileVariable);
  final keyId = value(secretsAscKeyIdVariable);
  final issuer = value(secretsAscIssuerIdVariable);
  final keyPath = value(secretsAscKeyPathVariable);
  if (profile == null && keyId != null && issuer != null && keyPath != null) {
    return (
      arguments: ['--key', keyPath, '--key-id', keyId, '--issuer', issuer],
      label: 'the App Store Connect API key $keyId',
    );
  }
  final name = profile ?? secretsDefaultNotaryProfile;
  return (
    arguments: ['--keychain-profile', name],
    label: 'the notarisation profile $name',
  );
}

/// The receipt identifier of the service-only package (`pkgutil --pkgs`).
const String secretsMacToolsPackageId = 'de.kyaw.tomSecretsApp.tools';

/// Where the service-only package installs `tsm`, the service and the
/// browser host: a folder of its own.
const String secretsMacToolsInstallDir = '/usr/local/tom-secrets-manager';

/// The `paths.d` file the package installs, which puts the tools' `bin` on
/// every login shell's `PATH` (a file, not a script: nothing runs as root).
const String secretsMacPathsFile = '/etc/paths.d/tom-secrets-manager';

/// Where the release assets are downloaded from: the GitHub release of
/// `al-the-bear/tom_binaries` tagged `tom_secrets_manager-v<version>`.
String secretsReleaseDownloadBase(String version) =>
    'https://github.com/al-the-bear/tom_binaries/releases/download/'
    '${secretsReleaseTag(version)}';

/// The tag of the GitHub release of [version].
String secretsReleaseTag(String version) => 'tom_secrets_manager-v$version';

/// The DMG's file name.
String secretsMacDmgName(String version, String platform) =>
    'tom_secrets_manager-$version-$platform.dmg';

/// The service-only package's file name.
String secretsMacPkgName(String version, String platform) =>
    'tom_secrets_tsm-$version-$platform.pkg';

/// The Homebrew cask of the app.
const String secretsAppCaskToken = 'tom-secrets-manager';

/// The Homebrew cask of the service-only package.
const String secretsToolsCaskToken = 'tom-secrets-tsm';

/// The entitlements of the Dart AOT executables (`tsm`, the service, the
/// browser host) under the hardened runtime: the Dart runtime maps its
/// snapshot's code executable, which the hardened runtime kills without
/// `allow-unsigned-executable-memory` (exit 137). Nothing else is relaxed.
const String secretsMacToolsEntitlements = '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.cs.allow-unsigned-executable-memory</key>
	<true/>
</dict>
</plist>
''';

/// What a path is signed as: a Dart AOT tool, other nested code, or the app
/// bundle itself.
enum SecretsMacCodeKind { tool, nested, app }

/// The code of the app bundle [app] in the order it is signed: inside-out,
/// the tools folder's libraries and executables first (symbolic links
/// skipped: their targets are signed), then the app extensions, the
/// frameworks and loose libraries, the bundle last.
List<({String path, SecretsMacCodeKind kind})> secretsMacSigningOrder(
  String app,
) {
  final contents = p.join(app, 'Contents');
  List<String> entries(String dir, bool Function(FileSystemEntity) keep) {
    final d = Directory(p.join(contents, dir));
    if (!d.existsSync()) return const [];
    return [
      for (final e in d.listSync(followLinks: false))
        if (keep(e)) e.path,
    ]..sort();
  }

  bool file(FileSystemEntity e) => e is File;
  return [
    for (final dir in ['Resources/tsm/lib', 'Resources/tsm/bin'])
      for (final f in entries(dir, file))
        (path: f, kind: SecretsMacCodeKind.tool),
    for (final x in entries(
      'PlugIns',
      (e) => e is Directory && e.path.endsWith('.appex'),
    ))
      (path: x, kind: SecretsMacCodeKind.nested),
    for (final f in entries(
      'Frameworks',
      (e) =>
          (e is Directory && e.path.endsWith('.framework')) ||
          (e is File && e.path.endsWith('.dylib')),
    ))
      (path: f, kind: SecretsMacCodeKind.nested),
    (path: app, kind: SecretsMacCodeKind.app),
  ];
}

/// The executables and libraries of a tools folder ([dir] with `bin/` and
/// `lib/`), libraries first, in the order they are signed.
List<String> secretsMacToolsSigningOrder(String dir) => [
  for (final sub in ['lib', 'bin'])
    if (Directory(p.join(dir, sub)).existsSync())
      ...([
        for (final e in Directory(
          p.join(dir, sub),
        ).listSync(followLinks: false))
          if (e is File) e.path,
      ]..sort()),
];

/// The `codesign` arguments that sign [path] with [identity] under the
/// hardened runtime with a secure timestamp, with [entitlements] when given.
List<String> secretsCodesignArgs(
  String path,
  String identity, {
  String? entitlements,
}) => [
  '--force',
  '--timestamp',
  '--options',
  'runtime',
  if (entitlements != null) ...['--entitlements', entitlements],
  '--sign',
  identity,
  path,
];

/// The identity named [kind] (`Developer ID Application` or `Developer ID
/// Installer`) of [teamId] among the lines of `security find-identity -v`
/// ([listing]), its full name; null when there is none.
String? secretsFindIdentity(String listing, String kind, String teamId) {
  final pattern = RegExp('"($kind: [^"]*\\($teamId\\))"');
  return pattern.firstMatch(listing)?.group(1);
}

/// The signing setup of a macOS distribution.
class SecretsMacSigning {
  /// The setup.
  const SecretsMacSigning({
    required this.teamId,
    required this.appIdentity,
    required this.installerIdentity,
    required this.notaryAuth,
  });

  /// From JSON.
  factory SecretsMacSigning.fromJson(Map<String, Object?> json) =>
      SecretsMacSigning(
        teamId: json['teamId']! as String,
        appIdentity: json['appIdentity']! as String,
        installerIdentity: json['installerIdentity']! as String,
        notaryAuth: (json['notaryAuth']! as List).cast<String>(),
      );

  /// The Apple Developer team.
  final String teamId;

  /// The Developer ID Application identity.
  final String appIdentity;

  /// The Developer ID Installer identity.
  final String installerIdentity;

  /// How `notarytool` authenticates ([secretsNotaryAuth]'s arguments).
  final List<String> notaryAuth;

  /// As JSON.
  Map<String, Object?> toJson() => {
    'teamId': teamId,
    'appIdentity': appIdentity,
    'installerIdentity': installerIdentity,
    'notaryAuth': notaryAuth,
  };
}

/// The team and the Developer ID identities [environment] chooses among the
/// valid identities of the keychain (`security find-identity -v`): each
/// named by its variable, else the team's own; null where there is none.
Future<({String team, String? app, String? installer})> secretsMacIdentitiesOf(
  Map<String, String> environment,
) async {
  final team = environment[secretsTeamIdVariable]?.trim().isNotEmpty == true
      ? environment[secretsTeamIdVariable]!.trim()
      : secretsDefaultTeamId;
  final listing = await Process.run('security', ['find-identity', '-v']);
  final text = '${listing.stdout}';
  String? pick(String variable, String kind) {
    final named = environment[variable]?.trim();
    if (named != null && named.isNotEmpty) {
      return text.contains('"$named"') ? named : null;
    }
    return secretsFindIdentity(text, kind, team);
  }

  return (
    team: team,
    app: pick(secretsMacSigningIdentityVariable, 'Developer ID Application'),
    installer: pick(
      secretsMacInstallerIdentityVariable,
      'Developer ID Installer',
    ),
  );
}

/// The signing setup from [environment] and the identities in the keychain
/// (`security find-identity -v`), or why there is none.
Future<({SecretsMacSigning? signing, String? problem})> secretsMacSigningOf(
  Map<String, String> environment,
) async {
  final (:team, :app, :installer) = await secretsMacIdentitiesOf(environment);
  final missing = [
    if (app == null) 'Developer ID Application',
    if (installer == null) 'Developer ID Installer',
  ];
  if (missing.isNotEmpty) {
    return (
      signing: null,
      problem:
          'no valid ${missing.join(' or ')} identity of team $team in the '
          'keychain (set $secretsTeamIdVariable, or name it with '
          '$secretsMacSigningIdentityVariable / '
          '$secretsMacInstallerIdentityVariable)',
    );
  }
  final notary = secretsNotaryAuth(environment);
  final history = await Process.run('xcrun', [
    'notarytool',
    'history',
    ...notary.arguments,
  ]);
  if (history.exitCode != 0) {
    return (
      signing: null,
      problem:
          '${notary.label} does not answer (xcrun notarytool '
          'store-credentials $secretsDefaultNotaryProfile, or set '
          '$secretsNotaryProfileVariable, or the API key: '
          '$secretsAscKeyIdVariable, $secretsAscIssuerIdVariable, '
          '$secretsAscKeyPathVariable): '
          '${'${history.stdout}${history.stderr}'.trim()}',
    );
  }
  return (
    signing: SecretsMacSigning(
      teamId: team,
      appIdentity: app!,
      installerIdentity: installer!,
      notaryAuth: notary.arguments,
    ),
    problem: null,
  );
}

/// What `bin/macos_dist.dart` works on.
class SecretsMacDistInputs {
  /// The inputs.
  const SecretsMacDistInputs({
    required this.version,
    required this.platform,
    required this.outDir,
    required this.work,
    required this.appEntitlements,
    required this.signing,
    this.extensions,
  });

  /// From JSON.
  factory SecretsMacDistInputs.fromJson(Map<String, Object?> json) =>
      SecretsMacDistInputs(
        version: json['version']! as String,
        platform: json['platform']! as String,
        outDir: json['outDir']! as String,
        work: json['work']! as String,
        appEntitlements: json['appEntitlements']! as String,
        signing: SecretsMacSigning.fromJson(
          (json['signing']! as Map).cast<String, Object?>(),
        ),
        extensions: json['extensions'] == null
            ? null
            : SecretsMacExtensions.fromJson(
                (json['extensions']! as Map).cast<String, Object?>(),
              ),
      );

  /// The release's version.
  final String version;

  /// The platform (`macos-arm64`).
  final String platform;

  /// The release folder `release/<version>/`, which `:release` filled.
  final String outDir;

  /// The work folder of the distribution (replaced at the signing).
  final String work;

  /// The app's entitlements (`Runner/Release.entitlements`).
  final String appEntitlements;

  /// The identities and the notarisation profile.
  final SecretsMacSigning signing;

  /// The extensions embedded in the app (the AutoFill provider, the Safari
  /// Web Extension), with their profiles; null: the app is distributed
  /// without any.
  final SecretsMacExtensions? extensions;

  /// The assembled app `:release` left in its stage folder.
  String get stageApp =>
      p.join(outDir, 'stage-$platform', 'app', secretsMacAppName);

  /// The tools-only folder's name.
  String get toolsName => 'tom_secrets_tsm-$version-$platform';

  /// The assembled tools folder `:release` left in its stage folder.
  String get stageTools =>
      p.join(outDir, 'stage-$platform', 'tools', toolsName);

  /// The signed app.
  String get app => p.join(work, 'app', secretsMacAppName);

  /// The signed tools folder.
  String get tools => p.join(work, 'tools', toolsName);

  /// The DMG.
  String get dmg => p.join(outDir, secretsMacDmgName(version, platform));

  /// The service-only package.
  String get pkg => p.join(outDir, secretsMacPkgName(version, platform));

  /// As JSON.
  Map<String, Object?> toJson() => {
    'version': version,
    'platform': platform,
    'outDir': outDir,
    'work': work,
    'appEntitlements': appEntitlements,
    'signing': signing.toJson(),
    'extensions': ?extensions?.toJson(),
  };
}

/// The phases of the distribution, in order.
enum SecretsMacDistPhase {
  /// The app and the tools copied from the release's stage folder and
  /// signed inside-out; `codesign --verify --strict --deep`.
  sign,

  /// The signed app's self-check of its own service over a demo
  /// installation (`--check-service`).
  checkApp,

  /// The app notarised (as a zip) and stapled.
  notarizeApp,

  /// The DMG made from the stapled app, signed, notarised and stapled.
  dmg,

  /// The service-only package made from the signed tools, signed with the
  /// installer identity, notarised and stapled.
  pkg,

  /// Gatekeeper's verdict on the app, the DMG and the package, their
  /// stapled tickets; the zips made again from the signed code; the casks;
  /// `SHA256SUMS`.
  finish,
}

/// Runs [phase] of the distribution of [inputs]; [arg] is the phase's
/// argument (the demo installation of [SecretsMacDistPhase.checkApp]).
Future<void> secretsMacDistribute(
  SecretsMacDistInputs inputs,
  SecretsMacDistPhase phase, {
  String? arg,
  void Function(String line)? log,
}) async {
  final say = log ?? (_) {};
  switch (phase) {
    case SecretsMacDistPhase.sign:
      await _sign(inputs, say);
    case SecretsMacDistPhase.checkApp:
      await _checkApp(inputs, arg!, say);
    case SecretsMacDistPhase.notarizeApp:
      final zip = p.join(inputs.work, 'notarize-app.zip');
      await _zip(inputs.app, zip);
      await secretsNotarize(zip, inputs.signing.notaryAuth, log: say);
      File(zip).deleteSync();
      await _run('xcrun', ['stapler', 'staple', inputs.app], say);
    case SecretsMacDistPhase.dmg:
      await _dmg(inputs, say);
    case SecretsMacDistPhase.pkg:
      await _pkg(inputs, say);
    case SecretsMacDistPhase.finish:
      await _finish(inputs, say);
  }
}

Future<void> _sign(
  SecretsMacDistInputs inputs,
  void Function(String) say,
) async {
  final work = Directory(inputs.work);
  if (work.existsSync()) work.deleteSync(recursive: true);
  Directory(p.dirname(inputs.app)).createSync(recursive: true);
  Directory(p.dirname(inputs.tools)).createSync(recursive: true);
  await _run('ditto', [inputs.stageApp, inputs.app], say);
  await _run('ditto', [inputs.stageTools, inputs.tools], say);
  final tools = p.join(inputs.work, 'tools.entitlements');
  File(tools).writeAsStringSync(secretsMacToolsEntitlements);
  var appEntitlements = inputs.appEntitlements;
  var appexEntitlements = const <String, String>{};
  final extensions = inputs.extensions;
  if (extensions != null) {
    final embedded = await _embedExtensions(inputs, extensions, say);
    appEntitlements = embedded.app;
    appexEntitlements = embedded.appex;
  }
  final identity = inputs.signing.appIdentity;
  for (final code in secretsMacSigningOrder(inputs.app)) {
    await _run(
      'codesign',
      secretsCodesignArgs(
        code.path,
        identity,
        entitlements: switch (code.kind) {
          SecretsMacCodeKind.tool => tools,
          SecretsMacCodeKind.nested
              when appexEntitlements.containsKey(p.basename(code.path)) =>
            appexEntitlements[p.basename(code.path)],
          SecretsMacCodeKind.nested => null,
          SecretsMacCodeKind.app => appEntitlements,
        },
      ),
      say,
    );
  }
  for (final f in secretsMacToolsSigningOrder(inputs.tools)) {
    await _run(
      'codesign',
      secretsCodesignArgs(f, identity, entitlements: tools),
      say,
    );
  }
  await _run('codesign', [
    '--verify',
    '--strict',
    '--deep',
    '--verbose=2',
    inputs.app,
  ], say);
  for (final f in secretsMacToolsSigningOrder(inputs.tools)) {
    await _run('codesign', ['--verify', '--strict', f], say);
  }
  say(
    'signed ${inputs.app} and ${inputs.tools} as ${inputs.signing.appIdentity}',
  );
}

/// Puts the extensions into the app: each appex into `PlugIns` with its
/// profile embedded, the app's profile embedded, the app's group keys set in
/// its `Info.plist`; answers the entitlements files of the app and of each
/// extension (by its bundle name).
Future<({String app, Map<String, String> appex})> _embedExtensions(
  SecretsMacDistInputs inputs,
  SecretsMacExtensions set,
  void Function(String) say,
) async {
  final contents = p.join(inputs.app, 'Contents');
  final plugins = p.join(contents, 'PlugIns');
  Directory(plugins).createSync(recursive: true);
  final entitlements = <String, String>{};
  for (final extension in set.extensions) {
    final appex = p.join(plugins, extension.kind.appex);
    if (Directory(appex).existsSync()) {
      Directory(appex).deleteSync(recursive: true);
    }
    await _run('ditto', [extension.appex, appex], say);
    File(
      extension.profile.path,
    ).copySync(p.join(appex, 'Contents', 'embedded.provisionprofile'));
    final file = p.join(inputs.work, '${extension.kind.target}.entitlements');
    File(file).writeAsStringSync(
      secretsEntitlementsPlist(secretsMacExtensionEntitlements(extension, set)),
    );
    entitlements[extension.kind.appex] = file;
    say('embedded ${extension.kind.appex} (${extension.profile.name})');
  }
  File(
    set.appProfile.path,
  ).copySync(p.join(contents, 'embedded.provisionprofile'));
  final plist = p.join(contents, 'Info.plist');
  for (final MapEntry(:key, :value) in set.appInfoPlist.entries) {
    await _run('plutil', ['-replace', key, '-string', value, plist], say);
  }
  final app = p.join(inputs.work, 'app-extensions.entitlements');
  File(app).writeAsStringSync(
    secretsEntitlementsPlist(
      secretsAppEntitlementsWithExtensions(
        await secretsReadPlist(inputs.appEntitlements),
        set,
      ),
    ),
  );
  say(
    'the app with ${set.appProfile.name}, App Group ${set.appGroup}'
    '${set.keychainGroup == null ? '' : ', keychain group ${set.keychainGroup}'}',
  );
  return (app: app, appex: entitlements);
}

Future<void> _checkApp(
  SecretsMacDistInputs inputs,
  String demo,
  void Function(String) say,
) async {
  // The demo installation's master password is in `check-password` there
  // (written by the stage), which the self-check unlocks with.
  final data = p.join(demo, 'data');
  try {
    await _run(p.join(inputs.app, 'Contents', 'MacOS', 'tom_secrets_app'), [
      '--check-service',
      data,
    ], say);
  } finally {
    // The service kept its items of the scratch data directory in the login
    // keychain: removed, so the user's keychain keeps nothing of the check.
    final deleted = _deleteKeychainItems(data);
    say('removed $deleted keychain item(s) of the check');
  }
  final result =
      jsonDecode(File(p.join(data, 'check-service.json')).readAsStringSync())
          as Map;
  say('check-service: ${jsonEncode(result)}');
  final problem = secretsCheckServiceProblem(result.cast());
  if (problem != null) throw StateError(problem);
}

/// Why the app's self-check [result] (`check-service.json`) failed, or null:
/// the app's own service started from its tools folder, in-app, unlocked
/// and stopped.
String? secretsCheckServiceProblem(Map<String, Object?> result) {
  if (result['error'] != null) {
    return 'the self-check failed: ${result['error']}';
  }
  if (result['started'] != true) {
    return 'the app did not start its service: ${result['answer']}';
  }
  if (result['inApp'] != true) return 'the service is not the app\'s own';
  if (result['unlocked'] != true) return 'the service did not unlock';
  if (result['stopped'] != true) return 'the service did not stop';
  return null;
}

Future<void> _dmg(
  SecretsMacDistInputs inputs,
  void Function(String) say,
) async {
  final source = Directory(p.join(inputs.work, 'dmg'));
  if (source.existsSync()) source.deleteSync(recursive: true);
  source.createSync(recursive: true);
  await _run('ditto', [
    inputs.app,
    p.join(source.path, secretsMacAppName),
  ], say);
  Link(p.join(source.path, 'Applications')).createSync('/Applications');
  final dmg = File(inputs.dmg);
  if (dmg.existsSync()) dmg.deleteSync();
  await _run('hdiutil', [
    'create',
    '-volname',
    'Tom Secrets Manager ${inputs.version}',
    '-srcfolder',
    source.path,
    '-fs',
    'HFS+',
    '-format',
    'UDZO',
    '-ov',
    inputs.dmg,
  ], say);
  await _run('codesign', [
    '--force',
    '--timestamp',
    '--sign',
    inputs.signing.appIdentity,
    inputs.dmg,
  ], say);
  await secretsNotarize(inputs.dmg, inputs.signing.notaryAuth, log: say);
  await _run('xcrun', ['stapler', 'staple', inputs.dmg], say);
}

Future<void> _pkg(
  SecretsMacDistInputs inputs,
  void Function(String) say,
) async {
  final root = Directory(p.join(inputs.work, 'pkgroot'));
  if (root.existsSync()) root.deleteSync(recursive: true);
  final install = p.join(root.path, secretsMacToolsInstallDir.substring(1));
  Directory(p.dirname(install)).createSync(recursive: true);
  await _run('ditto', [inputs.tools, install], say);
  // `/etc` is a link to `/private/etc`: the payload names the real folder,
  // so the installer never writes over the link.
  final paths = File(
    p.join(root.path, 'private', secretsMacPathsFile.substring(1)),
  )..createSync(recursive: true);
  paths.writeAsStringSync('$secretsMacToolsInstallDir/bin\n');
  // The payload's extended attributes cleared (quarantine and the like);
  // `com.apple.provenance` cannot be removed and travels as an AppleDouble
  // entry that Installer turns back into the attribute. The code
  // signatures are inside the Mach-O files, not in attributes.
  await _run('xattr', ['-cr', root.path], say);
  final unsigned = p.join(inputs.work, 'unsigned.pkg');
  await _run('pkgbuild', [
    '--root',
    root.path,
    '--identifier',
    secretsMacToolsPackageId,
    '--version',
    inputs.version,
    '--install-location',
    '/',
    '--ownership',
    'recommended',
    unsigned,
  ], say);
  final pkg = File(inputs.pkg);
  if (pkg.existsSync()) pkg.deleteSync();
  await _run('productsign', [
    '--timestamp',
    '--sign',
    inputs.signing.installerIdentity,
    unsigned,
    inputs.pkg,
  ], say);
  File(unsigned).deleteSync();
  await secretsNotarize(inputs.pkg, inputs.signing.notaryAuth, log: say);
  await _run('xcrun', ['stapler', 'staple', inputs.pkg], say);
}

Future<void> _finish(
  SecretsMacDistInputs inputs,
  void Function(String) say,
) async {
  await _run('spctl', [
    '--assess',
    '--type',
    'execute',
    '--verbose=4',
    inputs.app,
  ], say);
  await _run('spctl', [
    '--assess',
    '--type',
    'open',
    '--context',
    'context:primary-signature',
    '--verbose=4',
    inputs.dmg,
  ], say);
  await _run('spctl', [
    '--assess',
    '--type',
    'install',
    '--verbose=4',
    inputs.pkg,
  ], say);
  for (final f in [inputs.app, inputs.dmg, inputs.pkg]) {
    await _run('xcrun', ['stapler', 'validate', f], say);
  }
  await _run('pkgutil', ['--check-signature', inputs.pkg], say);
  // The zips of the release, made again from the signed code.
  final appZip = p.join(
    inputs.outDir,
    secretsAppArchiveName(inputs.version, inputs.platform),
  );
  final toolsZip = p.join(
    inputs.outDir,
    secretsToolsArchiveName(inputs.version, inputs.platform),
  );
  await _zip(inputs.app, appZip);
  await _zip(inputs.tools, toolsZip);
  secretsWriteSums(inputs.outDir);
  final casks = Directory(p.join(inputs.outDir, 'homebrew', 'Casks'))
    ..createSync(recursive: true);
  File(p.join(casks.path, '$secretsAppCaskToken.rb')).writeAsStringSync(
    secretsAppCask(
      version: inputs.version,
      platform: inputs.platform,
      sha256: await _sha256(inputs.dmg),
    ),
  );
  File(p.join(casks.path, '$secretsToolsCaskToken.rb')).writeAsStringSync(
    secretsToolsCask(
      version: inputs.version,
      platform: inputs.platform,
      sha256: await _sha256(inputs.pkg),
    ),
  );
  say(
    'wrote ${p.basename(appZip)}, ${p.basename(toolsZip)}, SHA256SUMS and '
    'the casks in homebrew/Casks',
  );
}

/// The download folder of the release in a cask, with Ruby's `#{version}`.
final String _caskDownloadBase = secretsReleaseDownloadBase('#{version}');

/// The architecture Homebrew names for [platform].
String _brewArch(String platform) =>
    platform.endsWith('arm64') ? ':arm64' : ':x86_64';

/// The Homebrew cask of the app's DMG of [version] for [platform], whose
/// SHA-256 is [sha256].
String secretsAppCask({
  required String version,
  required String platform,
  required String sha256,
}) =>
    '''
# Generated by tom_secrets_build (buildkit :pipeline ci -- :macos-dist); do not edit by hand.
cask "$secretsAppCaskToken" do
  version "$version"
  sha256 "$sha256"

  url "$_caskDownloadBase/tom_secrets_manager-#{version}-$platform.dmg"
  name "Tom Secrets Manager"
  desc "Password manager and secrets service on KDBX files (in development)"
  homepage "https://enterprise-flutter.dev/"

  depends_on arch: ${_brewArch(platform)}
  depends_on macos: :monterey

  app "Tom Secrets Manager.app"
end
''';

/// The Homebrew cask of the service-only package of [version] for
/// [platform], whose SHA-256 is [sha256]: the package installs into
/// [secretsMacToolsInstallDir]; uninstalling removes what its receipt
/// names.
String secretsToolsCask({
  required String version,
  required String platform,
  required String sha256,
}) =>
    '''
# Generated by tom_secrets_build (buildkit :pipeline ci -- :macos-dist); do not edit by hand.
cask "$secretsToolsCaskToken" do
  version "$version"
  sha256 "$sha256"

  url "$_caskDownloadBase/tom_secrets_tsm-#{version}-$platform.pkg"
  name "Tom Secrets Manager tools"
  desc "Command-line tsm and the secrets service, without the app (in development)"
  homepage "https://enterprise-flutter.dev/"

  depends_on arch: ${_brewArch(platform)}
  depends_on macos: :monterey

  pkg "tom_secrets_tsm-#{version}-$platform.pkg"

  uninstall pkgutil: "$secretsMacToolsPackageId"

  caveats <<~EOS
    tsm, the service and the browser host are in $secretsMacToolsInstallDir/bin,
    on the PATH of new login shells ($secretsMacPathsFile).
    Run the service on its own with: tsm install
  EOS
end
''';

/// Submits [file] to Apple's notary service, authenticated with [auth]
/// ([secretsNotaryAuth]'s arguments), and waits; throws [StateError] with the
/// notary log when it is not accepted.
Future<void> secretsNotarize(
  String file,
  List<String> auth, {
  void Function(String line)? log,
}) async {
  final say = log ?? (_) {};
  say('notarytool submit ${p.basename(file)}');
  final r = await Process.run('xcrun', [
    'notarytool',
    'submit',
    file,
    ...auth,
    '--wait',
    '--output-format',
    'json',
  ]);
  say('${r.stdout}${r.stderr}'.trim());
  final status = secretsNotaryStatus('${r.stdout}');
  if (status.status == 'Accepted') return;
  var detail = '';
  if (status.id != null) {
    final l = await Process.run('xcrun', [
      'notarytool',
      'log',
      status.id!,
      ...auth,
    ]);
    detail = '${l.stdout}${l.stderr}'.trim();
    say(detail);
  }
  throw StateError(
    'notarisation of ${p.basename(file)}: ${status.status ?? 'no answer'}'
    '${detail.isEmpty ? '' : '\n$detail'}',
  );
}

/// The submission id and status of `notarytool submit --output-format json`
/// output [text]; nulls when it holds none.
({String? id, String? status}) secretsNotaryStatus(String text) {
  final start = text.indexOf('{');
  if (start < 0) return (id: null, status: null);
  try {
    final json = jsonDecode(text.substring(start)) as Map;
    return (id: json['id'] as String?, status: json['status'] as String?);
  } on FormatException {
    return (id: null, status: null);
  }
}

Future<void> _zip(String dir, String zip) async {
  final f = File(zip);
  if (f.existsSync()) f.deleteSync();
  await _run('ditto', ['-c', '-k', '--keepParent', dir, zip], null);
}

Future<String> _sha256(String file) async =>
    '${crypto.sha256.convert(await File(file).readAsBytes())}';

Future<void> _run(
  String exe,
  List<String> args,
  void Function(String)? say,
) async {
  say?.call('\$ $exe ${args.join(' ')}');
  final r = await Process.run(exe, args);
  final out = '${r.stdout}${r.stderr}'.trim();
  if (out.isNotEmpty) say?.call(out);
  if (r.exitCode != 0) {
    throw ProcessException(exe, args, out, r.exitCode);
  }
}

/// Deletes the service's keychain items of the data directory [data] from
/// the login keychain without reading them; answers how many were there.
/// The service made them, so their access lists refuse this program's
/// `SecItemDelete`: the `security` command deletes them.
int _deleteKeychainItems(String data) {
  var deleted = 0;
  for (final account in tomSecretsDataDirectoryKeychainAccounts(data)) {
    final r = Process.runSync('/usr/bin/security', [
      'delete-generic-password',
      '-a',
      account,
      '-s',
      tomSecretsKeychainService,
    ]);
    if (r.exitCode == 0) deleted++;
  }
  return deleted;
}
