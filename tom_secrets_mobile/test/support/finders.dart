import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The [T] at or below [finder]: the Flutter widget a Tom component that
/// carries the finder's key builds (`TomTextField` builds a `TextField`), or
/// the widget itself where it is one.
Finder inner<T extends Widget>(Finder finder) => find
    .descendant(of: finder, matching: find.byType(T), matchRoot: true)
    .first;
