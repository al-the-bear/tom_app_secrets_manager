import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

/// The Dart the CI runs under (ci_sdk.dart): the Flutter SDK's own, so
/// every dart a stage starts belongs to the flutter it starts.
void main() {
  final flutter = p.join('/sdk', 'flutter', 'bin', 'flutter');
  final sdkDart = secretsCiFlutterDart(flutter, windows: false);

  test('SECBUILD-SDK-1: the Flutter SDK Dart is bin/cache/dart-sdk/bin/dart '
      '[2026-12-31]', () {
    expect(
      sdkDart,
      p.join('/sdk', 'flutter', 'bin', 'cache', 'dart-sdk', 'bin', 'dart'),
    );
    expect(
      p.basename(secretsCiFlutterDart(flutter, windows: true)),
      'dart.exe',
    );
  });

  test('SECBUILD-SDK-2: another Dart hands over; the SDK\'s own Dart or '
      'dartvm beside it goes on [2026-12-31]', () {
    String? handOver(String running) => secretsCiHandOverDart(
      running: running,
      flutter: flutter,
      environment: const {},
      exists: (_) => true,
    );
    expect(handOver('/usr/local/bin/dart'), sdkDart);
    expect(handOver(sdkDart), isNull);
    expect(handOver(p.join(p.dirname(sdkDart), 'dartvm')), isNull);
  });

  test('SECBUILD-SDK-3: no hand-over without a Flutter SDK Dart, or in a run '
      'already handed over [2026-12-31]', () {
    expect(
      secretsCiHandOverDart(
        running: '/usr/local/bin/dart',
        flutter: flutter,
        environment: const {},
        exists: (_) => false,
      ),
      isNull,
    );
    expect(
      secretsCiHandOverDart(
        running: '/usr/local/bin/dart',
        flutter: flutter,
        environment: const {secretsCiSdkDartVariable: '1'},
        exists: (_) => true,
      ),
      isNull,
    );
  });
}
