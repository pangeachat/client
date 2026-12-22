import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/instructions/instruction_settings.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';

/// #10252 — a profile without tutorial settings could not save tutorial
/// progress or a turned-off tip: the default settings held constant maps.
void main() {
  void saveTutorialProgress(InstructionSettings settings) {
    settings.setStepProgress(InstructionsEnum.welcomeTutorial, 2);
    expect(settings.getStepProgress(InstructionsEnum.welcomeTutorial), 2);

    settings.clearStepProgress(InstructionsEnum.welcomeTutorial);
    expect(settings.getStepProgress(InstructionsEnum.welcomeTutorial), 0);

    settings.setStatus(InstructionsEnum.worldMapTutorial, true);
    expect(settings.getStatus(InstructionsEnum.worldMapTutorial), isTrue);
  }

  test('a profile read without tutorial settings saves tutorial progress', () {
    final profile = Profile.fromAccountData({
      UserConstants.userSettings: {
        ModelKey.sourceLanguage: 'en',
        ModelKey.targetLanguage: 'es',
      },
    })!;

    saveTutorialProgress(profile.instructionSettings);
  });

  test('the empty profile saves tutorial progress', () {
    saveTutorialProgress(Profile.emptyProfile.instructionSettings);
  });

  test('a profile built without tutorial settings saves tutorial progress', () {
    saveTutorialProgress(
      Profile(userSettings: UserSettings()).instructionSettings,
    );
  });

  test('settings built from constant maps save tutorial progress', () {
    saveTutorialProgress(
      InstructionSettings(
        instructions: const {},
        tutorialStepProgress: const {},
      ),
    );
  });

  test('two profiles without tutorial settings do not share them', () {
    final first = Profile.emptyProfile.instructionSettings;
    final second = Profile.emptyProfile.instructionSettings;

    first.setStatus(InstructionsEnum.worldMapTutorial, true);

    expect(second.getStatus(InstructionsEnum.worldMapTutorial), isFalse);
  });
}
