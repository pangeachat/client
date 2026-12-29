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

  AnalyticsSyncController({required this.client, required this.dataService});

  LanguageModel? get _l2 => MatrixState.pangeaController.userController.userL2;

  void start() {
    _subscription ??= client.onSync.stream.listen(_onSync);
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }

  Future<void> _onSync(SyncUpdate update) async {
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
    final constructEvents = events
        .map(
          (e) => ConstructAnalyticsEvent(
            event: Event.fromMatrixEvent(e, analyticsRoom),
          ),
        )
        .where((e) => e.event.status == EventStatus.synced)
        .toList();

    if (constructEvents.isEmpty) return;
    await dataService.updateDispatcher.sendServerAnalyticsUpdate(
      constructEvents,
      language,
    );
  }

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
  Future<void> _loadNewerEvents(Room analyticsRoom, String language) async {
    final events = await analyticsRoom.getAnalyticsEvents(
      userId: client.userID!,
      since: await dataService.getLastUpdatedAnalytics(language),
    );
    if (events.isEmpty) return;
    await dataService.updateServerAnalytics(events, language);
  }

  Room? _getAnalyticsRoom() {
    final l2 = _l2;
    if (l2 == null) return null;
    return client.ownAnalyticsRoomLocal(lang: l2);
  }
}
