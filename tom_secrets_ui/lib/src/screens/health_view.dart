// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Health screen (part-app, part-password-manager): weak, reused, old,
/// expiring and breached entries and short keys of the open vaults, each
/// one click from its entry; the breach check's state with Check now and
/// its switch (DP-39); the age after which a password counts as old.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/health.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart' show TomSecretsSpacing;

/// The ages a password may count as old after.
const List<Duration> tomSecretsOldAfterChoices = [
  Duration(days: 182),
  Duration(days: 365),
  Duration(days: 730),
  Duration(days: 1095),
];

/// The option of the age [days] in the Old after select: one of
/// [tomSecretsOldAfterChoices], else the number of days.
TomDropdownMenuItem<int> _oldAfterOption(int days) => switch (days) {
  182 => TomDropdownMenuItem(
    tomId: 'health.filters.sixMonthsOption',
    value: days,
    child: TomText(tomId: 'health.filters.sixMonthsOption'),
  ),
  365 => TomDropdownMenuItem(
    tomId: 'health.filters.oneYearOption',
    value: days,
    child: TomText(tomId: 'health.filters.oneYearOption'),
  ),
  730 => TomDropdownMenuItem(
    tomId: 'health.filters.twoYearsOption',
    value: days,
    child: TomText(tomId: 'health.filters.twoYearsOption'),
  ),
  1095 => TomDropdownMenuItem(
    tomId: 'health.filters.threeYearsOption',
    value: days,
    child: TomText(tomId: 'health.filters.threeYearsOption'),
  ),
  _ => TomDropdownMenuItem(
    tomId: 'health.filters.daysOption',
    params: {'days': days},
    value: days,
    child: TomText(tomId: 'health.filters.daysOption', params: {'days': days}),
  ),
};

/// The Health screen; [onOpen] shows an entry (default: selects it).
class TomSecretsHealthView extends TomStatefulWidget {
  /// The screen.
  TomSecretsHealthView({super.key, this.onOpen});

  /// Shows the entry [ref].
  final void Function(TomSecretsEntryRef ref)? onOpen;

  @override
  State<TomSecretsHealthView> createState() => _TomSecretsHealthViewState();
}

class _TomSecretsHealthViewState extends TomState<TomSecretsHealthView> {
  String? _store;

