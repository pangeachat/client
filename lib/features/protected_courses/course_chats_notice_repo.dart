import 'package:get_storage/get_storage.dart';

/// Whether this device has told the account, since its teacher last turned
/// off "Course chats and sessions", that course chats are off: once per
/// turn-off, not on every launch.
class CourseChatsNoticeRepo {
  static const String _boxName = 'protected_courses';
  static final GetStorage _storage = GetStorage(_boxName);

  static String _key(String userId) => 'course_chats_off_told_$userId';

  static Future<bool> told(String userId) async {
    await GetStorage.init(_boxName);
    return _storage.read<bool>(_key(userId)) ?? false;
  }

  static Future<void> markTold(String userId) async {
    await GetStorage.init(_boxName);
    await _storage.write(_key(userId), true);
  }

  /// Course chats are on again (or the account is no longer managed): the
  /// next turn-off is told again.
  static Future<void> clear(String userId) async {
    await GetStorage.init(_boxName);
    if (_storage.hasData(_key(userId))) await _storage.remove(_key(userId));
  }
}
