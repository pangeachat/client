import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/pangea/common/widgets/customized_svg.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon_files.dart';
import 'package:fluffychat/utils/color_value.dart';

class MorphIcon extends StatelessWidget {
  final MorphFeaturesEnum feature;
  final String? tag;
  final Size? size;

  const MorphIcon({super.key, required this.feature, this.tag, this.size});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final fallbackIcon = Icon(feature.fallbackIcon, size: size?.width ?? 24.0);

    final fileName = MorphIconFiles.fileName(feature, tag);
    if (fileName == null) return fallbackIcon;

    return CustomizedSvg(
      svgUrl: "${AppConfig.assetsBaseURL}/$fileName",
      colorReplacements: theme.brightness == Brightness.dark
          ? {"white": theme.cardColor.hexValue.toString(), "black": "white"}
          : {},
      errorIcon: fallbackIcon,
      width: size?.width,
      height: size?.height,
    );
  }
}
