// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop's auto-type keyboard and hotkeys (DP-41): Wayland and a
/// missing display say why not; the hotkeys' virtual keys per OS; on macOS
/// the framework functions resolve and answer (nothing is typed: a test
/// would type into whatever window has the keyboard).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart' show tomSecretsText;

import 'support/scope.dart';

void main() {
  test('Linux: Wayland and a missing display are named, X11 passes', () {
    String? why(Map<String, String> environment) {
      final ref = tomSecretsX11Unavailable(environment);
      return ref == null ? null : inPackage(() => tomSecretsText(ref));
    }

    expect(
      why({'XDG_SESSION_TYPE': 'wayland', 'DISPLAY': ':0'}),
      contains('Wayland'),
    );
    expect(why({'WAYLAND_DISPLAY': 'wayland-0'}), contains('Wayland'));
    expect(why({}), contains('No X11 display'));
    expect(
      tomSecretsX11Unavailable({'XDG_SESSION_TYPE': 'x11', 'DISPLAY': ':0'}),
      isNull,
    );
    final keyboard = inPackage(
      () => TomSecretsX11Keyboard.open(
        environment: {'XDG_SESSION_TYPE': 'wayland'},
      ),
    );
    expect(keyboard.support().available, isFalse);
    expect(tomSecretsText(keyboard.support().reason!), contains('Wayland'));
    expect(keyboard.activeWindow(), isNull);
  });

  test('the hotkeys\' virtual keys on macOS and Windows', () {
    expect(tomSecretsMacKeyCode('Space'), 49);
    expect(tomSecretsMacKeyCode('A'), 0);
    expect(tomSecretsMacKeyCode('K'), 40);
    expect(tomSecretsMacKeyCode('F5'), 96);
    expect(tomSecretsWindowsKeyCode('Space'), 0x20);
    expect(tomSecretsWindowsKeyCode('A'), 0x41);
    expect(tomSecretsWindowsKeyCode('7'), 0x37);
    expect(tomSecretsWindowsKeyCode('F12'), 0x7B);
  });

  test('macOS: the frameworks load and answer', () {
    final keyboard = TomSecretsMacKeyboard.open();
    expect(keyboard, isNotNull);
    final support = keyboard!.support();
    // Trusted or not depends on this machine's Accessibility list.
    expect(support.available || support.permissionNeeded, isTrue);
    expect(keyboard.secureInputActive(), isA<bool>());
    // Without the permission the window cannot be read; with it, the
    // active window comes with its identity: a window id and the owning
    // process with its executable.
    final active = keyboard.activeWindow();
    if (!support.available) {
      expect(active, isNull);
    } else if (active != null) {
      expect(active.id, isNotEmpty);
      expect(active.pid, greaterThan(0));
      expect(active.program, isNotNull);
      expect(active.isSameWindow(keyboard.activeWindow()), isTrue);
    }
    expect(keyboard.takeRefusal(), isNull);
  }, skip: !Platform.isMacOS);
}