  @override
  Widget buildContent(BuildContext context) {
    final health = context.watch<TomSecretsHealth>();
    final session = context.watch<TomSecretsSession>();
    final theme = Theme.of(context);
    final report = health.report;
    final stores = session.vaults.map((v) => v.store).toList()..sort();
    final store = stores.contains(_store) ? _store : null;
    final findings = [
      for (final f in report.findings)
        if (store == null || f.store == store) f,
    ];
    return ListView(
      key: const Key('tsm-health'),
      padding: EdgeInsets.fromLTRB(
        TomSecretsSpacing.l,
        TomSecretsSpacing.m,
        TomSecretsSpacing.l,
        TomSecretsSpacing.xl,
      ),
      children: [
        Row(
          children: [
            Icon(
              Icons.health_and_safety_outlined,
              color: theme.colorScheme.primary,
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomText(
              tomId: 'health.header.titleText',
              style: theme.textTheme.titleMedium,
            ),
            SizedBox(width: TomSecretsSpacing.s),
            Expanded(
              child: Text(
                TomTexts().count(
                  'health.header.checkedMessage',
                  report.checkedPasswords,
                ),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.s),
        _BreachCard(health: health),
        SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (stores.length > 1)
              TomDropdownButton<String?>(
                itemHeight: kMinInteractiveDimension,
                tomId: 'health.filters.storeSelect',
                key: const Key('tsm-health-store'),
                value: store,
                items: [
                  TomDropdownMenuItem(
                    tomId: 'health.filters.allVaultsOption',
                    value: null,
                    child: TomText(tomId: 'health.filters.allVaultsOption'),
                  ),
                  // The vaults' names (data).
                  for (final s in stores)
                    DropdownMenuItem(value: s, child: Text(s)),
                ],
                onChanged: (s) => setState(() => _store = s),
              ),
            TomText(tomId: 'health.filters.oldAfterText'),
            TomDropdownButton<int>(
              itemHeight: kMinInteractiveDimension,
              tomId: 'health.filters.oldAfterSelect',
              key: const Key('tsm-health-old-after'),
              value: health.oldAfter.inDays,
              items: [
                for (final age in tomSecretsOldAfterChoices)
                  _oldAfterOption(age.inDays),
                if (!tomSecretsOldAfterChoices.any(
                  (c) => c.inDays == health.oldAfter.inDays,
                ))
                  _oldAfterOption(health.oldAfter.inDays),
              ],
              onChanged: (days) {
                if (days != null) {
                  unawaited(health.setOldAfter(Duration(days: days)));
                }
              },
            ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (session.vaults.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xl),
            child: TomText(
              tomId: 'health.list.noVaultText',
              textAlign: TextAlign.center,
            ),
          )
        else if (findings.isEmpty)
          Padding(
            key: const Key('tsm-health-healthy'),
            padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xl),
            child: TomText(
              tomId: 'health.list.healthyText',
              textAlign: TextAlign.center,
            ),
          )
        else
          for (final issue in TomSecretsHealthIssue.values)
            if (findings.where((f) => f.issue == issue).toList() case final list
                when list.isNotEmpty)
              _IssueSection(
                issue: issue,
                findings: list,
                onOpen: (ref) =>
                    (widget.onOpen ?? (r) => session.selectedEntry = r)(ref),
              ),
      ],
    );
  }
}

/// The breach check's state, Check now and its switch.
class _BreachCard extends TomStatelessWidget {
  _BreachCard({required this.health});

  final TomSecretsHealth health;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final theme = Theme.of(context);
    final last = health.lastFullRun;
    final run = health.lastRun;
    final style = theme.textTheme.bodySmall;
    final lines = <Widget>[
      if (!health.breachEnabled)
        TomText(tomId: 'health.breach.offText', style: style)
      else ...[
        TomText(tomId: 'health.breach.howText', style: style),
        if (last != null)
          TomText(
            tomId: 'health.breach.allCheckedText',
            params: {'date': last.toLocal().toString().substring(0, 16)},
            style: style,
          ),
        // What the last run found (`health.breachRun.summaryMessage`).
        if (run != null) Text(tomSecretsText(run.summary), style: style),
        if (health.lastError case final error?)
          TomText(
            tomId: 'health.breach.failedText',
            params: {'error': error},
            style: style,
          ),
      ],
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TomText(
                    tomId: 'health.breach.titleText',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (health.running)
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (health.breachEnabled)
                  TomTextButton(
                    tomId: 'health.breach.checkNowButton',
                    key: const Key('tsm-health-check-now'),
                    onPressed: actions.trigger(
                      'health.breach.checkNowButton',
                      () => health.runNow(full: true),
                    ),
                  ),
                SizedBox(width: TomSecretsSpacing.s),
                TomSwitch(
                  tomId: 'health.breach.breachSwitch',
                  key: const Key('tsm-health-breach-switch'),
                  value: health.breachEnabled,
                  onChanged: (on) => unawaited(health.setBreachEnabled(on)),
                ),
              ],
            ),
            for (final line in lines)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
                child: line,
              ),
          ],
        ),
      ),
    );
  }
}

class _IssueSection extends TomStatelessWidget {
  _IssueSection({
    required this.issue,
    required this.findings,
    required this.onOpen,
  });

  final TomSecretsHealthIssue issue;
  final List<TomSecretsHealthFinding> findings;
  final void Function(TomSecretsEntryRef ref) onOpen;

