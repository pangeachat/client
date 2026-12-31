import 'dart:math';

import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/settings/settings_device/device_settings.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'user_device_list_item.dart';

class DevicesSettingsView extends StatelessWidget {
  final DevicesSettingsController controller;

  const DevicesSettingsView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: L10n.of(context).listLabel(L10n.of(context).devices),
      container: true,
      child: Scaffold(
        body: FutureBuilder<bool>(
          future: controller.loadUserDevices(context),
          builder: (BuildContext context, snapshot) {
            final theme = Theme.of(context);
            if (snapshot.hasError) {
              return MaxWidthBody(
                child: Center(
                  child: Column(
                    mainAxisSize: .min,
                    children: <Widget>[
                      const Icon(Icons.error_outlined),
                      // #Pangea
                      // Text(snapshot.error.toString()),
                      Text(snapshot.error!.toLocalizedString(context)),
                      // Pangea#
                    ],
                  ),
                ),
              );
            }
            if (!snapshot.hasData || controller.devices == null) {
              return const MaxWidthBody(
                child: Center(
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                ),
              );
            }
            return _DeviceListBody(
              itemCount: controller.notThisDevice.length + 1,
              itemBuilder: (BuildContext context, int i) {
                if (i == 0) {
                  return Semantics(
                    label: L10n.of(context).thisDevice,
                    container: true,
                    child: Column(
                      mainAxisSize: .min,
                      children: [
                        if (controller.chatBackupEnabled == false)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8.0,
                            ),
                            child: ListTile(
                              leading: const CircleAvatar(
                                child: Icon(Icons.info_outlined),
                              ),
                              subtitle: Text(
                                L10n.of(
                                  context,
                                ).noticeChatBackupDeviceVerification,
                              ),
                            ),
                          ),
                        if (controller.thisDevice != null) ...[
                          ExcludeSemantics(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16.0,
                                vertical: 8.0,
                              ),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                L10n.of(context).thisDevice,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: theme.colorScheme.primary,
                                ),
                                textAlign: TextAlign.left,
                              ),
                            ),
                          ),
                          Semantics(
                            container: true,
                            child: UserDeviceListItem(
                              controller.thisDevice!,
                              rename: controller.renameDeviceAction,
                              remove: (d) =>
                                  controller.removeDevicesAction([d]),
                              verify: controller.verifyDeviceAction,
                              block: controller.blockDeviceAction,
                              unblock: controller.unblockDeviceAction,
                            ),
                          ),
                        ],
                        if (controller.notThisDevice.isNotEmpty)
                          Semantics(
                            container: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16.0,
                                vertical: 8.0,
                              ),
                              child: SizedBox(
                                width: double.infinity,
                                child: TextButton.icon(
                                  label: Text(
                                    L10n.of(context).removeAllOtherDevices,
                                  ),
                                  style: TextButton.styleFrom(
                                    iconColor:
                                        theme.colorScheme.onErrorContainer,
                                    foregroundColor:
                                        theme.colorScheme.onErrorContainer,
                                    backgroundColor:
                                        theme.colorScheme.errorContainer,
                                  ),
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () =>
                                      controller.removeDevicesAction(
                                        controller.notThisDevice,
                                      ),
                                ),
                              ),
                            ),
                          )
                        else
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16.0),
                              child: Text(L10n.of(context).noOtherDevicesFound),
                            ),
                          ),
                      ],
                    ),
                  );
                }
                i--;
                return UserDeviceListItem(
                  controller.notThisDevice[i],
                  rename: controller.renameDeviceAction,
                  remove: (d) => controller.removeDevicesAction([d]),
                  verify: controller.verifyDeviceAction,
                  block: controller.blockDeviceAction,
                  unblock: controller.unblockDeviceAction,
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// The page's scrolling list, looking as it would inside a [MaxWidthBody] but
/// building only the rows on screen. [MaxWidthBody] scrolls its child as one
/// box, which lays out every row, and an account can have thousands.
class _DeviceListBody extends StatelessWidget {
  static const _maxWidth = 600.0;
  static const _margin = 32.0;

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  const _DeviceListBody({required this.itemCount, required this.itemBuilder});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final safeArea = MediaQuery.paddingOf(context);
    final list = SliverPadding(
      padding: EdgeInsets.only(top: safeArea.top, bottom: safeArea.bottom),
      sliver: SliverList.builder(
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return CustomScrollView(
          physics: const ScrollPhysics(),
          slivers: [
            if (width <= _maxWidth)
              list
            else
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  vertical: _margin,
                  horizontal: max(_margin, (width - _maxWidth) / 2),
                ),
                sliver: DecoratedSliver(
                  decoration: ShapeDecoration(
                    color: theme.canvasColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AppConfig.borderRadius,
                      ),
                      side: BorderSide(color: theme.dividerColor),
                    ),
                  ),
                  sliver: SliverPadding(
                    padding: const EdgeInsets.symmetric(vertical: 16.0),
                    sliver: list,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
