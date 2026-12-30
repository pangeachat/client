import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/course_participants.dart';

class LoadParticipantsBuilder extends StatefulWidget {
  final Room? room;
  final Widget Function(BuildContext context, LoadParticipantsBuilderState)
  builder;

  const LoadParticipantsBuilder({
    required this.room,
    required this.builder,
    super.key,
  });

  @override
  State<LoadParticipantsBuilder> createState() =>
      LoadParticipantsBuilderState();
}

class LoadParticipantsBuilderState extends State<LoadParticipantsBuilder> {
  bool loading = true;
  String? error;

  List<User> get participants => widget.room?.getParticipants() ?? [];

  @override
  void initState() {
    super.initState();
    _loadParticipants();
  }

  @override
  void didUpdateWidget(LoadParticipantsBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room?.id != widget.room?.id) {
      _loadParticipants();
    }
  }

  Future<void> _loadParticipants() async {
    if (widget.room == null ||
        widget.room!.membership != Membership.join ||
        widget.room!.participantListComplete) {
      // loading starts true; a room that skips the fetch (e.g. one the user
      // has left) must still clear it or consumers spin forever (#8148).
      if (mounted && loading) {
        setState(() => loading = false);
      }
      return;
    }

    try {
      setState(() {
        loading = true;
        error = null;
      });

      await widget.room?.requestParticipants(
        [Membership.join, Membership.invite, Membership.knock],
        false,
        true,
      );
    } catch (err, s) {
      error = err.toString();
      ErrorHandler.logError(e: err, s: s, data: {'roomId': widget.room?.id});
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  /// The course page's list over the loaded members.
  CourseParticipants get courseParticipants =>
      CourseParticipants.from(participants);

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, this);
  }
}
