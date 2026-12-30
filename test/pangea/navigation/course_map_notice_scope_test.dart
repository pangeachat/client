import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';

/// #10372: where the phone's bottom box carries a course map's empty-view
/// card. The world map's card rides its search bar; a course's map has no
/// search bar, so the shell mounts the card by itself there. Drives the
/// production predicate ([showsCourseMapNotice] in `workspace_shell.dart`);
/// that the card then draws only while the sheet rests at its peek is pinned
/// in `mobile_nav_widget_test.dart`.
void main() {
  const course = '!course-a:example.org';

  test('over the course\'s own sheet', () {
    expect(
      showsCourseMapNotice(
        cavityToken: const CoursePanelToken(),
        activeSpaceId: course,
      ),
      isTrue,
    );
  });

  test('over the bare map of a course', () {
    expect(
      showsCourseMapNotice(cavityToken: null, activeSpaceId: course),
      isTrue,
    );
  });

  test('not over another sheet opened from the course', () {
    // The Chats list is not about the map.
    expect(
      showsCourseMapNotice(
        cavityToken: const ChatsPanelToken(),
        activeSpaceId: course,
      ),
      isFalse,
    );
  });

  test('not on the world map, whose search bar carries the card', () {
    expect(
      showsCourseMapNotice(cavityToken: null, activeSpaceId: null),
      isFalse,
    );
  });
}
