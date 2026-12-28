import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/attention_badges/course_number_store.dart';

/// Rebuilds [builder] with the sum of the course's numbers of [courses] as it
/// moves: one course for its own picture, several for an icon that stands for
/// them all. See [CourseNumberStore] for what a course's number counts.
class CourseNumberBuilder extends StatelessWidget {
  final Client client;
  final List<Room> courses;
  final Widget Function(BuildContext context, int number) builder;

  const CourseNumberBuilder({
    super.key,
    required this.client,
    required this.courses,
    required this.builder,
  });

  CourseNumberBuilder.single({
    super.key,
    required Room course,
    required this.builder,
  }) : client = course.client,
       courses = [course];

  @override
  Widget build(BuildContext context) {
    final store = CourseNumberStore.of(client);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => builder(context, store.sumOf(courses)),
    );
  }
}
