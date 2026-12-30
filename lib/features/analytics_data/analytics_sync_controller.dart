import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/analytics_constants.dart';
import 'package:fluffychat/features/analytics/analytics_history_page.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/constructs_event.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_history_load.dart';
import 'package:fluffychat/features/analytics_data/analytics_settings_model.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/lemmas/user_set_lemma_info.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';

enum _AnalyticsUpdateEvent {
  constructAnalytics,
  activityAnalytics,
  lemmaInfo,
  blockedConstruct;

  String get eventType {
    switch (this) {
      case _AnalyticsUpdateEvent.constructAnalytics:
        return PangeaEventTypes.construct;
      case _AnalyticsUpdateEvent.activityAnalytics:
        return PangeaEventTypes.activityRoomIds;
      case _AnalyticsUpdateEvent.lemmaInfo:
        return PangeaEventTypes.userSetLemmaInfo;
      case _AnalyticsUpdateEvent.blockedConstruct:
        return PangeaEventTypes.analyticsSettings;
    }
  }
}

class AnalyticsSyncController {
  final Client client;
  final AnalyticsDataService dataService;

  StreamSubscription? _subscription;

  /// The analytics room's events that sync brings while [bulkUpdate] reads
  /// the room, kept until it has stored what it read. Null when none is
  /// running.
  List<MatrixEvent>? _held;

  /// The room that read is of. The learner's target language can change
  /// while it runs, and the events of that language's room are not its.
  Room? _heldRoom;

  AnalyticsSyncController({required this.client, required this.dataService});

  LanguageModel? get _l2 => MatrixState.pangeaController.userController.userL2;

  void start() {
    _subscription ??= client.onSync.stream.listen(_onSync);
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    _held = null;
    _heldRoom = null;
  }

  Future<void> _onSync(SyncUpdate update) async {
    final held = _held;
    if (held != null) {
      held.addAll(
        update.rooms?.join?[_heldRoom?.id]?.timeline?.events?.where(
              (e) =>
                  e.type == PangeaEventTypes.construct &&
                  e.senderId == client.userID,
            ) ??
            const [],
      );
      return;
    }

    final analyticsRoom = _getAnalyticsRoom();
    final l2 = _l2;
    if (analyticsRoom == null || l2 == null) return;

    final roomUpdates = update.rooms?.join?[analyticsRoom.id]?.timeline?.events;
    if (roomUpdates == null) return;

    for (final type in _AnalyticsUpdateEvent.values) {
      await _dispatchSyncEvents(
        type,
        roomUpdates,
        analyticsRoom,
        l2.langCodeShort,
      );
    }
  }

  Future<void> _dispatchSyncEvents(
    _AnalyticsUpdateEvent type,
    List<MatrixEvent> events,
    Room analyticsRoom,
    String language,
  ) async {
    final updates = events
        .where((e) => e.type == type.eventType && e.senderId == client.userID)
        .toList();

    switch (type) {
      case _AnalyticsUpdateEvent.constructAnalytics:
        await _onConstructEvents(updates, analyticsRoom, language);
        break;
      case _AnalyticsUpdateEvent.activityAnalytics:
        _onActivityEvents(updates);
        break;
      case _AnalyticsUpdateEvent.lemmaInfo:
        _onLemmaInfoEvents(updates);
        break;
      case _AnalyticsUpdateEvent.blockedConstruct:
        await _onAnalyticsSettingsEvents(updates, language);
        break;
    }
  }

  Future<void> _onConstructEvents(
    List<MatrixEvent> events,
    Room analyticsRoom,
    String language,
  ) async {
    final constructEvents = _syncedConstructEvents(events, analyticsRoom);
    if (constructEvents.isEmpty) return;
    await dataService.updateDispatcher.sendServerAnalyticsUpdate(
      constructEvents,
      language,
    );
  }

  List<ConstructAnalyticsEvent> _syncedConstructEvents(
    List<MatrixEvent> events,
    Room analyticsRoom,
  ) => events
      .map(
        (e) => ConstructAnalyticsEvent(
          event: Event.fromMatrixEvent(e, analyticsRoom),
        ),
      )
      .where((e) => e.event.status == EventStatus.synced)
      .toList();

