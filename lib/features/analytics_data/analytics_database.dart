// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sqflite_common/sqflite.dart';
import 'package:synchronized/synchronized.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_event.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics_data/analytics_history_load.dart';
import 'package:fluffychat/features/analytics_data/derived_analytics_data_model.dart';
import 'package:fluffychat/features/analytics_data/unfinished_upload.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';

import 'package:matrix/src/database/database_file_storage_stub.dart'
    if (dart.library.io) 'package:matrix/src/database/database_file_storage_io.dart';
import 'package:matrix/src/database/indexeddb_box.dart'
    if (dart.library.io) 'package:matrix/src/database/sqflite_box.dart';

/// Thrown when a caller reaches [AnalyticsDatabase] after its store has been
/// closed or deleted. The store cannot be revived in place — the owning
/// service has to build a new [AnalyticsDatabase] — so a caller that catches
/// this should stop retrying rather than back off and try the same instance
/// again.
class AnalyticsDatabaseClosedException implements Exception {
  final String databaseName;

  /// Whether our own [AnalyticsDatabase.delete] closed the store. Only
  /// account teardown calls it, at sign-out, and a read still running then
  /// fails this way with nothing in code to prevent it, so
  /// `ErrorHandler.shouldReport` drops it (#9802). A close made by anything
  /// else, such as another tab or the browser, leaves this false and is
  /// still reported.
  final bool closedBySignOut;

  /// Whether a reload closed the store when it opened a new one in its place
  /// ([AnalyticsDatabase.close]). A read still running on the old one fails
  /// this way, so it is dropped like [closedBySignOut].
  final bool closedByReload;

  const AnalyticsDatabaseClosedException(
    this.databaseName, {
    this.closedBySignOut = false,
    this.closedByReload = false,
  });

  @override
  String toString() =>
      'AnalyticsDatabaseClosedException: analytics store "$databaseName" is '
      'closed; the owning service must reinitialize before it can be used';
}

class AnalyticsDatabase with DatabaseFileStorage {
  final String name;

  late BoxCollection _collection;
  late Box<String> _lastEventTimestampBox;

  late Box<List> _serverConstructsBox;
  late Box<List> _localConstructsBox;
  late Box<Map> _aggregatedServerVocabConstructsBox;
  late Box<Map> _aggregatedLocalVocabConstructsBox;
  late Box<Map> _aggregatedServerMorphConstructsBox;
  late Box<Map> _aggregatedLocalMorphConstructsBox;
  late Box<Map> _derivedStatsBox;

  /// Suffix for local batch keys, so batches written in the same millisecond
  /// get distinct keys (see [updateLocalAnalytics]). Process-wide: two open
  /// databases (a teardown race) must still never mint the same key.
  static int _localBatchSeq = 0;

  static const String _serverConstructsBoxName = 'box_server_constructs';

  static const String _localConstructsBoxName = 'box_local_constructs';

  /// Key is Tuple of construct lemma, type, and category
  static const String _aggregatedServerVocabConstructsBoxName =
      'box_aggregated_server_vocab_constructs';

  static const String _aggregatedLocalVocabConstructsBoxName =
      'box_aggregated_local_vocab_constructs';

  static const String _aggregatedServerMorphConstructsBoxName =
      'box_aggregated_server_morph_constructs';

  static const String _aggregatedLocalMorphConstructsBoxName =
      'box_aggregated_local_morph_constructs';

  static const String _derivedStatsBoxName = 'box_derived_stats';

  static const String _lastEventTimestampBoxName = 'box_last_event_timestamp';

  Database? database;

  /// Custom IdbFactory used to create the indexedDB. On IO platforms it would
  /// lead to an error to import "dart:indexed_db" so this is dynamically
  /// typed.
  final dynamic idbFactory;

  /// Custom SQFlite Database Factory used for high level operations on IO
  /// like delete. Set it if you want to use sqlite FFI.
  final DatabaseFactory? sqfliteFactory;

  static Future<AnalyticsDatabase> init(
    String name, {
    Database? database,
    dynamic idbFactory,
    DatabaseFactory? sqfliteFactory,
    Uri? fileStorageLocation,
    Duration? deleteFilesAfterDuration,
  }) async {
    final analyticsDatabase = AnalyticsDatabase._(
      name,
      database: database,
      idbFactory: idbFactory,
      sqfliteFactory: sqfliteFactory,
      fileStorageLocation: fileStorageLocation,
      deleteFilesAfterDuration: deleteFilesAfterDuration,
    );
    await analyticsDatabase.open();
    return analyticsDatabase;
  }

  AnalyticsDatabase._(
    this.name, {
    this.database,
    this.idbFactory,
    this.sqfliteFactory,
    Uri? fileStorageLocation,
    Duration? deleteFilesAfterDuration,
  }) {
    this.fileStorageLocation = fileStorageLocation;
    this.deleteFilesAfterDuration = deleteFilesAfterDuration;
  }

  final _lock = Lock();

  bool _isClosed = false;

  /// Whether [delete] (sign-out) is what closed the store, as opposed to a
  /// close this instance only learned of from a failure.
  bool _deleted = false;

  /// Whether [close] (a reload replacing this store) is what closed it.
  bool _replaced = false;

  /// Whether this instance's store has been closed or deleted.
  ///
  /// Every box operation runs against a single cached connection — on web,
  /// one `IDBDatabase` held by the SDK's `BoxCollection`. Once that connection
  /// closes there is no per-call recovery: every subsequent operation throws.
  /// Callers read this instead of discovering it one exception at a time.
  ///
  /// Set both by [delete] (a close we initiate) and by [_guard] when it
  /// sees a closed-store failure (a close initiated elsewhere — see
  /// [_isClosedStoreError]).
  bool get isClosed => _isClosed;

  bool _opened = false;

