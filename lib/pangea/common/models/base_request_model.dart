import 'dart:async';

import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/settings/settings_learning/gender_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Base request schema matching the backend's BaseRequestSchema.
/// Common fields for all LLM-based requests.
mixin BaseRequestModel {
  /// User's native language code (L1)
  String get userL1;

  /// User's target language code (L2)
  String get userL2;

  /// User's CEFR proficiency level (defaults to "pre_a1")
  String get userCefr;

  /// Convert to JSON map with common fields
  Map<String, dynamic> toBaseJson() => {
    ModelKey.userL1: userL1,
    ModelKey.userL2: userL2,
    UserConstants.cefrLevel: userCefr,
    UserConstants.userGender: MatrixState
        .pangeaController
        .userController
        .profile
        .userSettings
        .gender
        .string,
  };

  /// Injects user context (CEFR level, gender) into a request body.
  /// Safely handles cases where MatrixState is not yet initialized.
  /// Does not overwrite existing values.
  static Map<String, dynamic> injectUserContext(Map<dynamic, dynamic> body) {
    final result = Map<String, dynamic>.from(body);
    try {
      final settings =
          MatrixState.pangeaController.userController.profile.userSettings;
      result[UserConstants.cefrLevel] ??= settings.cefrLevel.string;
      result[UserConstants.userGender] ??= settings.gender.string;
    } catch (e, s) {
      // MatrixState not initialized: leave existing values or omit. Once the
      // controller exists the read should not fail, so a failure then means
      // requests go out without the learner's level, and is reported once per
      // session because it would repeat on every request.
      if (MatrixState.isPangeaControllerInitialized) {
        unawaited(
          ErrorHandler.logErrorOnce(
            key: 'request-user-context',
            e: e,
            s: s,
            data: const {},
          ),
        );
      }
    }
    return result;
  }
}
