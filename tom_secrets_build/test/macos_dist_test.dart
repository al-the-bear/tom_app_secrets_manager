/// The macOS distribution's pure parts (`buildkit :pipeline ci -- :macos-dist`): the order the
/// app's code is signed in, the identities found in `security
/// find-identity`, the notary answer, the self-check's verdict and the
/// Homebrew casks. The signing, notarisation and Gatekeeper checks
/// themselves run in the stage, with the team's identities.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';
import 'package:tom_secrets_testkit/tom_secrets_testkit.dart';

void main() {
  test('notarytool authenticates with the profile named, else the App '
      'Store Connect API key when all three of its variables are set, '
      'else the profile tsm-notary', () {
    const key = {
      'TSM_ASC_KEY_ID': 'DEMOKEY123',
      'TSM_ASC_ISSUER_ID': '00000000-0000-0000-0000-000000000000',
      'TSM_ASC_KEY_PATH': '/demo/AuthKey_DEMOKEY123.p8',
    };
    expect(secretsNotaryAuth(const {}).arguments, [
      '--keychain-profile',
      'tsm-notary',
    ]);
    final byKey = secretsNotaryAuth(key);
    expect(byKey.arguments, [
      '--key',
      '/demo/AuthKey_DEMOKEY123.p8',
      '--key-id',
      'DEMOKEY123',
      '--issuer',
      '00000000-0000-0000-0000-000000000000',
    ]);
    expect(byKey.label, 'the App Store Connect API key DEMOKEY123');
    expect(
      secretsNotaryAuth({...key, 'TSM_NOTARY_PROFILE': 'other'}).arguments,
      ['--keychain-profile', 'other'],
    );
    expect(
      secretsNotaryAuth({...key, 'TSM_ASC_KEY_PATH': ' '}).arguments,
      ['--keychain-profile', 'tsm-notary'],
      reason: 'a key without its file is no key',
    );
    final signing = SecretsMacSigning(
      teamId: '76GL2352WM',
      appIdentity: 'Developer ID Application: Demo (76GL2352WM)',
      installerIdentity: 'Developer ID Installer: Demo (76GL2352WM)',
      notaryAuth: byKey.arguments,
    );
    expect(
      SecretsMacSigning.fromJson(signing.toJson()).notaryAuth,
      byKey.arguments,
    );
  });

  test('the app is signed inside-out: the tools\' libraries and executables '
      '(as tools, links skipped), extensions, frameworks, the bundle last', () {
    final root = secretsScratchDir('mac_sign_order');
    final app = p.join(root.path, secretsMacAppName);
    for (final f in [
      'Contents/Resources/tsm/bin/tsm',
      'Contents/Resources/tsm/bin/tom_secrets_service',
      'Contents/Resources/tsm/lib/libtom_pqc.dylib',
      'Contents/Frameworks/FlutterMacOS.framework/Versions/A/FlutterMacOS',
      'Contents/Frameworks/App.framework/Versions/A/App',
      'Contents/PlugIns/TomSecretsAutofill.appex/Contents/MacOS/x',
      'Contents/MacOS/tom_secrets_app',
    ]) {
      secretsWriteFile(Directory(app), f, '');
    }
    Link(
      p.join(app, 'Contents', 'Resources', 'tsm', 'bin', 'git-credential-tsm'),
    ).createSync('tsm');
    final order = [
      for (final c in secretsMacSigningOrder(app))
        // The bundle's paths, with / on every platform.
        (p.split(p.relative(c.path, from: app)).join('/'), c.kind),
    ];
    expect(order, [
      ('Contents/Resources/tsm/lib/libtom_pqc.dylib', SecretsMacCodeKind.tool),
      (
        'Contents/Resources/tsm/bin/tom_secrets_service',
        SecretsMacCodeKind.tool,
      ),
      ('Contents/Resources/tsm/bin/tsm', SecretsMacCodeKind.tool),
      ('Contents/PlugIns/TomSecretsAutofill.appex', SecretsMacCodeKind.nested),
      ('Contents/Frameworks/App.framework', SecretsMacCodeKind.nested),
      ('Contents/Frameworks/FlutterMacOS.framework', SecretsMacCodeKind.nested),
      ('.', SecretsMacCodeKind.app),
    ]);
    expect(
      secretsCodesignArgs(
        'x',
        'Developer ID Application: A (T)',
        entitlements: 'e',
      ),
      [
        '--force',
        '--timestamp',
        '--options',
        'runtime',
        '--entitlements',
        'e',
        '--sign',
        'Developer ID Application: A (T)',
        'x',
      ],
    );
    expect(
      secretsMacToolsEntitlements,
      contains('allow-unsigned-executable-memory'),
    );
  });

  test('the identities of the team are found by kind; another team\'s are '
      'not', () {
    const listing = '''
  1) 6308F56C "Apple Development: Demo Person (7H6J25N9CF)"
  2) D0674011 "Developer ID Application: Demo Person (AAAAAAAAAA)"
  3) B875D657 "Developer ID Installer: Demo Person (AAAAAAAAAA)"
  4) 17ECBD8E "Developer ID Application: Other (BBBBBBBBBB)"
     4 valid identities found''';
    expect(
      secretsFindIdentity(listing, 'Developer ID Application', 'AAAAAAAAAA'),
      'Developer ID Application: Demo Person (AAAAAAAAAA)',
    );
    expect(
      secretsFindIdentity(listing, 'Developer ID Installer', 'AAAAAAAAAA'),
      'Developer ID Installer: Demo Person (AAAAAAAAAA)',
    );
    expect(
      secretsFindIdentity(listing, 'Developer ID Installer', 'BBBBBBBBBB'),
      isNull,
    );
  });

  test('the notary answer: accepted, invalid, nothing', () {
    expect(
      secretsNotaryStatus(
        'Conducting pre-submission checks…\n'
        '{"status":"Accepted","message":"Processing complete","id":"abc"}',
      ),
      (id: 'abc', status: 'Accepted'),
    );
    expect(
      secretsNotaryStatus('{"status":"Invalid","id":"def"}').status,
      'Invalid',
    );
    expect(secretsNotaryStatus('Error: no profile'), (id: null, status: null));
  });

  test('the app\'s self-check passes only when its own service started, '
      'unlocked and stopped', () {
    final ok = <String, Object?>{
      'started': true,
      'inApp': true,
      'unlocked': true,
      'stopped': true,
    };
    expect(secretsCheckServiceProblem(ok), isNull);
    expect(
      secretsCheckServiceProblem({...ok, 'started': false, 'answer': 'no'}),
      contains('did not start'),
    );
    expect(secretsCheckServiceProblem({...ok, 'inApp': false}), isNotNull);
    expect(secretsCheckServiceProblem({...ok, 'unlocked': false}), isNotNull);
    expect(secretsCheckServiceProblem({...ok, 'stopped': false}), isNotNull);
    expect(secretsCheckServiceProblem({'error': 'boom'}), contains('boom'));
  });

  test('the casks point at the release assets with their SHA-256', () {
    final app = secretsAppCask(
      version: '0.1.33',
      platform: 'macos-arm64',
      sha256: 'a' * 64,
    );
    expect(app, contains('cask "tom-secrets-manager" do'));
    expect(app, contains('version "0.1.33"'));
    expect(app, contains('sha256 "${'a' * 64}"'));
    expect(
      app,
      contains(
        'url "https://github.com/al-the-bear/tom_binaries/releases/download/'
        'tom_secrets_manager-v#{version}/'
        'tom_secrets_manager-#{version}-macos-arm64.dmg"',
      ),
    );
    expect(app, contains('app "Tom Secrets Manager.app"'));
    expect(app, contains('depends_on arch: :arm64'));
    expect(app, contains('depends_on macos: :monterey'));
    final tools = secretsToolsCask(
      version: '0.1.33',
      platform: 'macos-arm64',
      sha256: 'b' * 64,
    );
    expect(tools, contains('cask "tom-secrets-tsm" do'));
    expect(tools, contains('pkg "tom_secrets_tsm-#{version}-macos-arm64.pkg"'));
    expect(tools, contains('uninstall pkgutil: "$secretsMacToolsPackageId"'));
    expect(
      secretsReleaseDownloadBase('0.1.33'),
      endsWith('/download/tom_secrets_manager-v0.1.33'),
    );
    expect(
      secretsMacDmgName('0.1.33', 'macos-arm64'),
      'tom_secrets_manager-0.1.33-macos-arm64.dmg',
    );
    expect(
      secretsMacPkgName('0.1.33', 'macos-arm64'),
      'tom_secrets_tsm-0.1.33-macos-arm64.pkg',
    );
  });
}
