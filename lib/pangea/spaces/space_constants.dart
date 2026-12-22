import 'package:fluffychat/config/app_config.dart';

class SpaceConstants {
  static const powerLevelOfAdmin = 100;

  /// A course's owner: whoever created it. Above the admins, so only an owner
  /// can demote or remove an admin, or make someone an owner; the server
  /// enforces both. Every admin check is `>= powerLevelOfAdmin`, so an owner
  /// is an admin everywhere.
  static const powerLevelOfOwner = 150;
  static const powerLevelOfModerator = 50;
  static const String classCode = 'classcode';
  static const String introductionChatAlias = 'introductionChat';
  static const String announcementsChatAlias = 'announcementsChat';

  static List<String> introChatIcons = [
    '${AppConfig.assetsBaseURL}/Introduction_1.jpg',
    '${AppConfig.assetsBaseURL}/Introduction_2.png',
    '${AppConfig.assetsBaseURL}/Introduction_3.jpg',
  ];

  static List<String> announcementChatIcons = [
    '${AppConfig.assetsBaseURL}/Announment_1.png',
    '${AppConfig.assetsBaseURL}/Announment_2.png',
    '${AppConfig.assetsBaseURL}/Announcement_3.jpg',
  ];

  static List<String> publicSpaceIcons = [
    '${AppConfig.assetsBaseURL}/Space+template+1.png',
    '${AppConfig.assetsBaseURL}/Space+template+2.png',
    '${AppConfig.assetsBaseURL}/Space+template+3.png',
    '${AppConfig.assetsBaseURL}/Space+template+4.png',
    '${AppConfig.assetsBaseURL}/Space+template+5.png',
    '${AppConfig.assetsBaseURL}/Space+template+6.png',
  ];

  static const String sideBearFileName = "Bear_Find_your_people.png";
}
