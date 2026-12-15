// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Grant maintenance in the app (protocol.md 7.3): the grants of every host
/// (Clients › Grants) or of one device (Pairing › a device › Grants),
/// selected by the filters `tsm` takes too (as chips: host, label, address
/// range, kind, decision, store, program, use, pins) and a search, grouped
/// by device, kind, store or program, several picked at once, and revoked,
/// turned into "confirm each use", renewed or shortened, or exported as
/// JSON. The reminder of grants unused for six months opens it with that
/// filter.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/clients.dart';
import '../state/service_connection.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'vault_browser.dart' show tomSecretsAge;
import '../widgets/selectable.dart'
    show TomSecretsErrorText, tomSecretsCopyAction;

/// How long unused counts as stale for the reminder and the chip: six
/// months.
final Duration tomSecretsStaleGrantAge = Duration(days: 182);

/// The filter of the grants unused for six months (made more than six
/// months ago and not used since), at [now].
TomSecretsGrantFilter tomSecretsStaleGrantFilter(DateTime now) =>
    TomSecretsGrantFilter(
      unusedSince: now.subtract(tomSecretsStaleGrantAge),
      createdBefore: now.subtract(tomSecretsStaleGrantAge),
    );

/// How the grants are grouped.
enum TomSecretsGrantGrouping {
  /// By the program they name (the allow list's groups).
  program('Program'),

  /// By the device (host) they hold on.
  device('Device'),

  /// By their kind of client.
  kind('Kind'),

  /// By the store their secret names.
  store('Store');

  const TomSecretsGrantGrouping(this.label);

  /// The name shown.
  final String label;
}

/// The Grants view: every host's grants, or [host]'s alone, starting with
/// [initialFilter].
class TomSecretsGrantsView extends StatefulWidget {
  /// The view of [host] (null: every host), filtered by [initialFilter].
  const TomSecretsGrantsView({
    super.key,
    this.host,
    this.initialFilter = const TomSecretsGrantFilter(),
  });

  /// The one host shown (a device's page), or null.
  final String? host;

  /// The filter it opens with.
  final TomSecretsGrantFilter initialFilter;

  @override
  State<TomSecretsGrantsView> createState() => _GrantsState();
}

class _GrantsState extends State<TomSecretsGrantsView> {
  List<TomSecretsGrant>? _grants;
  Map<String, TomSecretsGrantDevice> _devices = const {};
  String? _error;
  late TomSecretsGrantFilter _filter = widget.initialFilter;
  final TextEditingController _search = TextEditingController();
  TomSecretsGrantGrouping _grouping = TomSecretsGrantGrouping.program;
  final Set<String> _selected = {};
  bool _busy = false;

