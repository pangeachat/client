import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/authentication/p_logout.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import '../../widgets/matrix.dart';
import 'settings_view.dart';

class Settings extends StatefulWidget {
  const Settings({super.key});

  @override
  SettingsController createState() => SettingsController();
}

class SettingsController extends State<Settings> {
  Future<Profile>? profileFuture;
  bool profileUpdated = false;

  void updateProfile() => setState(() {
    profileUpdated = true;
    profileFuture = null;
  });

  void logoutAction() async {
    final noBackup = showChatBackupBanner == true;
    // #Pangea
    pLogoutAction(context, isDestructiveAction: noBackup);
    // if (await showOkCancelAlertDialog(
    //       useRootNavigator: false,
    //       context: context,
    //       title: L10n.of(context).areYouSureYouWantToLogout,
    //       message: L10n.of(context).noBackupWarning,
    //       isDestructive: noBackup,
    //       okLabel: L10n.of(context).logout,
    //       cancelLabel: L10n.of(context).cancel,
    //     ) ==
    //     OkCancelResult.cancel) {
    //   return;
    // }
    // final matrix = Matrix.of(context);
    // await showFutureLoadingDialog(
    //   context: context,
    //   future: () => matrix.client.logout(),
    // );
    // Pangea#
  }

  @override
  void initState() {
    super.initState();
    // #Pangea
    profileUpdated = true;
    profileFuture = null;
    // Pangea#
  }

  bool? showChatBackupBanner;

  // #Pangea
  void setStatus() async {
    final client = Matrix.of(context).client;
    final currentPresence = await client.fetchCurrentPresence(client.userID!);
    final input = await showTextInputDialog(
      useRootNavigator: false,
      context: context,
      title: L10n.of(context).setStatus,
      message: L10n.of(context).leaveEmptyToClearStatus,
      okLabel: L10n.of(context).ok,
      cancelLabel: L10n.of(context).cancel,
      hintText: L10n.of(context).statusExampleMessage,
      maxLines: 6,
      minLines: 1,
      maxLength: 255,
      initialText: currentPresence.statusMsg,
    );
    if (input == null) return;
    if (!mounted) return;
    await showFutureLoadingDialog(
      context: context,
      future: () => client.setPresence(
        client.userID!,
        PresenceType.online,
        statusMsg: input,
      ),
    );
  }
  // Pangea#

  @override
  Widget build(BuildContext context) {
    final client = Matrix.of(context).client;
    // The page can rebuild once more after sign-out, when the client has no
    // user (CLIENT-FAW). Nothing on the page reads the profile then.
    final userId = client.userID;
    if (userId != null) {
      profileFuture ??= client.getProfileFromUserId(userId);
    }
    return SettingsView(this);
  }
}

enum AvatarAction { camera, file, preset, remove }
