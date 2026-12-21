part of "pangea_room_extension.dart";

extension EventsRoomExtension on Room {
  /// Leaves the course, then stops sharing analytics with its teachers and
  /// leaves its chats. The homeserver refuses a managed student's leave
  /// (managed-accounts.instructions.md): that throws, having changed nothing.
  Future<void> leaveSpace() async {
    if (!isSpace) {
      debugPrint("room is not a space!");
      return;
    }

    try {
      await leaveIgnoringUnknownRoom();
    } catch (e) {
      // With no answer from the homeserver, the leave may still have gone
      // through; then the sharing must still stop.
      if (e is MatrixException || !await _leftOnServer()) {
        // The caller reports the failure; this names the course in it.
        Sentry.addBreadcrumb(
          Breadcrumb(message: 'course leave failed', data: {'roomID': id}),
        );
        rethrow;
      }
    }

    // Leaving stops the sharing (course-analytics-access.instructions.md);
    // a failure is reported, and the student has left either way.
    try {
      await client.removeCourseTeachersFromAnalytics(this);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomID': id});
    }

    for (final child in spaceChildren) {
      if (child.roomId == null) continue;
      final Room? room = client.getRoomById(child.roomId!);
      // Kept on leave, unlike rooms that are only hidden from the lists. A
      // room a teacher joined only to review is left with the course
      // (activities.instructions.md, "Activity session chat list rows").
      if (room == null || room.isAnalyticsRoom || room.hasArchivedActivity) {
        continue;
      }
      try {
        await room.leave();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {'roomID': room.id});
      }
    }
  }

  /// Whether the homeserver has the student as left, read after a leave whose
  /// answer never arrived. False when it cannot be read either.
  Future<bool> _leftOnServer() async {
    try {
      final member = await client.getRoomStateWithKey(
        id,
        EventTypes.RoomMember,
        client.userID!,
      );
      return member['membership'] == Membership.leave.name;
    }
    // silent-ok: the leave's own failure is rethrown and reported instead.
    catch (_) {
      return false;
    }
  }

  /// Reacts to [eventId] with [key]. The SDK keeps a failed send in the timeline
  /// as an errored local echo, which renders as a delivered reaction (#9167).
  Future<void> sendReactionOrDiscard(String eventId, String key) async {
    final txid = client.generateUniqueTransactionId();
    final data = {'roomId': id, 'eventId': eventId};
    try {
      if (await sendReaction(eventId, key, txid: txid) != null) return;
      ErrorHandler.logError(
        e: 'Reaction failed to send',
        data: {...data, ...sendFailureData(txid)},
      );
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: data);
    }
    final failedEcho = await client.database.getEventById(txid, this);
    await failedEcho?.cancelSend();
  }

  Future<Event?> sendPangeaEvent({
    required Map<String, dynamic> content,
    required String parentEventId,
    required String type,
  }) async {
    // silent-ok: the server would refuse it, as in a course's Announcements
    // chat; callers keep what the learner needs on the device (#9833).
    if (!canSendEvent(type)) return null;
    final initialMembership = membership;
    try {
      // Scrubbed: event content holds transcripts and message text (#10191).
      Sentry.addBreadcrumb(Breadcrumb(data: ReportData.scrub(content)));
      if (parentEventId.contains("Pangea Chat")) {
        debugger(when: kDebugMode);
        Sentry.addBreadcrumb(
          Breadcrumb(
            message:
                "sendPangeaEvent with likely invalid parentEventId $parentEventId",
          ),
        );
      }
      final Map<String, dynamic> repContent = {
        // what is the functionality of m.reference?
        "m.relates_to": {"rel_type": type, "event_id": parentEventId},
        type: content,
      };

      final String? newEventId = await sendEvent(repContent, type: type);

      if (newEventId == null) {
        debugger(when: kDebugMode);
        return null;
      }

      //PTODO - handle the frequent case of a null newEventId
      final Event? newEvent = await getEventById(newEventId);

      if (newEvent == null) {
        debugger(when: kDebugMode);
      }

      return newEvent;
    } catch (err, stack) {
      // debugger(when: kDebugMode);
      ErrorHandler.logError(
        e: err,
        s: stack,
        data: {
          "type": type,
          "parentEventId": parentEventId,
          "content": ReportData.scrub(content),
          "roomMembership": membership.name,
          "initialMembership": initialMembership.name,
        },
      );
      return null;
    }
  }

  Map<String, dynamic> _getEventContent(
    Map<String, dynamic> content,
    Event? inReplyTo,
    String? editEventId,
  ) {
    final html = markdown(
      content['body'],
      getEmotePacks: () => getImagePacksFlat(ImagePackUsage.emoticon),
      getMention: getMention,
    );
    // if the decoded html is the same as the body, there is no need in sending a formatted message
    if (HtmlUnescape().convert(html.replaceAll(RegExp(r'<br />\n?'), '\n')) !=
        content['body']) {
      content['format'] = 'org.matrix.custom.html';
      content['formatted_body'] = html;
    }

    if (inReplyTo != null) {
      var replyText = '<${inReplyTo.senderId}> ${inReplyTo.body}';
      replyText = replyText.split('\n').map((line) => '> $line').join('\n');
      content['format'] = 'org.matrix.custom.html';
      // be sure that we strip any previous reply fallbacks
      final replyHtml =
          (inReplyTo.formattedText.isNotEmpty
                  ? inReplyTo.formattedText
                  : htmlEscape.convert(inReplyTo.body).replaceAll('\n', '<br>'))
              .replaceAll(
                RegExp(
                  r'<mx-reply>.*</mx-reply>',
                  caseSensitive: false,
                  multiLine: false,
                  dotAll: true,
                ),
                '',
              );
      final repliedHtml =
          content.tryGet<String>('formatted_body') ??
          htmlEscape
              .convert(content.tryGet<String>('body') ?? '')
              .replaceAll('\n', '<br>');
      content['formatted_body'] =
          '<mx-reply><blockquote><a href="https://matrix.to/#/${inReplyTo.roomId!}/${inReplyTo.eventId}">In reply to</a> <a href="https://matrix.to/#/${inReplyTo.senderId}">${inReplyTo.senderId}</a><br>$replyHtml</blockquote></mx-reply>$repliedHtml';
      // We escape all @room-mentions here to prevent accidental room pings when an admin
      // replies to a message containing that!
      content['body'] =
          '${replyText.replaceAll('@room', '@\u200broom')}\n\n${content.tryGet<String>('body') ?? ''}';
      content['m.relates_to'] = {
        'm.in_reply_to': {'event_id': inReplyTo.eventId},
      };
    }

    if (editEventId != null) {
      final newContent = content.copy();
      content['m.new_content'] = newContent;
      content['m.relates_to'] = {
        'event_id': editEventId,
        'rel_type': RelationshipTypes.edit,
      };
      if (content['body'] is String) {
        content['body'] = '* ${content['body']}';
      }
      if (content['formatted_body'] is String) {
        content['formatted_body'] = '* ${content['formatted_body']}';
      }
    }

    return content;
  }

  Future<String> sendFakeMessage({
    required String text,
    Event? inReplyTo,
    String? editEventId,
  }) async {
    // Create new transaction id
    final messageID = client.generateUniqueTransactionId();

    final baseContent = <String, dynamic>{
      'msgtype': MessageTypes.Text,
      'body': text,
    };

    final content = _getEventContent(baseContent, inReplyTo, editEventId);
    final Event event = Event(
      content: content,
      type: EventTypes.Message,
      senderId: client.userID!,
      eventId: messageID,
      room: this,
      originServerTs: DateTime.now(),
      status: EventStatus.sending,
      unsigned: {
        messageSendingStatusKey: EventStatus.sending.intValue,
        'transaction_id': messageID,
      },
    );

    final syncUpdate = SyncUpdate(
      nextBatch: '',
      rooms: RoomsUpdate(
        join: {
          id: JoinedRoomUpdate(timeline: TimelineUpdate(events: [event])),
        },
      ),
    );
    await client.database.transaction(() async {
      await client.handleSync(syncUpdate);
    });
    return messageID;
  }

  Future<String?> pangeaSendTextEvent(
    String message, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    bool parseMarkdown = true,
    bool parseCommands = false,
    String msgtype = MessageTypes.Text,
    String? threadRootEventId,
    String? threadLastEventId,
    PangeaRepresentation? originalWritten,
    PangeaMessageTokens? tokensSent,
    PangeaMessageTokens? tokensWritten,
    ChoreoRecordModel? choreo,
    String? messageTag,
  }) {
    // if (parseCommands) {
    //   return client.parseAndRunCommand(
    //     this,
    //     message,
    //     inReplyTo: inReplyTo,
    //     editEventId: editEventId,
    //     txid: txid,
    //     threadRootEventId: threadRootEventId,
    //     threadLastEventId: threadLastEventId,
    //   );
    // }

    final event = <String, dynamic>{'msgtype': msgtype, 'body': message};
    if (choreo != null) {
      event[MessageConstants.choreoRecord] = choreo.toJson();
    }
    if (originalWritten != null) {
      event[MessageConstants.originalWritten] = originalWritten.toJson();
    }
    if (tokensSent != null) {
      event[MessageConstants.tokensSent] = tokensSent.toJson();
    }
    if (tokensWritten != null) {
      event[MessageConstants.tokensWritten] = tokensWritten.toJson();
    }
    if (messageTag != null) {
      event[MessageConstants.messageTags] = messageTag;
    }

    if (parseMarkdown) {
      final html = markdown(
        event['body'],
        getEmotePacks: () => getImagePacksFlat(ImagePackUsage.emoticon),
        getMention: getMention,
        convertLinebreaks: client.convertLinebreaksInFormatting,
      );
      // if the decoded html is the same as the body, there is no need in sending a formatted message
      if (HtmlUnescape().convert(html.replaceAll(RegExp(r'<br />\n?'), '\n')) !=
          event['body']) {
        event['format'] = 'org.matrix.custom.html';
        event['formatted_body'] = html;
      }
    }

    final fullBody = _getEventContent(Map.from(event), inReplyTo, editEventId);
    final jsonString = jsonEncode(fullBody);
    final jsonSizeInBytes = utf8.encode(jsonString).length;
    const maxBodySize = 60000;
    if (jsonSizeInBytes > maxBodySize) {
      return Future.error(EventTooLarge(maxBodySize, jsonSizeInBytes));
    }

    return sendEvent(
      event,
      txid: txid,
      inReplyTo: inReplyTo,
      editEventId: editEventId,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
    );
  }

  /// Get a list of events in the room that are of type [PangeaEventTypes.construct]
  /// and have the sender as [userID]. If [count] is provided, the function will
  /// return at most [count] events.
  ///
  /// Only the server's events count: a send that failed stays in the local
  /// timeline with an error status, and reading it as analytics counts uses
  /// that never reached the server (#9511).
  Future<List<Event>> getRoomAnalyticsEvents({
    String? userID,
    int? count,
    DateTime? since,
  }) async {
    userID ??= client.userID;
    if (userID == null) return [];

    final timeline = await getTimeline();

    int numSearches = 0;
    while (numSearches < 10 && timeline.canRequestFuture) {
      await timeline.requestFuture(
        historyCount: 100,
        filter: StateFilter(
          types: [PangeaEventTypes.construct],
          senders: [userID],
        ),
      );
      numSearches += 1;
    }

    while (numSearches < 10 &&
        timeline.canRequestHistory &&
        (count == null || timeline.events.length < count) &&
        (since == null ||
            timeline.chunk.events.first.originServerTs.isAfter(since))) {
      await timeline.requestHistory(
        historyCount: 100,
        filter: StateFilter(
          types: [PangeaEventTypes.construct],
          senders: [userID],
        ),
      );
      numSearches += 1;
    }

    final events = timeline.chunk.events
        .where(
          (e) =>
              e.type == PangeaEventTypes.construct &&
              e.senderId == userID &&
              e.status.isSynced,
        )
        .map((e) => Event.fromMatrixEvent(e, this));

    if (count != null) {
      return events.take(count).toList();
    }

    if (since != null) {
      return events.where((e) => e.originServerTs.isAfter(since)).toList();
    }

    return events.toList();
  }

  Future<List<Event>> getAllEvents({String? since}) async {
    final GetRoomEventsResponse initalResp = await client.getRoomEvents(
      id,
      Direction.b,
    );

    if (initalResp.end == null) return [];
    String? nextStartToken = initalResp.end;
    List<MatrixEvent> allMatrixEvents = initalResp.chunk;
    while (nextStartToken != null) {
      final GetRoomEventsResponse resp = await client.getRoomEvents(
        id,
        Direction.b,
        from: nextStartToken,
      );
      final chunkMessages = resp.chunk;
      allMatrixEvents.addAll(chunkMessages);
      resp.end != nextStartToken
          ? nextStartToken = resp.end
          : nextStartToken = null;

      if (since != null && chunkMessages.any((e) => e.eventId == since)) {
        break;
      }
    }

    allMatrixEvents = allMatrixEvents.reversed.toList();
    if (since != null) {
      final index = allMatrixEvents.indexWhere((e) => e.eventId == since);
      if (index != -1) {
        allMatrixEvents = allMatrixEvents.sublist(index + 1);
      }
    }

    final List<Event> allEvents = allMatrixEvents
        .map((MatrixEvent message) => Event.fromMatrixEvent(message, this))
        .toList();

    return allEvents;
  }

  List<PangeaMessageEvent> getPangeaMessageEvents(
    List<Event> events,
    Timeline timeline, {
    List<String> msgtypes = const [MessageTypes.Text],
  }) {
    final List<PangeaMessageEvent> allPangeaMessages = events
        .where(
          (Event event) =>
              event.type == EventTypes.Message &&
              msgtypes.contains(event.content['msgtype']),
        )
        .map(
          (Event message) => PangeaMessageEvent(
            event: message,
            timeline: timeline,
            ownMessage: client.userID == message.senderId,
          ),
        )
        .cast<PangeaMessageEvent>()
        .toList();

    return allPangeaMessages;
  }

  List<PreviousMessage> getPreviousMessages({int numMessages = 5}) {
    if (timeline == null) return [];
    final events = timeline!.events
        .where(
          (e) =>
              e.type == EventTypes.Message &&
              (e.messageType == MessageTypes.Text ||
                  e.messageType == MessageTypes.Audio),
        )
        .toList();

    final List<PreviousMessage> messages = [];
    for (final Event event in events) {
      final String? content = event.messageType == MessageTypes.Text
          ? event.content.toString()
          : PangeaMessageEvent(
              event: event,
              timeline: timeline!,
              ownMessage: event.senderId == client.userID,
            ).getSpeechToTextLocal()?.transcript.text.trim();

      if (content == null) continue;
      messages.add(
        PreviousMessage(
          content: content,
          sender: event.senderId,
          timestamp: event.originServerTs,
        ),
      );
      if (messages.length >= numMessages) {
        return messages;
      }
    }
    return messages;
  }
}
