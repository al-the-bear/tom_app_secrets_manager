/// The Windows release's MSIX package (part-os-integration, DP-120): the
/// assembled app with its tools folder, the package manifest of
/// `tom_secrets_app/windows/packaging/` filled in, signed with the
/// certificate `TSM_WINDOWS_SIGNING` names. Windows registers the passkey
/// plugin only from a package (the manifest names it as the package's COM
/// server).
///
/// The certificate is a self-signed code-signing certificate for now: each
/// machine trusts it once it is in its Trusted People store
/// (`windows/new_signing_certificate.ps1` makes it,
/// `windows/install_signing_certificate.ps1` installs it, as an
/// administrator).
library;

import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

/// The environment variable naming the Windows signing properties file
/// (`certificateFile`, a PKCS#12 `.pfx`; `certificatePassword`;
/// `publisher`, the certificate's subject, e.g. `CN=Tom Secrets Manager`;
/// optionally `timestampServer`, an RFC 3161 server, default
/// [secretsDefaultTimestampServer], `none` for no timestamp).
const String secretsWindowsSigningVariable = 'TSM_WINDOWS_SIGNING';

/// The RFC 3161 timestamp server a Windows signature is countersigned by
/// when the properties name none: the signature then stays valid after the
/// certificate expires.
const String secretsDefaultTimestampServer = 'http://timestamp.digicert.com';

/// The passkey plugin's COM class id (the plugin's `pluginClassId`).
const String secretsPasskeyPluginClassId =
    'c7185d2d-97da-4fd3-bec2-f615368a5ecf';

/// The MSIX package's file name in a release.
String secretsMsixName(String version, String platform) =>
    'tom_secrets_manager-$version-$platform.msix';

/// The public signing certificate's file name in a release: what a machine
/// puts into its Trusted People store before it installs the package
/// (`windows/install_signing_certificate.ps1`).
String secretsSigningCertificateName(String version) =>
    'tom_secrets_manager-$version-signing.cer';

/// [version] as MSIX takes it: four numbers (`0.1.0` → `0.1.0.0`), any
/// pre-release or build suffix dropped.
String secretsMsixVersion(String version) {
  final parts = version.split(RegExp(r'[-+]')).first.split('.');
  if (parts.length > 4 || parts.any((n) => int.tryParse(n) == null)) {
    throw FormatException('not a package version: $version');
  }
  return [...parts, ...List.filled(4 - parts.length, '0')].join('.');
}

/// The package architecture of [platform] (`windows-x64` → `x64`).
String secretsMsixArchitecture(String platform) =>
    platform.endsWith('arm64') ? 'arm64' : 'x64';

/// Who a package is: its identity name, its publisher (a certificate
/// subject) and the publisher's name as Windows shows it.
final class SecretsMsixIdentity {
  /// An identity.
  const SecretsMsixIdentity({
    required this.name,
    required this.publisher,
    required this.publisherDisplayName,
  });

  /// The package of the project's own (self-signed) certificate whose
  /// subject is [publisher]: `TomSecretsManager`.
  const SecretsMsixIdentity.selfSigned(this.publisher)
    : name = 'TomSecretsManager',
      publisherDisplayName = 'Tom Secrets Manager';

  /// The identity name (`Identity Name`).
  final String name;

  /// The publisher (`Identity Publisher`).
  final String publisher;

  /// The publisher's display name (`PublisherDisplayName`).
  final String publisherDisplayName;

  /// The package family name Windows derives: the name, `_`, and the
  /// publisher id (13 characters of Crockford base32 over the first 8 bytes
  /// of SHA-256 of the UTF-16LE publisher).
  String get familyName => '${name}_${secretsPublisherId(publisher)}';
}

/// The Microsoft Store's identity of the app (Partner Center, product
/// `9PHK8WZ7639G`): the package `buildkit :pipeline ci -- :store` builds for upload.
const SecretsMsixIdentity secretsStoreIdentity = SecretsMsixIdentity(
  name: 'PeterKyaw.TomSecretsManager',
  publisher: 'CN=4421D297-1007-4750-8443-0D40DFCB06EF',
  publisherDisplayName: 'Peter Kyaw',
);

