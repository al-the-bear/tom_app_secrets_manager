// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// One instance of the app per user (part-app, "Tray and menu bar"): the
/// first one listens on a localhost port and writes it to `app.port` in the
/// data directory with a token made for this start; a second launch of the
/// same build tells it to show its window, and the entry to show when it was
/// started with one (`--show-entry`, the browser host's `openApp`), and
/// ends. A launch of another build (another path, another version: an old
/// development build still a login item, say) does not hand over: it names
/// the running one, and the user may quit it and start this one.
///
/// The data directory is the user's alone (0700, files 0600; Windows the
/// user-only ACL), so only the user's own launches know the token, and both
/// sides prove it without sending it (security.md, The one-instance
/// channel; tsm_vuln6):
///
/// 1. the launch sends `hello <nonce>`;
/// 2. the instance answers `server <HMAC(token, server|nonce)> <its nonce>`;
/// 3. the launch checks it and asks which build it is,
///    `who <HMAC(token, client|its nonce|who)>`;
/// 4. the instance answers
///    `build <HMAC(token, build|its nonce|build)> <build>` (the build: its
///    executable path, version and process id, as base64url JSON); a build
///    before this step closes the connection instead, which tells the
///    launch it is another build;
/// 5. the same build:
///    `activate <HMAC(token, client|its nonce|entry)> [entry]`, the instance
///    comes to the front and answers `ok`; asked to
///    quit: `quit <HMAC(token, client|its nonce|quit)>`, the instance
///    answers `ok` and ends.
///
/// So another local user's process can neither raise the window, nor send
/// it to an entry, nor end it, and a process listening on a stale port (or
/// anything else answering there) does not keep the app from starting:
/// without the proof the launch becomes the instance itself. A launch of a
/// build before step 3 sends `activate` at once, which is still taken.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:io' as io show pid;
import 'dart:math';

import 'package:crypto/crypto.dart';

/// A build of the app: where its executable is, its version, its process.
final class TomSecretsAppBuild {
  /// The build at [path], of [version], running as process [pid].
  const TomSecretsAppBuild({
    required this.path,
    required this.version,
    required this.pid,
  });

  /// This process: [version] with the running executable and process id.
  factory TomSecretsAppBuild.current(String version) => TomSecretsAppBuild(
    path: Platform.resolvedExecutable,
    version: version,
    pid: io.pid,
  );

  /// From [json].
  factory TomSecretsAppBuild.fromJson(Map<String, Object?> json) =>
      TomSecretsAppBuild(
        path: json['path']! as String,
        version: json['version']! as String,
        pid: json['pid']! as int,
      );

  /// The executable's path.
  final String path;

  /// The app's version.
  final String version;

  /// The process id.
  final int pid;

  /// Whether [other] is the same build: the same executable and version.
  bool sameBuild(TomSecretsAppBuild other) =>
      other.path == path && other.version == version;

  /// As JSON.
  Map<String, Object?> toJson() => {
    'path': path,
    'version': version,
    'pid': pid,
  };

  String _encoded() =>
      base64Url.encode(utf8.encode(jsonEncode(toJson()))).replaceAll('=', '');

  static TomSecretsAppBuild? _decode(String text) {
    try {
      final padded = text.padRight((text.length + 3) ~/ 4 * 4, '=');
      final json = jsonDecode(utf8.decode(base64Url.decode(padded)));
      return json is Map<String, Object?>
          ? TomSecretsAppBuild.fromJson(json)
          : null;
    } on Object {
      return null;
    }
  }
}

/// What claiming the instance came to.
sealed class TomSecretsInstanceClaim {
  const TomSecretsInstanceClaim();
}

/// This launch is the instance.
final class TomSecretsInstanceClaimed extends TomSecretsInstanceClaim {
  const TomSecretsInstanceClaimed(this.instance);

  /// The instance, listening.
  final TomSecretsSingleInstance instance;
}

/// The same build runs already: it came to the front; this launch ends.
final class TomSecretsInstanceHandedOver extends TomSecretsInstanceClaim {
  const TomSecretsInstanceHandedOver();
}

/// Another build runs already and holds the channel: nothing was handed
/// over. [build] is null for a build that does not say which it is (one
/// before the `who` step).
final class TomSecretsInstanceOther extends TomSecretsInstanceClaim {
  const TomSecretsInstanceOther(this.build, this._port, this._token);

  /// The running build, when it said.
  final TomSecretsAppBuild? build;

  final int _port;
  final String _token;
}

/// The first instance's listener.
final class TomSecretsSingleInstance {
  TomSecretsSingleInstance._(this._server, this._file);

  final ServerSocket _server;
  final File _file;

  /// The word a second launch sends with its proof.
  static const String activate = 'activate';

