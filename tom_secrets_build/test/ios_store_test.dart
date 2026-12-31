/// The iOS store build's key check and its altool calls (`buildkit :pipeline ci --
/// :ios-store`); the build and the upload themselves run in the stage.
library;

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';
import 'package:tom_secrets_testkit/tom_secrets_testkit.dart';

void main() {
  test('the API key: all three variables, the file named AuthKey_<id>.p8 '
      'and there', () {
    final dir = secretsScratchDir('asc_key');
    final file = p.join(dir.path, 'AuthKey_DEMO123456.p8');
    secretsWriteFile(dir, 'AuthKey_DEMO123456.p8', 'demo, not a key');
    final env = {
      secretsAscKeyIdVariable: 'DEMO123456',
      secretsAscIssuerIdVariable: '00000000-0000-0000-0000-000000000000',
      secretsAscKeyPathVariable: file,
    };
    final ok = secretsAscKeyOf(env);
    expect(ok.problem, isNull);
    expect(ok.key!.environment, {'API_PRIVATE_KEYS_DIR': dir.path});
    expect(
      secretsAscKeyOf({...env}..remove(secretsAscIssuerIdVariable)).problem,
      contains(secretsAscIssuerIdVariable),
    );
    expect(
      secretsAscKeyOf({
        ...env,
        secretsAscKeyPathVariable: p.join(dir.path, 'key.p8'),
      }).problem,
      contains('AuthKey_DEMO123456.p8'),
    );
    expect(
      secretsAscKeyOf({
        ...env,
        secretsAscKeyIdVariable: 'OTHER00000',
        secretsAscKeyPathVariable: p.join(dir.path, 'AuthKey_OTHER00000.p8'),
      }).problem,
      contains('no file'),
    );
    expect(secretsAltoolArgs('a.ipa', ok.key!, upload: true), [
      'altool',
      '--upload-app',
      '--file',
      'a.ipa',
      '--type',
      'ios',
      '--apiKey',
      'DEMO123456',
      '--apiIssuer',
      '00000000-0000-0000-0000-000000000000',
    ]);
    expect(
      secretsAltoolArgs('a.ipa', ok.key!, upload: false)[1],
      '--validate-app',
    );
  });

  test('altool\'s verdict: a success only with SUCCEEDED and no FAILED; '
      'the error lines name why', () {
    expect(secretsAltoolProblem('UPLOAD SUCCEEDED with no errors'), isNull);
    expect(secretsAltoolProblem('VERIFY SUCCEEDED with no errors'), isNull);
    final problem = secretsAltoolProblem(
      '2026-12-08 18:23:08.792 ERROR: [altool.1] Validation failed (409) '
      'Invalid Export Compliance Code.\nUPLOAD FAILED with 1 error\n',
    );
    expect(problem, contains('UPLOAD FAILED with 1 error'));
    expect(problem, contains('Invalid Export Compliance Code.'));
    expect(secretsAltoolProblem(''), contains('no verdict'));
  });
}
