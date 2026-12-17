import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/join_codes/join_rule_extension.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/chat/chat_details/confirm_delete_space_dialog.dart';
import 'package:fluffychat/routes/chat/chat_details/delete_room_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class DeleteSpaceDialog extends StatefulWidget {
  final List<SpaceRoomsChunk$2> roomsChunks;
  const DeleteSpaceDialog({super.key, required this.roomsChunks});

  /// Runs on the root navigator's context, not [callerContext]: the phone
  /// keyboard for the course code shrinks the course sheet to its peek, which
  /// unmounts the Delete row while the admin is still confirming.
  static Future<void> show(Room room, BuildContext callerContext) async {
    final router = GoRouter.of(callerContext);
    final context = Navigator.of(callerContext, rootNavigator: true).context;

    final confirmed = await showAdaptiveDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => ConfirmDeleteSpaceDialog(
        joinCode: room.joinCode,
        displayname: room.getLocalizedDisplayname(
          MatrixLocals(L10n.of(context)),
        ),
        hasSpaceChildren: room.spaceChildCount > 0,
      ),
    );

    if (confirmed != true) return;

    final resp = await showFutureLoadingDialog<List<SpaceRoomsChunk$2>>(
      context: context,
      future: room.getSpaceChildrenToDelete,
    );
    final roomChunks = resp.result;
    if (roomChunks == null) return;

    List<String>? deleteRoomIds;
    if (roomChunks.isNotEmpty) {
      deleteRoomIds = await showDialog<List<String>?>(
        context: context,
        builder: (_) => DeleteSpaceDialog(roomsChunks: roomChunks),
      );
      if (deleteRoomIds == null) return;
    }

    // The admin's own marked self-leave must not pop the space-gone dialog
    SpaceGoneGate.suppressFor(room.id);
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => room.deleteSpace(deleteRoomIds ?? []),
    );

    if (result.isError) {
      SpaceGoneGate.unsuppressFor(room.id);
      return;
    }

    // Deleting a course is the World/home reset (parity with leaving one):
    // drop every panel and the `?c=` scope, back to the world map.
    router.go(WorkspaceNav.clearAll());
  }

  @override
  State<DeleteSpaceDialog> createState() => DeleteSpaceDialogState();
}

class DeleteSpaceDialogState extends State<DeleteSpaceDialog> {
  final List<SpaceRoomsChunk$2> _roomsToDelete = [];
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<SpaceRoomsChunk$2> get _selectableRooms {
    return widget.roomsChunks.where((chunk) {
      final room = Matrix.of(context).client.getRoomById(chunk.roomId);
      return room != null &&
          room.membership == Membership.join &&
          room.isRoomAdmin;
    }).toList();
  }

  List<String> get _selectedRoomIds =>
      _roomsToDelete.map((r) => r.roomId).toList();

  void _onRoomSelected(bool? selected, SpaceRoomsChunk$2 room) {
    if (selected == null ||
        (selected && _roomsToDelete.contains(room)) ||
        (!selected && !_roomsToDelete.contains(room))) {
      return;
    }

    setState(() {
      selected ? _roomsToDelete.add(room) : _roomsToDelete.remove(room);
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_roomsToDelete.length == _selectableRooms.length) {
        _roomsToDelete.clear();
      } else {
        _roomsToDelete
          ..clear()
          ..addAll(_selectableRooms);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final client = Matrix.of(context).client;
    final selectableRooms = _selectableRooms;
    return AlertDialog.adaptive(
      title: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256),
        child: Text(L10n.of(context).selectChats),
      ),
      content: Material(
        type: MaterialType.transparency,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 256, maxHeight: 400),
          child: widget.roomsChunks.isNotEmpty
              ? Column(
                  spacing: 8.0,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(),
                    if (selectableRooms.length > 1) ...[
                      Row(
                        children: [
                          Checkbox(
                            value:
                                _roomsToDelete.length == selectableRooms.length,
                            onChanged: (_) => _toggleSelectAll(),
                          ),
                          Expanded(
                            child: Text(
                              _roomsToDelete.length == selectableRooms.length
                                  ? L10n.of(context).deselectAll
                                  : L10n.of(context).selectAll,
                            ),
                          ),
                        ],
                      ),
                      Divider(height: 1),
                    ],
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          spacing: 8.0,
                          children: [
                            ...widget.roomsChunks.map((chunk) {
                              final room = client.getRoomById(chunk.roomId);
                              final isMember =
                                  room != null &&
                                  room.membership == Membership.join &&
                                  room.isRoomAdmin;

                              final displayname =
                                  chunk.name ??
                                  chunk.canonicalAlias ??
                                  L10n.of(context).emptyChat;

                              return AnimatedOpacity(
                                duration: FluffyThemes.animationDuration,
                                opacity: isMember ? 1 : 0.5,
                                child: Row(
                                  children: [
                                    Checkbox(
                                      value: _roomsToDelete.contains(chunk),
                                      onChanged: isMember
                                          ? (value) =>
                                                _onRoomSelected(value, chunk)
                                          : null,
                                    ),
                                    Expanded(child: Text(displayname)),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ),
                  ],
                )
              : SizedBox(),
        ),
      ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.of(context).cancel),
        ),
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(_selectedRoomIds),
          child: Text(
            L10n.of(context).delete,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }
}