  static const Duration _timeout = Duration(seconds: 2);

  /// Becomes the one instance of [build], calling [onActivate] whenever a
  /// later launch of the same build asks (with the entry it names, or null)
  /// and [onQuit] when a launch of another build asked it to end; or, when
  /// the instance named in [portFile] proves itself: the same build is told
  /// to come to the front (and show [entry]), another build is answered as
  /// [TomSecretsInstanceOther] and told nothing.
  static Future<TomSecretsInstanceClaim> claim(
    File portFile, {
    required TomSecretsAppBuild build,
    required void Function(String? entry) onActivate,
    void Function()? onQuit,
    String? entry,
  }) async {
    final found = await _ask(portFile, build, entry);
    if (found != null) return found;
    final token = _random(32);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    await portFile.parent.create(recursive: true);
    await portFile.writeAsString('${server.port} $token\n', flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', portFile.path]);
    }
    server.listen((socket) {
      unawaited(_serve(socket, token, build, onActivate, onQuit));
    });
    return TomSecretsInstanceClaimed(
      TomSecretsSingleInstance._(server, portFile),
    );
  }

  /// Ends the other build [other] found by [claim]: asks it (a build that
  /// knows `quit`), else ends the process listening on its port (one before
  /// it; the token proved it is this user's app); then waits until its port
  /// is free, at most [within]. Whether it ended.
  static Future<bool> quitOther(
    TomSecretsInstanceOther other, {
    Duration within = const Duration(seconds: 10),
  }) async {
    var asked = false;
    if (other.build != null) {
      asked = await _quit(other._port, other._token);
    }
    if (!asked) {
      final pid =
          other.build?.pid ?? await tomSecretsPidListeningOn(other._port);
      if (pid == null || pid == _ownPid) return false;
      Process.killPid(pid);
    }
    final end = DateTime.now().add(within);
    while (DateTime.now().isBefore(end)) {
      if (!await _listening(other._port)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  static int get _ownPid => io.pid;

  static Future<bool> _listening(int port) async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 300),
      );
      s.destroy();
      return true;
    } on Object {
      return false;
    }
  }

  static Future<void> _serve(
    Socket socket,
    String token,
    TomSecretsAppBuild build,
    void Function(String? entry) onActivate,
    void Function()? onQuit,
  ) async {
    final lines = StreamIterator(
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter()),
    );
    try {
      if (!await lines.moveNext().timeout(_timeout)) return;
      final hello = lines.current.split(' ');
      if (hello.length != 2 || hello[0] != 'hello') return;
      final nonce = _random(16);
      socket.writeln('server ${_mac(token, 'server|${hello[1]}')} $nonce');
      await socket.flush();
      if (!await lines.moveNext().timeout(_timeout)) return;
      var parts = lines.current.split(' ');
      if (parts.length == 2 &&
          parts[0] == 'who' &&
          _same(parts[1], _mac(token, 'client|$nonce|who'))) {
        final encoded = build._encoded();
        socket.writeln(
          'build ${_mac(token, 'build|$nonce|$encoded')} $encoded',
        );
        await socket.flush();
        if (!await lines.moveNext().timeout(_timeout)) return;
        parts = lines.current.split(' ');
      }
      if (parts.length == 2 &&
          parts[0] == 'quit' &&
          onQuit != null &&
          _same(parts[1], _mac(token, 'client|$nonce|quit'))) {
        socket.writeln('ok');
        await socket.flush();
        onQuit();
        return;
      }
      if (parts.length < 2 || parts[0] != activate) return;
      final asked = parts.length > 2 ? parts.sublist(2).join(' ').trim() : '';
      if (!_same(parts[1], _mac(token, 'client|$nonce|$asked'))) return;
      onActivate(asked.isEmpty ? null : asked);
      socket.writeln('ok');
      await socket.flush();
    } on Object {
      // A launch that left, a stranger, a timeout: nothing is done.
    } finally {
      await lines.cancel();
      socket.destroy();
    }
  }

  /// The instance [portFile] names, when it proves it holds the file's
  /// token: the same build is told to come to the front (and show [entry]);
  /// another build is answered as such. Null when nothing proves itself.
  static Future<TomSecretsInstanceClaim?> _ask(
    File portFile,
    TomSecretsAppBuild own,
    String? entry,
  ) async {
    final List<String> fields;
    try {
      fields = (await portFile.readAsString()).trim().split(' ');
    } on FileSystemException {
      return null;
    }
    final port = int.tryParse(fields.first);
    if (port == null || fields.length != 2) return null;
    final token = fields[1];
    final session = await _Session.open(port, token);
    if (session == null) return null;
    try {
      session.send('who ${_mac(token, 'client|${session.nonce}|who')}');
      final answer = await session.next();
      if (answer == null) {
        // A build before the `who` step closes the connection.
        return TomSecretsInstanceOther(null, port, token);
      }
      final parts = answer.split(' ');
      if (parts.length != 3 ||
          parts[0] != 'build' ||
          !_same(parts[1], _mac(token, 'build|${session.nonce}|${parts[2]}'))) {
        return null;
      }
      final running = TomSecretsAppBuild._decode(parts[2]);
      if (running == null) return null;
      if (!running.sameBuild(own)) {
        return TomSecretsInstanceOther(running, port, token);
      }
      final asked = entry ?? '';
      final proof = _mac(token, 'client|${session.nonce}|$asked');
      session.send(
        asked.isEmpty ? '$activate $proof' : '$activate $proof $asked',
      );
      return await session.next() == 'ok'
          ? const TomSecretsInstanceHandedOver()
          : null;
    } finally {
      await session.close();
    }
  }

  /// Asks the instance on [port] to quit; whether it said `ok`.
  static Future<bool> _quit(int port, String token) async {
    final session = await _Session.open(port, token);
    if (session == null) return false;
    try {
      session.send('who ${_mac(token, 'client|${session.nonce}|who')}');
      if (await session.next() == null) return false;
      session.send('quit ${_mac(token, 'client|${session.nonce}|quit')}');
      return await session.next() == 'ok';
    } finally {
      await session.close();
    }
  }

  static String _mac(String token, String text) => base64Url
      .encode(Hmac(sha256, utf8.encode(token)).convert(utf8.encode(text)).bytes)
      .replaceAll('=', '');

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static final _secure = Random.secure();

  static String _random(int bytes) => base64Url
      .encode([for (var i = 0; i < bytes; i++) _secure.nextInt(256)])
      .replaceAll('=', '');

  /// Stops listening and removes the port file.
  Future<void> close() async {
    await _server.close();
    try {
      await _file.delete();
    } on FileSystemException {
      // Gone already.
    }
  }
}

