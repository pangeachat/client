import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';

/// A prompt waits for any open dialog (OpenDialogs), which sees only the
/// navigators that register a tracker: the router's root and the workspace
/// shell's own. A dialog or sheet opened on an untracked navigator would be
/// covered by the prompt.
void main() {
  test('the router root navigator reports open dialogs', () {
    expect(
      FluffyChatApp.router.routerDelegate.builder.observers.any(
        OpenDialogs.tracks,
      ),
      isTrue,
    );
  });

  test('every shell navigator reports open dialogs', () {
    Iterable<ShellRouteBase> shells(List<RouteBase> routes) sync* {
      for (final route in routes) {
        if (route is ShellRouteBase) yield route;
        yield* shells(route.routes);
      }
    }

    final all = shells(AppRoutes.routes).toList();
    expect(all, isNotEmpty);
    for (final shell in all) {
      expect(shell, isA<ShellRoute>());
      expect((shell as ShellRoute).observers?.any(OpenDialogs.tracks), isTrue);
    }
  });
}
