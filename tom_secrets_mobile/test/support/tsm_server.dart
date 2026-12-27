// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The real tsm server (`tom_secrets_relay`) for the phone's server tests:
/// started from the checkout `TSM_RELAY_DIR` names on a loopback port, its
/// clients and invitations made by the owner's command line. Demo data
/// only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The relay's checkout (`TSM_RELAY_DIR`), or null: the server tests are
/// skipped.
final String? tsmRelayDir = Platform.environment['TSM_RELAY_DIR'];

/// The tsm server started from its checkout on a loopback port, its client
/// `acme` created by the owner's command line with [admin] as its admin.
final class TsmTestServer {
  TsmTestServer(this.process, this.port, this.storage);
  final Process process;
  final int port;
  final Directory storage;
  String get address => 'http://127.0.0.1:$port';

  /// The public URL a server started with `public` names in its links.
  static const String publicUrl = 'https://tsm.example.org';
  String get config => '${storage.path}/relay.yaml';

  /// Starts it on a loopback port; with [public] its public URL is
  /// [publicUrl] (invitations need an https one), reached at [address].
  static Future<TsmTestServer> start({bool public = false}) async {
    final storage = await Directory.systemTemp.createTemp('tsm_mobile_e2e');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    File('${storage.path}/relay.yaml').writeAsStringSync('''
port: $port
host: 127.0.0.1
logLevel: warn
store:
  enabled: true
relay:
  mode: open
  storage: ${storage.path}/data
${public ? '  publicUrl: $publicUrl\n' : ''}  dos:
    perSecond: 1000
    perMinute: 100000
    perDay: 1000000
''');
    final process = await Process.start('dart', [
      'run',
      'bin/tom_secrets_relay.dart',
      'config=${storage.path}/relay.yaml',
    ], workingDirectory: tsmRelayDir);
    unawaited(process.stdout.drain<void>());
    final errors = StringBuffer();
    process.stderr.transform(utf8.decoder).listen(errors.write);
    final client = HttpClient();
    try {
      for (var i = 0; i < 240; i++) {
        try {
          final r = await (await client.getUrl(
            Uri.parse('http://127.0.0.1:$port/health'),
          )).close();
          await r.drain<void>();
          if (r.statusCode == 200) return TsmTestServer(process, port, storage);
        } on SocketException {
          // Not listening yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } finally {
      client.close(force: true);
    }
    process.kill();
    throw StateError('the relay did not start: $errors');
  }

  Future<String> identity() async {
    final client = HttpClient();
    try {
      final r = await (await client.getUrl(Uri.parse('$address/v1/identity')))
          .close();
      return (jsonDecode(await utf8.decodeStream(r)) as Map)['identity']!
          as String;
    } finally {
      client.close(force: true);
    }
  }

  /// `clients create acme` with [maxRealms], [device] and its approver key
  /// [adminKey] (JSON) its admin.
  Future<void> createClient({
    required int maxRealms,
    required String device,
    required Object adminKey,
  }) async {
    final key = File('${storage.path}/admin-key.json')
      ..writeAsStringSync(jsonEncode(adminKey));
    final r = await Process.run('dart', [
      'run',
      'bin/tom_secrets_relay.dart',
      'clients',
      'create',
      'acme',
      'maxRealms=$maxRealms',
      'adminKey=${key.path}',
      'adminDevice=$device',
      'config=$config',
    ], workingDirectory: tsmRelayDir);
    if (r.exitCode != 0) {
      throw StateError('clients create: ${r.stdout}${r.stderr}');
    }
  }

  /// `invitations create --client <client>` by the owner's command line:
  /// the link and the verification code it prints.
  Future<({String link, String code})> createInvitation(String client) async {
    final r = await Process.run('dart', [
      'run',
      'bin/tom_secrets_relay.dart',
      'invitations',
      'create',
      '--client',
      client,
      'config=$config',
    ], workingDirectory: tsmRelayDir);
    final out = '${r.stdout}';
    final link = RegExp(r'tsm-invite:\S+').firstMatch(out)?.group(0);
    final code = RegExp(
      r'^\s+(\d{4}[- ]?\d{4})\s*$',
      multiLine: true,
    ).firstMatch(out)?.group(1);
    if (r.exitCode != 0 || link == null || code == null) {
      throw StateError('invitations create: $out${r.stderr}');
    }
    return (link: link, code: code);
  }

  /// `clients create <client>` without an admin (an invitation makes the
  /// first), [maxRealms] and [storageKinds] its policy.
  Future<void> createOpenClient(
    String client, {
    int maxRealms = 2,
    String storageKinds = 'local',
  }) async {
    final r = await Process.run('dart', [
      'run',
      'bin/tom_secrets_relay.dart',
      'clients',
      'create',
      client,
      'maxRealms=$maxRealms',
      'storageKinds=$storageKinds',
      'config=$config',
    ], workingDirectory: tsmRelayDir);
    if (r.exitCode != 0) {
      throw StateError('clients create: ${r.stdout}${r.stderr}');
    }
  }

  Future<void> stop() async {
    process.kill();
    await process.exitCode;
    if (storage.existsSync()) await storage.delete(recursive: true);
  }
}
