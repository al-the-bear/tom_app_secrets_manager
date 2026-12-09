// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  SecretsMacProfile profile(
    String id, {
    bool autofill = false,
    List<String> groups = const ['group.de.kyaw.tomSecretsApp', '76GL2352WM.*'],
  }) => SecretsMacProfile(
    path: '/p/$id',
    name: id,
    teamId: '76GL2352WM',
    expires: DateTime.utc(2044),
    entitlements: {
      'com.apple.application-identifier': '76GL2352WM.$id',
      'com.apple.developer.team-identifier': '76GL2352WM',
      'com.apple.security.application-groups': groups,
      'keychain-access-groups': ['76GL2352WM.*'],
      if (autofill) secretsAutofillEntitlement: true,
    },
  );
  const group = 'group.de.kyaw.tomSecretsApp';
  const keychain = '76GL2352WM.tom.secrets.autofill';
  final autofill = SecretsMacExtension(
    kind: SecretsMacExtensionKind.autofill,
    appex: '/b/TomSecretsAutofill.appex',
    profile: profile('de.kyaw.tomSecretsApp.autofill', autofill: true),
  );
  final safari = SecretsMacExtension(
    kind: SecretsMacExtensionKind.safari,
    appex: '/b/TomSecretsSafari.appex',
    profile: profile('de.kyaw.tomSecretsApp.safari'),
  );
  SecretsMacExtensions set(
    List<SecretsMacExtension> extensions, {
    bool appAutofill = true,
  }) => SecretsMacExtensions(
    extensions: extensions,
    appProfile: profile('de.kyaw.tomSecretsApp', autofill: appAutofill),
    appGroup: group,
    keychainGroup: extensions.contains(autofill) ? keychain : null,
  );

  test('a profile grants exact names and prefix patterns', () {
    expect(secretsMacProfileAllows(['76GL2352WM.*'], keychain), isTrue);
    expect(secretsMacProfileAllows([group], group), isTrue);
    expect(secretsMacProfileAllows(['OTHER.*'], keychain), isFalse);
  });

  test('a profile without the group, the keychain group or AutoFill is '
      'named', () {
    expect(
      secretsMacProfileProblem(
        autofill.profile,
        appGroup: group,
        keychainGroup: keychain,
        autofill: true,
      ),
      isNull,
    );
    expect(
      secretsMacProfileProblem(
        profile('x', groups: const ['other']),
        appGroup: group,
      ),
      contains('App Group'),
    );
    expect(
      secretsMacProfileProblem(
        safari.profile,
        appGroup: group,
        keychainGroup: keychain,
        autofill: true,
      ),
      contains('AutoFill'),
    );
  });

  test('each extension is sandboxed, in the App Group, with its identifier '
      'and team; only the provider has AutoFill and the keychain group', () {
    final both = set([autofill, safari]);
    final a = secretsMacExtensionEntitlements(autofill, both);
    expect(a['com.apple.security.app-sandbox'], isTrue);
    expect(a[secretsAutofillEntitlement], isTrue);
    expect(a['keychain-access-groups'], [keychain]);
    expect(a['com.apple.security.application-groups'], [group]);
    expect(
      a['com.apple.application-identifier'],
      '76GL2352WM.de.kyaw.tomSecretsApp.autofill',
    );
    final s = secretsMacExtensionEntitlements(safari, both);
    expect(s['com.apple.security.app-sandbox'], isTrue);
    expect(s['com.apple.security.application-groups'], [group]);
    expect(
      s['com.apple.application-identifier'],
      '76GL2352WM.de.kyaw.tomSecretsApp.safari',
    );
    expect(s.containsKey(secretsAutofillEntitlement), isFalse);
    expect(s.containsKey('keychain-access-groups'), isFalse);
  });

  test('the app keeps its own entitlements and joins the App Group; the '
      'keychain group and AutoFill only with the provider', () {
    final base = {
      'com.apple.security.app-sandbox': false,
      'com.apple.security.cs.allow-jit': true,
    };
    final withBoth = secretsAppEntitlementsWithExtensions(
      base,
      set([autofill, safari]),
    );
    expect(withBoth['com.apple.security.app-sandbox'], isFalse);
    expect(withBoth['com.apple.security.cs.allow-jit'], isTrue);
    expect(withBoth['com.apple.security.application-groups'], [group]);
    expect(withBoth['keychain-access-groups'], [keychain]);
    expect(withBoth[secretsAutofillEntitlement], isTrue);
    expect(
      withBoth['com.apple.application-identifier'],
      '76GL2352WM.de.kyaw.tomSecretsApp',
    );
    final safariOnly = secretsAppEntitlementsWithExtensions(
      base,
      set([safari]),
    );
    expect(safariOnly['com.apple.security.application-groups'], [group]);
    expect(safariOnly.containsKey('keychain-access-groups'), isFalse);
    expect(safariOnly.containsKey(secretsAutofillEntitlement), isFalse);
    expect(
      secretsAppEntitlementsWithExtensions(
        base,
        set([autofill], appAutofill: false),
      ).containsKey(secretsAutofillEntitlement),
      isFalse,
    );
  });

  test('the app\'s Info.plist keys: the App Group, the provider\'s keys '
      'only with the provider', () {
    expect(set([safari]).appInfoPlist, {'TSMAppGroup': group});
    expect(set([autofill, safari]).appInfoPlist, {
      'TSMAppGroup': group,
      'TSMAutofillAppGroup': group,
      'TSMAutofillKeychainGroup': keychain,
    });
  });

  test('the set survives JSON (bin/macos_dist.dart reads it back)', () {
    final back = SecretsMacExtensions.fromJson(
      set([autofill, safari]).toJson(),
    );
    expect(back.extensions.map((e) => e.kind), [
      SecretsMacExtensionKind.autofill,
      SecretsMacExtensionKind.safari,
    ]);
    expect(back.keychainGroup, keychain);
    expect(SecretsMacExtensionKind.safari.appex, 'TomSecretsSafari.appex');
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
