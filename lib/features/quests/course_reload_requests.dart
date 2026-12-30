import 'package:flutter/foundation.dart';

/// "Read the course on screen again": the course page's Try again after a
/// failed load. The map and the course's info chips each read the same outline
/// on their own, and a failed read leaves them empty after the page has
/// recovered (client#9828). A one-shot tick; fired with nobody listening it
/// does nothing.
abstract class CourseReloadRequests {
  static final ValueNotifier<int> notifier = ValueNotifier<int>(0);

  static void request() => notifier.value++;
}