  /// The heading of the [issue]'s findings, [count] of them.
  static Widget _title(
    TomSecretsHealthIssue issue,
    int count,
    TextStyle? style,
  ) {
    final params = {'count': count};
    return switch (issue) {
      TomSecretsHealthIssue.weak => TomText(
        tomId: 'health.issues.weakTitleText',
        params: params,
        style: style,
      ),
      TomSecretsHealthIssue.reused => TomText(
        tomId: 'health.issues.reusedTitleText',
        params: params,
        style: style,
      ),
      TomSecretsHealthIssue.old => TomText(
        tomId: 'health.issues.oldTitleText',
        params: params,
        style: style,
      ),
      TomSecretsHealthIssue.expiring => TomText(
        tomId: 'health.issues.expiringTitleText',
        params: params,
        style: style,
      ),
      TomSecretsHealthIssue.maxAge => TomText(
        tomId: 'health.issues.maxAgeTitleText',
        params: params,
        style: style,
      ),
      TomSecretsHealthIssue.shortKey => TomText(
        tomId: 'health.issues.shortKeyTitleText',
        params: params,
        style: style,
      ),
      TomSecretsHealthIssue.breached => TomText(
        tomId: 'health.issues.breachedTitleText',
        params: params,
        style: style,
      ),
    };
  }

  /// What the [issue] means.
  static Widget _explain(TomSecretsHealthIssue issue, TextStyle? style) =>
      switch (issue) {
        TomSecretsHealthIssue.weak => TomText(
          tomId: 'health.issues.weakExplanationText',
          style: style,
        ),
        TomSecretsHealthIssue.reused => TomText(
          tomId: 'health.issues.reusedExplanationText',
          style: style,
        ),
        TomSecretsHealthIssue.old => TomText(
          tomId: 'health.issues.oldExplanationText',
          style: style,
        ),
        TomSecretsHealthIssue.expiring => TomText(
          tomId: 'health.issues.expiringExplanationText',
          style: style,
        ),
        TomSecretsHealthIssue.maxAge => TomText(
          tomId: 'health.issues.maxAgeExplanationText',
          style: style,
        ),
        TomSecretsHealthIssue.shortKey => TomText(
          tomId: 'health.issues.shortKeyExplanationText',
          style: style,
        ),
        TomSecretsHealthIssue.breached => TomText(
          tomId: 'health.issues.breachedExplanationText',
          style: style,
        ),
      };

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final theme = Theme.of(context);
    final health = context.read<TomSecretsHealth>();
    return Padding(
      key: Key('tsm-health-${issue.name}'),
      padding: EdgeInsets.only(top: TomSecretsSpacing.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(issue, findings.length, theme.textTheme.titleSmall),
          _explain(issue, theme.textTheme.bodySmall),
          for (final f in findings)
            TomListTile(
              tomId: 'health.issues.entryTile',
              params: {
                'title': f.entry.label,
                'store': f.store,
                // Why it is flagged, as tom_secrets_core words it (data).
                'detail': f.detail,
              },
              key: Key(
                'tsm-health-${issue.name}-${f.store}-${tomSecretsUuidHex(f.entry.uuid)}',
              ),
              dense: true,
              leading: const Icon(Icons.key_outlined),
              trailing: issue == TomSecretsHealthIssue.breached
                  ? TomTextButton(
                      tomId: 'health.issues.excludeButton',
                      key: Key(
                        'tsm-health-exclude-${tomSecretsUuidHex(f.entry.uuid)}',
                      ),
                      onPressed: actions.trigger(
                        'health.issues.excludeButton',
                        () => health.setExcluded(
                          TomSecretsEntryRef(f.store, f.entry.uuid),
                          true,
                        ),
                      ),
                    )
                  : null,
              onTap: actions.trigger(
                'health.issues.entryTile',
                () => onOpen(TomSecretsEntryRef(f.store, f.entry.uuid)),
              ),
            ),
        ],
      ),
    );
  }
}
