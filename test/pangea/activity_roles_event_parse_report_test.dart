import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_roles_event_widget.dart';
import 'get_test_client.dart';

/// A roles event the app cannot read still renders as nothing, but is
/// reported rather than dropped silently.
void main() {
  sqfliteFfiInit();

  late Client client;

  setUp(() async {
    client = await getTestClient();
    ErrorHandler.resetReportedOnceKeysForTest();
  });
  tearDown(() async {
    await client.dispose();
  });

  Event rolesEvent(Map<String, dynamic> content) => Event(
    content: content,
    type: 'pangea.activity_roles',
    eventId: '\$roles:example.com',
    senderId: '@user:example.com',
    originServerTs: DateTime.utc(2026, 1, 1),
    room: Room(id: '!session:example.com', client: client),
  );

  testWidgets('an unreadable roles map is reported and renders nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ActivityRolesEvent(event: rolesEvent({'roles': 'not a map'})),
      ),
    );

    expect(find.byType(SizedBox), findsOneWidget);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('activity-roles-event-parse'),
    );
  });

  testWidgets('an empty roles map is not a fault', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ActivityRolesEvent(
          event: rolesEvent({'roles': <String, dynamic>{}}),
        ),
      ),
    );

    expect(
      ErrorHandler.reportedOnceKeysForTest,
      isNot(contains('activity-roles-event-parse')),
    );
  });
}