/// The publisher id of a package family name for [publisher]: SHA-256 of
/// its UTF-16LE text, the first 8 bytes in Crockford's base32 (13
/// characters, lowercase), as Windows computes it.
String secretsPublisherId(String publisher) {
  final units = <int>[
    for (final c in publisher.codeUnits) ...[c & 0xff, c >> 8],
  ];
  final digest = crypto.sha256.convert(units).bytes.sublist(0, 8);
  var bits = BigInt.zero;
  for (final b in digest) {
    bits = (bits << 8) | BigInt.from(b);
  }
  // 64 bits padded to 65 = 13 groups of 5.
  bits = bits << 1;
  const alphabet = '0123456789abcdefghjkmnpqrstvwxyz';
  final out = StringBuffer();
  for (var i = 12; i >= 0; i--) {
    out.write(alphabet[((bits >> (i * 5)) & BigInt.from(31)).toInt()]);
  }
  return out.toString();
}

/// The package manifest [template] filled in for [identity].
String secretsMsixManifest(
  String template, {
  required String version,
  required SecretsMsixIdentity identity,
  required String architecture,
}) => template
    .replaceAll('{identity_name}', _xml(identity.name))
    .replaceAll('{publisher_display_name}', _xml(identity.publisherDisplayName))
    .replaceAll('{publisher}', _xml(identity.publisher))
    .replaceAll('{version}', secretsMsixVersion(version))
    .replaceAll('{architecture}', architecture)
    .replaceAll('{plugin_class_id}', secretsPasskeyPluginClassId);

String _xml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// The signing certificate a properties file names.
final class SecretsWindowsSigning {
  /// The certificate [certificateFile] under [certificatePassword], its
  /// subject [publisher].
  const SecretsWindowsSigning({
    required this.certificateFile,
    required this.certificatePassword,
    required this.publisher,
    this.timestampServer = secretsDefaultTimestampServer,
  });

  /// The PKCS#12 file.
  final String certificateFile;

  /// Its password.
  final String certificatePassword;

  /// Its subject, the package's publisher.
  final String publisher;

  /// The RFC 3161 server the signature is timestamped by; null: none.
  final String? timestampServer;

  /// This signing with the certificate at [file].
  SecretsWindowsSigning at(String file) => SecretsWindowsSigning(
    certificateFile: file,
    certificatePassword: certificatePassword,
    publisher: publisher,
    timestampServer: timestampServer,
  );

  /// `signtool sign`'s arguments for [file]: SHA-256, the certificate, and
  /// the timestamp when there is a server.
  List<String> signtoolArguments(String file) => [
    'sign',
    '/fd',
    'SHA256',
    '/f',
    certificateFile,
    '/p',
    certificatePassword,
    if (timestampServer case final server?) ...['/tr', server, '/td', 'SHA256'],
    file,
  ];
}

/// Why the properties file [path] (the variable's value) cannot sign a
/// package, or null.
String? secretsWindowsSigningProblem(String? path) {
  if (path == null || path.isEmpty) {
    return '$secretsWindowsSigningVariable is not set: name the signing '
        'properties file (certificateFile, certificatePassword, publisher; '
        'windows/new_signing_certificate.ps1 writes one); the MSIX package '
        'is never unsigned';
  }
  if (!File(path).existsSync()) {
    return '$secretsWindowsSigningVariable: no file $path';
  }
  final values = _properties(path);
  final missing = [
    for (final k in const [
      'certificateFile',
      'certificatePassword',
      'publisher',
    ])
      if ((values[k] ?? '').isEmpty) k,
  ];
  if (missing.isNotEmpty) {
    return '$secretsWindowsSigningVariable: $path lacks ${missing.join(', ')}';
  }
  if (!File(values['certificateFile']!).existsSync()) {
    return '$secretsWindowsSigningVariable: no certificate '
        '${values['certificateFile']}';
  }
  return null;
}

