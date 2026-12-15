// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A text the state layer hands to a screen as a reference (i18n.md § 5):
/// the id of a `Message` element and its parameters, resolved under the
/// scope of the widget that shows it, never stored as a resolved string.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;

/// The `Message` element [id] (its `text`) with [params].
typedef TomSecretsTextRef = ({String id, Map<String, Object?> params});

/// [ref] rendered under the current scope (call it in a widget's
/// `buildContent`), or under [texts]' scope.
String tomSecretsText(TomSecretsTextRef ref, [TomTexts? texts]) =>
    (texts ?? TomTexts()).text('${ref.id}.text', params: ref.params);
