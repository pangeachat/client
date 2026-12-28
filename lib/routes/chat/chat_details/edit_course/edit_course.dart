import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/course_plans/map_clipper.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/widgets/course_image_builder.dart';
import 'package:fluffychat/routes/settings/settings.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_modal_action_popup.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/url_image_widget.dart';

class EditCourse extends StatefulWidget {
  final String roomId;

  /// world_v2: when this page is hosted inside the course panel (as a
  /// `course:edit` push) rather than a route, the panel supplies its leading
  /// affordance — `←` back to the course card — in place of the default
  /// route-pop [BackButton]. See `routing.instructions.md`.
  final Widget? embeddedCloseButton;

  const EditCourse({super.key, required this.roomId, this.embeddedCloseButton});

  @override
  EditCourseController createState() => EditCourseController();
}

class EditCourseController extends State<EditCourse> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  MatrixFile? _avatar;

  @override
  void initState() {
    super.initState();
    if (_room != null) {
      _titleController.text = _room!.name;
      _descController.text = _room!.topic;
    }

    _titleController.addListener(() {
      setState(() {});
    });

    _descController.addListener(() {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Room? get _room => Matrix.of(context).client.getRoomById(widget.roomId);

  bool get hasChanges {
    if (_room == null) return false;
    if (_titleController.text.trim() != _room!.name) return true;
    if (_descController.text.trim() != _room!.topic) return true;
    if (_avatar != null) return true;
    return false;
  }

  bool get _isValid {
    return _titleController.text.trim().isNotEmpty;
  }

  Future<void> _saveChanges() async {
    if (_room == null || !hasChanges || !_isValid) return;
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();

    if (title != _room!.name) {
      await _room!.setName(title);
    }

    if (desc != _room!.topic) {
      await _room!.setDescription(desc);
    }

    if (_avatar != null) {
      await _room!.setAvatar(_avatar!);
    }

    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final resp = await showFutureLoadingDialog(
      context: context,
      future: _saveChanges,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBarAnnounced(
        SnackBar(
          content: Text(
            resp.isError
                ? L10n.of(context).oopsSomethingWentWrong
                : L10n.of(context).courseSavedSuccessfully,
            textAlign: TextAlign.center,
          ),
        ),
        assertive: resp.isError,
      );
    }

    if (!resp.isError && mounted) {
      // world_v2: this is the `coursepage:edit` token panel, not a route. A bare
      // Navigator.pop() has nothing to pop to in the shell and falls out to a
      // blank page (#7096/#7076); close the edit panel back to the course card,
      // which then shows the saved title/description.
      NavigationUtil.popOrGo(
        context,
        WorkspaceNav.closeCoursePage(
          GoRouterState.of(context).uri,
          RoomSubpageEnum.edit,
        ),
      );
    }
  }

  Future<void> _setAvatarAction() async {
    if (_room == null) return;
    final actions = [
      if (PlatformInfos.isMobile)
        AdaptiveModalAction(
          value: AvatarAction.camera,
          label: L10n.of(context).openCamera,
          isDefaultAction: true,
          icon: const Icon(Icons.camera_alt_outlined),
        ),
      AdaptiveModalAction(
        value: AvatarAction.file,
        label: L10n.of(context).openGallery,
        icon: const Icon(Icons.photo_outlined),
      ),
    ];
    final action = actions.length == 1
        ? actions.single.value
        : await showModalActionPopup<AvatarAction>(
            context: context,
            title: L10n.of(context).editRoomAvatar,
            cancelLabel: L10n.of(context).cancel,
            actions: actions,
          );
    if (action == null) return;
    if (PlatformInfos.isMobile) {
      final result = await ImagePicker().pickImage(
        source: action == AvatarAction.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        imageQuality: 50,
      );
      if (result == null) return;
      _avatar = MatrixFile(
        bytes: await result.readAsBytes(),
        name: result.path,
      );
    } else {
      final picked = await selectFiles(
        context,
        allowMultiple: false,
        type: FileType.image,
      );
      final pickedFile = picked.firstOrNull;
      if (pickedFile == null) return;
      _avatar = MatrixFile(
        bytes: await pickedFile.readAsBytes(),
        name: pickedFile.name,
      );
    }

    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).editing),
      container: true,
      child: Scaffold(
        appBar: AppBar(
          leading: Center(
            child: widget.embeddedCloseButton ?? const BackButton(),
          ),
          title: ExcludeSemantics(
            child: Text(
              L10n.of(context).editing,
              style: FluffyThemes.isColumnMode(context)
                  ? Theme.of(context).textTheme.titleLarge
                  : Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
            ),
          ),
          centerTitle: false,
          titleSpacing: 0,
        ),
        body: StreamBuilder(
          stream: Matrix.of(
            context,
          ).client.onRoomState.stream.where((u) => u.roomId == widget.roomId),
          builder: (context, snapshot) {
            return Container(
              alignment: Alignment.topCenter,
              padding: const EdgeInsets.all(16.0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: _room == null || !_room!.isSpace
                    ? Center(child: Text(L10n.of(context).noRoomsFound))
                    : Column(
                        children: [
                          Expanded(
                            child: Semantics(
                              label: L10n.of(
                                context,
                              ).formLabel(L10n.of(context).editing),
                              container: true,
                              child: SingleChildScrollView(
                                child: Column(
                                  spacing: 16.0,
                                  children: [
                                    Stack(
                                      children: [
                                        ClipPath(
                                          clipper: MapClipper(),
                                          child: _avatar != null
                                              ? Image.memory(
                                                  _avatar!.bytes,
                                                  width: 200.0,
                                                  height: 200.0,
                                                  fit: BoxFit.cover,
                                                  semanticLabel: L10n.of(
                                                    context,
                                                  ).courseImage,
                                                )
                                              : CourseImageBuilder.room(
                                                  room: _room!,
                                                  builder: (context, image) =>
                                                      ImageByUrl(
                                                        imageUrl: image,
                                                        width: 200.0,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              0.0,
                                                            ),
                                                        replacement: Avatar(
                                                          name: _room?.name,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                0.0,
                                                              ),
                                                          size: 200.0,
                                                        ),
                                                      ),
                                                ),
                                        ),
                                        Positioned(
                                          bottom: 0,
                                          right: 0,
                                          child: FloatingActionButton.small(
                                            onPressed: _setAvatarAction,
                                            tooltip: L10n.of(
                                              context,
                                            ).editRoomAvatar,
                                            child: const Icon(
                                              Icons.camera_alt_outlined,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    TextField(
                                      controller: _titleController,
                                      decoration: InputDecoration(
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            4.0,
                                          ),
                                        ),
                                        hintText: L10n.of(context).courseTitle,
                                      ),
                                      inputFormatters: [
                                        LengthLimitingTextInputFormatter(256),
                                      ],
                                    ),
                                    TextField(
                                      controller: _descController,
                                      decoration: InputDecoration(
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            4.0,
                                          ),
                                        ),
                                        hintText: L10n.of(context).courseDesc,
                                      ),
                                      maxLines: null,
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 16.0,
                                      ),
                                      // REVIEW MOCK-UP: points an educator at
                                      // the dashboard (English only until
                                      // settled).
                                      child: Wrap(
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          const Text(
                                            'Are you an educator? You can edit '
                                            'your course curriculum in ',
                                          ),
                                          InkWell(
                                            onTap: () {
                                              final url =
                                                  Environment.dashboardUrl;
                                              if (url == null) return;
                                              UrlLauncher(
                                                context,
                                                url.toString(),
                                              ).launchUrl();
                                            },
                                            child: Text(
                                              'Pangea Educator',
                                              style: TextStyle(
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.primary,
                                                decoration:
                                                    TextDecoration.underline,
                                              ),
                                            ),
                                          ),
                                          const Text('.'),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 16.0),
                            child: ElevatedButton(
                              onPressed: hasChanges && _isValid ? _save : null,
                              child: Row(
                                spacing: 8.0,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.save_outlined),
                                  Text(L10n.of(context).saveChanges),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            );
          },
        ),
      ),
    );
  }
}
