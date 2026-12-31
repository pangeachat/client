/// The content keys of a support chat's messages. The Synapse module and the
/// choreographer read and write the same names (pangeachat/.github#1197,
/// "Shared contract"), so a change here is a cross-repo change.
abstract class SupportEventKeys {
  /// On a report the user sent: the details of what they were looking at.
  static const String report = 'chat.pangea.support_report';

  /// On a message that asks for a person instead of the support bot.
  static const String requestPerson = 'chat.pangea.support_request_person';

  /// On every message the support bot wrote. One from the Support account
  /// without it was written by a person.
  static const String supportBot = 'chat.pangea.support_bot';

  /// On an answer that handed the chat to the team.
  static const String escalated = 'chat.pangea.support_escalated';

  /// On an answer that opens a screen: the screen's analytics name. The path
  /// itself rides `pangea.destination.path`.
  static const String screen = 'chat.pangea.support_screen';
}
