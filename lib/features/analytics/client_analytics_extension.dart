import 'dart:async';
import 'dart:developer';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_event.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/saved_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_data/analytics_status_room_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/widgets/matrix.dart';

extension AnalyticsClientExtension on Client {
  /// Get all my analytics rooms
  List<Room> get allMyAnalyticsRooms =>
      rooms.where((e) => e.isAnalyticsRoomOfUser(userID!)).toList();

  /// Creations in flight, by account and language.
  static final Map<String, Future<Room?>> _analyticsRoomsBeingMade = {};

  /// Get the logged in user's analytics room matching
  /// a given langCode. If not present, create it.
  ///
  /// Callers that find no room while one is being made share that creation.
  /// The upload and the activity save each call this, and both running before
  /// the first room existed made two rooms for one language.
  Future<Room?> getMyAnalyticsRoom(LanguageModel lang) async {
    if (prevBatch == null) await onSync.stream.first;

    final Room? analyticsRoom = ownAnalyticsRoomLocal(lang: lang);
    if (analyticsRoom != null) return analyticsRoom;

    final key = '$userID ${lang.langCodeShort}';
    // A block body: `remove` returns this same future, and whenComplete waits
    // on a future its callback returns, so an arrow body would wait on itself.
    return _analyticsRoomsBeingMade[key] ??= _makeAnalyticsRoom(lang)
        .whenComplete(() {
          _analyticsRoomsBeingMade.remove(key);
        });
  }

  List<Room> _analyticsRoomsLocal({
    required LanguageModel lang,
    required String userID,
  }) => rooms
      .where(
        (e) => e.isAnalyticsRoomOfUserForLanguage(userID: userID, lang: lang),
      )
      .toList();

  Room? _canonicalAnalyticsRoom({
    required LanguageModel lang,
    required String userID,
  }) {
    final analyticsRooms = _analyticsRoomsLocal(lang: lang, userID: userID);
    if (analyticsRooms.length <= 1) {
      return analyticsRooms.firstOrNull;
    }

    DateTime? oldestCreationDate;
    Room canonicalAnalyticsRoom = analyticsRooms.first;
    for (final analyticsRoom in analyticsRooms) {
      final roomCreationTimestamp = analyticsRoom.creationTimestamp;
      if (roomCreationTimestamp == null) continue;
      if (oldestCreationDate == null ||
          oldestCreationDate.isAfter(roomCreationTimestamp)) {
        oldestCreationDate = roomCreationTimestamp;
        canonicalAnalyticsRoom = analyticsRoom;
      }
    }
    return canonicalAnalyticsRoom;
  }

  /// Get local analytics room for a given langCode and userId.
  /// If user is invited to the room, joins the room.
  Room? analyticsRoomLocal({
    required LanguageModel lang,
    required String userID,
  }) {
    final Room? analyticsRoom = _canonicalAnalyticsRoom(
      lang: lang,
      userID: userID,
    );

    if (analyticsRoom != null &&
        analyticsRoom.membership == Membership.invite) {
      debugger(when: kDebugMode);
      analyticsRoom.join().onError(
        (error, stackTrace) => ErrorHandler.logError(
          // `onError` hands back a nullable error here; [logError] now requires
          // one, so name the failure rather than reporting a bare null.
          e: error ?? Exception('Failed to join analytics room'),
          s: stackTrace,
          data: {"langCode": lang.langCodeShort, "userID": userID},
        ),
      );
    }

    return analyticsRoom;
  }

  Room? ownAnalyticsRoomLocal({required LanguageModel lang}) {
    // silent-ok: a logged-out client has no analytics room. Listeners that run
    // just after logout land here, and each reported its own issue (#9732).
    if (!isLogged()) return null;

    final userID = this.userID;
    if (userID == null) {
      ErrorHandler.logError(
        e: "userID null in myAnalyticsRoomLocal",
        data: {"requested_lang": lang.langCode},
      );
      return null;
    }

    return analyticsRoomLocal(lang: lang, userID: userID);
  }

