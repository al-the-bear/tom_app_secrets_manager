// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Opens "Add a realm" at the invitation, the link filled in, for a
/// `tsm-invite:` link the OS opened ([TomSecretsHost.inviteLinks]); mounted
/// in the unlocked shells, so a link opened before the unlock waits for it.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ports/desktop_ports.dart';
import '../state/invite_links.dart';
import 'realms_view.dart';

/// [child], opening "Add a realm" for each invitation link opened.
class TomSecretsInviteLinkOpener extends StatefulWidget {
  /// The opener around [child].
  const TomSecretsInviteLinkOpener({super.key, required this.child});

  /// The shell.
  final Widget child;

  @override
  State<TomSecretsInviteLinkOpener> createState() => _InviteLinkOpenerState();
}

class _InviteLinkOpenerState extends State<TomSecretsInviteLinkOpener> {
  TomSecretsInviteLinks? _links;
  bool _open = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final links = context.read<TomSecretsHost>().inviteLinks;
    if (identical(links, _links)) return;
    _links?.removeListener(_onLink);
    _links = links?..addListener(_onLink);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onLink());
  }

  @override
  void dispose() {
    _links?.removeListener(_onLink);
    super.dispose();
  }

  Future<void> _onLink() async {
    if (_open || !mounted) return;
    final link = _links?.take();
    if (link == null) return;
    _open = true;
    try {
      await tomSecretsAddRealmDialog(context, link: link);
    } finally {
      _open = false;
    }
    // A link opened while the dialog was up.
    if (mounted && _links?.pending != null) await _onLink();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
