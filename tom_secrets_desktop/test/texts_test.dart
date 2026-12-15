// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop's texts come from its resource file (i18n.md §§ 5, 7): the
/// notifications' buttons read the file's English, and a component reads
/// its texts under the scope it was constructed in, wherever the app mounts
/// the package (here the nested scope `a.b`).
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsMemoryPreferences, TomSecretsServiceStartFailed;

import 'support/auth.dart';
import 'support/scope.dart';
import 'support/texts.dart';

void main() {
  test('the notifications\' buttons are the English of the file', () {
    final labels = TomSecretsPluginNotifier.actionLabels(
      inPackage(TomTexts.new),
    );
    expect(labels.keys, TomSecretsPluginNotifier.actionCategories);
    expect(
      labels['turn-off-breach-check'],
      fileText('notifications.turnOffBreachCheckAction', 'label'),
    );
    expect(labels['turn-off-breach-check'], 'Turn off breach check');
  });

  test('a component constructed under a.b reads its texts there', () async {
    installTexts(at: ['a.b']);
    final keyboard = inScopePath(
      'a.b',
      () => TomSecretsX11Keyboard.open(
        environment: {'XDG_SESSION_TYPE': 'wayland'},
      ),
    );
    final reason = keyboard.support().reason!;
    expect(reason.params['text'], fileText('autoType.waylandMessage'));

    // A remote service without its record: the text's optional part says
    // "its address".
    final remotes = inScopePath(
      'a.b',
      () => TomSecretsDesktopRemoteServices(
        preferences: TomSecretsMemoryPreferences(),
        keychain: () async => null,
        device: 'desk',
      ),
    );
    final attached = await TomSecretsRemoteServiceHost(remotes, 'r1').attach();
    expect(
      (attached as TomSecretsServiceStartFailed).message,
      'The service at its address did not take this device\'s link (this '
      'service is no longer paired). Is it running with remote admin on, '
      'and is this device still paired (tsm remote list there)?',
    );
  });

  test('outside its scope a component finds none of its texts', () {
    installTexts(at: ['a.b']);
    final keyboard = inPackage(
      () => TomSecretsX11Keyboard.open(environment: {'WAYLAND_DISPLAY': 'w'}),
    );
    expect(
      keyboard.support().reason!.params['text'],
      'tom_secrets_desktop.autoType.waylandMessage.text',
    );
  });

  testWidgets('a policy refusing the key file picker\'s confirm button: the '
      'picker does not open', (tester) async {
    await installPolicy({'tom_secrets_desktop.files.useKeyFileButton': 'none'});
    final files = inPackage(TomSecretsDesktopFiles.new);
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    expect(await files.pickKeyFile(context), isNull);
  });
}
