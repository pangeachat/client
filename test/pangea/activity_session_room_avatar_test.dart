// #9874 — a session room's avatar is what its Chats row and its push
// notifications show, and it is written once, in createRoom's initial state.
// A video-led activity has no image block, so the launch used to write the
// generic placeholder; it writes the video's poster frame instead. An activity
// with an image keeps that image.

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_block.dart';
import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'launch_activity_session_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  const youtubeLead = ActivityMediaBlock(
    blockType: 'youtube',
    url: 'https://youtu.be/dQw4w9WgXcQ',
  );
  const youtubePoster = 'https://img.youtube.com/vi/dQw4w9WgXcQ/mqdefault.jpg';
  const sceneImage = 'https://content.pangea.chat/scene.jpg';

  ActivityPlanModel plan(List<ActivityMediaBlock> media) => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: 'jobs',
      mode: 'Roleplay',
      objective: 'introduce yourself',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'en',
      targetLanguage: 'de',
      numberOfParticipants: 2,
    ),
    title: 'Speed-Dating Interview',
    learningObjective: 'lo',
    instructions: 'i',
    vocab: const [],
    activityId: 'act-1',
    roles: const {},
    media: media,
  );

  /// The url of the one `m.room.avatar` the launch sent with createRoom.
  String avatarSentAtCreation() {
    final avatars = LaunchActivitySessionHarness.initialState().where(
      (e) => e['type'] == EventTypes.RoomAvatar,
    );
    expect(avatars, hasLength(1), reason: 'the avatar is set at creation');
    return (avatars.single['content'] as Map)['url'] as String;
  }

  setUp(() async {
    client = await LaunchActivitySessionHarness.readyClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  test('a video-led session wears the video\'s poster frame', () async {
    await client.launchActivitySession(plan(const [youtubeLead]), null);

    expect(avatarSentAtCreation(), youtubePoster);
  });

  test('a session of an activity with an image wears that image', () async {
    await client.launchActivitySession(
      plan(const [
        youtubeLead,
        ActivityMediaBlock(blockType: 'image', resolvedUrl: sceneImage),
      ]),
      null,
    );

    expect(avatarSentAtCreation(), sceneImage);
  });
}
