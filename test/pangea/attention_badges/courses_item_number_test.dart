import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/attention_badges/course_number_badge.dart';
import 'package:fluffychat/features/attention_badges/course_number_builder.dart';
import 'package:fluffychat/l10n/l10n.dart';
import '../get_test_client.dart';

/// #10323 — an icon that stands for several courses, as the phone bar's
/// Courses item does, carries the sum of their numbers and reads it with its
/// own name.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUp(() async => client = await getTestClient());
  tearDown(() async => client.dispose());

  /// A course the learner is invited to: its number is 1, with nothing to
  /// read from the device's store.
  Room invitedCourse(String id) {
    final room = Room(id: id, client: client, membership: Membership.invite);
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
        stateKey: '',
        senderId: client.userID!,
      ),
    );
    client.rooms.add(room);
    return room;
  }

  testWidgets('shows the sum, read as one node with the button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final courses = [invitedCourse('!one:x'), invitedCourse('!two:x')];

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Center(
            child: MergeSemantics(
              child: CourseNumberBuilder(
                client: client,
                courses: courses,
                builder: (context, number) => CourseNumberBadge(
                  number: number,
                  child: IconButton(
                    tooltip: 'Courses',
                    onPressed: () {},
                    icon: const Icon(Icons.map_outlined),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The badge fades in, and is silent until it has.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('2'), findsOneWidget);
    final l10n = L10n.of(tester.element(find.byType(CourseNumberBadge)));
    final node = tester
        .getSemantics(find.byType(MergeSemantics))
        .getSemanticsData();
    expect(node.label, contains(l10n.courseNumberLabel('2')));
    expect(node.tooltip, 'Courses');
    expect(node.flagsCollection.isButton, isTrue);

    // Unmount, so the store stops watching before the client goes.
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });
}
