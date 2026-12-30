import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_repo.dart';
import 'package:fluffychat/widgets/matrix.dart';

extension ActivityMenuLogic on ChatController {
  bool get shouldShowLanguageMismatchPopupByActivity {
    if (!LanguageMismatchRepo.shouldShowByRoom(roomId)) {
      return false;
    }

    final l1 =
        MatrixState.pangeaController.userController.userL1?.langCodeShort;
    final l2 =
        MatrixState.pangeaController.userController.userL2?.langCodeShort;

    final activityLang = room.activityPlan?.req.targetLanguage.split('-').first;
    return activityLang != null && activityLang != l1 && l2 != activityLang;
  }
}
