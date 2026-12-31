/// The Debian packages of a Linux release (`buildkit :pipeline ci -- :deb`, after `:release`
/// on Linux): `tom-secrets-service` (`tsm`, the service, the browser host,
/// a systemd user unit) and `tom-secrets-manager` (the desktop app, its
/// `.desktop` file and icons; it depends on the service package of the
/// same version). Both install under [secretsDebRoot], the layout of the
/// app's distribution (`tom_secrets_client`'s `distribution.dart`): the app
/// at its top, the tools in its `tsm` folder, so the app finds the service
/// and the service admits the app as in every other release.
///
/// Nothing runs as root at install time beyond dpkg itself: no maintainer
/// scripts, the user unit is not enabled, `sudo tsm install --system` stays
/// the user's explicit step.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Where both packages install: the distribution's folder.
const String secretsDebRoot = '/usr/lib/tom-secrets-manager';

/// The service-only package.
const String secretsDebServicePackage = 'tom-secrets-service';

/// The desktop app's package.
const String secretsDebAppPackage = 'tom-secrets-manager';

/// The desktop app's id (its `.desktop` file and icon names, the GTK
/// application id).
const String secretsLinuxAppId = 'de.kyaw.tomSecretsApp';

/// The packages' maintainer.
const String secretsDebMaintainer = 'Peter Kyaw <tsm@kyaw.de>';

/// The environment variable naming the Debian revision (default 1): raised
/// to publish the same version again.
const String secretsDebRevisionVariable = 'TSM_DEB_REVISION';

/// The Debian version of [version] (the pubspec's, `0.1.34`) with
/// [revision]: `0.1.34-1`.
String secretsDebVersion(String version, String revision) {
  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    throw FormatException('not a release version: $version');
  }
  if (!RegExp(r'^[0-9][0-9a-z.+~]*$').hasMatch(revision)) {
    throw FormatException('not a Debian revision: $revision');
  }
  return '$version-$revision';
}

/// The Debian architecture of [platform] (`linux-x64` → `amd64`).
String secretsDebArch(String platform) => switch (platform) {
  'linux-x64' => 'amd64',
  'linux-arm64' => 'arm64',
  _ => throw ArgumentError.value(platform, 'platform', 'not a Linux release'),
};

/// A package's file name.
String secretsDebFileName(String package, String debVersion, String arch) =>
    '${package}_${debVersion}_$arch.deb';

/// The `DEBIAN/control` of [package].
String secretsDebControl({
  required String package,
  required String debVersion,
  required String arch,
  required String depends,
  required int installedSizeKb,
  String recommends = '',
}) {
  final app = package == secretsDebAppPackage;
  final description = app
      ? 'password manager and secrets service on KDBX vaults\n'
            ' Tom Secrets Manager keeps passwords and system secrets (API keys,\n'
            ' tokens, SSH keys, certificates) in KDBX vaults on the disk or in\n'
            ' private GitHub repositories, shared across machines and people.\n'
            ' This package is the desktop app; the service and the command line\n'
            ' tsm come with tom-secrets-service.\n'
            ' .\n'
            ' In development: a test release.'
      : 'secrets service and command line for KDBX vaults\n'
            ' The Tom Secrets Manager service holds the unlocked vaults and answers\n'
            ' local programs; tsm starts and unlocks it, reads secrets for\n'
            ' scripts, and is git\'s and Docker\'s credential helper. Without the\n'
            ' desktop app it serves a headless machine.\n'
            ' .\n'
            ' In development: a test release.';
  return [
    'Package: $package',
    'Version: $debVersion',
    'Architecture: $arch',
    'Maintainer: $secretsDebMaintainer',
    'Installed-Size: $installedSizeKb',
    if (depends.isNotEmpty) 'Depends: $depends',
    if (recommends.isNotEmpty) 'Recommends: $recommends',
    'Section: ${app ? 'utils' : 'admin'}',
    'Priority: optional',
    'Homepage: https://enterprise-flutter.dev/',
    'Description: $description',
    '',
  ].join('\n');
}

/// The machine-readable `copyright` of the packages, with the licence
/// [licenceText] (the repository's `LICENSE`).
String secretsDebCopyright(String licenceText) {
  final body = [
    for (final line in const LineSplitter().convert(licenceText.trim()))
      line.trim().isEmpty ? ' .' : ' $line',
  ].join('\n');
  return '''
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: Tom Secrets Manager
Upstream-Contact: $secretsDebMaintainer
Source: https://github.com/al-the-bear/tom_app_secrets_manager

Files: *
Copyright: 2026 Peter Nicolai Alexis Kyaw
License: BSD-3-Clause
Comment: The licences of the third-party code linked into the programs are
 listed in /usr/share/doc/$secretsDebServicePackage/THIRD_PARTY.md and
 /usr/share/doc/$secretsDebServicePackage/licenses/.

License: BSD-3-Clause
$body
''';
}

