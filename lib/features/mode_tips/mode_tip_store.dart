import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/mode_tips/mode_tip_enum.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// Per-device record of which session showed which tip, which tips were
/// closed, and when a tip last appeared. Local, like the keyboard prompt's
/// record: a tip seen twice across two devices costs nothing.
abstract final class ModeTipStore {
  static const _shownKey = 'mode_tip_shown_by_room';
  static const _dismissedKey = 'mode_tip_dismissed_rooms';
  static const _lastShownKey = 'mode_tip_last_shown_at';

  /// Sessions remembered. A tip only applies to a session the learner is
  /// still playing, so the oldest entries can go.
  static const _maxRooms = 100;

  static Map<String, ModeTip> _shown = {};
  static List<String> _dismissed = [];
  static DateTime? _lastShownAt;
  static Future<void>? _hydration;

  static Future<void> get ready => _hydration ??= _hydrate();

  static Future<void> _hydrate() async {
    final prefs = await SharedPreferences.getInstance();
    _shown = {};
    final shownJson = prefs.getString(_shownKey);
    if (shownJson != null) {
      try {
        final shownByName = jsonDecode(shownJson) as Map<String, dynamic>;
        for (final entry in shownByName.entries) {
          final tip = ModeTip.values.asNameMap()[entry.value];
          if (tip != null) _shown[entry.key] = tip;
        }
      } catch (e, s) {
        // An unreadable record is reported and cleared; keeping it would turn
        // the tips off on this device for good.
        ErrorHandler.logError(e: e, s: s, data: {'key': _shownKey});
        _shown = {};
        await prefs.remove(_shownKey);
      }
    }
    _dismissed = prefs.getStringList(_dismissedKey) ?? [];
    final lastShownMs = prefs.getInt(_lastShownKey);
    _lastShownAt = lastShownMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastShownMs);
  }

  @visibleForTesting
  static void resetForTesting() {
    _hydration = null;
    _shown = {};
    _dismissed = [];
    _lastShownAt = null;
  }

  static ModeTip? shownIn(String roomId) => _shown[roomId];

  static bool isDismissedIn(String roomId) => _dismissed.contains(roomId);

  static DateTime? get lastShownAt => _lastShownAt;

  static Future<void> markShown(String roomId, ModeTip tip, DateTime at) async {
    _shown = {..._shown}
      ..remove(roomId)
      ..[roomId] = tip;
    while (_shown.length > _maxRooms) {
      _shown.remove(_shown.keys.first);
    }
    _lastShownAt = at;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _shownKey,
      jsonEncode(_shown.map((roomId, tip) => MapEntry(roomId, tip.name))),
    );
    await prefs.setInt(_lastShownKey, at.millisecondsSinceEpoch);
  }

  static Future<void> dismiss(String roomId) async {
    if (_dismissed.contains(roomId)) return;
    _dismissed = [..._dismissed, roomId];
    if (_dismissed.length > _maxRooms) {
      _dismissed = _dismissed.sublist(_dismissed.length - _maxRooms);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_dismissedKey, _dismissed);
  }
}
