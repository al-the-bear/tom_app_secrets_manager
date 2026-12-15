// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A paired host's device settings, read and changed over its approval
/// link (part-app, the Pairing screen's device list; protocol.md 6.3
/// `link.settings.get` / `link.settings.set`, 9.7): every setting of
/// `tomSecretsSettingKeys` with its value on that host; what changed is
/// written there, and the host refuses what it cannot take with the reason
/// (a store its primary does not list).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        TomSecretsSettingKey,
        TomSecretsSettingType,
        tomSecretsApplySettings,
        tomSecretsSettingKeys,
        tomSecretsSettingText,
        tomSecretsSettingValue;
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/clients.dart' show tomSecretsSettingName;
import '../state/service_connection.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/style.dart' show TomSecretsSpacing;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Shows [host]'s device settings over its approval link and writes what
/// the user changes; answers whether anything was written.
Future<bool> tomSecretsHostSettingsDialog(
  BuildContext context,
  TomSecretsServiceConnection connection,
  String host,
) async {
  final written = await showDialog<bool>(
    context: context,
    builder: (_) => _HostSettingsDialog(connection: connection, host: host),
  );
  return written ?? false;
}

class _HostSettingsDialog extends StatefulWidget {
  const _HostSettingsDialog({required this.connection, required this.host});

  final TomSecretsServiceConnection connection;
  final String host;

  @override
  State<_HostSettingsDialog> createState() => _HostSettingsState();
}

class _HostSettingsState extends State<_HostSettingsDialog> {
  Map<String, Object?>? _device;
  List<String> _stores = const [];
  final Map<String, String> _values = {};
  final Map<String, String> _original = {};
  final Map<String, TextEditingController> _texts = {};
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final t in _texts.values) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final got = await widget.connection.request('link.settings.get', {
        'host': widget.host,
      });
      final device = (got['device'] as Map? ?? const {})
          .cast<String, Object?>();
      if (!mounted) return;
      setState(() {
        _device = device;
        _stores = [for (final s in (got['stores'] as List? ?? const [])) '$s'];
        for (final k in tomSecretsSettingKeys) {
          final text = tomSecretsSettingText(
            tomSecretsSettingValue(device, k.key),
          );
          _values[k.key] = text;
          _original[k.key] = text;
          if (_isText(k)) _texts[k.key] = TextEditingController(text: text);
        }
        _busy = false;
      });
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _busy = false;
        });
      }
    }
  }

  static bool _isText(TomSecretsSettingKey k) =>
      k.type != TomSecretsSettingType.boolean &&
      k.type != TomSecretsSettingType.choice;

  String _current(TomSecretsSettingKey k) =>
      _texts[k.key]?.text ?? _values[k.key] ?? '';

  Future<void> _save() async {
    final device = _device;
    if (device == null) return;
    final changes = [
      for (final k in tomSecretsSettingKeys)
        if (_current(k).trim() != _original[k.key]) '${k.key}=${_current(k)}',
    ];
    if (changes.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    // Each changed value checked first, so a refusal names the setting by
    // its label, never its dotted key.
    for (final k in tomSecretsSettingKeys) {
      if (_current(k).trim() == _original[k.key]) continue;
      try {
        k.parse(_current(k));
      } on FormatException {
        setState(() => _error = '${k.label}: takes ${_domain(k)}');
        return;
      }
    }
    final Map<String, Object?> next;
    try {
      next = tomSecretsApplySettings(device, changes);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final answer = await widget.connection.request('link.settings.set', {
        'host': widget.host,
        'device': next,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
      final later = [
        for (final k in (answer['nextUnlock'] as List? ?? const []))
          tomSecretsSettingName('$k'),
      ];
      if (messenger != null) {
        tomShowNotice(
          messenger,
          kind: 'host-settings',
          message:
              'The settings of ${widget.host} are written.'
              '${later.isEmpty ? '' : ' At its next unlock: ${later.join(', ')}.'}',
        );
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _busy = false;
        });
      }
    }
  }

  /// The values [k] takes, for a person: a range, the choices' labels,
  /// names; a switch says nothing.
  static String _domain(TomSecretsSettingKey k) => switch (k.type) {
    TomSecretsSettingType.integer => '${k.min} to ${k.max}',
    TomSecretsSettingType.choice => k.choices.map(k.choiceLabel).join(', '),
    TomSecretsSettingType.list => 'names, comma-separated',
    TomSecretsSettingType.boolean => 'on or off',
    TomSecretsSettingType.text => 'a text',
  };

  /// What [k] does, with the values it takes where they say something.
  static String _help(TomSecretsSettingKey k) => switch (k.type) {
    TomSecretsSettingType.integer ||
    TomSecretsSettingType.list => '${k.description} (${_domain(k)})',
    _ => k.description,
  };

  Widget _field(TomSecretsSettingKey k) {
    final label = Text(k.label);
    final help = Text(
      _help(k),
      style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
    );
    switch (k.type) {
      case TomSecretsSettingType.boolean:
        return SwitchListTile(
          key: Key('tsm-host-setting-${k.key}'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: label,
          subtitle: help,
          value: _values[k.key] == 'true',
          onChanged: _busy
              ? null
              : (v) => setState(() => _values[k.key] = '$v'),
        );
      case TomSecretsSettingType.choice:
        return ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: label,
          subtitle: help,
          trailing: DropdownButton<String>(
            key: Key('tsm-host-setting-${k.key}'),
            value: k.choices.contains(_values[k.key]) ? _values[k.key] : null,
            items: [
              for (final c in k.choices)
                DropdownMenuItem(value: c, child: Text(k.choiceLabel(c))),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() => _values[k.key] = v ?? ''),
          ),
        );
      case _:
        return Padding(
          padding: EdgeInsets.only(bottom: TomSecretsSpacing.s),
          child: TextField(
            key: Key('tsm-host-setting-${k.key}'),
            controller: _texts[k.key],
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: k.label,
              helperText: _help(k),
              hintText: k.optional ? 'not set' : null,
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('tsm-host-settings'),
    title: Text('Settings of ${widget.host}'),
    content: SizedBox(
      width: 560,
      height: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Read over the approval link; what you change is written on '
            '${widget.host}, which records it in its audit log.'
            '${_stores.isEmpty ? '' : ' Its primary lists: ${_stores.join(', ')}.'}',
          ),
          SizedBox(height: TomSecretsSpacing.s),
          if (_error != null)
            TomSecretsErrorText(
              _error!,
              textKey: const Key('tsm-host-settings-error'),
            ),
          if (_device == null && _busy)
            Padding(
              padding: EdgeInsets.all(TomSecretsSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_device != null)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final k in tomSecretsSettingKeys) _field(k)],
                ),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('tsm-host-settings-save'),
        onPressed: _busy || _device == null ? null : () => unawaited(_save()),
        child: const Text('Write the settings'),
      ),
    ],
  );
}