/// The signing certificate of the properties file [path]
/// ([secretsWindowsSigningProblem] null).
SecretsWindowsSigning secretsWindowsSigningOf(String path) {
  final values = _properties(path);
  final timestamp = values['timestampServer'];
  return SecretsWindowsSigning(
    certificateFile: values['certificateFile']!,
    certificatePassword: values['certificatePassword']!,
    publisher: values['publisher']!,
    timestampServer: timestamp == null || timestamp.isEmpty
        ? secretsDefaultTimestampServer
        : timestamp == 'none'
        ? null
        : timestamp,
  );
}

Map<String, String> _properties(String path) => {
  for (final line in File(path).readAsLinesSync())
    if (line.contains('=') && !line.trimLeft().startsWith('#'))
      line.substring(0, line.indexOf('=')).trim(): line
          .substring(line.indexOf('=') + 1)
          .trim(),
};

/// The Windows SDK's [tool] (`makeappx.exe`, `signtool.exe`) of the newest
/// SDK that has it, for [architecture]'s host; null without one.
String? secretsWindowsSdkTool(
  String tool, {
  String? kitsRoot,
  String architecture = 'x64',
}) {
  final bin = Directory(
    kitsRoot ??
        p.join(
          Platform.environment['ProgramFiles(x86)'] ??
              r'C:\Program Files (x86)',
          'Windows Kits',
          '10',
          'bin',
        ),
  );
  if (!bin.existsSync()) return null;
  final versions =
      bin
          .listSync()
          .whereType<Directory>()
          .map((d) => p.basename(d.path))
          .where((n) => RegExp(r'^10\.\d+\.\d+\.\d+$').hasMatch(n))
          .toList()
        ..sort(_compareVersions);
  for (final v in versions.reversed) {
    final candidate = p.join(bin.path, v, architecture, tool);
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

int _compareVersions(String a, String b) {
  final x = a.split('.').map(int.parse).toList();
  final y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 4; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return 0;
}

/// Packs [appDistribution] (the assembled app, its tools folder with the
/// passkey plugin) with the manifest and assets of [packagingDir] into
/// [outDir]/[secretsMsixName] under [identity] and signs it with [signing]
/// (null: left unsigned, for the Microsoft Store, which signs it); answers
/// the package's path. [layoutDir] is the package's layout, replaced.
Future<String> secretsPackMsix({
  required String appDistribution,
  required String packagingDir,
  required String layoutDir,
  required String version,
  required String platform,
  required SecretsMsixIdentity identity,
  required SecretsWindowsSigning? signing,
  required String outDir,
}) async {
  final makeappx = secretsWindowsSdkTool('makeappx.exe');
  final signtool = secretsWindowsSdkTool('signtool.exe');
  if (makeappx == null || (signing != null && signtool == null)) {
    throw StateError(
      'the Windows SDK (makeappx.exe, signtool.exe) is not installed',
    );
  }
  final layout = Directory(layoutDir);
  if (layout.existsSync()) layout.deleteSync(recursive: true);
  _copyTree(Directory(appDistribution), layout);
  _copyTree(
    Directory(p.join(packagingDir, 'Assets')),
    Directory(p.join(layout.path, 'Assets')),
  );
  File(p.join(layout.path, 'AppxManifest.xml')).writeAsStringSync(
    secretsMsixManifest(
      File(p.join(packagingDir, 'AppxManifest.xml')).readAsStringSync(),
      version: version,
      identity: identity,
      architecture: secretsMsixArchitecture(platform),
    ),
  );
  Directory(outDir).createSync(recursive: true);
  final package = p.join(outDir, secretsMsixName(version, platform));
  await _run(makeappx, ['pack', '/o', '/d', layout.path, '/p', package]);
  if (signing == null) return package;
  await _run(signtool!, signing.signtoolArguments(package));
  return package;
}

/// The Store upload's file name: the package in a `.msixupload` (a zip of
/// the `.msix`), what Partner Center takes.
String secretsMsixUploadName(String version, String platform) =>
    'tom_secrets_manager-$version-$platform.msixupload';

/// Wraps the unsigned Store package [msix] as [upload] (a zip holding it);
/// answers [upload].
Future<String> secretsMsixUpload(String msix, String upload) async {
  final zip = '$upload.zip';
  for (final f in [upload, zip]) {
    if (File(f).existsSync()) File(f).deleteSync();
  }
  // tar picks the zip format by the archive's extension.
  await _run('tar', [
    '-a',
    '-cf',
    zip,
    '-C',
    p.dirname(msix),
    p.basename(msix),
  ]);
  File(zip).renameSync(upload);
  return upload;
}

/// The environment for a Windows PowerShell 5.1 child (`powershell`): [extra]
/// with `PSModulePath` set to Windows PowerShell's own module folders. A
/// child of PowerShell 7 (an SSH session's shell) inherits PowerShell 7's
/// path, loads its incompatible `Microsoft.PowerShell.Security` and has no
/// `Cert:` drive.
Map<String, String> secretsWindowsPowerShellEnvironment([
  Map<String, String> extra = const {},
  Map<String, String>? environment,
]) {
  final env = environment ?? Platform.environment;
  final root = env['SystemRoot'] ?? r'C:\Windows';
  final programFiles = env['ProgramFiles'] ?? r'C:\Program Files';
  final profile = env['USERPROFILE'];
  return {
    ...extra,
    'PSModulePath': [
      if (profile != null) '$profile\\Documents\\WindowsPowerShell\\Modules',
      '$programFiles\\WindowsPowerShell\\Modules',
      '$root\\system32\\WindowsPowerShell\\v1.0\\Modules',
    ].join(';'),
  };
}

/// Writes the public certificate of [signing]'s `.pfx` (DER, no private
/// key) to [outPath]; answers [outPath]. The `.pfx` is read by Windows
/// PowerShell (`X509Certificate2`), its path and password handed over in the
/// environment, never on a command line. [run] runs the command (a test
/// hands in its own).
Future<String> secretsExportSigningCertificate(
  SecretsWindowsSigning signing,
  String outPath, {
  Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
    Map<String, String> environment,
  )?
  run,
}) async {
  final result =
      await (run ??
          (exe, args, env) => Process.run(exe, args, environment: env))(
        'powershell',
        const [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          secretsExportCertificateScript,
        ],
        secretsWindowsPowerShellEnvironment({
          'TSM_SIGNING_PFX': signing.certificateFile,
          'TSM_SIGNING_PASSWORD': signing.certificatePassword,
          'TSM_SIGNING_CER': outPath,
        }),
      );
  if (result.exitCode != 0 || !File(outPath).existsSync()) {
    throw ProcessException(
      'powershell',
      const ['export the signing certificate'],
      '${result.stdout}${result.stderr}'.trim(),
      result.exitCode,
    );
  }
  return outPath;
}

/// What [secretsExportSigningCertificate] has PowerShell run: the `.pfx`
/// opened without keeping its key anywhere, its certificate alone written.
const String secretsExportCertificateScript =
    r"$ErrorActionPreference = 'Stop'; "
    r'$c = New-Object System.Security.Cryptography.X509Certificates.'
    r'X509Certificate2($env:TSM_SIGNING_PFX, $env:TSM_SIGNING_PASSWORD, '
    r"'EphemeralKeySet'); "
    r'[IO.File]::WriteAllBytes($env:TSM_SIGNING_CER, $c.Export('
    r"'Cert')); $c.Dispose()";

void _copyTree(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final e in from.listSync(recursive: true)) {
    final target = p.join(to.path, p.relative(e.path, from: from.path));
    if (e is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (e is File) {
      Directory(p.dirname(target)).createSync(recursive: true);
      e.copySync(target);
    }
  }
}

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) {
    // The password is never repeated in a failure.
    throw ProcessException(
      p.basename(exe),
      [args.first],
      '${r.stdout}${r.stderr}'.trim(),
      r.exitCode,
    );
  }
}
