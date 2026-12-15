import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show tomSecretsInstallTheme, tomSecretsLoadTheme;

/// Every test runs with the shipped theme resource, as the app installs it
/// at start (tsm_i18n3), read from tom_secrets_ui's asset.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  tomSecretsInstallTheme(await tomSecretsLoadTheme());
  await testMain();
}
