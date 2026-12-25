/// The Windows release's MSIX package (part-os-integration, DP-120): the
/// version and architecture MSIX takes, the app's manifest filled in (the
/// passkey plugin as the package's COM server, by the class id the plugin
/// registers), the signing properties, the SDK's tools found. Demo data
/// only.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

final String _repo = p.dirname(Directory.current.path);

void main() {
  test('the version MSIX takes, and the architecture', () {
    expect(secretsMsixVersion('0.1.0'), '0.1.0.0');
    expect(secretsMsixVersion('1.2.3+4'), '1.2.3.0');
    expect(secretsMsixVersion('1.2.3-dev.1'), '1.2.3.0');
    expect(secretsMsixVersion('2.0'), '2.0.0.0');
    expect(() => secretsMsixVersion('1.x'), throwsFormatException);
    expect(secretsMsixArchitecture('windows-x64'), 'x64');
    expect(secretsMsixArchitecture('windows-arm64'), 'arm64');
    expect(
      secretsMsixName('0.1.0', 'windows-x64'),
      'tom_secrets_manager-0.1.0-windows-x64.msix',
    );
  });

  test('the app\'s manifest: the plugin in tsm\\bin is the package\'s COM '
      'server with the class id the plugin registers; write virtualisation '
      'off', () {
    final packaging = p.join(_repo, 'tom_secrets_app', 'windows', 'packaging');
    final manifest = secretsMsixManifest(
      File(p.join(packaging, 'AppxManifest.xml')).readAsStringSync(),
      version: '0.1.0',
      identity: const SecretsMsixIdentity.selfSigned(
        'CN=Tom Secrets Manager Demo & Co',
      ),
      architecture: 'x64',
    );
    expect(
      manifest,
      contains('Publisher="CN=Tom Secrets Manager Demo &amp; Co"'),
    );
    expect(manifest, contains('Name="TomSecretsManager"'));
    expect(
      manifest,
      contains(
        '<PublisherDisplayName>Tom Secrets Manager</PublisherDisplayName>',
      ),
    );
    expect(manifest, contains('Version="0.1.0.0"'));
    expect(manifest, contains('ProcessorArchitecture="x64"'));
    expect(manifest, contains('Executable="tom_secrets_app.exe"'));
    expect(manifest, contains(r'Executable="tsm\bin\tsm-passkey-plugin.exe"'));
    expect(manifest, contains('Arguments="-PluginActivated"'));
    expect(manifest, contains('<com:Class Id="$secretsPasskeyPluginClassId"'));
    expect(manifest, contains('Name="runFullTrust"'));
    expect(manifest, contains('Name="unvirtualizedResources"'));
    expect(manifest, contains('FileSystemWriteVirtualization>disabled'));
    expect(manifest, contains('RegistryWriteVirtualization>disabled'));
    expect(manifest, isNot(contains('{')));
    for (final asset in RegExp(
      r'Assets\\([\w.]+\.png)',
    ).allMatches(manifest).map((m) => m[1]!)) {
      expect(
        File(p.join(packaging, 'Assets', asset)).existsSync(),
        isTrue,
        reason: asset,
      );
    }
    // The plugin registers the same class id.
    final core = File(
      p.join(_repo, 'tom_secrets_passkey_plugin', 'src', 'core.cpp'),
    ).readAsStringSync();
    expect(core, contains('"$secretsPasskeyPluginClassId"'));
  });

  group('the signing properties', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tsmmsix'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('unset, missing, incomplete and complete', () {
      expect(secretsWindowsSigningProblem(null), contains('is not set'));
      expect(
        secretsWindowsSigningProblem(p.join(dir.path, 'none.properties')),
        contains('no file'),
      );
      final props = File(p.join(dir.path, 'signing.properties'))
        ..writeAsStringSync('# demo\ncertificateFile=${dir.path}/demo.pfx\n');
      expect(
        secretsWindowsSigningProblem(props.path),
        contains('lacks certificatePassword, publisher'),
      );
      props.writeAsStringSync(
        'certificateFile=${dir.path}/demo.pfx\n'
        'certificatePassword=demo-pw\n'
        'publisher=CN=Tom Secrets Manager Demo\n',
      );
      expect(
        secretsWindowsSigningProblem(props.path),
        contains('no certificate'),
      );
      File(p.join(dir.path, 'demo.pfx')).writeAsBytesSync([0]);
      expect(secretsWindowsSigningProblem(props.path), isNull);
      final signing = secretsWindowsSigningOf(props.path);
      expect(signing.publisher, 'CN=Tom Secrets Manager Demo');
      expect(signing.certificatePassword, 'demo-pw');
    });

    test('the newest SDK with the tool', () {
      for (final v in ['10.0.19041.0', '10.0.26100.0', '10.0.22621.0']) {
        Directory(p.join(dir.path, v, 'x64')).createSync(recursive: true);
      }
      File(
        p.join(dir.path, '10.0.19041.0', 'x64', 'makeappx.exe'),
      ).writeAsStringSync('');
      File(
        p.join(dir.path, '10.0.22621.0', 'x64', 'makeappx.exe'),
      ).writeAsStringSync('');
      expect(
        secretsWindowsSdkTool('makeappx.exe', kitsRoot: dir.path),
        p.join(dir.path, '10.0.22621.0', 'x64', 'makeappx.exe'),
      );
      expect(secretsWindowsSdkTool('signtool.exe', kitsRoot: dir.path), isNull);
    });
  });

  group('the public signing certificate beside the package', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tsm_cer'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('its name; SHA256SUMS lists it with the MSIX and the archives', () {
      expect(
        secretsSigningCertificateName('0.1.6'),
        'tom_secrets_manager-0.1.6-signing.cer',
      );
      for (final name in [
        secretsMsixName('0.1.6', 'windows-x64'),
        secretsSigningCertificateName('0.1.6'),
        secretsAppArchiveName('0.1.6', 'windows-x64'),
        secretsToolsArchiveName('0.1.6', 'windows-x64'),
        'notes.txt',
      ]) {
        File(p.join(dir.path, name)).writeAsStringSync('demo $name');
      }
      secretsWriteSums(dir.path);
      final listed = [
        for (final line in File(
          p.join(dir.path, 'SHA256SUMS'),
        ).readAsLinesSync())
          line.split('  ').last,
      ];
      expect(
        listed,
        unorderedEquals([
          'tom_secrets_manager-0.1.6-windows-x64.msix',
          'tom_secrets_manager-0.1.6-signing.cer',
          secretsAppArchiveName('0.1.6', 'windows-x64'),
          secretsToolsArchiveName('0.1.6', 'windows-x64'),
        ]),
      );
    });

    test('the export hands the .pfx and its password over in the '
        'environment, never on the command line; a failure is told without '
        'the password', () async {
      const signing = SecretsWindowsSigning(
        certificateFile: r'C:\demo\demo.pfx',
        certificatePassword: 'demo-pfx-password',
        publisher: 'CN=Tom Secrets Manager Demo',
      );
      final out = p.join(dir.path, 'demo.cer');
      late List<String> arguments;
      late Map<String, String> environment;
      final written = await secretsExportSigningCertificate(
        signing,
        out,
        run: (exe, args, env) async {
          arguments = [exe, ...args];
          environment = env;
          File(env['TSM_SIGNING_CER']!).writeAsBytesSync([0x30, 0x82]);
          return ProcessResult(1, 0, '', '');
        },
      );
      expect(written, out);
      expect(arguments.join(' '), isNot(contains('demo-pfx-password')));
      expect(arguments.join(' '), isNot(contains('demo.pfx')));
      expect(environment['PSModulePath'], contains('WindowsPowerShell'));
      expect(Map.of(environment)..remove('PSModulePath'), {
        'TSM_SIGNING_PFX': r'C:\demo\demo.pfx',
        'TSM_SIGNING_PASSWORD': 'demo-pfx-password',
        'TSM_SIGNING_CER': out,
      });
      File(out).deleteSync();
      await expectLater(
        secretsExportSigningCertificate(
          signing,
          out,
          run: (_, _, _) async => ProcessResult(1, 1, '', 'cannot read it'),
        ),
        throwsA(
          isA<ProcessException>()
              .having((e) => e.message, 'message', 'cannot read it')
              .having(
                (e) => '$e',
                'text',
                isNot(contains('demo-pfx-password')),
              ),
        ),
      );
    });

    test('on Windows: the certificate exported from a real .pfx is its public '
        'certificate alone', () async {
      // A demo certificate made for this test, removed again.
      final pfx = p.join(dir.path, 'demo.pfx');
      final made = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r"$ErrorActionPreference = 'Stop'; "
              r"$c = New-SelfSignedCertificate -Type Custom -Subject "
              r"'CN=Tom Secrets Manager Demo' -KeyUsage DigitalSignature "
              r"-CertStoreLocation 'Cert:\CurrentUser\My' -TextExtension "
              r"@('2.5.29.37={text}1.3.6.1.5.5.7.3.3'); "
              r"$s = ConvertTo-SecureString -String 'demo-pfx-password' "
              r'-Force -AsPlainText; '
              r'Export-PfxCertificate -Cert $c -FilePath $env:TSM_DEMO_PFX '
              r'-Password $s | Out-Null; '
              // Nothing left behind: the key (Remove-Item keeps it) and the
              // copy Windows puts into the intermediate store (CA).
              r'[System.Security.Cryptography.X509Certificates.'
              r'RSACertificateExtensions]::GetRSAPrivateKey($c).Key.Delete(); '
              r"foreach ($store in 'My', 'CA') { Remove-Item "
              r'"Cert:\CurrentUser\$store\$($c.Thumbprint)" '
              r'-ErrorAction SilentlyContinue }; '
              r'Write-Output $c.Thumbprint',
        ],
        environment: secretsWindowsPowerShellEnvironment({'TSM_DEMO_PFX': pfx}),
      );
      if (made.exitCode != 0 && '${made.stderr}'.contains('0x80090010')) {
        // A key-authenticated SSH session has no DPAPI credentials: Windows
        // refuses to make a key in the user's store (and signtool to use
        // one). The test runs in a desktop session.
        markTestSkipped(
          'this session cannot write the user\'s key store (SSH): run it in '
          'a desktop session',
        );
        return;
      }
      expect(made.exitCode, 0, reason: '${made.stderr}');
      final thumbprint = '${made.stdout}'.trim();
      final out = await secretsExportSigningCertificate(
        const SecretsWindowsSigning(
          certificateFile: '',
          certificatePassword: 'demo-pfx-password',
          publisher: 'CN=Tom Secrets Manager Demo',
        ).at(pfx),
        p.join(dir.path, secretsSigningCertificateName('0.0.1')),
      );
      final read = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$c = New-Object System.Security.Cryptography.X509Certificates.'
              r'X509Certificate2($env:TSM_DEMO_CER); '
              r'Write-Output "$($c.Thumbprint) $($c.HasPrivateKey) '
              r'$($c.Subject)"',
        ],
        environment: secretsWindowsPowerShellEnvironment({'TSM_DEMO_CER': out}),
      );
      expect(
        '${read.stdout}'.trim(),
        '$thumbprint False CN=Tom Secrets Manager Demo',
      );
    }, skip: Platform.isWindows ? null : 'needs Windows PowerShell');
  });

  test('a Windows PowerShell child gets Windows PowerShell\'s module path, '
      'not the PowerShell 7 one it would inherit', () {
    final env = secretsWindowsPowerShellEnvironment(
      {'X': '1'},
      {
        'SystemRoot': r'C:\WINDOWS',
        'ProgramFiles': r'C:\Program Files',
        'PSModulePath': r'c:\program files\powershell\7\Modules',
      },
    );
    expect(env['X'], '1');
    expect(env['PSModulePath'], isNot(contains('powershell\\7')));
    expect(
      env['PSModulePath'],
      endsWith(r'C:\WINDOWS\system32\WindowsPowerShell\v1.0\Modules'),
    );
  });

  test('the Store\'s identity: its name, publisher and display name in the '
      'manifest, and the package family name Partner Center shows', () {
    final packaging = p.join(_repo, 'tom_secrets_app', 'windows', 'packaging');
    final manifest = secretsMsixManifest(
      File(p.join(packaging, 'AppxManifest.xml')).readAsStringSync(),
      version: '0.1.34',
      identity: secretsStoreIdentity,
      architecture: 'x64',
    );
    expect(manifest, contains('Name="PeterKyaw.TomSecretsManager"'));
    expect(
      manifest,
      contains('Publisher="CN=4421D297-1007-4750-8443-0D40DFCB06EF"'),
    );
    expect(
      manifest,
      contains('<PublisherDisplayName>Peter Kyaw</PublisherDisplayName>'),
    );
    expect(manifest, contains('Name="runFullTrust"'));
    expect(manifest, contains(r'Executable="tsm\bin\tsm-passkey-plugin.exe"'));
    expect(manifest, isNot(contains('{')));
    expect(
      secretsStoreIdentity.familyName,
      'PeterKyaw.TomSecretsManager_9gpmp480srycc',
    );
    expect(
      secretsMsixUploadName('0.1.34', 'windows-x64'),
      'tom_secrets_manager-0.1.34-windows-x64.msixupload',
    );
  });
}
