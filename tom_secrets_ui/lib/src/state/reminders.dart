// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The key reminders in the app (part-key-rotation, Reminders): the keys the
/// service reports due (`status.expiring`, `key_expiry`), a snooze per key
/// that lasts until its next reminder step, and the once-a-day notification.
/// The service decides what is due; the app only shows it.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;

import '../ports/desktop_ports.dart';
import 'clients.dart' show tomSecretsReminderStep;
import 'service_connection.dart';
import 'text_ref.dart';

/// The device preference keys of the reminders.
abstract final class TomSecretsReminderKeys {
  /// The snoozed keys: a JSON object of key → the step it was snoozed at.
  static const snoozed = 'reminders.snoozed';

  /// The day (`yyyy-mm-dd`) the last reminder notification was shown.
  static const notifiedOn = 'reminders.notifiedOn';

  /// The day (`yyyy-mm-dd`) the last notification of the secrets' ages
  /// was shown (once a week, tsm_vuln28).
  static const ageNotifiedOn = 'reminders.ageNotifiedOn';
}

/// A key due a reminder, as the service reported it.
final class TomSecretsDueKey {
  const TomSecretsDueKey._(this.key, this.daysLeft);

  /// From an `expiring` item or a `key_expiry` event.
  static TomSecretsDueKey? of(Map<String, Object?> wire) {
    final key = wire['key'];
    if (key is! String) return null;
    final days = wire['daysLeft'];
    return TomSecretsDueKey._(key, days is int ? days : 0);
  }

  /// Its id (`github-token:<owner>/<repository>`, `vault-keys:<vault>`, …).
  final String key;

  /// Whole days left (negative once expired).
  final int daysLeft;

  /// The key in a few words, with when it is due (the section
  /// `reminders`, shown by the shell's banner and the notification).
  TomSecretsTextRef get label {
    final subject = key.contains(':')
        ? key.substring(key.indexOf(':') + 1)
        : key;
    final when = tomSecretsRef(
      'reminders.whenMessage',
      params: {
        'days': daysLeft,
        'expired': daysLeft < 0,
        'today': daysLeft == 0,
      },
    );
    return switch (key.split(':').first) {
      'github-token' => tomSecretsRef(
        'reminders.gitHubTokenMessage',
        params: {'subject': subject, 'when': when},
      ),
      'server-token' => tomSecretsRef(
        'reminders.serverTokenMessage',
        params: {'subject': subject, 'when': when},
      ),
      'vault-keys' => tomSecretsRef(
        'reminders.vaultKeysMessage',
        params: {'subject': subject, 'when': when},
      ),
      'approver-key' => tomSecretsRef(
        'reminders.approverKeyMessage',
        params: {'subject': subject, 'when': when},
      ),
      'link-key' => tomSecretsRef(
        'reminders.linkKeyMessage',
        params: {'subject': subject, 'when': when},
      ),
      'secret-age' => tomSecretsRef(
        'reminders.secretAgeMessage',
        params: {'subject': subject, 'when': when},
      ),
      _ => tomSecretsRef(
        'reminders.otherKeyMessage',
        params: {'key': key, 'when': when},
      ),
    };
  }

  /// Whether it is a system secret's maximum age (tsm_vuln28), reminded of
  /// once a week.
  bool get isSecretAge => key.startsWith('secret-age:');

  /// Its reminder step now.
  String get step =>
      tomSecretsReminderStep(daysLeft, DateTime.now(), weekly: isSecretAge);
}

/// The reminders of [connection] with the snoozes kept in [preferences].
final class TomSecretsReminders {
  /// Reminders over [connection] and [preferences].
  const TomSecretsReminders(this.connection, this.preferences);

  /// The connection whose `expiringKeys` say what is due.
  final TomSecretsServiceConnection connection;

  /// Where the snoozes and the last notification day are kept.
  final TomSecretsPreferences preferences;

  Map<String, String> get _snoozed {
    final text = preferences.read(TomSecretsReminderKeys.snoozed);
    if (text == null) return {};
    try {
      return (jsonDecode(text) as Map).cast<String, String>();
    } on FormatException {
      return {};
    }
  }

  /// Every key due now, soonest first.
  List<TomSecretsDueKey> get due =>
      [for (final e in connection.expiringKeys.values) ?TomSecretsDueKey.of(e)]
        ..sort((a, b) => a.daysLeft.compareTo(b.daysLeft));

  /// The keys due and not snoozed at their current step.
  List<TomSecretsDueKey> get shown {
    final snoozed = _snoozed;
    return [
      for (final k in due)
        if (snoozed[k.key] != k.step) k,
    ];
  }

  /// Snoozes [keys] until their next step.
  Future<void> snooze(Iterable<TomSecretsDueKey> keys) async {
    final snoozed = _snoozed;
    final dueNow = {for (final k in due) k.key};
    snoozed.removeWhere((key, _) => !dueNow.contains(key));
    for (final k in keys) {
      snoozed[k.key] = k.step;
    }
    await preferences.write(
      TomSecretsReminderKeys.snoozed,
      jsonEncode(snoozed),
    );
  }

  /// Shows the day's notification through [notifier] when a key is due and
  /// none was shown today (part-key-rotation: once a day while a reminder is
  /// due and the app runs), and the week's for the system secrets past or
  /// near their maximum age (tsm_vuln28: once a week); [onClick] runs on its
  /// click. The texts are the section `notifications`, read with [texts]
  /// (constructed in the scope of the app that notifies). Answers whether
  /// it notified.
  Future<bool> notifyDaily(
    TomSecretsNotifier notifier, {
    required DateTime now,
    required TomTexts texts,
    void Function()? onClick,
  }) async {
    final keys = [
      for (final k in due)
        if (!k.isSecretAge) k,
    ];
    final ages = [
      for (final k in due)
        if (k.isSecretAge) k,
    ];
    final today = now.toIso8601String().substring(0, 10);
    var notified = false;
    if (keys.isNotEmpty &&
        preferences.read(TomSecretsReminderKeys.notifiedOn) != today) {
      await preferences.write(TomSecretsReminderKeys.notifiedOn, today);
      await notifier.notify(
        title: texts.count('notifications.keysDueTitleMessage', keys.length),
        body: texts.text(
          'notifications.keysDueMessage.text',
          params: {
            'keys': [
              for (final k in keys.take(3)) tomSecretsText(k.label, texts),
            ],
            'more': keys.length > 3,
          },
        ),
        onClick: onClick,
      );
      notified = true;
    }
    final last = DateTime.tryParse(
      preferences.read(TomSecretsReminderKeys.ageNotifiedOn) ?? '',
    );
    final weekDue =
        last == null ||
        DateTime.parse(today).difference(last) >= const Duration(days: 7);
    if (ages.isNotEmpty && weekDue) {
      await preferences.write(TomSecretsReminderKeys.ageNotifiedOn, today);
      await notifier.notify(
        title: texts.count('notifications.secretsDueTitleMessage', ages.length),
        body: texts.text(
          'notifications.secretsDueMessage.text',
          params: {
            'keys': [
              for (final k in ages.take(3)) tomSecretsText(k.label, texts),
            ],
            'more': ages.length > 3,
          },
        ),
        onClick: onClick,
      );
      notified = true;
    }
    return notified;
  }
}
