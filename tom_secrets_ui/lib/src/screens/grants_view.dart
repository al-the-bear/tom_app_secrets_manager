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

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/clients.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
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
  program,

  /// By the device (host) they hold on.
  device,

  /// By their kind of client.
  kind,

  /// By the store their secret names.
  store,
}

/// The Grants view: every host's grants, or [host]'s alone, starting with
/// [initialFilter].
class TomSecretsGrantsView extends TomStatefulWidget {
  /// The view of [host] (null: every host), filtered by [initialFilter].
  TomSecretsGrantsView({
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

class _GrantsState extends TomState<TomSecretsGrantsView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  // The notices' texts, under the scope the view was constructed in.
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  List<TomSecretsGrant>? _grants;
  Map<String, TomSecretsGrantDevice> _devices = const {};
  TomSecretsTextRef? _error;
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

  /// The group [g] is shown under, rendered (call it in `buildContent`):
  /// grants of one group render the same text.
  String _groupOf(TomSecretsGrant g) => switch (_grouping) {
    TomSecretsGrantGrouping.program => tomSecretsText(g.groupText),
    TomSecretsGrantGrouping.device => g.host,
    TomSecretsGrantGrouping.kind => g.info.kind.label,
    TomSecretsGrantGrouping.store =>
      g.info.store ??
          TomCtr.text(
            TomCtr.resolvePath('grants.list.everyStoreText', TomScope.current),
            'label',
          ),
  };

  Future<void> _range() async {
    final text = await tomSecretsAskText(
      context,
      dialogId: tomSecretsId('grants.range.rangeDialog'),
      fieldId: tomSecretsId('grants.range.rangeField'),
      goId: tomSecretsId('grants.range.filterButton'),
      value: _filter.hostsIn.firstOrNull,
      fieldKey: const Key('tsm-grants-ask-field'),
      goKey: const Key('tsm-grants-ask-go'),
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
        message: _texts.text(
          'grants.range.noRangeMessage.text',
          params: {'range': range},
        ),
      );
    } else {
      _set(_with(hostsIn: [range]));
    }
  }

  Future<void> _program() async {
    final text = await tomSecretsAskText(
      context,
      dialogId: tomSecretsId('grants.program.programDialog'),
      fieldId: tomSecretsId('grants.program.pathField'),
      goId: tomSecretsId('grants.program.filterButton'),
      value: _filter.program,
      fieldKey: const Key('tsm-grants-ask-field'),
      goKey: const Key('tsm-grants-ask-go'),
    );
    if (text == null) return;
    _set(
      text.trim().isEmpty
          ? _with(clearProgram: true)
          : _with(program: text.trim()),
    );
  }

  /// A filter chip that opens the menu [selectId] (its tooltip) of
  /// [options] (value, name as shown, and the `Option` element of a fixed
  /// choice or null for a choice from data); the chip [chipId] names the
  /// chosen ones (`${names}`).
  Widget _menuChip<T>({
    required Key key,
    required String selectId,
    required String chipId,
    required List<(T, String, String?)> options,
    required Set<T> selected,
    required ValueChanged<Set<T>> onChanged,
  }) {
    final names = [
      for (final (v, n, _) in options)
        if (selected.contains(v)) n,
    ];
    return TomPopupMenuButton<T>(
      tomId: selectId,
      key: key,
      onSelected: (v) => onChanged(
        selected.contains(v) ? ({...selected}..remove(v)) : {...selected, v},
      ),
      itemBuilder: (_) => [
        for (final (v, n, optionId) in options)
          if (optionId == null)
            CheckedPopupMenuItem<T>(
              value: v,
              checked: selected.contains(v),
              child: Text(n),
            )
          else
            TomCheckedPopupMenuItem<T>(
              tomId: optionId,
              value: v,
              checked: selected.contains(v),
              child: TomText(tomId: optionId),
            ),
      ],
      child: TomChip(
        tomId: chipId,
        params: {'names': names},
        avatar: Icon(
          selected.isEmpty ? Icons.arrow_drop_down : Icons.filter_alt,
          size: 18,
        ),
      ),
    );
  }

  /// The `Option` element of the decision [d].
  static String _decisionOptionId(String d) => switch (d) {
    'allow' => tomSecretsId('grants.filters.allowOption'),
    'confirm' => tomSecretsId('grants.filters.confirmOption'),
    _ => tomSecretsId('grants.filters.neverOption'),
  };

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
    String optionName(String id) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), 'label');
    return [
      if (widget.host == null)
        _menuChip<String>(
          key: const Key('tsm-grants-chip-host'),
          selectId: tomSecretsId('grants.filters.deviceSelect'),
          chipId: tomSecretsId('grants.filters.deviceChip'),
          options: [for (final h in hosts) (h, h, null)],
          selected: f.hosts,
          onChanged: (v) => _set(_with(hosts: v)),
        ),
      if (labels.isNotEmpty || f.labels.isNotEmpty)
        _menuChip<String>(
          key: const Key('tsm-grants-chip-label'),
          selectId: tomSecretsId('grants.filters.labelSelect'),
          chipId: tomSecretsId('grants.filters.labelChip'),
          options: [for (final l in labels) (l, l, null)],
          selected: f.labels,
          onChanged: (v) => _set(_with(labels: v)),
        ),
      if (widget.host == null)
        TomInputChip(
          tomId: 'grants.filters.rangeChip',
          key: const Key('tsm-grants-chip-range'),
          params: {'ranges': f.hostsIn},
          selected: f.hostsIn.isNotEmpty,
          onPressed: _actions.trigger('grants.filters.rangeChip', _range),
          onDeleted: f.hostsIn.isEmpty
              ? null
              : _actions.trigger(
                  'grants.filters.rangeChip',
                  () => _set(_with(hostsIn: const [])),
                ),
        ),
      _menuChip<TomSecretsGrantKind>(
        key: const Key('tsm-grants-chip-kind'),
        selectId: tomSecretsId('grants.filters.kindSelect'),
        chipId: tomSecretsId('grants.filters.kindChip'),
        options: [
          for (final k in TomSecretsGrantKind.values) (k, k.label, null),
        ],
        selected: f.kinds,
        onChanged: (v) => _set(_with(kinds: v)),
      ),
      _menuChip<String>(
        key: const Key('tsm-grants-chip-decision'),
        selectId: tomSecretsId('grants.filters.decisionSelect'),
        chipId: tomSecretsId('grants.filters.decisionChip'),
        options: [
          for (final d in const ['allow', 'confirm', 'never'])
            (d, optionName(_decisionOptionId(d)), _decisionOptionId(d)),
        ],
        selected: f.decisions,
        onChanged: (v) => _set(_with(decisions: v)),
      ),
      if (stores.isNotEmpty)
        _menuChip<String>(
          key: const Key('tsm-grants-chip-store'),
          selectId: tomSecretsId('grants.filters.storeSelect'),
          chipId: tomSecretsId('grants.filters.storeChip'),
          options: [for (final s in stores) (s, s, null)],
          selected: {?f.store},
          onChanged: (v) {
            final next = v.difference({?f.store});
            _set(
              next.isEmpty ? _with(clearStore: true) : _with(store: next.first),
            );
          },
        ),
      TomInputChip(
        tomId: 'grants.filters.programChip',
        key: const Key('tsm-grants-chip-program'),
        params: {'program': f.program},
        selected: f.program != null,
        onPressed: _actions.trigger('grants.filters.programChip', _program),
        onDeleted: f.program == null
            ? null
            : _actions.trigger(
                'grants.filters.programChip',
                () => _set(_with(clearProgram: true)),
              ),
      ),
      TomFilterChip(
        tomId: 'grants.filters.unusedChip',
        key: const Key('tsm-grants-chip-stale'),
        selected: f.unusedSince != null,
        onSelected: (on) => _set(
          on
              ? _with(unusedSince: now.subtract(tomSecretsStaleGrantAge))
              : _with(clearUnused: true),
        ),
      ),
      TomFilterChip(
        tomId: 'grants.filters.neverUsedChip',
        key: const Key('tsm-grants-chip-never-used'),
        selected: f.neverUsed,
        onSelected: (on) => _set(_with(neverUsed: on)),
      ),
      TomFilterChip(
        tomId: 'grants.filters.endingChip',
        key: const Key('tsm-grants-chip-expiring'),
        selected: f.expiringWithin != null,
        onSelected: (on) => _set(
          on
              ? _with(expiringWithin: const Duration(days: 30))
              : _with(clearExpiring: true),
        ),
      ),
      TomFilterChip(
        tomId: 'grants.filters.pinnedChip',
        key: const Key('tsm-grants-chip-pinned'),
        selected: f.pinned == true,
        onSelected: (on) =>
            _set(on ? _with(pinned: true) : _with(clearPinned: true)),
      ),
      TomFilterChip(
        tomId: 'grants.filters.pinBrokenChip',
        key: const Key('tsm-grants-chip-pin-broken'),
        selected: f.pinBroken,
        onSelected: (on) => _set(_with(pinBroken: on)),
      ),
      if (!f.isEmpty)
        TomActionChip(
          tomId: 'grants.filters.clearChip',
          key: const Key('tsm-grants-clear'),
          avatar: const Icon(Icons.clear, size: 18),
          onPressed: _actions.trigger(
            'grants.filters.clearChip',
            () => _set(const TomSecretsGrantFilter()),
          ),
        ),
    ];
  }

  List<TomSecretsGrant> get _picked => [
    for (final g in _grants ?? const <TomSecretsGrant>[])
      if (_selected.contains(g.key)) g,
  ];

  Future<void> _revoke() async {
    final picked = _picked;
    final go = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'grants.revoke.revokeDialog',
          key: const Key('tsm-grants-revoke-confirm'),
          params: {'count': picked.length},
          content: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TomText(tomId: 'grants.revoke.explanationText'),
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
                          subtitle: TomText(
                            tomId: 'grants.revoke.grantText',
                            params: {
                              'host': g.host,
                              'secret': tomSecretsText(g.secretTextRef),
                              'decision': g.decision,
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.pop(context, false),
              ),
            ),
            TomFilledButton(
              tomId: 'grants.revoke.revokeButton',
              key: const Key('tsm-grants-revoke-go'),
              params: {'count': picked.length},
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: actions.trigger(
                'grants.revoke.revokeButton',
                () => Navigator.pop(context, true),
              ),
            ),
          ],
        );
      },
    );
    if (go != true || !mounted) return;
    await _run(() async {
      final r = await _api.revokeMany(picked);
      final later = r.revoked - r.delivered;
      return tomSecretsRef(
        'grants.revoke.doneMessage',
        params: {'count': r.revoked, 'later': later == 0 ? null : later},
      );
    });
  }

  Future<void> _update({bool confirm = false, DateTime? expires}) =>
      _run(() async {
        final r = await _api.updateGrants(
          _picked,
          confirm: confirm,
          expires: expires,
        );
        final notApprover = r.refused.where((x) => x == 'not_approver').length;
        final never = r.refused.where((x) => x == 'never').length;
        return tomSecretsRef(
          'grants.update.doneMessage',
          params: {
            'count': r.updated,
            'never': never == 0 ? null : never,
            'notApprover': notApprover == 0 ? null : notApprover,
          },
        );
      });

  /// **[D]** "Approve the next version" of the one pinned grant picked
  /// (protocol.md 7.3, `grants.prepare`): its next pinned state (or a pod's
  /// next image digest) typed, served at its first request.
  Future<void> _prepareNext() async {
    final picked = _picked;
    if (picked.length != 1) return;
    final grant = picked.single;
    final hash = await TomDialogs.showDialog<String>(
      context: context,
      builder: (_) => TomSecretsNextVersionDialog(),
    );
    if (hash == null) return;
    await _run(() async {
      final prepared = await _api.prepareGrant(grant, hash);
      return tomSecretsRef(
        'grants.next.preparedMessage',
        params: {'count': prepared.length},
      );
    });
  }

  /// Whether [g] is pinned so that a next version can be approved ahead:
  /// by hash, or a pod's grant by its image digest.
  static bool _preparable(TomSecretsGrant g) =>
      g.wire['pin'] == 'hash' || _podImagePin.hasMatch(g.subject);

  /// A pod's grant pinned to an image digest (`k8s ... image sha256:...`).
  static final _podImagePin = RegExp(r'^k8s \S+ image sha256:[0-9a-f]{64}');

  /// Runs [action]; its answer (what was done) and a failure are notices.
  Future<void> _run(Future<TomSecretsTextRef> Function() action) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      final done = await action();
      _selected.clear();
      await _load();
      tomShowNotice(
        messenger,
        kind: 'grants-changed',
        message: tomSecretsText(done, _texts),
      );
    } on TomSecretsAdminException catch (e) {
      final message = tomSecretsText(tomSecretsDescribeAdminError(e), _texts);
      tomShowNotice(
        messenger,
        kind: 'grants-failed',
        message: message,
        // An error can be copied (tsm_ux15).
        action: tomSecretsCopyAction(message, _texts),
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
          message: _texts.count('grants.export.savedMessage', _picked.length),
        );
      }
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    tomShowNotice(
      messenger,
      kind: 'grants-exported',
      message: _texts.count('grants.export.copiedMessage', _picked.length),
    );
  }

  /// The `Option` element of the grouping [g].
  static String _groupingOptionId(TomSecretsGrantGrouping g) => switch (g) {
    TomSecretsGrantGrouping.program => tomSecretsId(
      'grants.toolbar.programOption',
    ),
    TomSecretsGrantGrouping.device => tomSecretsId(
      'grants.toolbar.deviceOption',
    ),
    TomSecretsGrantGrouping.kind => tomSecretsId('grants.toolbar.kindOption'),
    TomSecretsGrantGrouping.store => tomSecretsId('grants.toolbar.storeOption'),
  };

  @override
  Widget buildContent(BuildContext context) {
    final grants = _grants;
    if (_error case final error?) {
      return Center(child: TomSecretsErrorText(tomSecretsText(error)));
    }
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
                child: TomTextField(
                  tomId: 'grants.toolbar.grantsSearchField',
                  key: const Key('tsm-grants-search'),
                  controller: _search,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(width: TomSecretsSpacing.m),
              TomText(tomId: 'grants.toolbar.groupByText'),
              SizedBox(width: TomSecretsSpacing.s),
              TomDropdownButton<TomSecretsGrantGrouping>(
                tomId: 'grants.toolbar.groupSelect',
                key: const Key('tsm-grants-group'),
                value: _grouping,
                isDense: true,
                items: [
                  for (final g in TomSecretsGrantGrouping.values)
                    TomDropdownMenuItem(
                      tomId: _groupingOptionId(g),
                      value: g,
                      child: TomText(tomId: _groupingOptionId(g)),
                    ),
                ],
                onChanged: (g) => setState(() => _grouping = g ?? _grouping),
              ),
              TomIconButton(
                tomId: 'grants.toolbar.reloadIconButton',
                icon: const Icon(Icons.refresh),
                onPressed: _actions.trigger(
                  'grants.toolbar.reloadIconButton',
                  _load,
                ),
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
              TomCheckbox(
                tomId: 'grants.selection.allCheckbox',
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
                TomTexts().count(
                  'grants.selection.countMessage',
                  grants.length,
                  params: {
                    'shown': shown.length,
                    'picked': picked == 0 ? null : picked,
                  },
                ),
                key: const Key('tsm-grants-count'),
              ),
              if (picked > 0) ...[
                TomFilledButton(
                  tomId: 'grants.selection.revokeButton',
                  key: const Key('tsm-grants-revoke'),
                  params: {'count': picked},
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.error,
                  ),
                  icon: const Icon(Icons.block, size: 18),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'grants.selection.revokeButton',
                          _revoke,
                        ),
                ),
                TomOutlinedButton(
                  tomId: 'grants.selection.confirmButton',
                  key: const Key('tsm-grants-confirm'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'grants.selection.confirmButton',
                          () => _update(confirm: true),
                        ),
                ),
                TomOutlinedButton(
                  tomId: 'grants.selection.renewButton',
                  key: const Key('tsm-grants-renew'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'grants.selection.renewButton',
                          () => _update(
                            expires: DateTime.now().toUtc().add(
                              const Duration(days: 365),
                            ),
                          ),
                        ),
                ),
                TomOutlinedButton(
                  tomId: 'grants.selection.shortenButton',
                  key: const Key('tsm-grants-shorten'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'grants.selection.shortenButton',
                          () => _update(
                            expires: DateTime.now().toUtc().add(
                              const Duration(days: 30),
                            ),
                          ),
                        ),
                ),
                if (picked == 1 && _preparable(_picked.single))
                  TomOutlinedButton(
                    tomId: 'grants.selection.nextButton',
                    key: const Key('tsm-grants-next'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'grants.selection.nextButton',
                            _prepareNext,
                          ),
                  ),
                TomTextButton(
                  tomId: 'grants.selection.exportButton',
                  key: const Key('tsm-grants-export'),
                  icon: const Icon(Icons.download, size: 18),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'grants.selection.exportButton',
                          _export,
                        ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: groups.isEmpty
              ? Center(
                  child: grants.isEmpty
                      ? TomText(tomId: 'grants.list.noGrantsText')
                      : TomText(tomId: 'grants.list.noMatchText'),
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

  /// A grant's row (call it in `buildContent`).
  Widget _row(TomSecretsGrant g, ThemeData theme) {
    final info = g.info;
    return ListTile(
      key: Key('tsm-grant-${g.id}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: TomCheckbox(
        tomId: 'grants.list.pickCheckbox',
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
            child: Text(
              tomSecretsText(g.secretTextRef),
              style: tomSecretsMonospace(fontSize: 12),
            ),
          ),
        ],
      ),
      subtitle: TomText(
        tomId: 'grants.list.detailsText',
        params: {
          'host': g.host,
          'kind': info.kind.label,
          'subject': _grouping == TomSecretsGrantGrouping.program
              ? null
              // [D] A profile grant reads as its profile, not its digest.
              : g.subjectKind == 'tsm-env'
              ? tomSecretsText(g.groupText)
              : g.subject,
          'token': g.subjectKind == 'exe-token',
          'confirmed': g.decision == 'confirm',
          'lastUsed': g.lastUsed == null
              ? null
              : tomSecretsText(tomSecretsAge(g.lastUsed!)),
          'ends': info.expires?.toIso8601String().substring(0, 10),
          'pinChanged': info.pinHolds == false,
          'notAccepted': !g.accepted,
        },
      ),
      trailing: TomTextButton(
        tomId: 'grants.list.revokeButton',
        key: Key('tsm-grant-revoke-${g.id}'),
        onPressed: _busy
            ? null
            : _actions.trigger('grants.list.revokeButton', () {
                setState(() {
                  _selected
                    ..clear()
                    ..add(g.key);
                });
                return _revoke();
              }),
      ),
    );
  }
}

/// The reminder of grants unused for six months: "34 grants unused for 6
/// months" with Review, which [onReview] answers (opening the Grants view
/// with that filter); nothing while none is.
class TomSecretsStaleGrantsReminder extends TomStatefulWidget {
  /// The reminder; [onReview] opens the review.
  TomSecretsStaleGrantsReminder({super.key, required this.onReview});

  /// Opens the Grants view with the filter of the stale grants.
  final ValueChanged<TomSecretsGrantFilter> onReview;

  @override
  State<TomSecretsStaleGrantsReminder> createState() => _StaleState();
}

class _StaleState extends TomState<TomSecretsStaleGrantsReminder> {
  late final _actions = TomSecretsActions(widget.constructionScope);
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
  Widget buildContent(BuildContext context) {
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
                TomTexts().count('grants.staleReminder.unusedMessage', _stale),
              ),
            ),
            TomTextButton(
              tomId: 'grants.staleReminder.reviewButton',
              key: const Key('tsm-grants-stale-review'),
              onPressed: _actions.trigger(
                'grants.staleReminder.reviewButton',
                () => widget.onReview(
                  tomSecretsStaleGrantFilter(DateTime.now().toUtc()),
                ),
              ),
            ),
            TomTextButton(
              tomId: 'grants.staleReminder.notNowButton',
              key: const Key('tsm-grants-stale-dismiss'),
              onPressed: _actions.trigger(
                'grants.staleReminder.notNowButton',
                () => setState(() => _dismissed = true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for one line of text in the dialog [dialogId] (its title, filled
/// with [params]), the field [fieldId] (its label and helper) holding
/// [value], confirmed with the button [goId]; answers it, or null when
/// cancelled. The ids are elements of the caller.
Future<String?> tomSecretsAskText(
  BuildContext context, {
  required String dialogId,
  Map<String, Object?>? params,
  required String fieldId,
  required String goId,
  String? value,
  Key? dialogKey,
  Key? fieldKey,
  Key? goKey,
}) => TomDialogs.showDialog<String>(
  context: context,
  builder: (_) => _AskTextDialog(
    key: dialogKey,
    dialogId: dialogId,
    params: params,
    fieldId: fieldId,
    goId: goId,
    value: value,
    fieldKey: fieldKey,
    goKey: goKey,
  ),
);

class _AskTextDialog extends TomStatefulWidget {
  _AskTextDialog({
    super.key,
    required this.dialogId,
    required this.params,
    required this.fieldId,
    required this.goId,
    required this.value,
    required this.fieldKey,
    required this.goKey,
  });

  final String dialogId;
  final Map<String, Object?>? params;
  final String fieldId;
  final String goId;
  final String? value;
  final Key? fieldKey;
  final Key? goKey;

  @override
  State<_AskTextDialog> createState() => _AskTextDialogState();
}

class _AskTextDialogState extends TomState<_AskTextDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TextEditingController _field = TextEditingController(
    text: widget.value ?? '',
  );

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final go = _actions.trigger(
      widget.goId,
      () => Navigator.pop(context, _field.text),
    );
    return TomAlertDialog(
      tomId: widget.dialogId,
      params: widget.params,
      content: SizedBox(
        width: 420,
        child: TomTextField(
          tomId: widget.fieldId,
          key: widget.fieldKey,
          controller: _field,
          autofocus: true,
          decoration: const InputDecoration(),
          onSubmitted: (_) => go(),
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _actions.trigger(
            'common.cancelButton',
            () => Navigator.pop(context),
          ),
        ),
        TomFilledButton(tomId: widget.goId, key: widget.goKey, onPressed: go),
      ],
    );
  }
}

/// **[D]** The next version's pinned state (`<sha256>[ folder:<sha256>]`,
/// as `tsm release sign` or `sha256sum` gives it) or a pod's next image
/// digest (`sha256:<hex>`), approved ahead (protocol.md 7.3).
class TomSecretsNextVersionDialog extends TomStatefulWidget {
  /// The dialog.
  TomSecretsNextVersionDialog({super.key});

  @override
  State<TomSecretsNextVersionDialog> createState() => _NextVersionState();
}

class _NextVersionState extends TomState<TomSecretsNextVersionDialog> {
  final _hash = TextEditingController();

  static final _state = RegExp(r'^[0-9a-f]{64}( folder:[0-9a-f]{64})?$');
  static final _digest = RegExp(r'^sha256:[0-9a-f]{64}$');

  @override
  void dispose() {
    _hash.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final hash = _hash.text.trim().toLowerCase();
    final valid = _state.hasMatch(hash) || _digest.hasMatch(hash);
    return TomAlertDialog(
      tomId: 'grants.next.nextDialog',
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(tomId: 'grants.next.introText'),
            TomTextField(
              tomId: 'grants.next.hashField',
              key: const Key('tsm-grants-next-hash'),
              controller: _hash,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
            ),
            if (hash.isNotEmpty && !valid)
              TomText(
                tomId: 'grants.next.hashText',
                key: const Key('tsm-grants-next-invalid'),
              ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: () => Navigator.pop(context),
        ),
        TomFilledButton(
          tomId: 'grants.next.approveButton',
          key: const Key('tsm-grants-next-confirm'),
          onPressed: valid ? () => Navigator.pop(context, hash) : null,
        ),
      ],
    );
  }
}
