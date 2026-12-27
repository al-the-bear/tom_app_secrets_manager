// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The desktop host of the Tom Secrets Manager's manager app (part-app):
/// the implementations of `tom_secrets_ui`'s ports on macOS, Windows and
/// Linux.
library;

export 'src/auto_type.dart';
export 'src/desktop_scope.dart';
export 'src/autofill.dart';
export 'src/keyboard_macos.dart';
export 'src/keyboard_windows.dart';
export 'src/keyboard_x11.dart';
export 'src/browser.dart';
export 'src/demo_aside.dart';
export 'src/device_files.dart';
export 'src/invite_links.dart';
export 'src/other_login_items.dart';
export 'src/platform_channels.dart';
export 'src/printer.dart';
export 'src/qr_sources.dart';
export 'src/remote_service.dart';
export 'src/service_check.dart';
export 'src/service_host.dart';
export 'src/shell.dart';
export 'src/single_instance.dart';
export 'src/theme_overrides.dart';
export 'src/windows_passkeys.dart';