  Room? get ownAnalyticsRoomLocalByL2 {
    final l2 = MatrixState.pangeaController.userController.userL2;
    if (l2 == null) {
      ErrorHandler.logError(
        e: "User L2 null in myAnalyticsRoomLocalByL2",
        data: {"userID": userID},
      );
      return null;
    }
    return ownAnalyticsRoomLocal(lang: l2);
  }

  /// Creates an analytics room with the specified language code and returns the created room.
  /// Additionally, the room is added to the user's spaces and all teachers are invited to the room.
  ///
  /// If the room does not appear immediately after creation, this method waits for it to appear in sync.
  /// Returns the created [Room] object.
  Future<Room?> _makeAnalyticsRoom(LanguageModel lang) async {
    if (userID == null || userID == BotName.byEnvironment) {
      return null;
    }

    final String roomID = await createRoom(
      creationContent: {
        'type': PangeaRoomTypes.analytics,
        ModelKey.langCode: lang.langCodeShort,
      },
      name: "$userID ${lang.langCodeShort} Analytics",
      topic: "This room stores learning analytics for $userID.",
      preset: CreateRoomPreset.publicChat,
      visibility: Visibility.private,
      initialState: [
        StateEvent(
          type: EventTypes.RoomJoinRules,
          content: {ModelKey.joinRule: JoinRules.knock.name},
        ),
      ],
    );
    if (getRoomById(roomID) == null) {
      // Wait for room actually appears in sync
      await waitForRoomInSync(roomID, join: true);
    }

    addAnalyticsRoomsToSpaces();
    grantAnalyticsAccessByAnalyticsRoom(roomID, lang.langCodeShort);
    _publishAnalyticsRoomId();
    return getRoomById(roomID)!;
  }

  /// The teacher dashboard finds a learner's analytics room only through the id
  /// in their public profile. The level is usually published before the room
  /// exists, since the room is made by the first upload or activity save, so
  /// the new id is published here rather than waiting for the next app start.
  void _publishAnalyticsRoomId() {
    // silent-ok: no app state (contract tests drive this extension directly).
    if (!MatrixState.isPangeaControllerInitialized) return;
    final userController = MatrixState.pangeaController.userController;
    // silent-ok: the profile loaded is the active account's; another account's
    // id is published by its own startup repair.
    if (userController.client.userID != userID) return;
    unawaited(userController.addAnalyticsRoomIdsToPublicProfile());
  }

  /// Update the join rules of all analytics rooms to 'knock'.
  Future<void> updateAnalyticsRoomJoinRules() async {
    if (prevBatch == null) await onSync.stream.first;
    if (userID == null || userID == BotName.byEnvironment) return;
    final Random random = Random();

    for (final analyticsRoom in allMyAnalyticsRooms) {
      if (!isLogged()) return;
      if (analyticsRoom.joinRules == JoinRules.knock) continue;

      await analyticsRoom.setJoinRules(JoinRules.knock);
      await Future.delayed(Duration(seconds: random.nextInt(10)));
    }
  }

  /// Synapse counts every state event against the learner's `rc_message`
  /// bucket, 0.5 events/s with a burst of 30 in production (the ansible
  /// default), and [Room.setSpaceChild] writes two. Five rooms is ten events,
  /// which twenty seconds refills, so a pass never holds more than a third of
  /// the bucket the learner's own messages draw from (#9203).
  static const int spaceChildBatchRooms = 5;
  static const Duration spaceChildBatchRest = Duration(seconds: 20);

