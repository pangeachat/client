import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/chat_details/participant_card.dart';
import 'package:fluffychat/routes/chat/chat_details/room_participants_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';
import 'settle_participants.dart';

class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

/// A chat's member list says who is in the chat and ranks nobody: admins come
/// first, whatever anyone's level, and no avatar wears a medal ring.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const viewer = '@test:fakeServer.notExisting';
  const beginner = '@beginner:fakeServer.notExisting';
  const expert = '@expert:fakeServer.notExisting';
  const invitee = '@invitee:fakeServer.notExisting';
  const knocker = '@knocker:fakeServer.notExisting';

  testWidgets('a chat\'s member list is not ranked by level', (tester) async {
    final tempDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('room_participants'),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (methodCall) async => tempDir!.path,
    );
    await tester.runAsync(() => GetStorage.init('env_override'));
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:example.org',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final client = (await tester.runAsync(getTestClient))!;
    addTearDown(client.dispose);

    AnalyticsProfileModel level(int level) => AnalyticsProfileModel(
      baseLanguage: 'en',
      targetLanguage: 'es',
      languageAnalytics: {'es': LanguageAnalyticsProfileEntry(level, 0)},
    );
    MatrixState.pangeaController = FakePangeaController(
      analyticsProfiles: {
        viewer: level(7),
        beginner: level(2),
        expert: level(16),
      },
    );

    final room = Room(
      id: '!chat:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
      summary: RoomSummary.fromJson({
        'm.joined_member_count': 3,
        'm.invited_member_count': 1,
        'm.heroes': <String>[],
      }),
    );
    void setState(String type, Map<String, Object?> content, String stateKey) =>
        room.setState(
          Event(
            type: type,
            content: content,
            stateKey: stateKey,
            senderId: viewer,
            eventId: '\$$type$stateKey',
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
    setState(EventTypes.RoomCreate, {}, '');
    setState(EventTypes.RoomPowerLevels, {
      ...RoomDefaults.defaultPowerLevelsContent(),
      'users': {viewer: SpaceConstants.powerLevelOfAdmin},
    }, '');
    for (final (id, membership) in [
      (knocker, 'knock'),
      (invitee, 'invite'),
      (expert, 'join'),
      (beginner, 'join'),
      (viewer, 'join'),
    ]) {
      setState(EventTypes.RoomMember, {'membership': membership}, id);
    }
    cacheMemberPresence(room);

    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: RoomParticipantsSection(room: room)),
        ),
      ),
    );
    await settle(tester, find.byType(ParticipantCard));

    expect(
      tester
          .widgetList<ParticipantCard>(find.byType(ParticipantCard))
          .map((card) => card.user.id),
      [viewer, beginner, expert, invitee, knocker],
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).gradient != null,
      ),
      findsNothing,
    );
  });
}
