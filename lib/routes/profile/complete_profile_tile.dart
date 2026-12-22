import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/preset_avatars.dart';

/// Asks for a photo and a bio while either is missing, and opens whichever is
/// missing first. Not shown to a managed student
/// (public-profile.instructions.md).
class CompleteProfileTile extends StatefulWidget {
  final String? userId;

  /// The account's own profile, which says whether it has its own photo.
  final Future<Profile>? ownProfile;

  /// The bio field below the card.
  final TextEditingController bio;
  final FocusNode bioFocusNode;

  final VoidCallback onAddPhoto;

  const CompleteProfileTile({
    required this.userId,
    required this.ownProfile,
    required this.bio,
    required this.bioFocusNode,
    required this.onAddPhoto,
    super.key,
  });

  @override
  State<CompleteProfileTile> createState() => _CompleteProfileTileState();
}

class _CompleteProfileTileState extends State<CompleteProfileTile> {
  /// Follows the bio field only while it is not focused, so the card does not
  /// vanish from above the field, and move it, while someone types a bio.
  late bool _needsBio = _bioIsEmpty;

  bool get _bioIsEmpty => widget.bio.text.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    _listen(widget);
  }

  @override
  void didUpdateWidget(CompleteProfileTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bio == widget.bio &&
        oldWidget.bioFocusNode == widget.bioFocusNode) {
      return;
    }
    _unlisten(oldWidget);
    _listen(widget);
    _needsBio = _bioIsEmpty;
  }

  @override
  void dispose() {
    _unlisten(widget);
    super.dispose();
  }

  void _listen(CompleteProfileTile tile) {
    tile.bio.addListener(_updateNeedsBio);
    tile.bioFocusNode.addListener(_updateNeedsBio);
  }

  void _unlisten(CompleteProfileTile tile) {
    tile.bio.removeListener(_updateNeedsBio);
    tile.bioFocusNode.removeListener(_updateNeedsBio);
  }

  void _updateNeedsBio() {
    if (widget.bioFocusNode.hasFocus || _needsBio == _bioIsEmpty) return;
    setState(() => _needsBio = _bioIsEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<Profile>(
      future: widget.ownProfile,
      builder: (context, snapshot) {
        // Unknown until the profile loads, so the card can only appear late,
        // moving what is below it, for someone whose bio is already set.
        final avatarUrl = snapshot.data?.avatarUrl;
        final needsPhoto =
            snapshot.hasData &&
            (avatarUrl == null || PresetAvatars.isPreset(avatarUrl));
        if (!needsPhoto && !_needsBio) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: ProtectedCourseStatusStore.instance,
          builder: (context, _) =>
              ProtectedCourseStatusStore.instance.isManaged(widget.userId) ==
                  true
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8.0,
                    horizontal: 16.0,
                  ),
                  child: ListTile(
                    leading: const Icon(Icons.waving_hand_outlined),
                    title: Text(L10n.of(context).completeProfileNudge),
                    trailing: const Icon(Icons.chevron_right),
                    tileColor: theme.colorScheme.surfaceContainerHigh,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AppConfig.borderRadius,
                      ),
                    ),
                    onTap: needsPhoto
                        ? widget.onAddPhoto
                        : widget.bioFocusNode.requestFocus,
                  ),
                ),
        );
      },
    );
  }
}
