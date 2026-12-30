import 'package:flutter/material.dart';

import 'package:flutter_linkify/flutter_linkify.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/text_scaler_extension.dart';
import 'package:fluffychat/utils/url_launcher.dart';

/// Text a person wrote beside an image, video, file or poll, at message size
/// and with its links open to a tap.
class LinkedMessageText extends StatelessWidget {
  final String text;
  final Color? textColor;
  final Color? linkColor;

  const LinkedMessageText(
    this.text, {
    required this.textColor,
    required this.linkColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Linkify(
      text: text,
      // Linkify defaults this multiplier to 1.0 (= no scaling) and must be
      // given one; see TextScalerFactorExtension.factorAt.
      textScaleFactor: MediaQuery.textScalerOf(
        context,
      ).factorAt(AppConfig.messageFontSize),
      style: TextStyle(color: textColor, fontSize: AppConfig.messageFontSize),
      options: const LinkifyOptions(humanize: false),
      linkStyle: TextStyle(
        color: linkColor,
        fontSize: AppConfig.messageFontSize,
        decoration: TextDecoration.underline,
        decorationColor: linkColor,
      ),
      onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
    );
  }
}
