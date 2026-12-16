import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/platform_infos.dart';

/// Mirrors the Matrix session into the iOS App Group container, where the
/// Notification Service Extension can read it.
///
/// A backgrounded iOS device renders a notification straight from Sygnal's
/// payload without waking the app, so `pushHelper` never runs and there is no
/// local notification to attach an avatar to. The only code that can change
/// that notification is the extension — a separate process, with no access to
/// the app's own storage. Synapse media is authenticated
/// (`enable_authenticated_media: true`), so without the access token the
/// extension cannot download an avatar at all.
///
/// Both targets already declare `group.com.talktolearn.chat`, so this needs no
/// new entitlement.
class NseSession {
  static const _channel = MethodChannel('chat.pangea/nse_session');

  /// Best-effort. A failure costs a notification its avatar and nothing else,
  /// so it is logged rather than reported.
  static Future<void> store({
    required String accessToken,
    required String homeserver,
  }) async {
    if (!PlatformInfos.isIOS) return;
    await _invoke(
      'store',
      jsonEncode({
        'access_token': accessToken,
        'homeserver': homeserver,
        // Not every avatar is an mxc upload: some are plain https URLs on our
        // asset/CDN hosts (#8550). The extension needs the same allow-list.
        'allowed_image_hosts': AppConfig.allowedImageHosts.toList(),
      }),
    );
  }

  /// Saves the bot's avatar where the extension can use it without a token.
  ///
  /// The token expires 24 hours after the app last renewed it, and the bot
  /// writes to learners who have been away that long. Anyone else's avatar the
  /// extension saves itself, the first time it downloads it.
  ///
  /// The caller checks for iOS, so that a test can run this anywhere.
  static Future<void> saveBotPicture(Client client) async {
    try {
      final profile = await client.getUserProfile(BotName.byEnvironment);
      final avatar = profile.avatarUrl;
      final bytes = await client.downloadAvatarCached(
        avatar,
        // The size the extension asks for.
        width: 200,
        height: 200,
        isThumbnail: true,
        thumbnailMethod: ThumbnailMethod.crop,
      );
      // Signing out meanwhile has already emptied the folder.
      if (bytes == null || !client.isLogged()) return;
      await _invoke('savePicture', {'mxc': avatar.toString(), 'bytes': bytes});
    } catch (e, s) {
      Logs().w('Unable to save the bot picture for notifications', e, s);
    }
  }

  /// Called on logout: the extension must not outlive the session it holds,
  /// nor keep the pictures it saved during it.
  static Future<void> clear() async {
    if (!PlatformInfos.isIOS) return;
    await _invoke('clear', null);
  }

  static Future<void> _invoke(String method, Object? argument) async {
    try {
      await _channel.invokeMethod<bool>(method, argument);
    } catch (e, s) {
      Logs().w('Unable to $method the notification extension session', e, s);
    }
  }
}
