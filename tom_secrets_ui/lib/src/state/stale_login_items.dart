// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The login items of the product's other builds, offered for removal at
/// the start (part-app, "Tray and menu bar"): an old development build that
/// is still a login item starts next to the installed app, or instead of
/// it. Where reading them asks for a password (macOS), they are read only
/// when the user asks ([check], Settings \u203a This app). The shell shows them in a banner; "Remove them" removes what the app
/// can and names the rest for the OS's settings; "Keep them" is remembered
/// for those builds.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ports/desktop_ports.dart';

/// The other builds' login items the shell offers to remove.
class TomSecretsStaleLoginItemsModel extends ChangeNotifier {
  /// The model over [port], the builds kept in [preferences].
  TomSecretsStaleLoginItemsModel({
    required this.port,
    required this.preferences,
  });

  /// The preference key of the builds the user chose to keep (their paths).
  static const keptKey = 'loginItems.keptOthers';

  /// The platform's login items.
  final TomSecretsStaleLoginItems port;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  List<TomSecretsStaleLoginItem> _items = const [];
  List<TomSecretsStaleLoginItem> _forSettings = const [];
  bool _busy = false;
  bool _noneFound = false;

  /// Whether reading the items asks for a password: then only on request.
  bool get asksForPassword => port.asksForPassword;

  /// Whether the last check asked for found none.
  bool get noneFound => _noneFound;

  /// The items offered for removal.
  List<TomSecretsStaleLoginItem> get items => _items;

  /// The items the app could not remove: to switch off in the OS's
  /// settings.
  List<TomSecretsStaleLoginItem> get forSettings => _forSettings;

  /// Whether a removal runs.
  bool get busy => _busy;

  Set<String> get _kept {
    final text = preferences.read(keptKey);
    if (text == null) return const {};
    try {
      return {...(jsonDecode(text) as List).cast<String>()};
    } on Object {
      return const {};
    }
  }

  /// At the start: looks for the other builds' login items, unless reading
  /// them asks for a password ([check] then, on request).
  Future<void> start() async {
    if (port.asksForPassword) return;
    await _look();
  }

  /// On the user's request: looks for them (the OS may ask for a
  /// password); [noneFound] says when there is none.
  Future<void> check() async {
    _busy = true;
    notifyListeners();
    try {
      await _look();
      _noneFound = _items.isEmpty;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// The other builds' login items (those not kept).
  Future<void> _look() async {
    final kept = _kept;
    final found = await port.find();
    _items = [
      for (final i in found)
        if (!kept.contains(i.path)) i,
    ];
    notifyListeners();
  }

  /// Removes every item offered; what cannot be removed here goes to
  /// [forSettings].
  Future<void> removeAll() async {
    _busy = true;
    notifyListeners();
    final left = <TomSecretsStaleLoginItem>[];
    try {
      for (final item in _items) {
        if (!item.removable || !await port.remove(item)) left.add(item);
      }
    } finally {
      _items = const [];
      _forSettings = left;
      _busy = false;
      notifyListeners();
    }
  }

  /// Keeps the items offered: not offered again.
  Future<void> keep() async {
    final kept = {..._kept, for (final i in _items) i.path};
    await preferences.write(keptKey, jsonEncode(kept.toList()..sort()));
    _items = const [];
    notifyListeners();
  }

  /// Opens the OS's login items settings.
  Future<bool> openSettings() => port.openSettings();

  /// The note on the items for the settings is done with.
  void settingsDone() {
    _forSettings = const [];
    notifyListeners();
  }
}
