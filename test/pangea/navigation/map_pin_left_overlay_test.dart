import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/widgets/layouts/panel_allocator.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';

/// The map's cards and mid pins keep clear of an open left panel's whole
/// column, but not of the rail's column: the rail is a short bar that marks
/// its own box, so they may sit on the open map below it (#10319).
void main() {
  const rail = WorkspaceShell.railGutter;

  WorkspaceLayout layout({List<PanelTypesEnum> left = const []}) =>
      PanelAllocator.allocate(
        viewport: 1600,
        isColumnMode: true,
        left: left.map((t) => t.def).toList(),
        right: const [],
        clusterGutter: WorkspaceShell.clusterGutter,
        railWidth: rail,
      );

  test('with only the rail at the left, pins keep clear of no column', () {
    final l = layout();
    expect(l.mapLeftOverlay, rail, reason: 'the camera still clears the rail');
    expect(
      mapPinLeftOverlayFor(
        layout: l,
        mapLeftOverlay: l.mapLeftOverlay,
        courseBarShown: false,
      ),
      0,
    );
  });

  test('with a left panel open, pins keep clear of its whole column', () {
    final l = layout(left: [PanelTypesEnum.room]);
    expect(l.mapLeftOverlay, greaterThan(rail));
    expect(
      mapPinLeftOverlayFor(
        layout: l,
        mapLeftOverlay: l.mapLeftOverlay,
        courseBarShown: false,
      ),
      l.mapLeftOverlay,
    );
  });

  test('a course resting as its context bar is not an open panel', () {
    // The shell keeps the rail as the camera's left overlay here, and the map
    // covers the bar's own footprint (#9291).
    final l = layout(left: [PanelTypesEnum.course]);
    expect(
      mapPinLeftOverlayFor(
        layout: l,
        mapLeftOverlay: rail,
        courseBarShown: true,
      ),
      0,
    );
  });
}
