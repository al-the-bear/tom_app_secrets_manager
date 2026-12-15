import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/auth.dart';
import 'support/scope.dart';

/// The screens' actions (tsm_i18n4, tsm_i18n5).
void main() {
  test('rows sharing an element id each run their own callback', () {
    final ran = <int>[];
    final actions = inPackage(TomSecretsActions.new);
    final first = actions.trigger('vaults.list.rowButton', () => ran.add(1));
    final second = actions.trigger('vaults.list.rowButton', () => ran.add(2));
    first();
    second();
    first();
    expect(ran, [1, 2, 1]);
  });

  test('an action the policy sets to none is refused when triggered', () async {
    await installPolicy({'tom_secrets_ui.import.report.deleteButton': 'none'});
    var ran = false;
    inPackage(
      TomSecretsActions.new,
    ).trigger('import.report.deleteButton', () => ran = true)();
    expect(ran, isFalse);
  });
}