  /// Opens the store once; a second call keeps the open one. Opening again
  /// replaced the collection and left the first connection open with nothing
  /// to close it. On web that connection blocked [delete] forever, so a
  /// sign-out the server caused never finished and the app stayed on the
  /// signed-in screen (#10085).
  Future<void> open() async {
    if (_opened) return;
    _opened = true;
    _collection = await BoxCollection.open(
      name,
      {
        _lastEventTimestampBoxName,
        _serverConstructsBoxName,
        _localConstructsBoxName,
        _aggregatedServerVocabConstructsBoxName,
        _aggregatedLocalVocabConstructsBoxName,
        _aggregatedServerMorphConstructsBoxName,
        _aggregatedLocalMorphConstructsBoxName,
        _derivedStatsBoxName,
      },
      sqfliteDatabase: database,
      sqfliteFactory: sqfliteFactory,
      idbFactory: idbFactory,
      version: MatrixSdkDatabase.version,
    );

    _lastEventTimestampBox = _collection.openBox<String>(
      _lastEventTimestampBoxName,
    );
    _serverConstructsBox = _collection.openBox<List>(_serverConstructsBoxName);
    _localConstructsBox = _collection.openBox<List>(_localConstructsBoxName);
    _aggregatedServerVocabConstructsBox = _collection.openBox<Map>(
      _aggregatedServerVocabConstructsBoxName,
    );
    _aggregatedLocalVocabConstructsBox = _collection.openBox<Map>(
      _aggregatedLocalVocabConstructsBoxName,
    );
    _aggregatedServerMorphConstructsBox = _collection.openBox<Map>(
      _aggregatedServerMorphConstructsBoxName,
    );
    _aggregatedLocalMorphConstructsBox = _collection.openBox<Map>(
      _aggregatedLocalMorphConstructsBoxName,
    );
    _derivedStatsBox = _collection.openBox<Map>(_derivedStatsBoxName);
  }

