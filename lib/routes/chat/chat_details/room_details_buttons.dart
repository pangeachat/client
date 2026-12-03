import 'package:flutter/material.dart';

import 'package:fluffychat/pangea/common/widgets/whole_word_text.dart';
import 'package:fluffychat/widgets/hover_builder.dart';

class ButtonDetails {
  final String title;
  final String? description;
  final Widget icon;
  final VoidCallback? onPressed;
  final bool visible;
  final bool enabled;
  final bool showInMainView;
  final bool isToggle;
  final bool value;
  final Widget? trailing;

  const ButtonDetails({
    required this.title,
    this.description,
    required this.icon,
    this.visible = true,
    this.enabled = true,
    this.onPressed,
    this.isToggle = false,
    this.value = false,
    this.showInMainView = true,
    this.trailing,
  });
}

class RoomDetailsButton extends StatelessWidget {
  final bool mini;
  final double height;
  final ButtonDetails buttonDetails;

  const RoomDetailsButton({
    super.key,
    required this.buttonDetails,
    required this.mini,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    if (!buttonDetails.visible) {
      return const SizedBox();
    }

    return TooltipVisibility(
      visible: mini,
      child: Tooltip(
        message: buttonDetails.title,
        child: AbsorbPointer(
          absorbing: !buttonDetails.enabled,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: HoverBuilder(
              builder: (context, hovered) {
                return GestureDetector(
                  onTap: buttonDetails.onPressed,
                  child: Opacity(
                    opacity: buttonDetails.enabled ? 1.0 : 0.5,
                    child: Container(
                      alignment: Alignment.center,
                      constraints: BoxConstraints(minHeight: height),
                      decoration: BoxDecoration(
                        color: hovered
                            ? Theme.of(
                                context,
                              ).colorScheme.secondaryContainer.withAlpha(200)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: EdgeInsets.all(mini ? 6 : 12.0),
                      child: mini
                          ? buttonDetails.icon
                          : Column(
                              spacing: 12.0,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                buttonDetails.icon,
                                WholeWordText(
                                  buttonDetails.title,
                                  style: const TextStyle(fontSize: 12.0),
                                ),
                              ],
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