  /// Space admins join analytics rooms in spaces via the space hierarchy,
  /// so other members of the space need to add their analytics rooms to the space.
  ///
  /// The writes are paced to stay inside the homeserver's per-user event
  /// budget: [batchRooms] rooms, then [batchRest]. A write the server
  /// rate-limits anyway is left for the next pass, after that rest.
  Future<void> addAnalyticsRoomsToSpaces({
    int batchRooms = spaceChildBatchRooms,
    Duration batchRest = spaceChildBatchRest,
  }) async {
    if (prevBatch == null) await onSync.stream.first;
    if (userID == null || userID == BotName.byEnvironment) return;
    final spaces = rooms
        .where((room) => room.isSpace && room.membership == Membership.join)
        .toList();

    final Random random = Random();
    // Rooms written since the last rest, across spaces: the budget is per
    // user, not per space.
    var sinceRest = 0;
    for (final space in spaces) {
      if (userID == null) return;
      // A space the learner cannot write to is skipped, not a reason to stop:
      // the other spaces still get their rooms. m.space.child is a state
      // event: with no entry of its own Synapse requires state_default (50),
      // which canChangeStateEvent applies; canSendEvent falls back to
      // events_default (0) and let every launch try a write the server
      // refused (CLIENT-EH3).
      if (!space.canChangeStateEvent(EventTypes.SpaceChild)) continue;
      final List<Room> roomsNotAdded = allMyAnalyticsRooms.where((room) {
        return !space.spaceChildren.any((child) => child.roomId == room.id);
      }).toList();

      if (roomsNotAdded.isEmpty) continue;

      bool spaceRefused = false;
      for (final analyticsRoom in roomsNotAdded) {
        if (sinceRest >= batchRooms) {
          await Future.delayed(batchRest);
          sinceRest = 0;
        }
        // After the rest, not before it: a sign-out does not wait for the
        // pass, and the rest is long enough to span one (#9806).
        if (userID == null) return;
        sinceRest++;
        try {
          await space.setSpaceChild(analyticsRoom.id);
        } catch (e, s) {
          // A sign-out between the two writes setSpaceChild makes fails the
          // second on the cleared homeserver. Like a request built after
          // sign-out (NotLoggedInException), it is not a bug, and the next
          // sign-in runs the pass again.
          // silent-ok: the account this pass wrote for has signed out
          if (userID == null) return;
          final rateLimited =
              e is MatrixException && e.error == MatrixError.M_LIMIT_EXCEEDED;
          ErrorHandler.logError(
            e: e,
            s: s,
            // A 429 is the server pacing us, not a bug: warning, per the
            // severity table in repos-and-error-handling.instructions.md.
            level: rateLimited ? SentryLevel.warning : null,
            data: {
              "spaceID": space.id,
              "analyticsRoomID": analyticsRoom.id,
              "userID": userID,
            },
          );
          // A refusal is about the space, not the room being added: the
          // server no longer counts us in it, or our power level there is not
          // what local state says. Every remaining room would be refused for
          // the same reason, and was — about 30 errors per space on every
          // launch (#9181).
          if (e is MatrixException && e.error == MatrixError.M_FORBIDDEN) {
            spaceRefused = true;
            break;
          }
          // The bucket is empty despite the pacing. Rest a full batch, or as
          // long as the server asked if that is longer, and leave this room
          // to the next pass rather than draining the bucket further.
          if (e is MatrixException && e.error == MatrixError.M_LIMIT_EXCEEDED) {
            final retryAfter = Duration(milliseconds: e.retryAfterMs ?? 0);
            await Future.delayed(
              retryAfter > batchRest ? retryAfter : batchRest,
            );
            sinceRest = 0;
          }
        }
      }

      // Nothing was written to a refused space, so there is no batch to rest
      // after.
      if (spaceRefused) continue;

      // add a delay before checking the next space to prevent overloading the server
      final delay = random.nextInt(10);
      debugPrint(
        "added ${roomsNotAdded.length} rooms to space ${space.id}, delay: $delay",
      );
      await Future.delayed(Duration(seconds: delay));
    }
  }

  /// Check if sync update includes newly joined room. Used by the
  /// GetAnalyticsController to add analytics rooms to newly joined spaces.
  bool isJoinSpaceSyncUpdate(SyncUpdate update) {
    if (update.rooms?.join == null) return false;
    return update.rooms!.join!.values
        .where(
          (e) =>
              e.state != null &&
              e.state!.any(
                (e) =>
                    e.type == EventTypes.RoomCreate &&
                    e.content['type'] == 'm.space',
              ),
        )
        .isNotEmpty;
  }

