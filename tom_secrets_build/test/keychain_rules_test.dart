/// The keychain check's rules: the product's items read from a
/// `security dump-keychain` text, and which of them a test left.
library;

import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';
import 'package:tom_secrets_client/admin.dart'
    show tomSecretsDataDirectoryKeychainAccounts;

String _item(String account, {String service = 'tom-secrets-manager'}) =>
    'keychain: "/Users/demo/Library/Keychains/login.keychain-db"\n'
    'version: 512\n'
    'class: "genp"\n'
    'attributes:\n'
    '    "acct"<blob>="$account"\n'
    '    "svce"<blob>="$service"\n';

void main() {
  const home = '/Users/demo';
  final own = tomSecretsDataDirectoryKeychainAccounts(
    secretsMacDefaultDataDirectory(home),
  );

  test('the user\'s own items stay; a scratch directory\'s are left over', () {
    final scratch = tomSecretsDataDirectoryKeychainAccounts(
      '/var/folders/x/T/d1',
    );
    final dump = [
      for (final a in own) _item(a),
      for (final a in scratch) _item(a),
      _item('tsm.keys.app'),
      _item('tsm.admin.1'),
      _item('tsm.keys.service.0123456789abcdef', service: 'another'),
    ].join();
    expect(secretsKeychainAccounts(dump), hasLength(6));
    expect(
      secretsKeychainLeftovers(dump, home: home),
      scratch.toList()..sort(),
    );
  });

  test('the accounts per data directory', () {
    expect(own, hasLength(2));
    expect(
      own.where((a) => a.startsWith('tsm.service-identity.')),
      hasLength(1),
    );
    expect(own.where((a) => a.startsWith('tsm.keys.service.')), hasLength(1));
    expect(
      tomSecretsDataDirectoryKeychainAccounts('/a'),
      isNot(tomSecretsDataDirectoryKeychainAccounts('/b')),
    );
  });
}
