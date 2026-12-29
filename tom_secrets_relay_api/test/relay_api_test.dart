// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The annotated classes as the server sees them through this package's
/// reflection segment: every endpoint of the service interface with its
/// method and path, and the configuration's own sections set by reflection
/// with tom_core_server's keys.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import 'reflection_root.reflection.dart';

void main() {
  setUpAll(initializeReflection);

  test('the service interface is reflected with every endpoint', () {
    final mirror =
        tomReflector.reflectType(TomSecretsRelayService) as ClassMirror;
    expect(
      mirror.metadata.whereType<TomService>().single.version,
      1,
      reason: 'a versioned service',
    );
    final http = <String>[];
    final sockets = <String>[];
    for (final d in mirror.declarations.values) {
      for (final m in d.metadata) {
        if (m is TomEndpoint) {
          http.add('${m.methods.map((x) => x.name).join(',')} ${m.uri}');
        }
        if (m is TomWebSocketEndpoint) sockets.add(m.uri);
      }
    }
    // The relay's endpoints (nameplates, channels, mailbox, tunnels) are
    // tom_core_relay's TomRelayService, served beside these.
    expect(http, [
      'GET /identity',
      'GET /store/challenge',
      'POST /store/session',
      'POST /store/ops',
      'PUT /store/blobs/{client}/{realm}/{blob}',
      'GET /store/blobs/{client}/{realm}/{blob}',
      'POST /enroll',
      'POST /keys',
      'POST /confidential/challenge',
      'POST /confidential/release',
      'POST /enroll/status',
      'POST /owner',
      'GET /server-key',
    ]);
    expect(sockets, {'/store/subscribe', '/invite/{invitation}', '/e2e'});
  });

  test('the configuration sets its own sections by reflection, a section '
      'commented out to null keeps its defaults', () {
    final c = TomSecretsRelayServerConfiguration(const []);
    expect(c.port, tomSecretsRelayDefaultPort);
    expect(c.noSsl, isTrue);
    c.setValues({
      'relay': {'mode': 'open'},
      'store': {'enabled': true},
      'storage': null,
    });
    expect(c.relay, {'mode': 'open'});
    expect(c.store, {'enabled': true});
    expect(c.storage, isEmpty);
  });
}
