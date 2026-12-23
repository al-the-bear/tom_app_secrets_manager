// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A demo OIDC issuer on loopback for the key service's tests: its
/// discovery document and key set, and RS256 identity tokens it signs.
/// Demo values only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List _bytesOf(BigInt value) {
  var hex = value.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// A demo issuer serving `/.well-known/openid-configuration` and `/keys`.
final class DemoIssuer {
  DemoIssuer._(this._server, this._public, this._private);

  /// Starts it on a loopback port.
  static Future<DemoIssuer> start({int seed = 11}) async {
    final random = pc.FortunaRandom()
      ..seed(pc.KeyParameter(Uint8List.fromList(List.filled(32, seed))));
    final pair =
        (pc.RSAKeyGenerator()..init(
              pc.ParametersWithRandom(
                pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
                random,
              ),
            ))
            .generateKeyPair();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final issuer = DemoIssuer._(server, pair.publicKey, pair.privateKey);
    server.listen(issuer._serve);
    return issuer;
  }

  final HttpServer _server;
  final pc.RSAPublicKey _public;
  final pc.RSAPrivateKey _private;

  /// How often its key set was fetched.
  int keyFetches = 0;

  /// Its issuer URL.
  String get url => 'http://127.0.0.1:${_server.port}';

  void _serve(HttpRequest r) {
    r.response.headers.contentType = ContentType.json;
    if (r.uri.path == '/.well-known/openid-configuration') {
      r.response.write(jsonEncode({'issuer': url, 'jwks_uri': '$url/keys'}));
    } else if (r.uri.path == '/keys') {
      keyFetches++;
      r.response.write(
        jsonEncode({
          'keys': [
            {
              'kty': 'RSA',
              'kid': 'demo-1',
              'use': 'sig',
              'alg': 'RS256',
              'n': _b64(_bytesOf(_public.modulus!)),
              'e': _b64(_bytesOf(_public.exponent!)),
            },
          ],
        }),
      );
    } else {
      r.response.statusCode = 404;
    }
    unawaited(r.response.close());
  }

  /// A token of [subject] for [audience], living [life].
  String token({
    String subject = 'tom-uam',
    String audience = 'tsm-key-service',
    Duration life = const Duration(minutes: 10),
    String? issuer,
  }) {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final input =
        '${_b64(utf8.encode(jsonEncode({'alg': 'RS256', 'typ': 'JWT', 'kid': 'demo-1'})))}'
        '.${_b64(utf8.encode(jsonEncode({'iss': issuer ?? url, 'sub': subject, 'aud': audience, 'iat': now, 'nbf': now, 'exp': now + life.inSeconds})))}';
    final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
      ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(_private));
    return '$input.${_b64(signer.generateSignature(Uint8List.fromList(utf8.encode(input))).bytes)}';
  }

  /// Stops it.
  Future<void> close() => _server.close(force: true);
}
