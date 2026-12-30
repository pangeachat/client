import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

/// The showing snackbar's own surface: its fill and outline.
Material snackBarSurface(WidgetTester tester) => tester.widget<Material>(
  find
      .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
      .first,
);

/// The colour [target] (a text or an icon) is drawn in, after every inherited
/// style is applied.
Color drawnColor(WidgetTester tester, Finder target) => tester
    .renderObject<RenderParagraph>(
      find.descendant(of: target, matching: find.byType(RichText)).first,
    )
    .text
    .style!
    .color!;

/// [finder], inside the showing snackbar.
Finder inSnackBar(Finder finder) =>
    find.descendant(of: find.byType(SnackBar), matching: finder);
