import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/joined_room_from_server_extension.dart';
import 'package:fluffychat/features/navigation/token_params/course_details_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/chat_details/chat_details.dart';
import 'package:fluffychat/widgets/matrix.dart';

class LeftPanelCourseDetailsSubpage extends StatefulWidget {
  final CourseDetailsTokenParam? param;
  final String? spaceId;
  final Widget closeButton;

  const LeftPanelCourseDetailsSubpage({
    super.key,
    required this.param,
    required this.spaceId,
    required this.closeButton,
  });

  @override
  State<LeftPanelCourseDetailsSubpage> createState() =>
      _LeftPanelCourseDetailsSubpageState();
}

class _LeftPanelCourseDetailsSubpageState
    extends State<LeftPanelCourseDetailsSubpage> {
  /// The course id last resolved against the complete room list, so a rebuild
  /// never restarts the wait or replaces the token twice.
  String? _resolvedSpaceId;

  /// Cancelled on dispose: a wait for the first sync must not outlive the
  /// panel.
  StreamSubscription<SyncUpdate>? _firstSync;

  /// The course id whose empty joined copy was sent to the server, and
  /// whether that read has finished, so it runs once per course.
  String? _serverReadSpaceId;
  bool _serverReadDone = false;

  /// A course the learner is not in has no card. Once the room list is
  /// complete — loaded from the store, and past the first sync on a fresh
  /// login — a course still missing from it is not held, and its token is
  /// replaced in place by the course's preview, where the learner can join
  /// (routing.instructions.md § The course context, #9586).
  Future<void> _resolve(Client client, String spaceId) async {
    _resolvedSpaceId = spaceId;
    await client.roomsLoading;
    if (!mounted) return;
    if (client.prevBatch != null) {
      _decide(client, spaceId);
      return;
    }
    _firstSync?.cancel();
    _firstSync = client.onSync.stream.listen((_) {
      _firstSync?.cancel();
      _firstSync = null;
      _decide(client, spaceId);
    });
  }

  void _decide(Client client, String spaceId) {
    if (!mounted || widget.spaceId != spaceId) return;
    if (client.getRoomById(spaceId) != null) {
      setState(() {});
      return;
    }
    final router = GoRouter.of(context);
    router.replace(
      WorkspaceNav.openCoursePreview(
        router.routeInformationProvider.value.uri,
        spaceId,
      ),
    );
  }

  /// A joined course can be held in the local copy as an empty room: a sync
  /// brought one new event for it and none of its state (#10078). Its panel
  /// would show a bare chat with no course in it, so take the course from the
  /// server. When the server no longer has the account in it, show the
  /// preview, as for a course not held.
  Future<void> _readFromServer(Client client, String spaceId) async {
    _serverReadSpaceId = spaceId;
    _serverReadDone = false;
    var joined = true;
    try {
      joined = await client.ensureJoinedRoomWithState(spaceId);
    } catch (e, s) {
      // The panel then shows the room as the local copy holds it.
      ErrorHandler.logError(e: e, s: s, data: {'roomId': spaceId});
    }
    if (!mounted) return;
    if (widget.spaceId != spaceId) {
      // The panel moved to another course mid-read: coming back reads again.
      if (_serverReadSpaceId == spaceId) _serverReadSpaceId = null;
      return;
    }
    if (!joined) {
      final router = GoRouter.of(context);
      router.replace(
        WorkspaceNav.openCoursePreview(
          router.routeInformationProvider.value.uri,
          spaceId,
        ),
      );
      return;
    }
    setState(() => _serverReadDone = true);
  }

  @override
  void dispose() {
    _firstSync?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spaceId = widget.spaceId;
    if (spaceId == null) return const SizedBox.shrink();

    final client = Matrix.of(context).client;
    final room = client.getRoomById(spaceId);
    if (room == null) {
      if (_resolvedSpaceId != spaceId) _resolve(client, spaceId);
      return _LoadingPanel(closeButton: widget.closeButton);
    }
    final readDone = _serverReadSpaceId == spaceId && _serverReadDone;
    if (room.membership == Membership.join &&
        !client.hasJoinedRoomWithState(spaceId) &&
        !readDone) {
      if (_serverReadSpaceId != spaceId) _readFromServer(client, spaceId);
      return _LoadingPanel(closeButton: widget.closeButton);
    }

    // Registered here rather than inside ChatDetails: this is the one place a
    // `course` token is rendered, so the id has a single claimant, and the rect
    // is the whole panel — header, close control and plan sections — which is
    // what the course tutorial's first step lights.
    return TutorialTarget(
      targetId: TutorialTargetIds.coursePanel,
      child: ChatDetails(
        roomId: spaceId,
        activeTab: widget.param?.activeTab,
        expandedSection: widget.param?.expanded ?? false,
        embeddedCloseButton: widget.closeButton,
      ),
    );
  }
}

/// The panel while its course is not ready to show, with the injected close
/// control so the learner is never stranded on it (#8322).
class _LoadingPanel extends StatelessWidget {
  final Widget closeButton;

  const _LoadingPanel({required this.closeButton});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: closeButton),
    body: Center(
      child: CircularProgressIndicator.adaptive(
        semanticsLabel: L10n.of(context).loadingPleaseWait,
      ),
    ),
  );
}