  TomSecretsClientsApi get _api =>
      TomSecretsClientsApi(context.read<TomSecretsServiceConnection>());

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final grants = await _api.grants(host: widget.host);
      Map<String, TomSecretsGrantDevice> devices;
      try {
        devices = await _api.grantDevices();
      } on TomSecretsAdminException {
        devices = const {};
      }
      if (!mounted) return;
      setState(() {
        _grants = grants;
        _devices = devices;
        _error = null;
        _selected.removeWhere((k) => !grants.any((g) => g.key == k));
      });
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    }
  }

  TomSecretsGrantFilter get _effective => TomSecretsGrantFilter(
    hosts: _filter.hosts,
    hostsIn: _filter.hostsIn,
    labels: _filter.labels,
    kinds: _filter.kinds,
    program: _filter.program,
    secret: _filter.secret,
    store: _filter.store,
    decisions: _filter.decisions,
    approver: _filter.approver,
    createdBefore: _filter.createdBefore,
    unusedSince: _filter.unusedSince,
    neverUsed: _filter.neverUsed,
    expiringWithin: _filter.expiringWithin,
    pinned: _filter.pinned,
    pinBroken: _filter.pinBroken,
    text: _search.text.trim().isEmpty ? null : _search.text.trim(),
  );

  List<TomSecretsGrant> get _shown {
    final f = _effective;
    final now = DateTime.now().toUtc();
    return [
      for (final g in _grants ?? const <TomSecretsGrant>[])
        if (f.matches(g.info, devices: _devices, now: now)) g,
    ];
  }

  /// [_filter] with one criterion changed.
  TomSecretsGrantFilter _with({
    Set<String>? hosts,
    List<String>? hostsIn,
    Set<String>? labels,
    Set<TomSecretsGrantKind>? kinds,
    String? program,
    bool clearProgram = false,
    String? store,
    bool clearStore = false,
    Set<String>? decisions,
    DateTime? unusedSince,
    bool clearUnused = false,
    bool? neverUsed,
    Duration? expiringWithin,
    bool clearExpiring = false,
    bool? pinned,
    bool clearPinned = false,
    bool? pinBroken,
  }) {
    final f = _filter;
    final stale = unusedSince != null;
    return TomSecretsGrantFilter(
      hosts: hosts ?? f.hosts,
      hostsIn: hostsIn ?? f.hostsIn,
      labels: labels ?? f.labels,
      kinds: kinds ?? f.kinds,
      program: clearProgram ? null : program ?? f.program,
      secret: f.secret,
      store: clearStore ? null : store ?? f.store,
      decisions: decisions ?? f.decisions,
      approver: f.approver,
      createdBefore: clearUnused
          ? null
          : stale
          ? unusedSince
          : f.createdBefore,
      unusedSince: clearUnused ? null : unusedSince ?? f.unusedSince,
      neverUsed: neverUsed ?? f.neverUsed,
      expiringWithin: clearExpiring ? null : expiringWithin ?? f.expiringWithin,
      pinned: clearPinned ? null : pinned ?? f.pinned,
      pinBroken: pinBroken ?? f.pinBroken,
    );
  }

  void _set(TomSecretsGrantFilter f) => setState(() => _filter = f);

  String _groupOf(TomSecretsGrant g) => switch (_grouping) {
    TomSecretsGrantGrouping.program => g.group,
    TomSecretsGrantGrouping.device => g.host,
    TomSecretsGrantGrouping.kind => g.info.kind.label,
    TomSecretsGrantGrouping.store => g.info.store ?? 'Every store',
  };

  Future<String?> _askText(String title, String label, String? value) =>
      tomSecretsAskText(
        context,
        title: title,
        label: label,
        value: value,
        action: 'Filter',
        fieldKey: const Key('tsm-grants-ask-field'),
        goKey: const Key('tsm-grants-ask-go'),
      );

  Future<void> _range() async {
    final text = await _askText(
      'Devices in an address range',
      'A range: 10.8.0.0/24, fd00::/8',
      _filter.hostsIn.firstOrNull,
    );
    if (text == null || !mounted) return;
    final range = text.trim();
    if (range.isEmpty) {
      _set(_with(hostsIn: const []));
    } else if (!tomSecretsIsAddressRange(range)) {
      setState(() => _error = null);
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'grants-range',
        message: '"$range" is no address range.',
      );
    } else {
      _set(_with(hostsIn: [range]));
    }
  }

  Future<void> _program() async {
    final text = await _askText(
      'Grants of a program',
      'A path or path prefix: /home/demo/work/',
      _filter.program,
    );
    if (text == null) return;
    _set(
      text.trim().isEmpty
          ? _with(clearProgram: true)
          : _with(program: text.trim()),
    );
  }

  Widget _menuChip<T>({
    required Key key,
    required String label,
    required List<(T, String)> options,
    required Set<T> selected,
    required ValueChanged<Set<T>> onChanged,
  }) {
    final names = [
      for (final (v, n) in options)
        if (selected.contains(v)) n,
    ];
    return PopupMenuButton<T>(
      key: key,
      tooltip: label,
      onSelected: (v) => onChanged(
        selected.contains(v) ? ({...selected}..remove(v)) : {...selected, v},
      ),
      itemBuilder: (_) => [
        for (final (v, n) in options)
          CheckedPopupMenuItem<T>(
            value: v,
            checked: selected.contains(v),
            child: Text(n),
          ),
      ],
      child: Chip(
        avatar: Icon(
          selected.isEmpty ? Icons.arrow_drop_down : Icons.filter_alt,
          size: 18,
        ),
        label: Text(names.isEmpty ? label : '$label: ${names.join(', ')}'),
      ),
    );
  }

  List<Widget> _chips(List<TomSecretsGrant> grants) {
    final f = _filter;
    final now = DateTime.now().toUtc();
    final hosts = {for (final g in grants) g.host, ...f.hosts}.toList()..sort();
    final labels = {
      for (final d in _devices.values) ...d.labels,
      ...f.labels,
    }.toList()..sort();
    final stores = {for (final g in grants) ?g.info.store, ?f.store}.toList()
      ..sort();
    return [
      if (widget.host == null)
        _menuChip<String>(
          key: const Key('tsm-grants-chip-host'),
          label: 'Device',
          options: [for (final h in hosts) (h, h)],
          selected: f.hosts,
          onChanged: (v) => _set(_with(hosts: v)),
        ),
      if (labels.isNotEmpty || f.labels.isNotEmpty)
        _menuChip<String>(
          key: const Key('tsm-grants-chip-label'),
          label: 'Label',
          options: [for (final l in labels) (l, l)],
          selected: f.labels,
          onChanged: (v) => _set(_with(labels: v)),
        ),
      if (widget.host == null)
        InputChip(
          key: const Key('tsm-grants-chip-range'),
          label: Text(
            f.hostsIn.isEmpty ? 'Address range…' : 'In ${f.hostsIn.join(', ')}',
          ),
          selected: f.hostsIn.isNotEmpty,
          onPressed: () => unawaited(_range()),
          onDeleted: f.hostsIn.isEmpty
              ? null
              : () => _set(_with(hostsIn: const [])),
        ),
      _menuChip<TomSecretsGrantKind>(
        key: const Key('tsm-grants-chip-kind'),
        label: 'Kind',
        options: [for (final k in TomSecretsGrantKind.values) (k, k.label)],
        selected: f.kinds,
        onChanged: (v) => _set(_with(kinds: v)),
      ),
      _menuChip<String>(
        key: const Key('tsm-grants-chip-decision'),
        label: 'Decision',
        options: const [
          ('allow', 'Allow'),
          ('confirm', 'Confirm each use'),
          ('never', 'Never'),
        ],
        selected: f.decisions,
        onChanged: (v) => _set(_with(decisions: v)),
      ),
      if (stores.isNotEmpty)
        _menuChip<String>(
          key: const Key('tsm-grants-chip-store'),
          label: 'Store',
          options: [for (final s in stores) (s, s)],
          selected: {?f.store},
          onChanged: (v) {
            final next = v.difference({?f.store});
            _set(
              next.isEmpty ? _with(clearStore: true) : _with(store: next.first),
            );
          },
        ),
      InputChip(
        key: const Key('tsm-grants-chip-program'),
        label: Text(f.program == null ? 'Program…' : 'Under ${f.program}'),
        selected: f.program != null,
        onPressed: () => unawaited(_program()),
        onDeleted: f.program == null
            ? null
            : () => _set(_with(clearProgram: true)),
      ),
      FilterChip(
        key: const Key('tsm-grants-chip-stale'),
        label: const Text('Unused for 6 months'),
        selected: f.unusedSince != null,
        onSelected: (on) => _set(
          on
              ? _with(unusedSince: now.subtract(tomSecretsStaleGrantAge))
              : _with(clearUnused: true),
        ),
      ),
      FilterChip(
        key: const Key('tsm-grants-chip-never-used'),
        label: const Text('Never used'),
        selected: f.neverUsed,
        onSelected: (on) => _set(_with(neverUsed: on)),
      ),
      FilterChip(
        key: const Key('tsm-grants-chip-expiring'),
        label: const Text('Ending within 30 days'),
        selected: f.expiringWithin != null,
        onSelected: (on) => _set(
          on
              ? _with(expiringWithin: const Duration(days: 30))
              : _with(clearExpiring: true),
        ),
      ),
      FilterChip(
        key: const Key('tsm-grants-chip-pinned'),
        label: const Text('Pinned'),
        selected: f.pinned == true,
        onSelected: (on) =>
            _set(on ? _with(pinned: true) : _with(clearPinned: true)),
      ),
      FilterChip(
        key: const Key('tsm-grants-chip-pin-broken'),
        label: const Text('Pin no longer matches'),
        selected: f.pinBroken,
        onSelected: (on) => _set(_with(pinBroken: on)),
      ),
      if (!f.isEmpty)
        ActionChip(
          key: const Key('tsm-grants-clear'),
          avatar: const Icon(Icons.clear, size: 18),
          label: const Text('Clear filters'),
          onPressed: () => _set(const TomSecretsGrantFilter()),
        ),
    ];
  }

  List<TomSecretsGrant> get _picked => [
    for (final g in _grants ?? const <TomSecretsGrant>[])
      if (_selected.contains(g.key)) g,
  ];

  Future<void> _revoke() async {
    final picked = _picked;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('tsm-grants-revoke-confirm'),
        title: Text(
          'Revoke ${picked.length} grant${picked.length == 1 ? '' : 's'}?',
        ),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'These programs then ask again, or are refused where no one '
                'approves. The revocations are written into the primary vault '
                'in one change; each host takes them at once over its '
                'approval link, else at its next refresh.',
              ),
              SizedBox(height: TomSecretsSpacing.s),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final g in picked)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          g.subject,
                          style: TextStyle(
                            fontFamily: tomSecretsMonospace().fontFamily,
                            fontSize: 12,
                          ),
                        ),
                        subtitle: Text(
                          '${g.host} · ${g.secretText} · ${g.decision}',
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-grants-revoke-go'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Revoke ${picked.length} grant${picked.length == 1 ? '' : 's'}',
            ),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await _run(() async {
      final r = await _api.revokeMany(picked);
      final later = r.revoked - r.delivered;
      return '${r.revoked} grant${r.revoked == 1 ? '' : 's'} revoked'
          '${later == 0 ? '' : '; $later take${later == 1 ? 's' : ''} effect at the next refresh of ${later == 1 ? 'its host' : 'their hosts'}'}.';
    });
  }

  Future<void> _update({bool confirm = false, DateTime? expires}) => _run(
    () async {
      final r = await _api.updateGrants(
        _picked,
        confirm: confirm,
        expires: expires,
      );
      final notApprover = r.refused.where((x) => x == 'not_approver').length;
      final never = r.refused.where((x) => x == 'never').length;
      return [
        '${r.updated} grant${r.updated == 1 ? '' : 's'} changed.',
        if (never > 0) '$never never grant${never == 1 ? '' : 's'} left as is.',
        if (notApprover > 0)
          '$notApprover left as is: this device does not approve for '
              'their host.',
      ].join(' ');
    },
  );

  Future<void> _run(Future<String> Function() action) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      final message = await action();
      _selected.clear();
      await _load();
      tomShowNotice(messenger, kind: 'grants-changed', message: message);
    } on TomSecretsAdminException catch (e) {
      tomShowNotice(
        messenger,
        kind: 'grants-failed',
        message: tomSecretsDescribeAdminError(e),
        // An error can be copied (tsm_ux15).
        action: tomSecretsCopyAction(tomSecretsDescribeAdminError(e)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final files = context.read<TomSecretsHost>().files;
    final text = const JsonEncoder.withIndent(
      '  ',
    ).convert([for (final g in _picked) g.wire]);
    if (files != null) {
      final saved = await files.save(
        'grants.json',
        Uint8List.fromList(utf8.encode(text)),
      );
      if (saved) {
        tomShowNotice(
          messenger,
          kind: 'grants-exported',
          message: '${_picked.length} grants saved as JSON.',
        );
      }
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    tomShowNotice(
      messenger,
      kind: 'grants-exported',
      message: '${_picked.length} grants on the clipboard as JSON.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final grants = _grants;
    if (_error != null) return Center(child: TomSecretsErrorText(_error!));
    if (grants == null) return const Center(child: CircularProgressIndicator());
    final theme = Theme.of(context);
    final shown = _shown;
    final groups = <String, List<TomSecretsGrant>>{};
    for (final g in shown) {
      groups.putIfAbsent(_groupOf(g), () => []).add(g);
    }
    final keys = {for (final g in shown) g.key};
    final allShownPicked = keys.isNotEmpty && keys.every(_selected.contains);
    final picked = _picked.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          // The chips below keep the controls' 8 px gap.
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.m,
            TomSecretsSpacing.s,
            TomSecretsSpacing.m,
            TomSecretsSpacing.s,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('tsm-grants-search'),
                  controller: _search,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search a program, secret, host or id',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.m),
              const Text('Group by'),
              SizedBox(width: TomSecretsSpacing.s),
              DropdownButton<TomSecretsGrantGrouping>(
                key: const Key('tsm-grants-group'),
                value: _grouping,
                isDense: true,
                items: [
                  for (final g in TomSecretsGrantGrouping.values)
                    DropdownMenuItem(value: g, child: Text(g.label)),
                ],
                onChanged: (g) => setState(() => _grouping = g ?? _grouping),
              ),
              IconButton(
                tooltip: 'Read again',
                icon: const Icon(Icons.refresh),
                onPressed: () => unawaited(_load()),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.m),
          child: Wrap(
            spacing: TomSecretsSpacing.s,
            runSpacing: TomSecretsSpacing.s,
            children: _chips(grants),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.xs,
            TomSecretsSpacing.s,
            TomSecretsSpacing.m,
            TomSecretsSpacing.xs,
          ),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: TomSecretsSpacing.s,
            runSpacing: TomSecretsSpacing.s,
            children: [
              Checkbox(
                key: const Key('tsm-grants-select-all'),
                value: allShownPicked,
                onChanged: keys.isEmpty
                    ? null
                    : (on) => setState(
                        () => on == true
                            ? _selected.addAll(keys)
                            : _selected.removeAll(keys),
                      ),
              ),
              Text(
                '${shown.length} of ${grants.length} grants'
                '${picked == 0 ? '' : ' · $picked picked'}',
                key: const Key('tsm-grants-count'),
              ),
              if (picked > 0) ...[
                FilledButton.icon(
                  key: const Key('tsm-grants-revoke'),
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.error,
                  ),
                  icon: const Icon(Icons.block, size: 18),
                  label: Text('Revoke $picked grant${picked == 1 ? '' : 's'}'),
                  onPressed: _busy ? null : () => unawaited(_revoke()),
                ),
                OutlinedButton(
                  key: const Key('tsm-grants-confirm'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_update(confirm: true)),
                  child: const Text('Confirm each use'),
                ),
                OutlinedButton(
                  key: const Key('tsm-grants-renew'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _update(
                            expires: DateTime.now().toUtc().add(
                              const Duration(days: 365),
                            ),
                          ),
                        ),
                  child: const Text('Renew for a year'),
                ),
                OutlinedButton(
                  key: const Key('tsm-grants-shorten'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _update(
                            expires: DateTime.now().toUtc().add(
                              const Duration(days: 30),
                            ),
                          ),
                        ),
                  child: const Text('End in 30 days'),
                ),
                TextButton.icon(
                  key: const Key('tsm-grants-export'),
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text('Export JSON'),
                  onPressed: _busy ? null : () => unawaited(_export()),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: groups.isEmpty
              ? Center(
                  child: Text(
                    grants.isEmpty ? 'No grants.' : 'No grant matches.',
                  ),
                )
              : ListView(
                  key: const Key('tsm-grants-list'),
                  padding: EdgeInsets.all(TomSecretsSpacing.s),
                  children: [
                    for (final MapEntry(key: group, value: items)
                        in groups.entries)
                      TomSecretsSection(
                        title: group,
                        icon: Icons.terminal_rounded,
                        children: [for (final g in items) _row(g, theme)],
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _row(TomSecretsGrant g, ThemeData theme) {
    final info = g.info;
    return ListTile(
      key: Key('tsm-grant-${g.id}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Checkbox(
        key: Key('tsm-grant-pick-${g.id}'),
        value: _selected.contains(g.key),
        onChanged: (on) => setState(
          () => on == true ? _selected.add(g.key) : _selected.remove(g.key),
        ),
      ),
      title: Row(
        children: [
          Icon(
            g.decision == 'never'
                ? Icons.block
                : g.decision == 'confirm'
                ? Icons.touch_app_outlined
                : Icons.check_circle_outline,
            size: 18,
            color: g.decision == 'never'
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
          ),
          SizedBox(width: TomSecretsSpacing.s),
          Expanded(
            child: Text(g.secretText, style: tomSecretsMonospace(fontSize: 12)),
          ),
        ],
      ),
      subtitle: Text(
        [
          g.host,
          info.kind.label,
          if (_grouping != TomSecretsGrantGrouping.program) g.subject,
          if (g.subjectKind == 'exe-token') 'with its client token',
          if (g.decision == 'confirm') 'each use confirmed',
          g.lastUsed == null
              ? 'not used yet'
              : 'last used ${tomSecretsAge(g.lastUsed!)}',
          if (info.expires != null)
            'ends ${info.expires!.toIso8601String().substring(0, 10)}',
          if (info.pinHolds == false) 'the program changed since its pin',
          if (!g.accepted) 'signature not accepted',
        ].join(' · '),
      ),
      trailing: TextButton(
        key: Key('tsm-grant-revoke-${g.id}'),
        onPressed: _busy
            ? null
            : () {
                setState(() {
                  _selected
                    ..clear()
                    ..add(g.key);
                });
                unawaited(_revoke());
              },
        child: const Text('Revoke'),
      ),
    );
  }
}

/// The reminder of grants unused for six months: "34 grants unused for 6
/// months" with Review, which [onReview] answers (opening the Grants view
/// with that filter); nothing while none is.
class TomSecretsStaleGrantsReminder extends StatefulWidget {
  /// The reminder; [onReview] opens the review.
  const TomSecretsStaleGrantsReminder({super.key, required this.onReview});

  /// Opens the Grants view with the filter of the stale grants.
  final ValueChanged<TomSecretsGrantFilter> onReview;

  @override
  State<TomSecretsStaleGrantsReminder> createState() => _StaleState();
}

class _StaleState extends State<TomSecretsStaleGrantsReminder> {
  int _stale = 0;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_count());
  }

  Future<void> _count() async {
    try {
      final grants = await TomSecretsClientsApi(
        context.read<TomSecretsServiceConnection>(),
      ).grants();
      final filter = tomSecretsStaleGrantFilter(DateTime.now().toUtc());
      final now = DateTime.now().toUtc();
      final n = grants.where((g) => filter.matches(g.info, now: now)).length;
      if (mounted) setState(() => _stale = n);
    } on TomSecretsAdminException {
      // Locked, or not reachable: no reminder.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_stale == 0 || _dismissed) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Material(
      key: const Key('tsm-grants-stale'),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          TomSecretsSpacing.l,
          TomSecretsSpacing.sm,
          TomSecretsSpacing.s,
          TomSecretsSpacing.sm,
        ),
        child: Row(
          children: [
            const Icon(Icons.cleaning_services_outlined, size: 20),
            SizedBox(width: TomSecretsSpacing.m),
            Expanded(
              child: Text(
                '$_stale grant${_stale == 1 ? '' : 's'} unused for 6 months: '
                'review whether the programs still need them.',
              ),
            ),
            TextButton(
              key: const Key('tsm-grants-stale-review'),
              onPressed: () => widget.onReview(
                tomSecretsStaleGrantFilter(DateTime.now().toUtc()),
              ),
              child: const Text('Review'),
            ),
            TextButton(
              key: const Key('tsm-grants-stale-dismiss'),
              onPressed: () => setState(() => _dismissed = true),
              child: const Text('Not now'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for one line of text in a dialog titled [title], the field labelled
/// [label] (with [helper]) and holding [value]; answers it, or null when
/// cancelled.
Future<String?> tomSecretsAskText(
  BuildContext context, {
  required String title,
  required String label,
  String? value,
  String? helper,
  required String action,
  Key? dialogKey,
  Key? fieldKey,
  Key? goKey,
}) => showDialog<String>(
  context: context,
  builder: (_) => _AskTextDialog(
    key: dialogKey,
    title: title,
    label: label,
    value: value,
    helper: helper,
    action: action,
    fieldKey: fieldKey,
    goKey: goKey,
  ),
);

class _AskTextDialog extends StatefulWidget {
  const _AskTextDialog({
    super.key,
    required this.title,
    required this.label,
    required this.value,
    required this.helper,
    required this.action,
    required this.fieldKey,
    required this.goKey,
  });

  final String title;
  final String label;
  final String? value;
  final String? helper;
  final String action;
  final Key? fieldKey;
  final Key? goKey;

  @override
  State<_AskTextDialog> createState() => _AskTextDialogState();
}

class _AskTextDialogState extends State<_AskTextDialog> {
  late final TextEditingController _field = TextEditingController(
    text: widget.value ?? '',
  );

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: TextField(
        key: widget.fieldKey,
        controller: _field,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.helper,
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: widget.goKey,
        onPressed: () => Navigator.pop(context, _field.text),
        child: Text(widget.action),
      ),
    ],
  );
}