  /// Closes this store's connection once the writes already queued have run.
  /// A reload calls it on the store it replaces: a connection left open
  /// blocks the store's deletion at sign-out on web (#10085).
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _replaced = true;
    Sentry.addBreadcrumb(
      Breadcrumb(
        message: 'AnalyticsDatabase.close: replaced by a reload',
        data: {'database': name},
      ),
    );
    // On native the new store shares this sqflite handle (sqflite returns one
    // instance per path), so closing it would close the new store too; there
    // is no second connection to leak there.
    if (database != null) return;
    await _lock.synchronized(_collection.close);
  }

  Future<void> delete() async {
    // Latched BEFORE the await, not after: `deleteDatabase` closes the
    // connection as its first step, so anything that reaches a box during the
    // delete is already doomed. Marking it up front turns that window into an
    // AnalyticsDatabaseClosedException instead of a raw store error.
    _isClosed = true;
    _deleted = true;
    Sentry.addBreadcrumb(
      Breadcrumb(
        message: 'AnalyticsDatabase.delete: closing analytics store',
        data: {'database': name},
      ),
    );
    await _collection.deleteDatabase(
      database?.path ?? name,
      sqfliteFactory ?? idbFactory,
    );
  }

  Future<void> clear() async {
    _lastEventTimestampBox.clearQuickAccessCache();
    _serverConstructsBox.clearQuickAccessCache();
    _localConstructsBox.clearQuickAccessCache();
    _aggregatedServerVocabConstructsBox.clearQuickAccessCache();
    _aggregatedLocalVocabConstructsBox.clearQuickAccessCache();
    _aggregatedServerMorphConstructsBox.clearQuickAccessCache();
    _aggregatedLocalMorphConstructsBox.clearQuickAccessCache();
    _derivedStatsBox.clearQuickAccessCache();
    await _collection.clear();
  }

  /// Clears what came from the analytics room, so that it is read again. Uses
  /// the server hasn't accepted yet stay on the device until it has
  /// (analytics-system.instructions.md, "Local-First, Sync-Later").
  Future<void> clearServerData() => _transaction(() async {
    await _serverConstructsBox.clear();
    await _aggregatedServerVocabConstructsBox.clear();
    await _aggregatedServerMorphConstructsBox.clear();
    await _derivedStatsBox.clear();
    // Whose store it is, and in which language, still holds. Without them the
    // next start would take its words for another account's.
    // So does the record of an unfinished upload, whose uses also stay.
    final keys = await _lastEventTimestampBox.getAllKeys();
    await _lastEventTimestampBox.deleteAll([
      for (final key in keys)
        if (key != ModelKey.userId &&
            key != 'current_language' &&
            !key.endsWith('|$_unfinishedUploadKey'))
          key,
    ]);
  });

  /// Drop the boxes' in-memory decoded-value caches without touching stored
  /// data: after a write the store rolled back, and so a benchmark can measure
  /// cold (storage-backed) reads.
  void clearQuickAccessCaches() {
    _lastEventTimestampBox.clearQuickAccessCache();
    _serverConstructsBox.clearQuickAccessCache();
    _localConstructsBox.clearQuickAccessCache();
    _aggregatedServerVocabConstructsBox.clearQuickAccessCache();
    _aggregatedLocalVocabConstructsBox.clearQuickAccessCache();
    _aggregatedServerMorphConstructsBox.clearQuickAccessCache();
    _aggregatedLocalMorphConstructsBox.clearQuickAccessCache();
    _derivedStatsBox.clearQuickAccessCache();
  }

  /// Writes: serialized on [_lock], with the closed-store check of [_guard].
  Future<T> _transaction<T>(Future<T> Function() action) =>
      _guard(() => _lock.synchronized(action));

  /// A closed store fails the same way for every caller, so the check and the
  /// latch live here rather than at each call site. Reads call this directly,
  /// without [_lock], so they never queue behind a write.
  Future<T> _guard<T>(Future<T> Function() action) async {
    if (_isClosed) {
      throw AnalyticsDatabaseClosedException(
        name,
        closedBySignOut: _deleted,
        closedByReload: _replaced,
      );
    }

    try {
      return await action();
    } catch (e) {
      if (!_isClosedStoreError(e)) rethrow;

      // Still live as far as this instance knew, so the close was not ours.
      // Latch it so the next caller fails fast instead of issuing another
      // doomed request, and leave a breadcrumb recording that this instance
      // learned about the close from a failure. A call that was already in
      // flight when delete() or an earlier failure latched the store skips
      // both: that close is already on record.
      if (!_isClosed) {
        _isClosed = true;
        Sentry.addBreadcrumb(
          Breadcrumb(
            message:
                'AnalyticsDatabase: store closed externally; latched as closed',
            data: {'database': name, 'error': e.toString()},
            level: SentryLevel.warning,
          ),
        );
      }
      throw AnalyticsDatabaseClosedException(
        name,
        closedBySignOut: _deleted,
        closedByReload: _replaced,
      );
    }
  }

  /// Whether [e] is the store reporting that its connection is gone.
  ///
  /// Matched on the message rather than the type: on web this originates as a
  /// JS `DOMException` crossing the dart2js boundary, so there is no Dart type
  /// to catch. The strings are the browser's own and are stable across
  /// engines — `InvalidStateError` is the DOM name for operating on a closed
  /// or closing `IDBDatabase`, and sqflite's equivalent says the database is
  /// closed. Anything else is a real failure and must keep propagating.
  static bool _isClosedStoreError(Object e) {
    final message = e.toString();
    return message.contains('InvalidStateError') ||
        message.contains('database_closed') ||
        message.contains('DatabaseException(database is closed)');
  }

  Box<Map> _aggBox(ConstructTypeEnum type, bool local) =>
      switch ((type, local)) {
        (ConstructTypeEnum.vocab, true) => _aggregatedLocalVocabConstructsBox,
        (ConstructTypeEnum.vocab, false) => _aggregatedServerVocabConstructsBox,
        (ConstructTypeEnum.morph, true) => _aggregatedLocalMorphConstructsBox,
        (ConstructTypeEnum.morph, false) => _aggregatedServerMorphConstructsBox,
      };

  String _langKey(String key, String language) => '$language|$key';

  bool _isLanguageKey(String key, String language) =>
      key.startsWith('$language|');

  Future<String?> getUserID() =>
      _guard(() => _lastEventTimestampBox.get(ModelKey.userId));

  Future<DateTime?> getLastUpdated(String language) => _guard(() async {
    final entry = await _lastEventTimestampBox.get(
      _langKey('last_updated', language),
    );
    if (entry == null) return null;
    return DateTime.tryParse(entry);
  });

  Future<DateTime?> getLastEventTimestamp(String language) => _guard(() async {
    final timestampString = await _lastEventTimestampBox.get(
      _langKey('last_event_timestamp', language),
    );
    if (timestampString == null) return null;
    return DateTime.parse(timestampString);
  });

  static const String _unfinishedUploadKey = 'unfinished_upload';

  Future<UnfinishedUpload?> getUnfinishedUpload(String language) =>
      _guard(() async {
        final stored = await _lastEventTimestampBox.get(
          _langKey(_unfinishedUploadKey, language),
        );
        return stored == null ? null : UnfinishedUpload.fromJsonString(stored);
      });

  Future<bool> hasUnfinishedUpload() => _guard(
    () async => (await _lastEventTimestampBox.getAllKeys()).any(
      (key) => key.endsWith('|$_unfinishedUploadKey'),
    ),
  );

  Future<void> saveUnfinishedUpload(String language, UnfinishedUpload upload) =>
      _transaction(() => _writeUnfinishedUpload(language, upload));

  Future<void> _writeUnfinishedUpload(
    String language,
    UnfinishedUpload? upload,
  ) {
    final key = _langKey(_unfinishedUploadKey, language);
    return upload == null
        ? _lastEventTimestampBox.delete(key)
        : _lastEventTimestampBox.put(key, upload.toJsonString());
  }

  static const String _historyLoadKey = 'history_load';

  /// Null for a language whose store keeps no record yet: one never filled,
  /// or one filled before the record was kept.
  Future<AnalyticsHistoryLoad?> getHistoryLoad(String language) =>
      _guard(() async {
        final stored = await _lastEventTimestampBox.get(
          _langKey(_historyLoadKey, language),
        );
        return stored == null
            ? null
            : AnalyticsHistoryLoad.fromJsonString(stored);
      });

  Future<void> saveHistoryLoad(String language, AnalyticsHistoryLoad load) =>
      _transaction(() => _writeHistoryLoad(language, load));

  Future<void> _writeHistoryLoad(String language, AnalyticsHistoryLoad load) =>
      _lastEventTimestampBox.put(
        _langKey(_historyLoadKey, language),
        load.toJsonString(),
      );

  Future<bool> hasServerEvents(String language) => _guard(
    () async => (await _serverConstructsBox.getAllKeys()).any(
      (key) => _isLanguageKey(key, language),
    ),
  );

  Future<String?> getCurrentLanguage() => _guard(() async {
    return _lastEventTimestampBox.get('current_language');
  });

  Future<String?> getAnalyticsRoomId() => _guard(() async {
    return _lastEventTimestampBox.get('analytics_room_id');
  });

  Future<DerivedAnalyticsDataModel> getDerivedStats(
    String language,
  ) => _guard(() async {
    final raw = await _derivedStatsBox.get(_langKey('derived_stats', language));
    return raw == null
        ? DerivedAnalyticsDataModel()
        : DerivedAnalyticsDataModel.fromJson(Map<String, dynamic>.from(raw));
  });

  /// Server event keys are `lang|eventId|originServerTs`. When [since] is
  /// set, keys whose event is older than `since - _sinceSkewAllowance` are
  /// skipped before any read: a use is uploaded after it happens, so its
  /// event's server timestamp is at or after the use's client timestamp
  /// unless the client clock ran ahead of the server. The allowance keeps
  /// that case correct for any plausible skew (#8420).
  static const Duration _sinceSkewAllowance = Duration(days: 1);

  /// How many server event keys are read per `getAll` while walking history
  /// newest-first for [getUses]; small enough that a `count`-limited read
  /// stops early, large enough to amortise the box round-trip.
  static const int _serverKeyChunk = 64;

  Future<List<OneConstructUse>> getUses(
    String language, {
    int? count,
    String? roomId,
    DateTime? since,
    List<ConstructUseTypeEnum>? types,
  }) => _guard(() async {
    final stopwatch = Stopwatch()..start();
    final results = <OneConstructUse>[];

    /// Returns false when iteration of the current (desc-sorted) list should
    /// stop: either everything remaining is older than [since], or [count]
    /// has been reached.
    bool addUse(OneConstructUse use) {
      if (since != null && use.timeStamp.isBefore(since)) return false;
      results.add(use);
      return count == null || results.length < count;
    }

    bool countReached() => count != null && results.length >= count;

    // ---- Local uses ----
    final localUses =
        await _readLocalUses(language, roomId: roomId, types: types)
          ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));

    for (final use in localUses) {
      if (!addUse(use)) break;
    }

    if (countReached()) {
      stopwatch.stop();
      Logs().i("Get uses took ${stopwatch.elapsedMilliseconds} ms");
      return results;
    }

    // ---- Server uses ----
    final sinceCutoff = since?.subtract(_sinceSkewAllowance);
    final serverKeys = (await _serverConstructsBox.getAllKeys())
        .where((key) => _isLanguageKey(key, language))
        .map((key) {
          final parts = key.split('|');
          // Filter out malformed or legacy keys that don't have a timestamp
          final ts = parts.length >= 3 ? int.tryParse(parts[2]) : null;
          return ts == null ? null : (key: key, ts: ts);
        })
        .nonNulls
        .where(
          (e) =>
              sinceCutoff == null || e.ts >= sinceCutoff.millisecondsSinceEpoch,
        )
        .sorted((a, b) => b.ts.compareTo(a.ts))
        .map((e) => e.key)
        .toList();

    for (
      var i = 0;
      i < serverKeys.length && !countReached();
      i += _serverKeyChunk
    ) {
      final chunk = serverKeys.sublist(
        i,
        min(i + _serverKeyChunk, serverKeys.length),
      );
      final values = await _serverConstructsBox.getAll(chunk);

      for (final raw in values) {
        final serverUses = _parseUses(raw, roomId: roomId, types: types)
          ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));

        for (final use in serverUses) {
          if (!addUse(use)) break;
        }

        if (countReached()) break;
      }
    }

    stopwatch.stop();
    Logs().i("Get uses took ${stopwatch.elapsedMilliseconds} ms");
    return results;
  });

  Future<List<OneConstructUse>> getLocalUses(String language) =>
      _guard(() => _readLocalUses(language));

  /// The pending (not-yet-uploaded) use batches for [language], keyed by
  /// their storage key — so a flush can later delete exactly the batches it
  /// uploaded ([clearLocalConstructData]) and no others.
  Future<Map<String, List<OneConstructUse>>> getLocalUseBatches(
    String language,
  ) => _guard(() async {
    final keys = (await _localConstructsBox.getAllKeys())
        .where((key) => _isLanguageKey(key, language))
        .toList();
    if (keys.isEmpty) return {};

    final values = await _localConstructsBox.getAll(keys);
    return {
      for (var i = 0; i < keys.length; i++)
        keys[i]: [..._parseUses(values[i]), ..._parseGoalRecords(values[i])],
    };
  });

  /// The languages that have pending local batches, whatever the current L2.
  Future<Set<String>> getLocalUseLanguages() => _guard(
    () async => (await _localConstructsBox.getAllKeys())
        .where((key) => key.contains('|'))
        .map((key) => key.split('|').first)
        .toSet(),
  );

  Future<List<OneConstructUse>> _readLocalUses(
    String language, {
    String? roomId,
    List<ConstructUseTypeEnum>? types,
  }) async {
    final List<OneConstructUse> uses = [];
    final localKeys = (await _localConstructsBox.getAllKeys())
        .where((key) => _isLanguageKey(key, language))
        .toList();
    if (localKeys.isEmpty) return uses;

    final localValues = await _localConstructsBox.getAll(localKeys);
    for (final rawList in localValues) {
      uses.addAll(_parseUses(rawList, roomId: roomId, types: types));
    }
    return uses;
  }

  /// Deserialize a stored uses list, applying the [roomId] / [types] filters
  /// on the raw JSON first so non-matching uses are never constructed. The
  /// raw fields mirror [OneConstructUse.toJson] (`chatId`, `useType`).
  /// Pending goal records are left out: a reader of uses counts words.
  static List<OneConstructUse> _parseUses(
    List? rawList, {
    String? roomId,
    List<ConstructUseTypeEnum>? types,
  }) {
    if (rawList == null) return const [];
    final List<OneConstructUse> uses = [];
    for (final raw in rawList) {
      if (GoalRecord.isRecord(raw)) continue;
      if (roomId != null && raw['chatId'] != roomId) continue;
      if (types != null &&
          !types.contains(
            ConstructUseTypeEnum.fromString(raw['useType'] as String? ?? ''),
          )) {
        continue;
      }
      uses.add(OneConstructUse.fromJson(Map<String, dynamic>.from(raw)));
    }
    return uses;
  }

  static List<GoalRecord> _parseGoalRecords(Iterable<dynamic>? rawList) => [
    for (final raw in rawList ?? const [])
      if (GoalRecord.isRecord(raw))
        GoalRecord.fromJson(Map<String, dynamic>.from(raw)),
  ];

  static const String _goalRecordsKey = 'goal_records';

  /// The learner's goal records in [language], uploaded and pending, each id
  /// once ([GoalRecord.eachOnce]).
  Future<List<GoalRecord>> getGoalRecords(String language) => _guard(() async {
    final localKeys = (await _localConstructsBox.getAllKeys())
        .where((key) => _isLanguageKey(key, language))
        .toList();
    return GoalRecord.eachOnce([
      ...await _readServerGoalRecords(language),
      for (final batch in await _localConstructsBox.getAll(localKeys))
        ..._parseGoalRecords(batch),
    ]);
  });

  /// Kept beside the derived stats, as the XP total reads them on each sync
  /// and the server's events are too many to walk for them. Like the stats,
  /// they are dropped with the server's data and read again with it.
  Future<List<GoalRecord>> _readServerGoalRecords(String language) async =>
      _parseGoalRecords(
        (await _derivedStatsBox.get(
          _langKey(_goalRecordsKey, language),
        ))?.values,
      );

  Future<int> getLocalConstructCount(String language) => _guard(() async {
    final keys = (await _localConstructsBox.getAllKeys()).where(
      (key) => _isLanguageKey(key, language),
    );
    return keys.length;
  });

  Future<ConstructUses> getConstructUse(
    List<ConstructIdentifier> ids,
    String language,
  ) async {
    assert(ids.isNotEmpty);
    final result = await getConstructUses({ids.first: ids}, language);
    return result[ids.first]!;
  }

  /// One [ConstructUses] per key of [ids], each merged from the server and
  /// local aggregates of every id in its group (server then local, in group
  /// order). All rows are fetched with one `getAll` per box (#8420).
  Future<Map<ConstructIdentifier, ConstructUses>> getConstructUses(
    Map<ConstructIdentifier, List<ConstructIdentifier>> ids,
    String language,
  ) => _guard(() async {
    // Collect the storage keys needed from each of the four aggregate boxes.
    final wanted = <Box<Map>, Set<String>>{};
    for (final group in ids.values) {
      for (final id in group) {
        final key = _langKey(id.storageKey, language);
        (wanted[_aggBox(id.type, false)] ??= {}).add(key);
        (wanted[_aggBox(id.type, true)] ??= {}).add(key);
      }
    }

    final fetched = <Box<Map>, Map<String, Map?>>{};
    await Future.wait(
      wanted.entries.map((e) async {
        final keys = e.value.toList();
        final values = await e.key.getAll(keys);
        fetched[e.key] = Map.fromIterables(keys, values);
      }),
    );

    final Map<ConstructIdentifier, ConstructUses> results = {};
    for (final entry in ids.entries) {
      final group = entry.value;
      // An empty group (id excluded by the merge table) yields an empty
      // construct for the requested id, as the per-id path always did.
      final head = group.isEmpty ? entry.key : group.first;
      final construct = ConstructUses(
        uses: [],
        constructType: head.type,
        lemma: head.lemma,
        category: head.category,
      );

      for (final id in group) {
        final key = _langKey(id.storageKey, language);
        final serverRaw = fetched[_aggBox(id.type, false)]?[key];
        final localRaw = fetched[_aggBox(id.type, true)]?[key];
        if (serverRaw != null) {
          construct.merge(
            ConstructUses.fromJson(Map<String, dynamic>.from(serverRaw)),
          );
        }
        if (localRaw != null) {
          construct.merge(
            ConstructUses.fromJson(Map<String, dynamic>.from(localRaw)),
          );
        }
      }
      results[entry.key] = construct;
    }
    return results;
  });

  /// Deletes the uploaded local batches ([batchKeys], from
  /// [getLocalUseBatches]) and rebuilds [language]'s local aggregates from the
  /// batches that remain.
  ///
  /// Deleting only the uploaded batches is the point (#7720): a use recorded
  /// while an upload was in flight sits in a batch that was NOT in the uploaded
  /// event, and a whole-language wipe here destroyed it before it was ever
  /// sent. Surviving batches are rare and small, so the rebuild is cheap.
  ///
  /// [trimmedBatches] replaces the uses of a batch the server accepted only
  /// part of with the part it did not accept (#9511).
  ///
  /// [unfinishedUpload] replaces the language's record, and null removes it.
  /// It is written in one database transaction with the batches ([_transaction]
  /// is only a lock), so the app closing partway can't leave the two in
  /// disagreement.
  Future<void> clearLocalConstructData(
    String language, {
    required Iterable<String> batchKeys,
    Map<String, List<OneConstructUse>> trimmedBatches = const {},
    UnfinishedUpload? unfinishedUpload,
  }) async {
    await _transaction(() async {
      final deletedBatches = batchKeys.toList();
      // Encoded before the transaction, as in [updateServerAnalytics].
      final trimmed = {
        for (final batch in trimmedBatches.entries)
          batch.key: batch.value.map((u) => u.toJson()).toList(),
      };
      await _writeTogether(
        () async {
          await _writeUnfinishedUpload(language, unfinishedUpload);
          await _localConstructsBox.deleteAll(deletedBatches);
          for (final batch in trimmed.entries) {
            await _localConstructsBox.put(batch.key, batch.value);
          }
        },
        written: {
          _lastEventTimestampBox: [_langKey(_unfinishedUploadKey, language)],
          _localConstructsBox: [...deletedBatches, ...trimmed.keys],
        },
      );

      final survivors = await _readLocalUses(language);

      final localVocabAggKeys =
          (await _aggregatedLocalVocabConstructsBox.getAllKeys())
              .where((key) => _isLanguageKey(key, language))
              .toList();

      final localMorphAggKeys =
          (await _aggregatedLocalMorphConstructsBox.getAllKeys())
              .where((key) => _isLanguageKey(key, language))
              .toList();

      await _aggregatedLocalVocabConstructsBox.deleteAll(localVocabAggKeys);
      await _aggregatedLocalMorphConstructsBox.deleteAll(localMorphAggKeys);

      await _writeLocalAggregates(survivors, language);
    });
  }

  /// Group uses by aggregate key
  Map<String, List<OneConstructUse>> _groupUses(
    List<OneConstructUse> uses,
    String language,
  ) {
    final Map<String, List<OneConstructUse>> grouped = {};
    for (final u in uses) {
      final key = _langKey(u.identifier.storageKey, language);
      (grouped[key] ??= []).add(u);
    }
    return grouped;
  }

  Map<String, ConstructUses> _aggregateConstructs(
    Map<String, List<OneConstructUse>> groups,
    Map<String, Map<dynamic, dynamic>?> existingRaw,
  ) {
    final Map<String, ConstructUses> updates = {};

    for (final entry in groups.entries) {
      final key = entry.key;
      final usesForKey = entry.value;
      final raw = existingRaw[key];

      ConstructUses model;

      if (raw != null) {
        model = ConstructUses.fromJson(Map<String, dynamic>.from(raw));
      } else {
        final u = usesForKey.first;
        model = ConstructUses(
          uses: [],
          constructType: u.constructType,
          lemma: u.lemma,
          category: u.category,
        );
      }

      model.addUses(usesForKey);
      updates[key] = model;
    }

    return updates;
  }

  Future<Map<String, ConstructUses>> _aggregateFromBox(
    Box<Map> box,
    Map<String, List<OneConstructUse>> grouped,
  ) async {
    final keys = grouped.keys.toList();
    final existing = await box.getAll(keys);

    final existingMap = Map.fromIterables(keys, existing);
    return _aggregateConstructs(grouped, existingMap);
  }

  /// Folds [uses] into the local vocab/morph aggregate boxes. Callers run
  /// inside a [_transaction].
  Future<void> _writeLocalAggregates(
    List<OneConstructUse> uses,
    String language,
  ) async {
    if (uses.isEmpty) return;

    final List<OneConstructUse> vocabUses = [];
    final List<OneConstructUse> morphUses = [];
    for (final u in uses) {
      u.constructType == ConstructTypeEnum.vocab
          ? vocabUses.add(u)
          : morphUses.add(u);
    }

    final aggVocabUpdates = await _aggregateFromBox(
      _aggregatedLocalVocabConstructsBox,
      _groupUses(vocabUses, language),
    );

    for (final entry in aggVocabUpdates.entries) {
      await _aggregatedLocalVocabConstructsBox.put(
        entry.key,
        entry.value.toJson(),
      );
    }

    final aggMorphUpdates = await _aggregateFromBox(
      _aggregatedLocalMorphConstructsBox,
      _groupUses(morphUses, language),
    );

    for (final entry in aggMorphUpdates.entries) {
      await _aggregatedLocalMorphConstructsBox.put(
        entry.key,
        entry.value.toJson(),
      );
    }
  }

  /// The uncapped xp sum of every stored aggregate of [type] for [language] —
  /// one entry per storage row (server and local rows for the same construct
  /// are returned separately; callers add them), each tagged with the row's
  /// [ConstructIdentifier].
  ///
  /// This is the cheap read behind the total-XP recompute (#8418): it walks the
  /// raw aggregate JSON and sums `xp` per use, without constructing a
  /// [OneConstructUse] (no DateTime parsing, no enum lookups beyond the
  /// legacy `xp`-less fallback). It must stay equivalent to
  /// `getAggregatedConstructs(...).fold((c) => c.uses.fold(xp))` — see the
  /// differential test in `analytics_database_test.dart`.
  Future<List<({ConstructIdentifier id, int xp})>> getAggregateXPSums(
    ConstructTypeEnum type,
    String language,
  ) => _guard(() async {
    final results = <({ConstructIdentifier id, int xp})>[];

    Future<void> read(Box<Map> box) async {
      final keys = (await box.getAllKeys())
          .where((key) => _isLanguageKey(key, language))
          .toList();
      if (keys.isEmpty) return;
      final values = await box.getAll(keys);
      for (final raw in values) {
        if (raw == null) continue;
        final id = ConstructIdentifier.fromJson(
          Map<String, dynamic>.from(raw['construct_id']),
        );
        results.add((id: id, xp: _rawUsesXP(raw['uses'])));
      }
    }

    await Future.wait([read(_aggBox(type, false)), read(_aggBox(type, true))]);
    return results;
  });

  /// The identifier of every stored aggregate of [type] for [language] that
  /// has at least one use — server rows first in box order, then local-only
  /// rows — with server and local rows for the same construct collapsed to
  /// one entry, exactly the order and membership `getAggregatedConstructs`
  /// yields (its rows with an empty use list contribute nothing downstream).
  ///
  /// This is what the merge table needs at init: it only ever consumed the
  /// identifier of each use, and every use in a row carries the row's
  /// identifier, so the uses themselves are never deserialized here.
  Future<List<ConstructIdentifier>> getAggregateIds(
    ConstructTypeEnum type,
    String language,
  ) => _guard(() async {
    // key → id when the row has uses, null placeholder to hold the server
    // row's position when only its local counterpart has uses.
    final byKey = <String, ConstructIdentifier?>{};

    Future<void> read(Box<Map> box, {required bool server}) async {
      final keys = (await box.getAllKeys())
          .where((key) => _isLanguageKey(key, language))
          .toList();
      if (keys.isEmpty) return;
      final values = await box.getAll(keys);
      for (var i = 0; i < keys.length; i++) {
        final raw = values[i];
        if (raw == null) continue;
        final key = keys[i];
        final uses = raw['uses'];
        final hasUses = uses is List && uses.isNotEmpty;
        if (server) {
          byKey[key] = hasUses
              ? ConstructIdentifier.fromJson(
                  Map<String, dynamic>.from(raw['construct_id']),
                )
              : null;
        } else if (hasUses && byKey[key] == null) {
          // Either a local-only row (appended) or a server row without uses
          // (position kept — LinkedHashMap keeps insertion order on update).
          byKey[key] = ConstructIdentifier.fromJson(
            Map<String, dynamic>.from(raw['construct_id']),
          );
        }
      }
    }

    // Server first so its rows come first; local must see server's placeholders.
    await read(_aggBox(type, false), server: true);
    await read(_aggBox(type, true), server: false);
    return byKey.values.nonNulls.toList();
  });

  /// Sum of `xp` over a raw `uses` JSON list, mirroring
  /// [OneConstructUse.fromJson]'s `xp ?? useType.unrecordedXP` fallback.
  static int _rawUsesXP(dynamic uses) {
    if (uses is! List) return 0;
    var total = 0;
    for (final u in uses) {
      if (u is! Map) continue;
      final xp = u['xp'];
      if (xp is int) {
        total += xp;
      } else if (xp is num) {
        total += xp.toInt();
      } else {
        total += ConstructUseTypeEnum.fromString(u['useType']).unrecordedXP;
      }
    }
    return total;
  }

  Future<List<ConstructUses>> getAggregatedConstructs(
    ConstructTypeEnum type,
    String language,
  ) => _guard(() async {
    Map<String, ConstructUses> combined = {};
    final stopwatch = Stopwatch()..start();

    final localKeys = (await _aggBox(
      type,
      true,
    ).getAllKeys()).where((key) => _isLanguageKey(key, language)).toList();
    final serverKeys = (await _aggBox(
      type,
      false,
    ).getAllKeys()).where((key) => _isLanguageKey(key, language)).toList();

    final serverValues = await _aggBox(type, false).getAll(serverKeys);
    final serverConstructs = serverValues
        .map((e) => ConstructUses.fromJson(Map<String, dynamic>.from(e!)))
        .toList();

    final serverAgg = Map.fromIterables(serverKeys, serverConstructs);

    if (localKeys.isEmpty) {
      combined = serverAgg;
    } else {
      final localValues = await _aggBox(type, true).getAll(localKeys);
      final localConstructs = localValues
          .map((e) => ConstructUses.fromJson(Map<String, dynamic>.from(e!)))
          .toList();

      final localAgg = Map.fromIterables(localKeys, localConstructs);

      combined = Map<String, ConstructUses>.from(serverAgg);
      for (final entry in localAgg.entries) {
        final key = entry.key;
        final localModel = entry.value;

        if (combined.containsKey(key)) {
          final serverModel = combined[key]!;
          serverModel.merge(localModel);
          combined[key] = serverModel;
        } else {
          combined[key] = localModel;
        }
      }
    }

    stopwatch.stop();
    Logs().i("Combining aggregates took ${stopwatch.elapsedMilliseconds} ms");

    return combined.values.toList();
  });

  Future<void> updateUserID(String userID) {
    return _transaction(() async {
      await _lastEventTimestampBox.put(ModelKey.userId, userID);
    });
  }

  Future<void> updateCurrentLanguage(String language) {
    return _transaction(() async {
      await _lastEventTimestampBox.put('current_language', language);
    });
  }

  Future<void> updateAnalyticsRoomId(String roomId) {
    return _transaction(() async {
      await _lastEventTimestampBox.put('analytics_room_id', roomId);
    });
  }

  Future<void> _updateLastUpdated(DateTime timestamp, String language) async {
    return _transaction(() async {
      await _lastEventTimestampBox.put(
        _langKey('last_updated', language),
        timestamp.toIso8601String(),
      );
    });
  }

  Future<void> updateXPOffset(int offset, String language) async {
    return _transaction(() async {
      final stats = await getDerivedStats(language);
      final updatedStats = stats.copyWithOffset(offset);
      await _derivedStatsBox.put(
        _langKey('derived_stats', language),
        updatedStats.toJson(),
      );
    });
  }

  Future<void> updateTotalXP(int totalXP, String language) {
    return _transaction(() async {
      final stats = await getDerivedStats(language);
      final updatedStats = stats.copyWithTotalXP(totalXP);
      await _derivedStatsBox.put(
        _langKey('derived_stats', language),
        updatedStats.toJson(),
      );
    });
  }

  Future<void> updateDerivedStats(
    DerivedAnalyticsDataModel newStats,
    String language,
  ) => _guard(
    () => _derivedStatsBox.put(
      _langKey('derived_stats', language),
      newStats.toJson(),
    ),
  );

  /// Runs [writes] as one database transaction ([_transaction] is only a
  /// lock), so the app closing partway leaves all of them or none (#10364).
  ///
  /// [written] names every key [writes] puts or deletes, by box. On native,
  /// a box caches a write inside a transaction before it is committed, and
  /// reads take no lock, so a read already on its way can put the old value
  /// back in the cache afterwards. The next write would then build on it: a
  /// word's total would lose the uses of this one. Reading the written keys
  /// again once committed settles the cache.
  ///
  /// The web store needs none of this, and is spared its cost on a long
  /// history: each write there sets the cache again as its own request
  /// succeeds, after any read that held the old value has been answered.
  Future<void> _writeTogether(
    Future<void> Function() writes, {
    required Map<Box<dynamic>, Iterable<String>> written,
  }) async {
    if (!kIsWeb) {
      // A box with no cached key list reads it from the database, and one
      // read during the transaction would be cached without the new keys.
      // Cached here, it is kept current by each write.
      for (final box in written.keys) {
        await box.getAllKeys();
      }
    }
    try {
      await _collection.transaction(writes);
    } catch (_) {
      // The boxes' caches already hold the writes the store rolled back.
      clearQuickAccessCaches();
      rethrow;
    }
    if (kIsWeb) return;
    try {
      for (final entry in written.entries) {
        await entry.key.getAllFresh(entry.value.toList());
      }
    } catch (e) {
      // silent-ok: the writes are stored, so the caller must not see them as
      // failed. Empty caches are settled too: every read goes to the store.
      Logs().w('Analytics store: re-read after a commit failed', e);
      clearQuickAccessCaches();
    }
  }

  /// Stores the [events] the store does not hold yet, with their per-word
  /// totals. [historyLoad] replaces the language's record in the same
  /// database transaction, so a page of history and the place to read on from
  /// are never stored one without the other (#10367).
  ///
  /// [buildTotals] is off for a page of a history load, which ends in
  /// [rebuildServerAggregates]: adding a page to the totals rewrites every
  /// word it touches in full, and a long history would pay that once a page.
  Future<void> updateServerAnalytics(
    List<ConstructAnalyticsEvent> events,
    String language, {
    AnalyticsHistoryLoad? historyLoad,
    bool buildTotals = true,
  }) async {
    if (events.isEmpty && historyLoad == null) return;

    final stopwatch = Stopwatch()..start();
    await _transaction(() async {
      DateTime? mostRecent = await getLastEventTimestamp(language);
      final existingEventIds = (await _serverConstructsBox.getAllKeys())
          .where((key) => _isLanguageKey(key, language))
          .map((key) => key.split('|'))
          .where((parts) => parts.length >= 3)
          .map((parts) => parts[1])
          .toSet();

      final List<OneConstructUse> aggregatedVocabUses = [];
      final List<OneConstructUse> aggregatedMorphUses = [];
      final Map<String, List<OneConstructUse>> pendingWrites = {};
      final List<GoalRecord> goalRecords = [];

      for (final event in events) {
        if (existingEventIds.contains(event.event.eventId)) continue;
        final ts = event.event.originServerTs;
        final key = TupleKey(
          event.event.eventId,
          ts.millisecondsSinceEpoch.toString(),
        ).toString();

        if (mostRecent == null || ts.isAfter(mostRecent)) mostRecent = ts;

        pendingWrites[_langKey(key, language)] = event.content.uses;
        goalRecords.addAll(event.content.goalRecords);
        for (final u in event.content.uses) {
          u.constructType == ConstructTypeEnum.vocab
              ? aggregatedVocabUses.add(u)
              : aggregatedMorphUses.add(u);
        }
      }

      if (pendingWrites.isEmpty) {
        if (historyLoad != null) await _writeHistoryLoad(language, historyLoad);
        return;
      }

      final records = goalRecords.isEmpty
          ? null
          : GoalRecord.eachOnce([
              ...await _readServerGoalRecords(language),
              ...goalRecords,
            ]);
      final aggVocabUpdates = !buildTotals
          ? const <String, ConstructUses>{}
          : await _aggregateFromBox(
              _aggregatedServerVocabConstructsBox,
              _groupUses(aggregatedVocabUses, language),
            );
      final aggMorphUpdates = !buildTotals
          ? const <String, ConstructUses>{}
          : await _aggregateFromBox(
              _aggregatedServerMorphConstructsBox,
              _groupUses(aggregatedMorphUses, language),
            );
      // Encoded before the transaction: a throw inside one leaves the store's
      // batch open, and every later write would join it and be lost.
      final writes = <Box<dynamic>, Map<String, Object>>{
        if (records != null)
          _derivedStatsBox: {
            _langKey(_goalRecordsKey, language): {
              for (final record in records) record.id!: record.toJson(),
            },
          },
        _serverConstructsBox: {
          for (final e in pendingWrites.entries)
            e.key: e.value.map((u) => u.toJson()).toList(),
        },
        _aggregatedServerVocabConstructsBox: {
          for (final e in aggVocabUpdates.entries) e.key: e.value.toJson(),
        },
        _aggregatedServerMorphConstructsBox: {
          for (final e in aggMorphUpdates.entries) e.key: e.value.toJson(),
        },
        _lastEventTimestampBox: {
          _langKey('last_event_timestamp', language): mostRecent!
              .toIso8601String(),
          if (historyLoad != null)
            _langKey(_historyLoadKey, language): historyLoad.toJsonString(),
        },
      };

      await _writeTogether(() async {
        for (final box in writes.entries) {
          for (final row in box.value.entries) {
            await box.key.put(row.key, row.value);
          }
        }
      }, written: {for (final box in writes.entries) box.key: box.value.keys});
    });

    await _updateLastUpdated(DateTime.now(), language);

    stopwatch.stop();
    Logs().i(
      "Server analytics update took ${stopwatch.elapsedMilliseconds} ms",
    );
  }

  /// Rebuilds [language]'s per-word totals from the server events the store
  /// holds, and marks its history complete. It ends every history load, whose
  /// pages are stored without totals. For a store filled before
  /// [AnalyticsHistoryLoad] was kept it is also the repair: its totals can be
  /// missing where a load was cut short, and a word with no totals has no XP
  /// limit (#10364).
  ///
  /// [markComplete] is off for a load that stopped partway on a store already
  /// in use: its pages have no totals yet, and the learner is shown the store.
  Future<void> rebuildServerAggregates(
    String language, {
    bool markComplete = true,
  }) => _transaction(() async {
    final eventKeys = (await _serverConstructsBox.getAllKeys())
        .where((key) => _isLanguageKey(key, language))
        .toList();
    final List<OneConstructUse> vocabUses = [];
    final List<OneConstructUse> morphUses = [];
    for (final raw in await _serverConstructsBox.getAll(eventKeys)) {
      for (final use in _parseUses(raw)) {
        use.constructType == ConstructTypeEnum.vocab
            ? vocabUses.add(use)
            : morphUses.add(use);
      }
    }

    final staleVocabKeys =
        (await _aggregatedServerVocabConstructsBox.getAllKeys())
            .where((key) => _isLanguageKey(key, language))
            .toList();
    final staleMorphKeys =
        (await _aggregatedServerMorphConstructsBox.getAllKeys())
            .where((key) => _isLanguageKey(key, language))
            .toList();
    final vocabTotals = {
      for (final entry in _aggregateConstructs(
        _groupUses(vocabUses, language),
        const {},
      ).entries)
        entry.key: entry.value.toJson(),
    };
    final morphTotals = {
      for (final entry in _aggregateConstructs(
        _groupUses(morphUses, language),
        const {},
      ).entries)
        entry.key: entry.value.toJson(),
    };

    final removedVocabKeys = [
      for (final key in staleVocabKeys)
        if (!vocabTotals.containsKey(key)) key,
    ];
    final removedMorphKeys = [
      for (final key in staleMorphKeys)
        if (!morphTotals.containsKey(key)) key,
    ];
    await _writeTogether(
      () async {
        // Only the rows no rebuilt total replaces, and one at a time: inside
        // a transaction the web store's `deleteAll` runs its deletes after
        // the puts that follow it, and would remove the rows just written.
        for (final key in removedVocabKeys) {
          await _aggregatedServerVocabConstructsBox.delete(key);
        }
        for (final key in removedMorphKeys) {
          await _aggregatedServerMorphConstructsBox.delete(key);
        }
        for (final entry in vocabTotals.entries) {
          await _aggregatedServerVocabConstructsBox.put(entry.key, entry.value);
        }
        for (final entry in morphTotals.entries) {
          await _aggregatedServerMorphConstructsBox.put(entry.key, entry.value);
        }
        if (markComplete) {
          await _writeHistoryLoad(
            language,
            const AnalyticsHistoryLoad.finished(),
          );
        }
      },
      written: {
        _aggregatedServerVocabConstructsBox: [
          ...removedVocabKeys,
          ...vocabTotals.keys,
        ],
        _aggregatedServerMorphConstructsBox: [
          ...removedMorphKeys,
          ...morphTotals.keys,
        ],
        if (markComplete)
          _lastEventTimestampBox: [_langKey(_historyLoadKey, language)],
      },
    );
  });

  Future<void> updateLocalAnalytics(
    List<OneConstructUse> uses,
    String language,
  ) async {
    if (uses.isEmpty) return;

    final stopwatch = Stopwatch()..start();
    await _transaction(() async {
      // Store local constructs. The sequence suffix keeps two batches written
      // in the same millisecond on distinct keys — a bare timestamp key let
      // the second put silently overwrite the first, whose uses were then
      // never uploaded (#7720).
      final key =
          '${DateTime.now().millisecondsSinceEpoch}-${_localBatchSeq++}';
      await _localConstructsBox.put(
        _langKey(key, language),
        uses.map((u) => u.toJson()).toList(),
      );

      await _writeLocalAggregates([
        for (final use in uses)
          if (use is! GoalRecord) use,
      ], language);
    });

    await _updateLastUpdated(DateTime.now(), language);

    stopwatch.stop();
    Logs().i("Local analytics update took ${stopwatch.elapsedMilliseconds} ms");
  }
}
