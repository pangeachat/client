part of "../../pangea/extensions/pangea_room_extension.dart";

extension AnalyticsRoomExtension on Room {
  bool get isAnalyticsRoom => roomType == PangeaRoomTypes.analytics;

  String? get madeForLang {
    final creationContent = getState(EventTypes.RoomCreate)?.content;
    return creationContent?.tryGet<String>(ModelKey.langCode) ??
        creationContent?.tryGet<String>(ModelKey.oldLangCode);
  }

  bool _isMadeForLang(String langCode) {
    final creationContent = getState(EventTypes.RoomCreate)?.content;
    return creationContent?.tryGet<String>(ModelKey.langCode) == langCode ||
        creationContent?.tryGet<String>(ModelKey.oldLangCode) == langCode;
  }

  bool isAnalyticsRoomOfUser(String userId) =>
      isAnalyticsRoom && isMadeByUser(userId) && analyticsStatus.isCanonical;

  bool isAnalyticsRoomOfUserForLanguage({
    required String userID,
    required LanguageModel lang,
  }) => isAnalyticsRoomOfUser(userID) && _isMadeForLang(lang.langCodeShort);

  /// How many construct events one request asks the server for.
  static const int _analyticsHistoryPageSize = 250;

  /// One page of the construct events [userId] sent here, from [from] toward
  /// the room's start. Read from the server and not the room's timeline: the
  /// timeline is shared with whatever else has the room open, keeps a failed
  /// send as an event (#9511), and gives no sign of where its events stop.
  Future<AnalyticsHistoryPage> getAnalyticsHistoryPage({
    required String userId,
    String? from,
  }) async {
    final page = await client.getRoomEvents(
      id,
      Direction.b,
      from: from,
      limit: _analyticsHistoryPageSize,
      filter: jsonEncode(
        StateFilter(
          types: [PangeaEventTypes.construct],
          senders: [userId],
        ).toJson(),
      ),
    );
    final end = page.end;
    return AnalyticsHistoryPage(
      events: [
        for (final event in page.chunk)
          if (event.type == PangeaEventTypes.construct &&
              event.senderId == userId)
            ConstructAnalyticsEvent(event: Event.fromMatrixEvent(event, this)),
      ],
      olderFrom: end == null || end == from ? null : end,
    );
  }

  /// Every construct event [userId] sent here, newest first, back to the
  /// room's start or to the first page holding an event older than [since].
  /// A failed request throws, so that part of the history is never taken for
  /// all of it (#10367).
  Future<List<ConstructAnalyticsEvent>> getAnalyticsEvents({
    required String userId,
    DateTime? since,
  }) async {
    final events = <ConstructAnalyticsEvent>[];
    String? from;
    while (true) {
      final page = await getAnalyticsHistoryPage(userId: userId, from: from);
      events.addAll(page.events);
      final reachedSince =
          since != null &&
          page.events.any((e) => e.event.originServerTs.isBefore(since));
      if (page.reachedRoomStart || reachedSince) return events;
      from = page.olderFrom;
    }
  }

  /// Sends [batches] of construct uses in order and reports which of them the
  /// server accepted.
  ///
  /// No pending copy is shown: nothing displays this room, and a pending copy
  /// reads as the server's on `onSync` and outlives a failed send (#9511).
  Future<ConstructsUploadResult> sendConstructsEvent(
    List<List<OneConstructUse>> batches,
  ) async {
    // It's possible that the user has no info to send yet, but to prevent trying
    // to load the data over and over again, we'll sometimes send an empty event to
    // indicate that we have checked and there was no data.
    if (batches.every((batch) => batch.isEmpty)) {
      final eventId = await _sendConstructUses([]);
      return ConstructsUploadResult(
        batchCount: batches.length,
        acceptedBatchCount: eventId == null ? 0 : batches.length,
        partlyAcceptedUseCount: 0,
        acceptedEventIds: [?eventId],
      );
    }

    final acceptedEventIds = <String>[];
    var acceptedBatchCount = 0;
    var partlyAcceptedUseCount = 0;
    for (final event in PackedConstructEvent.pack(batches)) {
      final eventId = await _sendConstructUses(event.uses);
      // The events after a refused one would most likely be refused too, and
      // each refusal costs the SDK's full send timeout.
      if (eventId == null) break;
      acceptedEventIds.add(eventId);
      acceptedBatchCount = event.completedBatchCount;
      partlyAcceptedUseCount = event.sentUsesOfSplitBatch;

      // Send-then-POST: the Matrix write is already durable; now best-effort
      // dual-write this batch to the teacher-BFF under its REAL event id. This
      // is a no-op unless the feature is enabled + a BFF URL is configured, and
      // it never throws — a failure is swallowed and cannot affect this flow.
      _dualWriteConstructUses(eventId, event.uses);
    }

    return ConstructsUploadResult(
      batchCount: batches.length,
      acceptedBatchCount: acceptedBatchCount,
      partlyAcceptedUseCount: partlyAcceptedUseCount,
      acceptedEventIds: acceptedEventIds,
    );
  }

