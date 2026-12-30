import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';

/// How many of a course's members can fill an activity's roles
/// ([CoursePlanRoomExtension.availableActivityParticipants]), held in [state]
/// so the start page can rebuild as often as it likes without reading again.
/// The count is read when a course is [watch]ed, then again after each sync
/// that changes the course's members.
class AvailableParticipantsLoader {
  /// Idle with no course to read, loading until the first read lands. A
  /// later read keeps the count until its own answer replaces it, so the
  /// page doesn't flash its loading bar.
  final ValueNotifier<AsyncState<int>> state = ValueNotifier(
    const AsyncState.idle(),
  );

  /// As long as the page's read of its open sessions may take.
  static const Duration _readTimeout = Duration(seconds: 30);

  Room? _course;
  StreamSubscription<SyncUpdate>? _memberSyncs;

  /// Numbers the reads, so an answer that a newer read overtook is dropped.
  int _readCount = 0;
  bool _disposed = false;

  /// Reads [course]'s count now and after each sync that changes its members.
  /// A null [course] has nothing to read; the course already watched is
  /// left as it is.
  void watch(Room? course) {
    if (identical(course, _course)) return;
    _course = course;
    _memberSyncs?.cancel();
    _memberSyncs = null;
    _readCount++;
    if (course == null) {
      state.value = const AsyncState.idle();
      return;
    }
    state.value = const AsyncState.loading();
    _memberSyncs = course.client.onSync.stream
        .where((sync) => _changesMembers(sync, course.id))
        .listen((_) => _read(course));
    _read(course);
  }

  static bool _changesMembers(SyncUpdate sync, String courseId) {
    final update = sync.rooms?.join?[courseId];
    return [
      ...?update?.state,
      ...?update?.timeline?.events,
    ].any((event) => event.type == EventTypes.RoomMember);
  }

  Future<void> _read(Room course) async {
    final read = ++_readCount;
    // The server refuses the member list of a course the learner hasn't
    // joined (#9707); joining arrives as a member change, which reads again.
    if (course.membership != Membership.join) {
      state.value = const AsyncState.idle();
      return;
    }
    try {
      final count = await course.availableActivityParticipants().timeoutNamed(
        _readTimeout,
        'availableActivityParticipants: activity start page',
      );
      if (_disposed || read != _readCount) return;
      state.value = AsyncState.loaded(count);
    } catch (e, s) {
      ErrorHandler.logErrorOnce(
        key: 'available-participants:${course.id}:${e.runtimeType}',
        e: e,
        s: s,
        data: {'courseId': course.id},
      );
      if (_disposed || read != _readCount) return;
      state.value = AsyncState.error(e);
    }
  }

  void dispose() {
    _disposed = true;
    _memberSyncs?.cancel();
    state.dispose();
  }
}
