import 'package:flutter/foundation.dart';

/// A message another screen wrote for the learner to send themselves, such as
/// the graduation request to support. A chat takes its own offer when it
/// opens, or at once if it is already open beside the screen that made it:
/// the stored `draft_<roomId>` is read only when a chat opens.
class ComposerDraftOffers extends ChangeNotifier {
  ComposerDraftOffers._();

  static final ComposerDraftOffers instance = ComposerDraftOffers._();

  final Map<String, String> _offers = {};

  void offer(String roomId, String text) {
    _offers[roomId] = text;
    notifyListeners();
  }

  /// The offer for [roomId], once.
  String? take(String roomId) => _offers.remove(roomId);

  /// [current] with [offered] added on its own line, so nothing the learner
  /// already typed is lost. Unchanged when [offered] is already one of its
  /// lines: asking twice writes the request once.
  static String merge(String current, String offered) {
    if (current.split('\n').contains(offered)) return current;
    if (current.trim().isEmpty) return offered;
    return '$current\n$offered';
  }
}