  /// The message [use] came from. [savedOnly] reads only the messages saved
  /// on this device and never asks the server, for an offline practice
  /// session; a message that is not saved is then null. See
  /// practice-exercises.instructions.md, "Offline practice".
  Future<PangeaMessageEvent?> getEventByConstructUse(
    OneConstructUse use, {
    bool savedOnly = false,
  }) async {
    if (use.metadata.eventId == null || use.metadata.roomId == null) {
      return null;
    }

    // wait for all rooms to sync. A device that never synced has no saved
    // messages to wait for.
    if (prevBatch == null && !savedOnly) {
      await onSync.stream.first;
    }

    final room = getRoomById(use.metadata.roomId!);
    if (room == null) {
      Logs().i("Room not found for construct use ${use.toJson()}");
      return null;
    }

    Future<Event?> lookUp(String eventId) => savedOnly
        ? database.getEventById(eventId, room)
        : room.getEventById(eventId);

    try {
      Event? event = await lookUp(use.metadata.eventId!);
      if (event == null) {
        // Expected offline: not every message is saved on this device.
        if (savedOnly) return null;
        // A friend call played as an activity credits its speech to the
        // session but anchors it to the call card or ring in the two learners'
        // direct chat (CallRecord.creditRoomId), so the session never holds
        // that event and the server answers 404 (CLIENT-FAQ). The anchor is
        // never a message, so the lookup would come to null anyway.
        if (use.useType == ConstructUseTypeEnum.pvc && room.isActivitySession) {
          return null;
        }
        // Ids and kinds only: the use's form and lemma are words from what the
        // learner wrote, which a report never carries (CLIENT-FAQ).
        ErrorHandler.logError(
          e: "Event not found for construct use",
          level: SentryLevel.warning,
          data: {
            "roomId": use.metadata.roomId,
            "eventId": use.metadata.eventId,
            "constructType": use.constructType.name,
            "useType": use.useType.name,
          },
        );
        return null;
      }

      // Uses can anchor to non-message events — call speech anchors to the
      // pangea.call card (or, on the answering side, the ring notification) —
      // and those carry no message content to display.
      if (event.type != EventTypes.Message) return null;

      if (event.relationshipType == RelationshipTypes.edit) {
        final parentId = event.relationshipEventId;
        if (parentId != null) {
          final parentEvent = await lookUp(parentId);
          if (parentEvent == null) return null;
          event = parentEvent;
        }
      }

      final timeline = await room.getTimeline();
      return PangeaMessageEvent(
        event: event,
        timeline: timeline,
        ownMessage: event.senderId == userID,
      );
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {
          "roomID": use.metadata.roomId,
          "eventID": use.metadata.eventId,
          "userID": userID,
        },
      );
      return null;
    }
  }

  Future<Room?> combineAnalyticsRooms(LanguageModel lang) async {
    final analyticsRooms = _analyticsRoomsLocal(lang: lang, userID: userID!);
    final canonicalAnalyticsRoom = _canonicalAnalyticsRoom(
      lang: lang,
      userID: userID!,
    );

    if (canonicalAnalyticsRoom == null || analyticsRooms.length <= 1) {
      return analyticsRooms.firstOrNull;
    }

    for (final analyticsRoom in analyticsRooms) {
      try {
        if (analyticsRoom.id == canonicalAnalyticsRoom.id) continue;
        final roomConstructEvents = await analyticsRoom.getAnalyticsEvents(
          userId: userID!,
        );

        final constructEvents =
            roomConstructEvents ?? <ConstructAnalyticsEvent>[];
        final upload = await canonicalAnalyticsRoom.sendConstructsEvent(
          constructEvents
              .map((e) => [...e.content.uses, ...e.content.goalRecords])
              .toList(),
        );
        // The room stays unmerged so the next combine tries again. That sends
        // the accepted part again too, which the canonical room then holds
        // twice; losing the rest would be worse.
        if (!upload.allAccepted) {
          ErrorHandler.logError(
            e: "Analytics room merge upload not accepted",
            data: {
              'analytics_room_id': analyticsRoom.id,
              'batchCount': upload.batchCount,
              'acceptedBatchCount': upload.acceptedBatchCount,
            },
            level: SentryLevel.warning,
          );
          continue;
        }

        final activityRoomIds = analyticsRoom.activityRoomIds.toSet();
        await canonicalAnalyticsRoom.addActivityRoomIds(activityRoomIds);

        await analyticsRoom.markAnalyticsRoomMerged();
      } catch (e, s) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {'analytics_room_id': analyticsRoom.id},
        );
      }
    }

    return canonicalAnalyticsRoom;
  }
}
