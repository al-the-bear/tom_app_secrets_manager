// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Why a relay failed, worded from the texts (tsm_i18n14): every
/// `TomSecretsRelayFailure` has its text in each language and renders with
/// its values; the English reads as the core's message; a failure without a
/// reason shows the relay's own message. The malformed PIN refusal is
/// worded from the texts too. Demo data only.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';
import 'support/texts.dart';

/// Values for every parameter a failure may name.
const _params = <String, Object?>{
  'seconds': 30,
  'detail': 'HTTP 503',
  'nameplate': '42',
  'minutes': 10,
  'link': 'abc',
  'member': 'm1',
  'item': 'i1',
  'address': 'demo-owner/demo-vault',
};

String _shown(TomSecretsTextRef ref) => inPackage(() => tomSecretsText(ref));

void main() {
  test('every failure renders from the texts in each language, its values '
      'filled in', () {
    for (final language in ['en', 'de', 'fr', 'es']) {
      installTexts(at: const [packageName], language: language);
      for (final failure in TomSecretsRelayFailure.values) {
        final e = TomSecretsRelayException(
          'tsm:https://relay.example',
          'developer text',
          failure: failure,
          params: {..._params, 'until': DateTime.utc(2026, 12, 15, 18)},
        );
        final text = _shown(tomSecretsRelayFailureText(e));
        expect(text, isNot(contains('relayFailures.')), reason: '$failure');
        expect(text, isNot(contains(r'${')), reason: '$failure');
        expect(text, isNot('developer text'), reason: '$failure');
      }
    }
  });

  test('the English reads as the core\'s message', () {
    installTexts(at: const [packageName]);
    const e = TomSecretsRelayException(
      'github:demo-owner/demo-vault',
      'this machine serves no vault in demo-owner/demo-vault: the relay '
          'works through a repository this machine reaches',
      failure: TomSecretsRelayFailure.noServedVault,
      params: {'address': 'demo-owner/demo-vault'},
    );
    expect(_shown(tomSecretsRelayFailureText(e)), e.message);
    const closed = TomSecretsRelayException(
      'wormhole:ws://relay.example',
      'it closed the connection',
      failure: TomSecretsRelayFailure.closed,
      params: {'detail': ''},
    );
    expect(_shown(tomSecretsRelayFailureText(closed)), closed.message);
  });

  test('a failure without a reason shows the relay\'s own message', () {
    installTexts(at: const [packageName]);
    const e = TomSecretsRelayException('github:o/r', 'the relay said so');
    expect(_shown(tomSecretsRelayFailureText(e)), 'the relay said so');
  });

  test('a malformed PIN is worded from the texts, not the service\'s '
      'English', () {
    installTexts(at: const [packageName]);
    final e = TomSecretsAdminException(
      'malformed',
      'a PIN has at least 6 characters',
      details: const {'reason': 'pin'},
    );
    expect(
      _shown(inPackage(() => tomSecretsDescribeAdminError(e))),
      'The PIN was not taken: at least 6 characters (letters allowed).',
    );
  });
}
