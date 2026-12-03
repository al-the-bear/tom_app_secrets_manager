// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// One instance of the app per user (part-app, "Tray and menu bar"): the
/// first one listens on a localhost port and writes it to `app.port` in the
/// data directory with a token made for this start; a second launch tells it
/// to show its window, and the entry to show when it was started with one
/// (`--show-entry`, the browser host's `openApp`), and ends.
///
/// The data directory is the user's alone (0700, files 0600; Windows the
/// user-only ACL), so only the user's own launches know the token, and both
/// sides prove it without sending it (security.md, The one-instance
/// channel; tsm_vuln6):
///
/// 1. the launch sends `hello <nonce>`;
/// 2. the instance answers `server <HMAC(token, server|nonce)> <its nonce>`;
/// 3. the launch checks it and sends
///    `activate <HMAC(token, client|its nonce|entry)> [entry]`;
/// 4. the instance checks it, comes to the front and answers `ok`.
///
/// So another local user's process can neither raise the window nor send
/// it to an entry, and a process listening on a stale port (or anything
/// else answering there) does not keep the app from starting: without the
/// proof the launch becomes the instance itself.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// The first instance's listener.
final class TomSecretsSingleInstance {
  TomSecretsSingleInstance._(this._server, this._file);

  final ServerSocket _server;
  final File _file;

  /// The word a second launch sends with its proof.
  static const String activate = 'activate';

  static const Duration _timeout = Duration(seconds: 2);

  /// Becomes the one instance, calling [onActivate] whenever a later launch
  /// of this user asks (with the entry it names, or null); or, when the
  /// instance named in [portFile] proves itself, tells it to come to the
  /// front (and show [entry]) and answers null.
  static Future<TomSecretsSingleInstance?> claim(
    File portFile, {
    required void Function(String? entry) onActivate,
    String? entry,
  }) async {
    if (await _tell(portFile, entry)) return null;
    final token = _random(32);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    await portFile.parent.create(recursive: true);
    await portFile.writeAsString('${server.port} $token\n', flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', portFile.path]);
    }
    server.listen((socket) {
      unawaited(_serve(socket, token, onActivate));
    });
    return TomSecretsSingleInstance._(server, portFile);
  }

  static Future<void> _serve(
    Socket socket,
    String token,
    void Function(String? entry) onActivate,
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
      final line = lines.current;
      final parts = line.split(' ');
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

  /// Tells the instance [portFile] names to come to the front (and show
  /// [entry]); true once it proved it holds the file's token and took the
  /// request.
  static Future<bool> _tell(File portFile, String? entry) async {
    final List<String> fields;
    try {
      fields = (await portFile.readAsString()).trim().split(' ');
    } on FileSystemException {
      return false;
    }
    final port = int.tryParse(fields.first);
    if (port == null || fields.length != 2) return false;
    final token = fields[1];
    Socket? socket;
    StreamIterator<String>? lines;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: _timeout,
      );
      lines = StreamIterator(
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      final nonce = _random(16);
      socket.writeln('hello $nonce');
      await socket.flush();
      if (!await lines.moveNext().timeout(_timeout)) return false;
      final server = lines.current.split(' ');
      if (server.length != 3 ||
          server[0] != 'server' ||
          !_same(server[1], _mac(token, 'server|$nonce'))) {
        return false;
      }
      final asked = entry ?? '';
      final proof = _mac(token, 'client|${server[2]}|$asked');
      socket.writeln(
        asked.isEmpty ? '$activate $proof' : '$activate $proof $asked',
      );
      await socket.flush();
      if (!await lines.moveNext().timeout(_timeout)) return false;
      return lines.current == 'ok';
    } on Object {
      return false;
    } finally {
      await lines?.cancel();
      socket?.destroy();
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