/// A connection to the instance on a port after its proof (steps 1 and 2):
/// the instance's nonce, the lines it sends next.
final class _Session {
  _Session._(this._socket, this._lines, this.nonce);

  final Socket _socket;
  final StreamIterator<String> _lines;

  /// The instance's nonce.
  final String nonce;

  /// The instance on [port], once it proved it holds [token]; else null.
  static Future<_Session?> open(int port, String token) async {
    Socket? socket;
    StreamIterator<String>? lines;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: TomSecretsSingleInstance._timeout,
      );
      lines = StreamIterator(
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      final nonce = TomSecretsSingleInstance._random(16);
      socket.writeln('hello $nonce');
      await socket.flush();
      if (!await lines.moveNext().timeout(TomSecretsSingleInstance._timeout)) {
        throw const SocketException('no answer');
      }
      final server = lines.current.split(' ');
      if (server.length != 3 ||
          server[0] != 'server' ||
          !TomSecretsSingleInstance._same(
            server[1],
            TomSecretsSingleInstance._mac(token, 'server|$nonce'),
          )) {
        throw const SocketException('no proof');
      }
      return _Session._(socket, lines, server[2]);
    } on Object {
      await lines?.cancel();
      socket?.destroy();
      return null;
    }
  }

  void send(String line) => _socket.writeln(line);

  /// The next line, or null when the instance closed the connection (or
  /// did not answer in time).
  Future<String?> next() async {
    try {
      await _socket.flush();
      if (!await _lines.moveNext().timeout(TomSecretsSingleInstance._timeout)) {
        return null;
      }
      return _lines.current;
    } on Object {
      return null;
    }
  }

  Future<void> close() async {
    await _lines.cancel();
    _socket.destroy();
  }
}

/// The process listening on localhost [port], or null when none is found:
/// `lsof` on macOS and Linux, `netstat -ano` on Windows.
Future<int?> tomSecretsPidListeningOn(int port) async {
  try {
    if (Platform.isWindows) {
      final r = await Process.run('netstat', ['-ano', '-p', 'tcp']);
      for (final line in '${r.stdout}'.split('\n')) {
        final f = line.trim().split(RegExp(r'\s+'));
        if (f.length >= 5 &&
            f[1].endsWith(':$port') &&
            f[3].toUpperCase() == 'LISTENING') {
          return int.tryParse(f[4]);
        }
      }
      return null;
    }
    final r = await Process.run('lsof', [
      '-nP',
      '-iTCP:$port',
      '-sTCP:LISTEN',
      '-t',
    ]);
    return int.tryParse('${r.stdout}'.trim().split('\n').first.trim());
  } on Object {
    return null;
  }
}
