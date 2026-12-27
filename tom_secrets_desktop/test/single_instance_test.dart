// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// One instance of the app per user (part-app, "Tray and menu bar"): a
/// launch of the same build hands over to the running one; a launch of
/// another build (another path or version, or a build from before the
/// `who` step) is answered with the running build and hands nothing over,
/// and the running one can be quit; a stranger without the token neither
/// raises, names an entry nor quits (tsm_vuln6).
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';

const _installed = TomSecretsAppBuild(
  path: '/Applications/Tom Secrets Manager.app/Contents/MacOS/Tom Secrets '
      'Manager',
  version: '0.1.36',
  pid: 1,
);

void main() {
  late Directory dir;
  late File port;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tsmd');
    port = File('${dir.path}/app.port');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<TomSecretsInstanceClaim> claim(
    TomSecretsAppBuild build, {
    void Function(String?)? onActivate,
    void Function()? onQuit,
    String? entry,
  }) => TomSecretsSingleInstance.claim(
    port,
    build: build,
    onActivate: onActivate ?? (_) => fail('${build.version} is not the one'),
    onQuit: onQuit,
    entry: entry,
  );

  test('a second launch of the same build brings the first one to the front '
      'and ends; one from the browser host names the entry', () async {
    final activated = <String?>[];
    final first = await claim(_installed, onActivate: activated.add);
    expect(first, isA<TomSecretsInstanceClaimed>());
    expect(await claim(_installed), isA<TomSecretsInstanceHandedOver>());
    expect(
      await claim(_installed, entry: 'team/~0123456789abcdef0123456789abcdef'),
      isA<TomSecretsInstanceHandedOver>(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(activated, [null, 'team/~0123456789abcdef0123456789abcdef']);
    await (first as TomSecretsInstanceClaimed).instance.close();
    expect(port.existsSync(), isFalse);
    final after = await claim(_installed, onActivate: (_) {});
    expect(after, isA<TomSecretsInstanceClaimed>(), reason: 'the first is gone');
    await (after as TomSecretsInstanceClaimed).instance.close();
  });

  test('a launch with an invitation link (tsm-invite:, the OS opened it) '
      'hands the link to the running app', () async {
    const link =
        'tsm-invite:https://tsm.example.org/inv1?k=abcdefghijklmnop#demo-secret';
    final activated = <String?>[];
    final first = await claim(_installed, onActivate: activated.add);
    expect(
      await claim(
        _installed,
        entry: tomSecretsInviteLinkArgument(['--hidden', link]),
      ),
      isA<TomSecretsInstanceHandedOver>(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(activated, [link]);
    await (first as TomSecretsInstanceClaimed).instance.close();
  });

  test('another build (another path, another version) is named, not handed '
      'over to; asked to quit, it ends, and the launch becomes the instance',
      () async {
    var quits = 0;
    final first = await claim(
      _installed,
      onActivate: (_) => fail('another build hands nothing over'),
      onQuit: () => quits++,
    );
    final instance = (first as TomSecretsInstanceClaimed).instance;
    const oldDevelopment = TomSecretsAppBuild(
      path: '/Users/demo/old-checkout/build/macos/Build/Products/Release/'
          'tom_secrets_app.app/Contents/MacOS/tom_secrets_app',
      version: '0.1.36',
      pid: 2,
    );
    const newer = TomSecretsAppBuild(
      path: '/Applications/Tom Secrets Manager.app/Contents/MacOS/Tom Secrets '
          'Manager',
      version: '0.1.37',
      pid: 3,
    );
    for (final launch in [oldDevelopment, newer]) {
      final found = await claim(launch);
      expect(found, isA<TomSecretsInstanceOther>());
      final running = (found as TomSecretsInstanceOther).build!;
      expect(running.path, _installed.path);
      expect(running.version, '0.1.36');
      expect(running.pid, 1);
    }
    expect(quits, 0);

    final other = await claim(newer) as TomSecretsInstanceOther;
    // The fake instance does not end its process: it closes, as the app's
    // onQuit (exit) does.
    final quitting = TomSecretsSingleInstance.quitOther(
      other,
      within: const Duration(seconds: 3),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(quits, 1);
    await instance.close();
    expect(await quitting, isTrue);
    final now = await claim(newer, onActivate: (_) {});
    expect(now, isA<TomSecretsInstanceClaimed>());
    await (now as TomSecretsInstanceClaimed).instance.close();
  });

  test('a build from before the who step (it closes at "who") is another '
      'build; quitting ends the process listening on its port', () async {
    // The old build: its one-instance protocol in a process of its own.
    final token = 'old-build-token';
    final old = await Process.start('python3', [
      '-c',
      _oldInstance,
      token,
    ]);
    addTearDown(old.kill);
    final listening = await old.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 10));
    port.writeAsStringSync('$listening $token\n');

    final found = await claim(_installed);
    expect(found, isA<TomSecretsInstanceOther>());
    expect((found as TomSecretsInstanceOther).build, isNull);
    expect(
      await tomSecretsPidListeningOn(int.parse(listening)),
      old.pid,
    );
    expect(await TomSecretsSingleInstance.quitOther(found), isTrue);
    expect(await old.exitCode.timeout(const Duration(seconds: 5)), isNot(0));
    final now = await claim(_installed, onActivate: (_) {});
    expect(now, isA<TomSecretsInstanceClaimed>());
    await (now as TomSecretsInstanceClaimed).instance.close();
  }, skip: Platform.isWindows ? 'python3 and lsof: macOS and Linux' : false);

  test('an old launch (activate at once, no who) still brings a new '
      'instance to the front', () async {
    final activated = <String?>[];
    final first = await claim(_installed, onActivate: activated.add);
    final fields = port.readAsStringSync().trim().split(' ');
    final lines = await _talk(int.parse(fields.first), (line, write) {
      final parts = line.split(' ');
      if (parts[0] == 'server') {
        write('activate ${_mac(fields[1], 'client|${parts[2]}|')}');
      }
    });
    expect(lines.last, 'ok');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(activated, [null]);
    await (first as TomSecretsInstanceClaimed).instance.close();
  });

  test('the channel is the user\'s alone: app.port holds a token only the '
      'data directory protects; a stranger without it neither raises the '
      'window, names an entry, learns the build nor quits it; whatever '
      'answers on a stale port does not stop the start (tsm_vuln6)', () async {
    final activated = <String?>[];
    var quits = 0;
    final first = await claim(
      _installed,
      onActivate: activated.add,
      onQuit: () => quits++,
    );
    final fields = port.readAsStringSync().trim().split(' ');
    expect(fields, hasLength(2), reason: 'the port and the token');
    if (!Platform.isWindows) {
      expect(port.statSync().mode & 0x1ff, 0x180);
    }
    final p = int.parse(fields.first);
    Future<List<String>> talk(List<String> lines) async {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, p);
      for (final l in lines) {
        s.writeln(l);
      }
      await s.flush();
      final got = await s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList()
          .timeout(const Duration(seconds: 5));
      s.destroy();
      return got;
    }

    expect(await talk(['activate']), isEmpty);
    expect(await talk(['activate team/~0123']), isEmpty);
    expect(
      (await talk(['hello abc', 'activate forged team/~0123'])).single,
      startsWith('server '),
    );
    expect(
      (await talk(['hello abc', 'who forged'])).single,
      startsWith('server '),
      reason: 'no build for a forged who',
    );
    expect((await talk(['hello abc', 'quit forged'])).single,
        startsWith('server '));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(activated, isEmpty);
    expect(quits, 0);
    await (first as TomSecretsInstanceClaimed).instance.close();

    // A stale app.port naming a port someone else answers on, with any
    // token: the launch becomes the instance.
    final squatter = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(squatter.close);
    squatter.listen((s) {
      s.writeln('server forged nonce');
      s.writeln('build forged e30');
      s.writeln('ok');
    });
    port.writeAsStringSync('${squatter.port} some-token\n');
    final instance = await claim(_installed, onActivate: (_) {});
    expect(instance, isA<TomSecretsInstanceClaimed>());
    expect(port.readAsStringSync(), isNot(contains('${squatter.port} ')));
    await (instance as TomSecretsInstanceClaimed).instance.close();
  });

  test('a stale port file does not stop the start', () async {
    port.writeAsStringSync('1\n');
    final instance = await claim(_installed, onActivate: (_) {});
    expect(instance, isA<TomSecretsInstanceClaimed>());
    await (instance as TomSecretsInstanceClaimed).instance.close();
  });
}

/// The HMAC the channel uses, as base64url without padding.
String _mac(String token, String text) {
  final mac = Hmac(sha256, utf8.encode(token)).convert(utf8.encode(text));
  return base64Url.encode(mac.bytes).replaceAll('=', '');
}

/// Talks to the instance on [port] as a launch: `hello`, then what
/// [onLine] writes for each line; answers every line read.
Future<List<String>> _talk(
  int port,
  void Function(String line, void Function(String) write) onLine,
) async {
  final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
  final got = <String>[];
  s.writeln('hello launchnonce');
  await s.flush();
  await for (final line in s
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .timeout(const Duration(seconds: 5))) {
    got.add(line);
    onLine(line, (l) => s.writeln(l));
    await s.flush();
    if (line == 'ok') break;
  }
  s.destroy();
  return got;
}

/// A build before the `who` step: it answers `hello` with its proof and
/// takes only `activate`; anything else closes the connection. Prints its
/// port.
const String _oldInstance = r'''
import base64, hashlib, hmac, os, socket, sys
token = sys.argv[1].encode()
def mac(text):
    d = hmac.new(token, text.encode(), hashlib.sha256).digest()
    return base64.urlsafe_b64encode(d).decode().rstrip('=')
srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.bind(('127.0.0.1', 0))
srv.listen(4)
print(srv.getsockname()[1], flush=True)
while True:
    conn, _ = srv.accept()
    f = conn.makefile('rw')
    hello = f.readline().split()
    if len(hello) == 2 and hello[0] == 'hello':
        nonce = base64.urlsafe_b64encode(os.urandom(16)).decode().rstrip('=')
        f.write('server %s %s\n' % (mac('server|' + hello[1]), nonce))
        f.flush()
        f.readline()
    conn.close()
''';
