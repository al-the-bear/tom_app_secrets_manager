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

/// The `Message` element [id] with [params]: how code names a text it hands
/// on (the coverage check of i18n.md § 7 finds the id and compares the
/// parameters with the text's placeholders).
TomSecretsTextRef tomSecretsRef(
  String id, {
  Map<String, Object?> params = const {},
}) => (id: id, params: params);

/// [id], an element id a function answers for data (a `switch` over a
/// kind, a setting key): the marker the coverage check of i18n.md § 7
/// finds the literal ids by.
String tomSecretsId(String id) => id;

/// [text] as a reference shown as it is: data, not a text of the resources.
TomSecretsTextRef tomSecretsLiteral(String text) =>
    (id: '', params: {'text': text});

/// Whether [ref] is a literal runtime text ([tomSecretsLiteral]).
bool tomSecretsIsLiteral(TomSecretsTextRef ref) => ref.id.isEmpty;

/// [ref] rendered under the current scope (call it in a widget's
/// `buildContent`), or under [texts]' scope; a literal as it is. A parameter
/// that is a text reference itself (a refusal inside a sentence, an age),
/// also inside a list or map, is rendered first, under the same scope.
String tomSecretsText(TomSecretsTextRef ref, [TomTexts? texts]) {
  if (tomSecretsIsLiteral(ref)) return ref.params['text']! as String;
  final t = texts ?? TomTexts();
  // The element's `text`: the id came through a carrier where the
  // reference was made (`tomSecretsRef`).
  final path = '${ref.id}.text';
  return t.text(
    path,
    params: {
      for (final MapEntry(:key, :value) in ref.params.entries)
        key: _rendered(value, t),
    },
  );
}

Object? _rendered(Object? value, TomTexts texts) => switch (value) {
  final TomSecretsTextRef ref => tomSecretsText(ref, texts),
  List<Object?> list => [for (final v in list) _rendered(v, texts)],
  Map<String, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries)
      key: _rendered(value, texts),
  },
  _ => value,
};
