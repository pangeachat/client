import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';

abstract class AppConfig {
  static String get defaultHomeserver => Environment.synapseURL;

  /// SYNAPSE_URL may carry an explicit scheme (local dev uses
  /// http://localhost:8008); only default to https when it has none.
  static Uri get defaultHomeserverUri {
    final url = defaultHomeserver;
    final hasScheme = url.startsWith('http://') || url.startsWith('https://');
    return Uri.parse(hasScheme ? url : 'https://$url');
  }

  // ---------------------------------------------------------------------------
  static const double messageFontSize = 16.0;
  static const bool allowOtherHomeservers = true;
  static const bool enableRegistration = true;
  static const bool hideTypingUsernames = false;

  static const String inviteLinkPrefix = 'https://matrix.to/#/';
  static const String schemePrefix = 'matrix:';

  static const String pushNotificationsChannelId = 'pangeachat_push';
  static const String pushNotificationsAppId = 'com.talktolearn.chat';

  static const double borderRadius = 18.0;
  static const double columnWidth = 360.0;

  /// How many lines a `TextField`'s error message may wrap to before it is
  /// truncated. Sentence-length errors need several on a narrow screen.
  static const int inputErrorMaxLines = 4;

  static const String website = "https://pangea.chat/";
  static const String appOpenUrlScheme = 'matrix.pangea.chat';

  static const String supportUrl = 'https://www.pangeachat.com/faqs';
  static const String termsOfServiceUrl =
      'https://www.pangeachat.com/terms-of-service';

  static const Set<String> defaultReactions = {'👍', '❤️', '😂', '😮', '😢'};

  static final Uri homeserverList = Uri(
    scheme: 'https',
    host: 'servers.joinmatrix.org',
    path: 'servers.json',
  );

  static final Uri privacyUrl = Uri.parse('https://www.pangeachat.com/privacy');

  static const String mainIsolatePortName = 'main_isolate';
  static const String pushIsolatePortName = 'push_isolate';

  static String assetsBaseURL =
      "https://pangea-chat-client-assets.s3.us-east-1.amazonaws.com";
  static String androidUpdateURL =
      "https://play.google.com/store/apps/details?id=com.talktolearn.chat";
  static String iosUpdateURL = "itms-apps://itunes.apple.com/app/id1445118630";
  // The https listing, for a browser: itms-apps opens only on iOS itself.
  static String iosAppStoreURL = "https://apps.apple.com/app/id1445118630";
  // The website sends a phone on to its own store (pangeachat/website,
  // navigation.instructions.md § Get-the-app link).
  static String getTheAppURL = "https://pangea.chat/app";
  static String googlePlayPaymentMethodUrl =
      "https://play.google.com/store/paymentmethods";
  static String appleMangementUrl =
      "https://apps.apple.com/account/subscriptions";
  static String googlePlayMangementUrl =
      "https://play.google.com/store/account/subscriptions";
  static String googlePlayHistoryUrl =
      "https://play.google.com/store/account/orderhistory";
  static const int overlayAnimationDuration = 250;
  static const double toolbarMaxHeight = 250.0;
  static const double toolbarMinWidth = 350.0;
  static const double toolbarMinHeight = 150.0;
  static const double toolbarMenuHeight = 50.0;

  /// The space between a word card and the message it was opened from, in
  /// the chat toolbar and wherever else a word card opens (WordCardPlacement).
  static const double wordCardGap = 4.0;
  static const double readingAssistanceInputBarHeight = 175.0;
  static String errorSubscriptionId = "pangea_subscription_error";

  /// [toolbarMaxHeight] grown by the device text scaler.
  ///
  /// The word card is a fixed-height box whose whole content is text — the
  /// word, its transcription and its meaning — so at a large device text size
  /// the unscaled 250 clips it. Everything that reserves room for that card
  /// must use the same value, or the card and the space held for it disagree.
  /// See accessibility.instructions.md, Text scaling.
  ///
  /// The card's height is driven by its stack of body lines, so it grows by the
  /// factor the scaler applies at [messageFontSize] — the card's smallest text,
  /// which under a non-linear system scaler takes the largest factor of
  /// anything in the card. The box therefore errs toward extra room rather than
  /// clipping.
  static double scaledToolbarMaxHeight(BuildContext context) =>
      toolbarMaxHeight *
      MediaQuery.textScalerOf(context).factorAt(messageFontSize);

  static TextStyle messageTextStyle(Event? event, Color textColor) {
    final fontSize = messageFontSize;
    final bigEmotes =
        event != null &&
        event.onlyEmotes &&
        event.numberEmotes > 0 &&
        event.numberEmotes <= 3;

    return TextStyle(
      color: textColor,
      fontSize: bigEmotes ? fontSize * 5 : fontSize,
      decoration: (event?.redacted ?? false)
          ? TextDecoration.lineThrough
          : null,
      height: 1.3,
    );
  }

  /// The media CDN every environment serves activity, course and topic images
  /// from. See devops image-cdn.instructions.md.
  static const String contentCdnHost = "content.pangea.chat";

  static final Set<String> _allowedImageHosts = {
    "pangea.chat",
    "staging.pangea.chat",
    "pangea-chat-client-assets.s3.us-east-1.amazonaws.com",
    "api.pangea.chat",
    "api.staging.pangea.chat",
    // Media CDN (image-cdn consolidation): activity/course/topic images are now
    // served from here. Without this, ImageByUrl rejects every CDN image and
    // shows a placeholder.
    contentCdnHost,
    // YouTube poster thumbnails for activity `youtube` media blocks. Both hosts
    // send `Access-Control-Allow-Origin: *`, so ImageByUrl's web XHR fetch works
    // (no auth, no platform-view needed).
    "img.youtube.com",
    "i.ytimg.com",
  };

  static bool isAllowedImage(Uri imageUrl) =>
      _allowedImageHosts.contains(imageUrl.host);

  /// Handed to the iOS notification service extension, which resolves avatars
  /// in its own process and needs the same allow-list rather than a copy of it.
  static Set<String> get allowedImageHosts => _allowedImageHosts;

  static Set<String> get allowedMimeTypes => {
    "image/jpeg",
    "image/jpg",
    "image/webp",
    "image/gif",
    "image/png",
  };
}
