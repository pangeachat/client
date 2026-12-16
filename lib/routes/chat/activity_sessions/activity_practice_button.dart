import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/course_language_scope.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/start_practice.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_popup.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The end card's way into practising the session's words (#10060), shown to a
/// subscriber once the session has saved (practice-exercises.instructions.md,
/// "Session practice"). A session in another language offers the switch first;
/// one in the learner's base language, which can't be switched to, has no
/// button.
class ActivityPracticeButton extends StatelessWidget {
  final Room room;

  const ActivityPracticeButton({required this.room, super.key});

  void _practice(BuildContext context) =>
      startPractice(context, ConstructTypeEnum.vocab, activityRoomId: room.id);

  void _offerSwitch(
    BuildContext context,
    LanguageModel language,
    String targetId,
  ) => LanguageMismatchPopup.show(
    context: context,
    targetId: targetId,
    message: L10n.of(context).languageMismatchDesc,
    targetLanguage: language,
    onConfirm: () => WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) _practice(context);
    }),
  );

  @override
  Widget build(BuildContext context) => StreamBuilder(
    // The learner can switch language while the end card is on screen.
    stream: MatrixState.pangeaController.userController.languageStream.stream,
    builder: (context, _) => StreamBuilder(
      // The save lands while the end card is on screen.
      stream: room.client.onRoomState.stream.where(
        (update) =>
            update.roomId == room.id &&
            update.state.type == PangeaEventTypes.activityRole,
      ),
      builder: (context, _) {
        if (!room.hasArchivedActivity) return const SizedBox.shrink();

        final inLanguage = CourseLanguageScope.sessionInTargetLanguage(room);
        final switchTo = inLanguage
            ? null
            : CourseLanguageScope.sessionSwitchLanguage(room);
        if (!inLanguage && switchTo == null) return const SizedBox.shrink();

        final targetId = 'activity_practice_language_${room.id}';
        final anchor = MatrixState.pAnyState.layerLinkAndKey(targetId);
        return CompositedTransformTarget(
          link: anchor.link,
          child: FilledButton.icon(
            key: anchor.key,
            onPressed: () => switchTo == null
                ? _practice(context)
                : _offerSwitch(context, switchTo, targetId),
            icon: const Icon(Symbols.fitness_center, size: 18),
            label: Text(L10n.of(context).practiceVocab),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
            ),
          ),
        );
      },
    ),
  );
}