  void _onActivityEvents(List<MatrixEvent> events) {
    for (final event in events) {
      if (event.content[AnalyticsConstants.roomIds] is! List) continue;
      final roomIds = List<String>.from(
        event.content[AnalyticsConstants.roomIds]! as List,
      );
      final prevContent =
          event.unsigned?['prev_content'] as Map<String, Object?>?;
      final prevRoomIds =
          prevContent != null && prevContent[AnalyticsConstants.roomIds] is List
          ? List<String>.from(prevContent[AnalyticsConstants.roomIds] as List)
          : [];
      final newRoomIds = roomIds
          .where((id) => !prevRoomIds.contains(id))
          .toList();

      if (newRoomIds.isNotEmpty) {
        dataService.updateDispatcher.sendActivityAnalyticsUpdate(null);
      }
    }
  }

  void _onLemmaInfoEvents(List<MatrixEvent> events) {
    for (final event in events) {
      if (event.stateKey == null) continue;
      final cID = ConstructIdentifier.fromString(event.stateKey!);
      if (cID == null) continue;

      final update = UserSetLemmaInfo.fromJson(event.content);
      dataService.updateDispatcher.sendLemmaInfoUpdate(cID, update);
    }
  }

  /// What changed in one analytics-settings state event, in BOTH directions.
  ///
  /// Static and pure so the diff is testable without pumping a client — the
  /// removal half in particular, which an earlier version dropped entirely by
  /// computing additions only and skipping the event when there were none, so
  /// undoing a block produced no reaction anywhere (#6803).
  @visibleForTesting
  static ({Set<ConstructIdentifier> blocked, Set<ConstructIdentifier> restored})
  diffAnalyticsSettings(
    Map<String, dynamic> content,
    Map<String, Object?>? prevContent,
  ) {
    final newBlocked = AnalyticsSettingsModel.fromJson(
      content,
    ).blockedConstructs;
    final prevBlocked = prevContent != null
        ? AnalyticsSettingsModel.fromJson(prevContent).blockedConstructs
        : <ConstructIdentifier>{};

    return (
      blocked: newBlocked.where((c) => !prevBlocked.contains(c)).toSet(),
      restored: prevBlocked.where((c) => !newBlocked.contains(c)).toSet(),
    );
  }

  Future<void> _onAnalyticsSettingsEvents(
    List<MatrixEvent> events,
    String language,
  ) async {
    for (final event in events) {
      final diff = diffAnalyticsSettings(
        event.content,
        event.unsigned?['prev_content'] as Map<String, Object?>?,
      );

      if (diff.blocked.isNotEmpty) {
        await dataService.updateDispatcher.sendBlockedConstructsUpdate(
          diff.blocked,
          language,
        );
      }

      if (diff.restored.isNotEmpty) {
        await dataService.updateDispatcher.sendRestoredConstructsUpdate(
          diff.restored,
          language,
        );
      }
    }
  }

  /// Brings the store up to the analytics room: its whole history first, if
  /// the store has not held it yet, then what is newer than the store.
  ///
  /// A read that fails on a store being filled for the first time throws, so
  /// the learner is not shown part of their history as all of it. One that
  /// fails on a store already in use is reported and leaves the store as it
  /// was, to be tried on the next start (#10367).
  Future<void> bulkUpdate(String language) async {
    final analyticsRoom = _getAnalyticsRoom();
    if (analyticsRoom == null) {
      // No room, no history: what the learner does from here is all of it.
      await dataService.markHistoryComplete(language);
      return;
    }

    // Listening starts before the read, and what arrives during it is kept
    // until the read is stored: an upload from another device in that time
    // is in neither the pages read nor a sync yet to come (#10394).
    start();
    _held = [];
    _heldRoom = analyticsRoom;
    try {
      await _readRoom(analyticsRoom, language);
      await _storeHeld(analyticsRoom, language);
    } catch (_) {
      // A new device that could not read its history keeps nothing from
      // sync: an event stored now would move the store's newest time past
      // the ones the next start's read has to ask for.
      dispose();
      rethrow;
    }
  }

