// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  SecretsMacProfile profile({
    String id = '76GL2352WM.de.kyaw.tomSecretsApp.autofill',
    bool autofill = true,
    List<String> groups = const ['group.de.kyaw.tomSecretsApp', '76GL2352WM.*'],
  }) => SecretsMacProfile(
    path: '/p',
    name: 'TSM macOS AutoFill DevID',
    teamId: '76GL2352WM',
    expires: DateTime.utc(2044),
    entitlements: {
      'com.apple.application-identifier': id,
      'com.apple.developer.team-identifier': '76GL2352WM',
      'com.apple.security.application-groups': groups,
      'keychain-access-groups': ['76GL2352WM.*'],
      if (autofill) secretsAutofillEntitlement: true,
    },
  );
  const group = 'group.de.kyaw.tomSecretsApp';
  const keychain = '76GL2352WM.tom.secrets.autofill';

  test('a profile grants exact names and prefix patterns', () {
    expect(secretsMacProfileAllows(['76GL2352WM.*'], keychain), isTrue);
    expect(secretsMacProfileAllows([group], group), isTrue);
    expect(secretsMacProfileAllows(['OTHER.*'], keychain), isFalse);
  });

  test('a profile without the group, the keychain group or AutoFill is '
      'named', () {
    expect(
      secretsMacProfileProblem(
        profile(),
        appGroup: group,
        keychainGroup: keychain,
        autofill: true,
      ),
      isNull,
    );
    expect(
      secretsMacProfileProblem(
        profile(groups: const ['other']),
        appGroup: group,
        keychainGroup: keychain,
      ),
      contains('App Group'),
    );
    expect(
      secretsMacProfileProblem(
        profile(autofill: false),
        appGroup: group,
        keychainGroup: keychain,
        autofill: true,
      ),
      contains('AutoFill'),
    );
  });

  test('the provider is sandboxed, a provider, in the groups, with its '
      'identifier and team', () {
    final e = secretsAutofillEntitlements(
      profile(),
      appGroup: group,
      keychainGroup: keychain,
    );
    expect(e['com.apple.security.app-sandbox'], isTrue);
    expect(e[secretsAutofillEntitlement], isTrue);
    expect(e['com.apple.security.application-groups'], [group]);
    expect(e['keychain-access-groups'], [keychain]);
    expect(
      e['com.apple.application-identifier'],
      '76GL2352WM.de.kyaw.tomSecretsApp.autofill',
    );
    expect(e['com.apple.developer.team-identifier'], '76GL2352WM');
  });

  test('the app keeps its own entitlements and adds the groups; AutoFill '
      'only where its profile grants it', () {
    final base = {
      'com.apple.security.app-sandbox': false,
      'com.apple.security.cs.allow-jit': true,
    };
    final without = secretsAppEntitlementsWithAutofill(
      base,
      profile(id: '76GL2352WM.de.kyaw.tomSecretsApp', autofill: false),
      appGroup: group,
      keychainGroup: keychain,
    );
    expect(without['com.apple.security.app-sandbox'], isFalse);
    expect(without['com.apple.security.cs.allow-jit'], isTrue);
    expect(without['keychain-access-groups'], [keychain]);
    expect(without.containsKey(secretsAutofillEntitlement), isFalse);
    expect(
      secretsAppEntitlementsWithAutofill(
        base,
        profile(id: '76GL2352WM.de.kyaw.tomSecretsApp'),
        appGroup: group,
        keychainGroup: keychain,
      )[secretsAutofillEntitlement],
      isTrue,
    );
  });

  test('entitlements as a property list plutil reads back', () async {
    final text = secretsEntitlementsPlist({
      'b': true,
      'a': ['x & y'],
      'c': 'TEAM.id',
      'd': false,
    });
    expect(
      text.indexOf('<key>a</key>'),
      lessThan(text.indexOf('<key>b</key>')),
    );
    if (!Platform.isMacOS) return;
    final dir = Directory.systemTemp.createTempSync('tsm_ent');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/e.plist')..writeAsStringSync(text);
    expect(await secretsReadPlist(f.path), {
      'a': ['x & y'],
      'b': true,
      'c': 'TEAM.id',
      'd': false,
    });
  });
}
