import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart'
    show tomSecretsMobileResourcesApp;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        tomSecretsInstallAppResources,
        tomSecretsInstallTheme,
        tomSecretsLoadTheme;

/// Every test runs with the app's assembled texts and authorization and the
/// shipped theme resource, as the app installs them at start (tsm_i18n2,
/// tsm_i18n3).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await tomSecretsInstallAppResources(tomSecretsMobileResourcesApp);
  tomSecretsInstallTheme(await tomSecretsLoadTheme());
  await testMain();
}