  Future<void> _readRoom(Room analyticsRoom, String language) async {
    final load = await dataService.getHistoryLoad(language);
    if (!load.complete) {
      try {
        await _loadHistory(analyticsRoom, language, load);
      } catch (e, s) {
        if (!load.predatesRecord) rethrow;
        _reportFailedRead(e, s, analyticsRoom, language);
        await dataService.settlePartialHistory(language);
        return;
      }
    }
    try {
      await _loadNewerEvents(analyticsRoom, language);
    } catch (e, s) {
      _reportFailedRead(e, s, analyticsRoom, language);
    }
  }

  /// Stores the construct events held during the read, and goes back to
  /// handling updates as they arrive. The store skips the events the read
  /// already brought.
  Future<void> _storeHeld(Room analyticsRoom, String language) async {
    final events = _syncedConstructEvents(_held ?? const [], analyticsRoom);
    _held = null;
    _heldRoom = null;
    if (events.isEmpty) return;
    final newest = await dataService.getLastUpdatedAnalytics(language);
    try {
      await dataService.updateServerAnalytics(events, language);
    } catch (e, s) {
      _reportFailedRead(e, s, analyticsRoom, language);
      // The next event sync brings moves the store's newest time past these.
      await dataService.oweNewerEvents(language, newest ?? _roomStart);
    }
  }

  /// Asked from, a read of newer events reads the whole room.
  static final _roomStart = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  void _reportFailedRead(
    Object error,
    StackTrace stackTrace,
    Room analyticsRoom,
    String language,
  ) => ErrorHandler.logError(
    e: error,
    s: stackTrace,
    data: {'analyticsRoomId': analyticsRoom.id, 'language': language},
  );

  static const _refusalsOfTheCaller = {
    MatrixError.M_LIMIT_EXCEEDED,
    MatrixError.M_FORBIDDEN,
    MatrixError.M_UNKNOWN_TOKEN,
  };

  /// Reads [analyticsRoom] back to its start, a page at a time. Each page is
  /// stored with where the next begins, so a read that stops goes on from
  /// there.
  Future<void> _loadHistory(
    Room analyticsRoom,
    String language,
    AnalyticsHistoryLoad load,
  ) async {
    var from = load.resumeFrom;
    while (true) {
      final AnalyticsHistoryPage page;
      try {
        page = await analyticsRoom.getAnalyticsHistoryPage(
          userId: client.userID!,
          from: from,
        );
      } on MatrixException catch (e) {
        // The server no longer takes the stored place: start from the newest
        // event. The store skips the events it already holds. A refusal that
        // is about the caller keeps the place for the next try.
        if (from == null ||
            from != load.resumeFrom ||
            _refusalsOfTheCaller.contains(e.error)) {
          rethrow;
        }
        from = null;
        continue;
      }
      await dataService.storeHistoryPage(page, language, load);
      if (page.reachedRoomStart) break;
      from = page.olderFrom;
    }
    await dataService.finishHistoryLoad(language);
  }

  /// Reads the events newer than the store's newest and stores them in one
  /// go: stored a page at a time, a read that stopped would leave a gap that
  /// no later read asks for.
  ///
  /// A read that fails records the time it asked from. The store's newest
  /// time moves on with the events that arrive by sync, and a read from
  /// there would skip the ones this read missed.
  Future<void> _loadNewerEvents(Room analyticsRoom, String language) async {
    final owedSince = (await dataService.getHistoryLoad(
      language,
    )).newerOwedSince;
    final since =
        owedSince ?? await dataService.getLastUpdatedAnalytics(language);
    try {
      final events = await analyticsRoom.getAnalyticsEvents(
        userId: client.userID!,
        since: since,
      );
      if (events.isNotEmpty) {
        await dataService.updateServerAnalytics(events, language);
      }
    } catch (_) {
      await dataService.oweNewerEvents(language, since ?? _roomStart);
      rethrow;
    }
    await dataService.settleNewerEvents(language);
  }

  Room? _getAnalyticsRoom() {
    final l2 = _l2;
    if (l2 == null) return null;
    return client.ownAnalyticsRoomLocal(lang: l2);
  }
}