/// The `changelog.Debian` of [package] at [debVersion], dated [date].
String secretsDebChangelog(String package, String debVersion, DateTime date) {
  final weekday = const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final month = const [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final d = date.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp =
      '${weekday[d.weekday - 1]}, ${two(d.day)} ${month[d.month - 1]} '
      '${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} +0000';
  return '''
$package ($debVersion) unstable; urgency=medium

  * Release $debVersion of Tom Secrets Manager (in development).
    The changes are in the repository's changelogs.

 -- $secretsDebMaintainer  $stamp
''';
}

/// The systemd user unit the service package ships, not enabled: `systemctl
/// --user enable --now tom-secrets-manager.service` runs the service for
/// the session (as `tsm install` does for a copy of its own).
const String secretsDebUserUnit =
    '''
[Unit]
Description=Tom Secrets Manager service
Documentation=https://enterprise-flutter.dev/

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$secretsDebRoot/tsm/bin/tsm start
ExecStop=$secretsDebRoot/tsm/bin/tsm stop

[Install]
WantedBy=default.target
''';

/// The manual page of [command] (`tsm`, `tom-secrets-manager`), dated
/// [date] at [version].
String secretsDebManPage(String command, String version, DateTime date) {
  final d = date.toUtc();
  final day =
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
  final tsm = command == 'tsm';
  final name = tsm
      ? r'tsm \- the command line of Tom Secrets Manager'
      : r'tom-secrets-manager \- the Tom Secrets Manager desktop app';
  final synopsis = tsm
      ? '.B tsm\n.I command\n.RI [ options ]'
      : '.B tom-secrets-manager';
  final description = tsm
      ? 'starts, unlocks and asks the Tom Secrets Manager service, reads '
            'secrets for scripts (\\fBtsm get\\fR, \\fBtsm run\\fR), and is '
            'git\'s and Docker\'s credential helper. \\fBtsm \\-\\-help\\fR '
            'lists the commands; \\fBtsm start\\fR starts the service; '
            '\\fBsystemctl \\-\\-user enable \\-\\-now '
            'tom\\-secrets\\-manager.service\\fR runs it for the session.'
      : 'opens the desktop app: the password manager and the editor of the '
            'vaults. It starts the service it carries, or connects to one '
            'running on its own.';
  return '''
.TH ${command.toUpperCase()} 1 "$day" "$version" "Tom Secrets Manager"
.SH NAME
$name
.SH SYNOPSIS
$synopsis
.SH DESCRIPTION
.B ${command.replaceAll('-', r'\-')}
$description
.SH SEE ALSO
The user guides at https://github.com/al-the-bear/tom_app_secrets_manager
and https://github.com/al-the-bear/tom_secrets_clients.
''';
}

/// The lintian overrides of [package], each with its reason: Dart's AOT
/// executables carry their snapshot after the ELF code and break when
/// stripped, and are linked without the hardening flags; the app's
/// Flutter libraries are private to it.
String secretsDebLintianOverrides(String package) {
  final dart = [
    '# Dart AOT executables: the snapshot follows the ELF code, so they are',
    '# neither stripped nor built with the C hardening flags.',
    '$package: unstripped-binary-or-object [usr/lib/tom-secrets-manager/*]',
    '$package: hardening-no-relro [usr/lib/tom-secrets-manager/*]',
    '$package: hardening-no-fortify-functions [usr/lib/tom-secrets-manager/*]',
    '$package: hardening-no-pie [usr/lib/tom-secrets-manager/*]',
    '$package: hardening-no-bindnow [usr/lib/tom-secrets-manager/*]',
  ];
  final private = [
    '# The libraries in usr/lib/tom-secrets-manager are private to the',
    '# programs beside them (their RUNPATH), not system libraries.',
    '$package: shared-library-lacks-prerequisites [usr/lib/tom-secrets-manager/*]',
    '$package: shared-library-lacks-version [usr/lib/tom-secrets-manager/*]',
    '$package: exit-in-shared-library [usr/lib/tom-secrets-manager/*]',
    '# The Flutter engine and pdfium carry their own freetype, libjpeg,',
    '# lcms2 and openjpeg, as built upstream.',
    '$package: embedded-library * [usr/lib/tom-secrets-manager/*]',
  ];
  final own = [
    '# Not uploaded to Debian: the packages come from their own repository,',
    '# so the first changelog entry closes no Debian bug.',
    '$package: initial-upload-closes-no-bugs',
  ];
  return '${[...dart, ...private, ...own].join('\n')}\n';
}

/// What `:deb` packs.
class SecretsDebInputs {
  /// The inputs.
  const SecretsDebInputs({
    required this.version,
    required this.revision,
    required this.platform,
    required this.app,
    required this.tools,
    required this.desktopFile,
    required this.icons,
    required this.licence,
    required this.thirdParty,
    required this.notices,
    required this.work,
    required this.outDir,
    required this.date,
  });

  /// From JSON.
  factory SecretsDebInputs.fromJson(Map<String, Object?> json) =>
      SecretsDebInputs(
        version: json['version']! as String,
        revision: json['revision']! as String,
        platform: json['platform']! as String,
        app: json['app']! as String,
        tools: json['tools']! as String,
        desktopFile: json['desktopFile']! as String,
        icons: json['icons']! as String,
        licence: json['licence']! as String,
        thirdParty: json['thirdParty']! as String,
        notices: json['notices']! as String,
        work: json['work']! as String,
        outDir: json['outDir']! as String,
        date: DateTime.parse(json['date']! as String),
      );

  /// The release's version (`0.1.34`).
  final String version;

  /// The Debian revision.
  final String revision;

  /// The platform (`linux-x64`).
  final String platform;

  /// The assembled app folder of `:release` (its tools in `tsm/`).
  final String app;

  /// The assembled tools folder of `:release` (`bin/`, `lib/`).
  final String tools;

  /// The `.desktop` file.
  final String desktopFile;

  /// The icon theme folder (`hicolor/<size>x<size>/apps/<id>.png`).
  final String icons;

  /// The repository's `LICENSE`.
  final String licence;

  /// The repository's `THIRD_PARTY.md`.
  final String thirdParty;

  /// The release's `licenses/` folder of the tools (vendored code).
  final String notices;

  /// The work folder (replaced).
  final String work;

  /// Where the packages go.
  final String outDir;

  /// The packages' date.
  final DateTime date;

  /// The Debian version.
  String get debVersion => secretsDebVersion(version, revision);

  /// The Debian architecture.
  String get arch => secretsDebArch(platform);

  /// As JSON.
  Map<String, Object?> toJson() => {
    'version': version,
    'revision': revision,
    'platform': platform,
    'app': app,
    'tools': tools,
    'desktopFile': desktopFile,
    'icons': icons,
    'licence': licence,
    'thirdParty': thirdParty,
    'notices': notices,
    'work': work,
    'outDir': outDir,
    'date': date.toUtc().toIso8601String(),
  };
}

/// Builds both packages of [inputs] with `dpkg-deb` (Linux, `dpkg-dev`
/// installed); answers their paths, the service package first.
Future<List<String>> secretsBuildDebs(
  SecretsDebInputs inputs, {
  void Function(String line)? log,
}) async {
  final say = log ?? (_) {};
  final work = Directory(inputs.work);
  if (work.existsSync()) work.deleteSync(recursive: true);
  Directory(inputs.outDir).createSync(recursive: true);
  final rel = secretsDebRoot.substring(1);

  // The service package.
  final service = p.join(work.path, secretsDebServicePackage);
  final serviceRoot = p.join(service, rel, 'tsm');
  await _copyTree(
    inputs.tools,
    serviceRoot,
    exclude: const {'LICENSE', 'THIRD_PARTY.md', 'licenses'},
  );
  final serviceDoc = p.join(service, 'usr/share/doc', secretsDebServicePackage);
  Directory(serviceDoc).createSync(recursive: true);
  File(inputs.thirdParty).copySync(p.join(serviceDoc, 'THIRD_PARTY.md'));
  if (Directory(inputs.notices).existsSync()) {
    await _copyTree(inputs.notices, p.join(serviceDoc, 'licenses'));
  }
  for (final name in [
    'tsm',
    'git-credential-tsm',
    'docker-credential-tsm',
    'office-credential-tsm',
  ]) {
    _link(
      p.join(service, 'usr/bin', name),
      '../lib/tom-secrets-manager/tsm/bin/tsm',
    );
  }
  _write(
    p.join(service, 'usr/lib/systemd/user/tom-secrets-manager.service'),
    secretsDebUserUnit,
  );
  await _docs(service, secretsDebServicePackage, inputs, manPage: 'tsm');
  for (final helper in [
    'git-credential-tsm',
    'docker-credential-tsm',
    'office-credential-tsm',
  ]) {
    // tsm under another name: its manual page is tsm's.
    _gzip(
      p.join(service, 'usr/share/man/man1', '$helper.1.gz'),
      '.so man1/tsm.1\n',
    );
  }

  // The app package: the app folder without its tsm folder.
  final app = p.join(work.path, secretsDebAppPackage);
  await _copyTree(
    inputs.app,
    p.join(app, rel),
    exclude: const {'tsm', 'LICENSE', 'THIRD_PARTY.md', 'licenses'},
  );
  await _privateRunpaths(p.join(app, rel, 'lib'));
  _link(
    p.join(app, 'usr/bin', secretsDebAppPackage),
    '../lib/tom-secrets-manager/tom_secrets_app',
  );
  final desktop = p.join(
    app,
    'usr/share/applications',
    '$secretsLinuxAppId.desktop',
  );
  Directory(p.dirname(desktop)).createSync(recursive: true);
  File(inputs.desktopFile).copySync(desktop);
  await _copyTree(inputs.icons, p.join(app, 'usr/share/icons'));
  await _docs(app, secretsDebAppPackage, inputs, manPage: secretsDebAppPackage);

  final built = <String>[];
  for (final (root, package) in [
    (service, secretsDebServicePackage),
    (app, secretsDebAppPackage),
  ]) {
    await _permissions(root);
    final shlibs = await _shlibs(root, work.path);
    final depends = [
      if (shlibs.isNotEmpty) shlibs,
      // Opened at run time for auto-type and the hotkeys (FFI, no link
      // dpkg-shlibdeps could see).
      if (package == secretsDebAppPackage) 'libx11-6, libxtst6',
      if (package == secretsDebAppPackage)
        '$secretsDebServicePackage (= ${inputs.debVersion})',
    ].join(', ');
    final debian = Directory(p.join(root, 'DEBIAN'))..createSync();
    _write(
      p.join(debian.path, 'control'),
      secretsDebControl(
        package: package,
        debVersion: inputs.debVersion,
        arch: inputs.arch,
        depends: depends,
        installedSizeKb: _sizeKb(root),
        recommends: package == secretsDebServicePackage
            ? 'gnome-keyring | kwalletmanager'
            : '',
      ),
    );
    _write(p.join(debian.path, 'md5sums'), await _md5sums(root));
    final deb = p.join(
      inputs.outDir,
      secretsDebFileName(package, inputs.debVersion, inputs.arch),
    );
    await _run('dpkg-deb', [
      '--build',
      '--root-owner-group',
      '-Zxz',
      root,
      deb,
    ]);
    say('built ${p.basename(deb)} (Depends: $depends)');
    built.add(deb);
  }
  return built;
}

Future<void> _docs(
  String root,
  String package,
  SecretsDebInputs inputs, {
  required String manPage,
}) async {
  final doc = p.join(root, 'usr/share/doc', package);
  Directory(doc).createSync(recursive: true);
  _write(
    p.join(doc, 'copyright'),
    secretsDebCopyright(File(inputs.licence).readAsStringSync()),
  );
  _gzip(
    p.join(doc, 'changelog.Debian.gz'),
    secretsDebChangelog(package, inputs.debVersion, inputs.date),
  );
  _gzip(
    p.join(root, 'usr/share/man/man1', '$manPage.1.gz'),
    secretsDebManPage(manPage, inputs.version, inputs.date),
  );
  _write(
    p.join(root, 'usr/share/lintian/overrides', package),
    secretsDebLintianOverrides(package),
  );
}

void _write(String path, String text) {
  Directory(p.dirname(path)).createSync(recursive: true);
  File(path).writeAsStringSync(text);
}

/// gzip with the highest compression and no name or time in the header
/// (lintian's `package-contains-timestamped-gzip`).
void _gzip(String path, String text) {
  Directory(p.dirname(path)).createSync(recursive: true);
  final bytes = GZipCodec(level: 9).encode(utf8.encode(text));
  // Bytes 4-7 of the header are the modification time: zeroed.
  for (var i = 4; i < 8; i++) {
    bytes[i] = 0;
  }
  File(path).writeAsBytesSync(bytes);
}

void _link(String path, String target) {
  Directory(p.dirname(path)).createSync(recursive: true);
  Link(path).createSync(target);
}

Future<void> _copyTree(
  String from,
  String to, {
  Set<String> exclude = const {},
}) async {
  Directory(to).createSync(recursive: true);
  final args = [
    '-a',
    // macOS's AppleDouble files, when the tree was copied from a Mac.
    '--exclude=._*',
    for (final e in exclude) '--exclude=/$e',
    '$from/',
    '$to/',
  ];
  await _run('rsync', args);
}

/// The Flutter plugins' libraries keep the build folder they were linked
/// in as their RUNPATH; they find the engine beside them, so `$ORIGIN`.
Future<void> _privateRunpaths(String lib) async {
  if (!Directory(lib).existsSync()) return;
  for (final e in Directory(lib).listSync()) {
    if (e is! File || !e.path.endsWith('.so')) continue;
    final r = await Process.run('patchelf', ['--print-rpath', e.path]);
    final runpath = '${r.stdout}'.trim();
    if (runpath.isEmpty || runpath == r'$ORIGIN') continue;
    await _run('patchelf', ['--set-rpath', r'$ORIGIN', e.path]);
  }
}

/// Directories 755, executables 755, other files 644; links as they are.
Future<void> _permissions(String root) async {
  await _run('find', [root, '-type', 'd', '-exec', 'chmod', '755', '{}', '+']);
  for (final e in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final executable =
        (e.statSync().mode & 0x49) != 0 || await _isElfExecutable(e.path);
    await _run('chmod', [executable ? '755' : '644', e.path]);
  }
}

Future<bool> _isElfExecutable(String path) async {
  final r = await Process.run('file', ['-b', path]);
  final kind = '${r.stdout}';
  return kind.contains('ELF') &&
      (kind.contains('executable') || kind.contains('pie executable'));
}

/// The `shlibs:Depends` of the ELF files under [root], from
/// `dpkg-shlibdeps` (the packages' own library folders as private ones).
Future<String> _shlibs(String root, String work) async {
  final elfs = <String>[];
  final privateDirs = <String>{};
  for (final e in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final r = await Process.run('file', ['-b', e.path]);
    if (!'${r.stdout}'.startsWith('ELF')) continue;
    elfs.add(e.path);
    if (e.path.endsWith('.so') || e.path.contains('.so.')) {
      privateDirs.add(p.dirname(e.path));
    }
  }
  if (elfs.isEmpty) return '';
  final tmp = Directory(p.join(work, 'shlibdeps-${p.basename(root)}'));
  Directory(p.join(tmp.path, 'debian')).createSync(recursive: true);
  File(p.join(tmp.path, 'debian', 'control')).writeAsStringSync(
    'Source: tom-secrets\n\nPackage: ${p.basename(root)}\nArchitecture: any\n',
  );
  final r = await Process.run('dpkg-shlibdeps', [
    '-O',
    '--ignore-missing-info',
    '--warnings=0',
    for (final d in privateDirs) '-l$d',
    for (final e in elfs) '-e$e',
  ], workingDirectory: tmp.path);
  if (r.exitCode != 0) {
    throw ProcessException(
      'dpkg-shlibdeps',
      const [],
      '${r.stdout}${r.stderr}'.trim(),
      r.exitCode,
    );
  }
  final line = const LineSplitter()
      .convert('${r.stdout}')
      .firstWhere((l) => l.startsWith('shlibs:Depends='), orElse: () => '');
  return line.isEmpty ? '' : line.substring('shlibs:Depends='.length);
}

int _sizeKb(String root) {
  var bytes = 0;
  for (final e in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is File) bytes += e.lengthSync();
  }
  return (bytes + 1023) ~/ 1024;
}

Future<String> _md5sums(String root) async {
  final files = [
    for (final e in Directory(
      root,
    ).listSync(recursive: true, followLinks: false))
      if (e is File && !p.isWithin(p.join(root, 'DEBIAN'), e.path))
        p.relative(e.path, from: root),
  ]..sort();
  if (files.isEmpty) return '';
  final r = await Process.run('md5sum', files, workingDirectory: root);
  if (r.exitCode != 0) {
    throw ProcessException('md5sum', const [], '${r.stderr}', r.exitCode);
  }
  return '${r.stdout}';
}

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) {
    throw ProcessException(
      exe,
      args,
      '${r.stdout}${r.stderr}'.trim(),
      r.exitCode,
    );
  }
}
