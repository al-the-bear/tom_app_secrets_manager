// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A text the state layer hands to a screen as a reference (i18n.md § 5):
/// the id of a `Message` element and its parameters, resolved under the
/// scope of the widget that shows it, never stored as a resolved string.
///
/// A literal runtime text (a message the service, another package or the
/// OS wrote, shown as it came, § 9) travels as a reference too, marked by
/// the empty id ([tomSecretsLiteral]), so one field holds either.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;

/// The `Message` element [id] (its `text`) with [params]; the empty id marks
/// a literal runtime text (`params['text']`, [tomSecretsLiteral]).
typedef TomSecretsTextRef = ({String id, Map<String, Object?> params});

/// [text] as a reference shown as it is: data, not a text of the resources.
TomSecretsTextRef tomSecretsLiteral(String text) =>
    (id: '', params: {'text': text});

/// Whether [ref] is a literal runtime text ([tomSecretsLiteral]).
bool tomSecretsIsLiteral(TomSecretsTextRef ref) => ref.id.isEmpty;

/// [ref] rendered under the current scope (call it in a widget's
/// `buildContent`), or under [texts]' scope; a literal as it is. A parameter
/// that is a text reference itself (a refusal inside a sentence, an age) is
/// rendered first, under the same scope.
String tomSecretsText(TomSecretsTextRef ref, [TomTexts? texts]) {
  if (tomSecretsIsLiteral(ref)) return ref.params['text']! as String;
  final t = texts ?? TomTexts();
  return t.text(
    '${ref.id}.text',
    params: {
      for (final MapEntry(:key, :value) in ref.params.entries)
        key: _rendered(value, t),
    },
  );
}

Object? _rendered(Object? value, TomTexts texts) => switch (value) {
  final TomSecretsTextRef ref => tomSecretsText(ref, texts),
  List<Object?> list => [for (final v in list) _rendered(v, texts)],
  _ => value,
};
