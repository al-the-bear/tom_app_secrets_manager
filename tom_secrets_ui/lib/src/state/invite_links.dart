// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Invitation links of a tsm server opened by the OS (protocol.md
/// 6.19): the scheme `tsm-invite:` is registered for the app on every
/// platform, and a link opened while the app runs, or that started it, waits
/// here until the app is unlocked; then "Add a realm" opens at the
/// invitation with the link filled in.
library;

import 'package:material_ui/material_ui.dart';

/// The URL scheme of an invitation link.
const String tomSecretsInviteScheme = 'tsm-invite';

/// Whether [text] is an invitation link (`tsm-invite:...`).
bool tomSecretsIsInviteLink(String text) =>
    text.trim().startsWith('$tomSecretsInviteScheme:');

/// The invitation link opened by the OS, waiting to be shown.
class TomSecretsInviteLinks extends ChangeNotifier {
  String? _pending;

  /// The link waiting, or null.
  String? get pending => _pending;

  /// The OS opened [text]; whether it is an invitation link (any other text
  /// is ignored).
  bool request(String text) {
    if (!tomSecretsIsInviteLink(text)) return false;
    _pending = text.trim();
    notifyListeners();
    return true;
  }

  /// The link waiting, taken (null when none).
  String? take() {
    final link = _pending;
    _pending = null;
    return link;
  }
}
