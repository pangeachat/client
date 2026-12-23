import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/analytics_request_extension.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

/// Loads and watches the course admins asking for the learner's analytics for
/// [room] (the course) — the requests the Catch up section reviews
/// ([AnalyticsRequestExtension]) — rebuilding [builder] as requests arrive or
/// get resolved.
class AnalyticsRequestsBuilder extends StatefulWidget {
  final Room room;
  final Widget Function(BuildContext context, Map<User, List<Room>> requests)
  builder;

  const AnalyticsRequestsBuilder({
    super.key,
    required this.room,
    required this.builder,
  });

  @override
  State<AnalyticsRequestsBuilder> createState() =>
      AnalyticsRequestsBuilderState();
}

class AnalyticsRequestsBuilderState extends State<AnalyticsRequestsBuilder> {
  StreamSubscription? _analyticsRoomSub;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(covariant AnalyticsRequestsBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.id != widget.room.id) {
      _init();
    }
  }

  @override
  void dispose() {
    _analyticsRoomSub?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    // Subscribe FIRST, so an update landing while the initial load is in
    // flight isn't missed — and so a failed initial load still leaves the
    // section live for later updates.
    _analyticsRoomSub?.cancel();
    _analyticsRoomSub = widget.room.client.onSync.stream.listen((update) async {
      Set<String> changesIn(Room room) {
        final changes = update.rooms?.join?[room.id];
        return {
          for (final event in [
            ...?changes?.state,
            ...?changes?.timeline?.events,
          ])
            event.type,
        };
      }

      // Asked anew each time: the learner's first room can come while the
      // course is open.
      final updated = widget.room.client.allMyAnalyticsRooms.where((room) {
        final changes = changesIn(room);
        return changes.contains(EventTypes.RoomMember) ||
            changes.contains(PangeaEventTypes.courseShare);
      }).toList();
      final adminsChanged = changesIn(
        widget.room,
      ).contains(EventTypes.RoomPowerLevels);

      if (updated.isEmpty && !adminsChanged) return;
      await _load(updated);
    });

    await _load(widget.room.client.allMyAnalyticsRooms);
  }

  /// Brings the requests on [analyticsRooms] into memory, with the names of
  /// those who made them, and rebuilds.
  Future<void> _load(List<Room> analyticsRooms) async {
    final course = widget.room;
    try {
      await Future.wait(
        analyticsRooms.map((analyticsRoom) async {
          // The records: not among the state every room loads at the start.
          await analyticsRoom.postLoad();
          await analyticsRoom.requestParticipants(
            [Membership.join, Membership.invite, Membership.knock],
            false,
            true,
          );
          await Future.wait(
            analyticsRoom
                .askedOnRecordFor(course)
                .map((id) => course.requestUser(id, ignoreErrors: true)),
          );
        }),
      );
    } catch (err, s) {
      // The subscription still refreshes on the next update; log rather than
      // let the initializer complete with an unhandled error.
      ErrorHandler.logError(e: err, s: s, data: {'roomId': course.id});
    }
    if (mounted) setState(() {});
  }

  /// Each requesting admin, with the analytics rooms they asked for, for this
  /// course. Grouped by user ID — `User ==` also compares room, so the same
  /// admin asking for several analytics rooms would otherwise be listed once
  /// per room; the first-seen `User` stands in for display and actions.
  Map<User, List<Room>> get requests {
    final Map<String, User> adminsById = {};
    final Map<String, List<Room>> roomsByAdminId = {};
    for (final analyticsRoom in widget.room.client.allMyAnalyticsRooms) {
      for (final admin in analyticsRoom.analyticsRequestsFor(widget.room)) {
        adminsById.putIfAbsent(admin.id, () => admin);
        roomsByAdminId.putIfAbsent(admin.id, () => []).add(analyticsRoom);
      }
    }
    return {
      for (final entry in adminsById.entries)
        entry.value: roomsByAdminId[entry.key]!,
    };
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, requests);
}
