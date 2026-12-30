import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';

/// Which address changes rebuild a left panel on a wide screen: the panel keeps
/// its page for as long as its key is the same.
void main() {
  PanelToken activityIn(String location) =>
      parseOpenPanels(Uri.parse(location)).left.single;

  final opened = WorkspaceNav.openActivity(Uri.parse('/'), 'cafe');
  final openedKey = leftPanelKey(activityIn(opened));

  test('an activity keeps its panel as it starts and as its session opens', () {
    final started = WorkspaceNav.openActivity(
      Uri.parse(opened),
      'cafe',
      launch: true,
    );
    final session = WorkspaceNav.openActivitySession(
      Uri.parse(opened),
      'cafe',
      '!session:example.com',
    );

    expect(activityIn(started), isNot(activityIn(opened)));
    expect(leftPanelKey(activityIn(started)), openedKey);
    expect(leftPanelKey(activityIn(session)), openedKey);
  });

  test('another activity gets a panel of its own', () {
    final other = WorkspaceNav.openActivity(Uri.parse(opened), 'market');

    expect(leftPanelKey(activityIn(other)), isNot(openedKey));
  });
}
