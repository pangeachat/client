import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/dialog_text_field.dart';

Future<int?> showPermissionChooser(
  BuildContext context, {
  int currentLevel = 0,
  int maxLevel = 100,
  // #Pangea
  bool isCourse = false,
  // Pangea#
}) async {
  final controller = TextEditingController();
  final error = ValueNotifier<String?>(null);
  return await showAdaptiveDialog<int>(
    context: context,
    builder: (context) => AlertDialog.adaptive(
      title: Center(
        child: Text(
          // #Pangea
          // L10n.of(context).chatPermissions,
          isCourse
              ? L10n.of(context).coursePermissions
              : L10n.of(context).chatPermissions,
          // Pangea#
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256, maxHeight: 256),
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          spacing: 12.0,
          children: [
            // #Pangea
            // Text(L10n.of(context).setPermissionsLevelDescription),
            Text(L10n.of(context).setPermissionsLevelDesc),
            // Pangea#
            ValueListenableBuilder(
              valueListenable: error,
              builder: (context, errorText, _) => DialogTextField(
                controller: controller,
                hintText: currentLevel.toString(),
                keyboardType: TextInputType.number,
                labelText: L10n.of(context).custom,
                errorText: errorText,
              ),
            ),
          ],
        ),
      ),
      actions: [
        AdaptiveDialogAction(
          bigButtons: true,
          borderRadius: AdaptiveDialogAction.topRadius,
          onPressed: () {
            final level = int.tryParse(controller.text.trim());
            if (level == null) {
              // #Pangea
              // error.value = L10n.of(context).pleaseEnterANumber;
              error.value = L10n.of(context).invalidInput;
              // Pangea#
              return;
            }
            // #Pangea
            if (level > 100 || level < 0) {
              error.value = L10n.of(context).invalidInput;
              return;
            }
            // Pangea#
            if (level > maxLevel) {
              error.value = L10n.of(context).noPermission;
              return;
            }
            Navigator.of(context).pop<int>(level);
          },
          child: Text(L10n.of(context).setCustomPermissionLevel),
        ),
        // #Pangea
        // Only a course owner can make someone an owner: the server refuses
        // raising anyone above your own level.
        if (isCourse &&
            maxLevel >= SpaceConstants.powerLevelOfOwner &&
            currentLevel != SpaceConstants.powerLevelOfOwner)
          AdaptiveDialogAction(
            borderRadius: AdaptiveDialogAction.centerRadius,
            bigButtons: true,
            onPressed: () => Navigator.of(
              context,
            ).pop<int>(SpaceConstants.powerLevelOfOwner),
            child: Text(L10n.of(context).owner),
          ),
        // Pangea#
        if (maxLevel >= 100 && currentLevel != 100)
          AdaptiveDialogAction(
            borderRadius: AdaptiveDialogAction.centerRadius,
            bigButtons: true,
            onPressed: () => Navigator.of(context).pop<int>(100),
            child: Text(L10n.of(context).admin),
          ),
        if (maxLevel >= 50 && currentLevel != 50)
          AdaptiveDialogAction(
            borderRadius: maxLevel != 0
                ? AdaptiveDialogAction.centerRadius
                : AdaptiveDialogAction.bottomRadius,
            bigButtons: true,
            onPressed: () => Navigator.of(context).pop<int>(50),
            child: Text(L10n.of(context).moderator),
          ),
        if (currentLevel != 0)
          AdaptiveDialogAction(
            borderRadius: AdaptiveDialogAction.bottomRadius,
            bigButtons: true,
            onPressed: () => Navigator.of(context).pop<int>(0),
            child: Text(L10n.of(context).normalUser),
          ),
        // #Pangea
        AdaptiveDialogAction(
          bigButtons: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.of(context).close),
        ),
        // Pangea#
      ],
    ),
  );
}
