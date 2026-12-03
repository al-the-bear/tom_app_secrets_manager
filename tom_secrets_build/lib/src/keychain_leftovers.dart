/// The keychain check (macOS): the service keeps its identity key
/// (`tsm.service-identity.<id>`) and its own secrets (`tsm.keys.service.<id>`)
/// in the user's login keychain, one item each per data directory. A test
/// that starts the real service in a scratch data directory removes them
/// again; an item of any data directory but the user's own one is a test's
/// leftover. `:keychain` lists them from `security dump-keychain`, which
/// reads attributes only, never a secret.
library;

import 'package:tom_secrets_client/admin.dart'
    show
        tomSecretsDataDirectory,
        tomSecretsDataDirectoryKeychainAccounts,
        tomSecretsKeychainService;

/// The keychain service name of the product's items.
const String secretsKeychainService = tomSecretsKeychainService;

/// The account prefixes of the items kept per data directory.
const List<String> secretsDataDirectoryKeychainPrefixes = [
  'tsm.service-identity.',
  'tsm.keys.service.',
];

/// The user's own data directory on macOS (without `TSM_DATA_DIR`).
String secretsMacDefaultDataDirectory(String home) => tomSecretsDataDirectory(
  environment: {'HOME': home},
  operatingSystem: 'macos',
);

/// The accounts of the product's generic-password items in [dump], the
/// output of `security dump-keychain` (attributes only).
List<String> secretsKeychainAccounts(String dump) => [
  for (final item in dump.split('keychain: ').skip(1))
    if (item.contains('class: "genp"') &&
        RegExp(r'"svce"<blob>="([^"]*)"').firstMatch(item)?[1] ==
            secretsKeychainService)
      ?RegExp(r'"acct"<blob>="([^"]*)"').firstMatch(item)?[1],
];

/// The items of [dump] a test left: kept per data directory, but not for
/// the user's own one under [home].
List<String> secretsKeychainLeftovers(String dump, {required String home}) {
  final own = tomSecretsDataDirectoryKeychainAccounts(
    secretsMacDefaultDataDirectory(home),
  );
  return [
    for (final account in secretsKeychainAccounts(dump))
      if (secretsDataDirectoryKeychainPrefixes.any(account.startsWith) &&
          !own.contains(account))
        account,
  ]..sort();
}
