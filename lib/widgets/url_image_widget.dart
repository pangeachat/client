// ignore_for_file: depend_on_referenced_packages

import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cached_network_image_platform_interface/cached_network_image_platform_interface.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/connection_status/filtered_network_controller.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/widgets/blur_hash.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';

class ImageByUrl extends StatelessWidget {
  final Uri? imageUrl;
  final double? width;
  final BorderRadius borderRadius;
  final Widget? replacement;
  final BoxFit fit;
  final bool isThumbnail;

  const ImageByUrl({
    super.key,
    required this.imageUrl,
    this.width,
    this.replacement,
    this.borderRadius = const BorderRadius.all(Radius.circular(20.0)),
    this.fit = BoxFit.cover,
    this.isThumbnail = true,
  });

  /// CMS-hosted images need the learner's token; other hosts get no headers.
  static Map<String, String> requestHeaders(Uri imageUrl) =>
      imageUrl.toString().contains(Environment.cmsApi)
      ? {
          'Authorization':
              'Bearer ${MatrixState.pangeaController.userController.accessToken}',
        }
      : {};

  @override
  Widget build(BuildContext context) {
    final imageUrl = this.imageUrl;
    if (imageUrl == null) {
      return replacement ?? const SizedBox();
    }

    final headers = requestHeaders(imageUrl);

    return SizedBox(
      width: width,
      height: width,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: AppConfig.isAllowedImage(imageUrl)
            ? imageUrl.toString().startsWith("mxc")
                  ? MxcImage(
                      uri: imageUrl,
                      width: width,
                      height: width,
                      cacheKey: imageUrl.toString(),
                      fit: fit,
                      isThumbnail: isThumbnail,
                    )
                  : CachedNetworkImage(
                      width: width,
                      height: width,
                      fit: fit,
                      // The package defaults to `low`, which skips pixels when
                      // a full-size picture is shrunk to an avatar.
                      filterQuality: FilterQuality.medium,
                      imageUrl: imageUrl.toString(),
                      placeholder: (context, url) => Shimmer.fromColors(
                        baseColor: Theme.of(
                          context,
                        ).colorScheme.primary.withAlpha(20),
                        highlightColor: Theme.of(
                          context,
                        ).colorScheme.primary.withAlpha(50),
                        child: Container(
                          width: width,
                          height: width,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                          ),
                        ),
                      ),
                      errorWidget: (context, url, error) {
                        // The check decides whether the network or the image
                        // is at fault; only CDN and Pangea API hosts count.
                        FilteredNetworkController.instance.onRequestFailed(
                          imageUrl,
                        );
                        return replacement ?? const SizedBox();
                      },
                      httpHeaders: headers,
                      // HttpGet byte-fetches over XHR, which CanvasKit needs to
                      // composite correctly; it is also why the image CDN must
                      // send CORS headers, or web shows a blank box while mobile
                      // renders (devops image-cdn.instructions.md, "CORS").
                      imageRenderMethodForWeb: ImageRenderMethodForWeb.HttpGet,
                    )
            : SizedBox(
                width: width,
                height: width,
                child: BlurHash(
                  blurhash: 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
                  width: width ?? 150.0,
                  height: width ?? 150.0,
                  fit: fit,
                ),
              ),
      ),
    );
  }
}
