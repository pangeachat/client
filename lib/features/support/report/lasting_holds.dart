/// The presses that are already doing something for as long as they last, such
/// as recording a voice message by holding the microphone. Holding one does
/// not start a report (report-an-issue.instructions.md). A new control that
/// works while it is held claims its press here.
abstract class LastingHolds {
  static final Set<int> _pointers = {};

  /// [pointer] is the `PointerDownEvent.pointer` of the press.
  static void claim(int pointer) => _pointers.add(pointer);

  static void release(int pointer) => _pointers.remove(pointer);

  static bool isClaimed(int pointer) => _pointers.contains(pointer);
}
