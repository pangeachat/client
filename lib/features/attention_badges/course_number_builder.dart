import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/spaces/knocking_users_builder.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_extension.dart';
import 'package:fluffychat/routes/chat/chat_details/space_analytics/analytics_requests_builder.dart';
import 'package:fluffychat/utils/stream_extension.dart';

/// Counts what waits in [course] and rebuilds [builder] as the count moves:
/// its unread pings, the invitation to it, the admins asking for the learner's
/// analytics and, for an admin, the people asking to join. Each is counted the
/// way the course page lists it, so the number equals the rows waiting there.
class CourseNumberBuilder extends StatefulWidget {
  final Room course;
  final Widget Function(BuildContext context, int number) builder;

  const CourseNumberBuilder({
    super.key,
    required this.course,
    required this.builder,
  });

  @override
  State<CourseNumberBuilder> createState() => CourseNumberBuilderState();
}

class CourseNumberBuilderState extends State<CourseNumberBuilder> {
  int _unreadPings = 0;
  StreamSubscription? _courseSubscription;

  @override
  void initState() {
    super.initState();
    _watchPings();
  }

  @override
  void didUpdateWidget(covariant CourseNumberBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.course.id != widget.course.id) {
      _unreadPings = 0;
      _watchPings();
    }
  }

  @override
  void dispose() {
    _courseSubscription?.cancel();
    super.dispose();
  }

  /// A ping arrives on the course's own timeline, and reading it moves the
  /// course's read marker; both come as an update to the course room.
  void _watchPings() {
    final course = widget.course;
    _courseSubscription?.cancel();
    _courseSubscription = course.client.onSync.stream
        .where((update) => update.rooms?.join?[course.id] != null)
        .rateLimit(const Duration(seconds: 1))
        .listen((_) => _loadPings());
    _loadPings();
  }

  Future<void> _loadPings() async {
    final course = widget.course;
    if (course.membership != Membership.join) return;
    final pings = await course.unreadCoursePingEvents;
    if (!mounted || course.id != widget.course.id) return;
    if (pings.length != _unreadPings) {
      setState(() => _unreadPings = pings.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final course = widget.course;
    // Nothing else can wait in a course the learner is not in yet.
    if (course.membership == Membership.invite) {
      return widget.builder(context, 1);
    }
    return KnockingUsersBuilder(
      room: course,
      builder: (context, knockingUsers) => AnalyticsRequestsBuilder(
        room: course,
        builder: (context, requests) => widget.builder(
          context,
          _unreadPings + knockingUsers.length + requests.length,
        ),
      ),
    );
  }
}

/// The sum of the [CourseNumberBuilder] numbers of [courses], for an icon
/// that stands for several courses at once.
class CourseNumberSumBuilder extends StatelessWidget {
  final List<Room> courses;
  final Widget Function(BuildContext context, int number) builder;

  const CourseNumberSumBuilder({
    super.key,
    required this.courses,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    if (courses.isEmpty) return builder(context, 0);
    return CourseNumberBuilder(
      key: ValueKey(courses.first.id),
      course: courses.first,
      builder: (context, number) => CourseNumberSumBuilder(
        courses: courses.sublist(1),
        builder: (context, rest) => builder(context, number + rest),
      ),
    );
  }
}
