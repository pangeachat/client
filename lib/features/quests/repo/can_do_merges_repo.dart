import 'package:flutter/foundation.dart';

import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/course_plans/payload_client/payload_client.dart';
import 'package:fluffychat/features/quests/can_do_merges.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Which Can-Dos were merged into another, read from the CMS once per run.
class CanDoMergesRepo {
  /// None until [read] has answered, and tells its listeners when it has.
  static ValueListenable<CanDoMerges> get merges => _merges;
  static final ValueNotifier<CanDoMerges> _merges = ValueNotifier(
    CanDoMerges.none,
  );

  static bool _isRead = false;
  static Future<bool>? _inflight;
  static DateTime? _retryAt;
  static const _retryAfter = Duration(minutes: 10);

  /// Whether [merges] is known. Until it is, an old Can-Do and its new one
  /// read as two, so a figure may be lower than it is.
  static bool get isRead => _isRead;

  /// Test seams: the CMS rows and the clock.
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function()? debugReadRows;
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  @visibleForTesting
  static void resetForTest() {
    _merges.value = CanDoMerges.none;
    _isRead = false;
    _inflight = null;
    _retryAt = null;
    debugReadRows = null;
    now = DateTime.now;
  }

  /// Reads the merges unless they are known, and returns [isRead]. A read that
  /// fails is reported and tried again by a call [_retryAfter] later.
  static Future<bool> read() {
    if (_isRead) return Future.value(true);
    final retryAt = _retryAt;
    if (retryAt != null && now().isBefore(retryAt)) return Future.value(false);
    return _inflight ??= _read().whenComplete(() => _inflight = null);
  }

  static Future<bool> _read() async {
    try {
      final merges = _mergesOf(await (debugReadRows ?? _readRows)());
      _isRead = true;
      _merges.value = merges;
    } catch (e, s) {
      // The CMS refuses a query on a field it lacks: once the merges have left
      // it (cms#589) there are none to follow, and no later read finds any.
      _isRead = e is PangeaHttpException && e.statusCode == 400;
      _retryAt = now().add(_retryAfter);
      ErrorHandler.logErrorOnce(
        key: 'can-do-merges',
        e: e,
        s: s,
        data: {},
        level: SentryLevel.warning,
      );
    }
    return _isRead;
  }

  /// Every merged Can-Do, and every one a merge made: the CMS marks both.
  static Future<List<Map<String, dynamic>>> _readRows() async {
    final response =
        await PayloadClient(
          baseUrl: Environment.cmsApi,
          accessToken: MatrixState.pangeaController.userController.accessToken,
        ).find(
          'learning-objectives',
          (json) => json,
          where: {
            'or': [
              {
                'merged_into': {'exists': true},
              },
              {
                'merge_family': {'exists': true},
              },
            ],
          },
          select: {
            'merged_into': true,
            'res': {'stable_id': true},
          },
          depth: 0,
          // All of them.
          limit: 0,
        );
    return response.docs;
  }

  /// `merged_into` holds the new Can-Do's stable id, which is the same on
  /// every environment. Sessions, courses and activities name a Can-Do by its
  /// row id.
  static CanDoMerges _mergesOf(List<Map<String, dynamic>> rows) {
    final idByStableId = <String, String>{
      for (final row in rows)
        if (row case {
          'id': final String id,
          'res': {'stable_id': final String stableId},
        })
          stableId: id,
    };
    final newIdByOldId = <String, String>{};
    for (final row in rows) {
      if (row case {
        'id': final String id,
        'merged_into': final String stableId,
      } when stableId.isNotEmpty) {
        final newId = idByStableId[stableId];
        if (newId == null) {
          ErrorHandler.logErrorOnce(
            key: 'can-do-merge-target:$id',
            e: 'A Can-Do was merged into one the CMS did not list',
            data: {'canDoId': id, 'mergedInto': stableId},
            level: SentryLevel.warning,
          );
          continue;
        }
        newIdByOldId[id] = newId;
      }
    }
    return CanDoMerges(newIdByOldId);
  }
}