  /// The uses, as stored JSON, in each construct event the user sent here
  /// since [since], by event id, read from the server: the device may not have synced the
  /// newest yet. Not parsed into [ConstructAnalyticsModel], which drops audio
  /// rows.
  Future<Map<String, List<Object?>>> getServerConstructUses({
    required DateTime since,
  }) async {
    final filter = jsonEncode(
      StateFilter(
        types: [PangeaEventTypes.construct],
        senders: [?client.userID],
      ).toJson(),
    );
    final uses = <String, List<Object?>>{};
    String? from;
    while (true) {
      final page = await client.getRoomEvents(
        id,
        Direction.b,
        from: from,
        limit: 20,
        filter: filter,
      );
      for (final event in page.chunk) {
        uses[event.eventId] =
            event.content.tryGetList<Object?>('uses') ?? const [];
      }
      final oldest = page.chunk.lastOrNull?.originServerTs;
      if (oldest != null && oldest.isBefore(since)) return uses;
      if (page.end == null || page.end == from) return uses;
      from = page.end;
    }
  }

  /// The id the server gave the event, or null when it did not accept it.
  ///
  /// The SDK returns null for most refusals but throws for a few (`M_FORBIDDEN`,
  /// an event over its size limit). Those are caught here so that an upload
  /// still reports the events accepted before the refused one.
  Future<String?> _sendConstructUses(List<OneConstructUse> uses) async {
    try {
      return await sendEvent(
        ConstructAnalyticsModel(uses: uses).toJson(),
        type: PangeaEventTypes.construct,
        displayPendingEvent: false,
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"roomId": id, "useCount": uses.length},
      );
      return null;
    }
  }

  /// Fire-and-forget the best-effort analytics dual-write for one sent batch.
  ///
  /// Deliberately NOT awaited: the construct event is already written to Matrix
  /// (the durable source of truth), so the dual-write is a pure side-channel and
  /// must not add latency or failure surface to [sendConstructsEvent]. The repo
  /// never throws; this only guards the pre-condition (a self-owned analytics
  /// room) before firing.
  void _dualWriteConstructUses(String eventId, List<OneConstructUse> chunk) {
    // The endpoint's ownership check requires the caller to be the analytics
    // room creator; only dual-write our OWN analytics room.
    if (!isAnalyticsRoomOfUser(client.userID ?? "")) return;

    // Defer the ENTIRE dual-write onto the event loop. `unawaited` alone would
    // still run postConstructUses synchronously up to its first `await` (the env
    // reads + `jsonEncode` of a near-max chunk) INSIDE sendConstructsEvent,
    // adding latency between Matrix sends for a large backlog. Wrapping in
    // `Future(...)` schedules all of that work off the current stack; the
    // trailing `.catchError` is belt-and-suspenders (the repo never throws).
    // silent-ok: the repo reports its own failures.
    unawaited(
      Future<void>(() async {
        await AnalyticsEventsRepo.postConstructUses(
          analyticsRoomId: id,
          matrixEventId: eventId,
          uses: chunk,
          accessToken: client.accessToken,
        );
      }).catchError((_) {}),
    );
  }
}
