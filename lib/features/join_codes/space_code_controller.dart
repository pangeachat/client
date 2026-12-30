// ignore_for_file: implementation_imports

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/join_codes/join_rule_extension.dart';
import 'package:fluffychat/features/join_codes/joined_room_from_server_extension.dart';
import 'package:fluffychat/features/join_codes/joined_target.dart';
import 'package:fluffychat/features/join_codes/knock_with_code_extension.dart';
import 'package:fluffychat/features/join_codes/too_many_requests_dialog.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The join code resolved to no room or course: the learner's typo, not a
/// fault, so reported at info — and named, so Sentry titles it (#8836).
class NotFoundException implements Exception {
  @override
  String toString() => 'NotFoundException: no room or course for the join code';
}

class SpaceCodeController {
  /// In-flight joins keyed by code, so a double-tap on the same code awaits
  /// the one join — while a DIFFERENT code (a second class link arriving
  /// mid-join) runs its own, instead of being handed the first code's result
  /// (#7579).
  static final Map<String, Future<Result<JoinResponse>>> _inFlightJoins = {};

  /// The codes this app run has joined with, in lower case.
  static final Set<String> _usedCodes = {};

  /// Whether an invite to [room] is the one its class code brought. The server
  /// invites the learner as part of a join with a code and the app accepts for
  /// them, so that invite must not prompt or notify: not while the join runs,
  /// nor when its push arrives after it. An invite that is still open once the
  /// join is over is one the learner must answer.
  static bool isInviteFromCode(Room room) {
    final code = room.joinCode?.toLowerCase();
    if (code == null) return false;
    return _inFlightJoins.keys.any((c) => c.toLowerCase() == code) ||
        (room.membership == Membership.join && _usedCodes.contains(code));
  }

  /// The one post-join hop, shared by every code entry point (the coded-link
  /// page, the public course preview): run the analytics-access step where
  /// the room is available locally, then open the course. When sync hasn't
  /// surfaced the room yet the join is STILL done (the join API call
  /// succeeded), so resolve the landing from the room's state over HTTP
  /// instead of silently stranding the user on the join page as a secret
  /// member of the course (#7579); the analytics-access step, skipped there,
  /// runs once the room lands (`_loadRoom`).
  static Future<void> navigateAfterJoin(
    BuildContext context,
    Client client,
    JoinResponse joinResp,
  ) async {
    final target = await resolveJoinedTarget(context, client, joinResp);
    if (target == null || !context.mounted) return;
    goToJoinedTarget(context, target);
  }

  /// The async half of the post-join hop: run the analytics-access step where
  /// the room is available locally, and resolve where to land
  /// ([JoinedTargetRoomExtension.joinedTarget]). When sync hasn't surfaced the
  /// room yet the join is STILL done (the join API call succeeded, and its
  /// bounded sync-wait already ran out — see `_loadRoom`), so resolve the
  /// landing from the room's state over HTTP instead of silently stranding the
  /// user on the join page as a secret member of the course (#7579); the
  /// analytics-access step, skipped there, runs once the room lands.
  static Future<JoinedTarget?> resolveJoinedTarget(
    BuildContext context,
    Client client,
    JoinResponse joinResp,
  ) async {
    final room = client.getRoomById(joinResp.roomId);
    if (room == null) {
      // Assuming "course" here sent an activity-session joiner to a course
      // panel scoped to the session room's id, which can never resolve
      // (#8047) — the membership is real, so ask the server what we joined.
      return client.resolveUnsyncedJoinedTarget(joinResp.roomId);
    }

    await JoinRoomAnalyticsAccessHandler(joinResp, room).handle(context);
    return room.joinedTarget;
  }

  /// The synchronous half of the post-join hop, split from
  /// [resolveJoinedTarget] so a caller that must rewrite its own URL first
  /// (the inbound-coded join page consuming its trigger, #7579) can do both
  /// in one tick — before the rebuild the rewrite schedules can dispose it.
  static void goToJoinedTarget(BuildContext context, JoinedTarget target) {
    final activityId = target.activityId;
    if (activityId != null) {
      context.go(
        WorkspaceNav.setLeft(GoRouterState.of(context).uri, [
          RoomPanelToken(RoomTokenParam(id: target.roomId)),
        ]),
      );
      return;
    }
    target.isSpace
        ? context.go(
            WorkspaceNav.openCourse(
              GoRouterState.of(context).uri,
              target.roomId,
            ),
          )
        : NavigationUtil.goToSpaceRoute(target.roomId, const [], context);
  }

  /// Whether a failed join means the CODE was wrong: the server's 404
  /// `ORG.PANGEA.CODE_NOT_FOUND`, its 400 for text that is not a code at all,
  /// or the client-side empty result. Everything else — the server's 500
  /// `ORG.PANGEA.INVITE_FAILED` for a valid code it could not invite to, the
  /// join call, the network — is not the learner's code (#8831).
  static bool isCodeNotFound(Object error) {
    if (error is NotFoundException) return true;
    final status = PangeaHttpException.statusCodeOf(error);
    return status == 404 || status == 400;
  }

  /// Whether a failed join is the learner's input the server refused — a code
  /// matching nothing, or text that is not a code (400 `M_INVALID_PARAM`; the
  /// server alone checks the format). Reported at info: only the learner can
  /// act on it. A 400 without that errcode is a request we built wrong.
  static bool isRejectedInput(Object error) {
    if (!isCodeNotFound(error)) return false;
    if (PangeaHttpException.statusCodeOf(error) != 400) return true;
    return error is PangeaHttpException &&
        error.detail == MatrixError.M_INVALID_PARAM.name;
  }

  /// The one message for a failed join-with-code, shared by every entry
  /// point: a ban reads as removed, a wrong code as not found ([notFoundError]
  /// lets a surface keep its own wording for that case), and anything else as
  /// a failure that is not the code — so a learner is never sent back to
  /// retype a code that was right (#8831).
  static String joinErrorMessage(
    BuildContext context,
    Object error, {
    String? notFoundError,
  }) {
    final refusal = ProtectedRefusal.fromError(error);
    if (refusal != null) {
      return refusal.message(
        L10n.of(context),
        viewer: Matrix.of(context).client.userID,
      );
    }
    if (error is BannedFromRoomException) {
      return L10n.of(context).removedFromCourseError;
    }
    if (isCodeNotFound(error)) {
      return notFoundError ?? L10n.of(context).unableToFindRoom;
    }
    return L10n.of(context).unableToJoinCourseError;
  }

  /// The code to join with from what was typed or pasted into a code field:
  /// a pasted course link on this build's own app host (`FRONTEND_URL`, so
  /// `https://app.pangea.chat/<code>` on production) yields its code (#9376),
  /// and any other text goes as typed, trimmed — the server alone checks the
  /// format.
  static String codeFromInput(String input) {
    final text = input.trim();
    final uri = Uri.tryParse(text);
    final appHost = Uri.tryParse(Environment.frontendURL)?.host;
    if (uri == null || !uri.hasAuthority || uri.host != appHost) return text;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty);
    return segments.length == 1 && PRoutes.isJoinCode(segments.single)
        ? segments.single
        : text;
  }

  static Future<Result<JoinResponse>> joinSpaceWithCode(
    String input, {
    required Client client,
    String? notFoundError,
    BuildContext? context,
    bool showLoading = true,
  }) async {
    final spaceCode = codeFromInput(input);
    final inFlight = _inFlightJoins[spaceCode];
    if (inFlight != null) return inFlight;
    final completer = Completer<Result<JoinResponse>>();
    _inFlightJoins[spaceCode] = completer.future;
    _usedCodes.add(spaceCode.toLowerCase());
    try {
      // TODO this should throw error if failed
      final roomId = showLoading && context != null
          ? await _joinSpaceWithCodeWithLoading(
              spaceCode,
              context: context,
              client: client,
              notFoundError: notFoundError,
            )
          : await _joinSpaceWithCodeWithoutLoading(spaceCode, client: client);

      GoogleAnalytics.joinClass(spaceCode);
      final result = Result.value(roomId);
      completer.complete(result);
      return result;
    } catch (e, s) {
      completer.complete(Result.error(e, s));
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {"spaceCode": spaceCode},
        level: isRejectedInput(e) ? SentryLevel.info : null,
      );
      if (PangeaHttpException.statusCodeOf(e) == 429 && context != null) {
        await showDialog(
          context: context,
          builder: (context) => const TooManyRequestsDialog(),
        );
      }
      return Result.error(e, s);
    } finally {
      _inFlightJoins.remove(spaceCode);
    }
  }

  static Future<JoinResponse> _joinSpaceWithCodeWithLoading(
    String spaceCode, {
    required BuildContext context,
    required Client client,
    String? notFoundError,
  }) async {
    // The dialog's Result carries the display string [onError] maps to; hold
    // the failure itself so the report groups by type, not by UI language
    // (CLIENT-BNK and CLIENT-BZM were the same failure, one issue per locale).
    Object? failure;
    StackTrace? failureStack;
    final resp = await showFutureLoadingDialog(
      context: context,
      future: () => _joinSpaceWithCodeWithoutLoading(spaceCode, client: client),
      onError: (e, s) {
        failure = e;
        failureStack = s;
        return joinErrorMessage(context, e, notFoundError: notFoundError);
      },
      showError: (err) => PangeaHttpException.statusCodeOf(err) != 429,
    );

    if (resp.isError) {
      Error.throwWithStackTrace(
        failure ?? resp.error!,
        failureStack ?? StackTrace.current,
      );
    }
    return resp.result!;
  }

  static Future<JoinResponse> _joinSpaceWithCodeWithoutLoading(
    String spaceCode, {
    required Client client,
  }) async {
    final knockResp = await _knockSpace(spaceCode, client);
    return _joinSpace(knockResp, client);
  }

  /// Step 1. Knock the space code to get potential rooms to join. If no rooms are found, throw a [NotFoundException].
  static Future<KnockSpaceResponse> _knockSpace(
    String code,
    Client client,
  ) async {
    final KnockSpaceResponse knockResult = await client.knockWithCode(code);
    if (knockResult.roomIds.isEmpty && knockResult.alreadyJoined.isEmpty) {
      throw NotFoundException();
    }
    return knockResult;
  }

  /// Step 2. Join the space. If the user has already joined a room with the code, return that room early.
  /// If they are in a room without the membership 'join', try to join that room. If no already joined rooms
  /// are found, join the first room in the list of rooms to join.
  static Future<JoinResponse> _joinSpace(
    KnockSpaceResponse resp,
    Client client,
  ) async {
    try {
      String? roomIdToJoin;
      final alreadyJoined = resp.alreadyJoined;

      // If the user has already joined a room with the code, return that room early. If they are in
      // a room without the membership 'join', try to join that room. If no already joined rooms are found,
      // join the first room in the list of rooms to join.
      for (final roomId in alreadyJoined) {
        final room = client.getRoomById(roomId);
        // A joined room without its state is an empty copy (#10078): fall
        // through so the room is taken from the server below.
        if (client.hasJoinedRoomWithState(roomId)) {
          return JoinResponse(roomId: roomId, alreadyJoined: true);
        } else if (room != null) {
          roomIdToJoin = roomId;
        }
      }

      // A room the server says we're already in can be absent from the LOCAL
      // list on a cold boot (initial sync still running); joining it again is
      // idempotent server-side, so fall through to a join rather than a
      // not-found (#7579 — re-clicking a link for a class you're in). The
      // server's already-joined room is authoritative, so it outranks any
      // other joinable candidate for the same code.
      roomIdToJoin ??= alreadyJoined.firstOrNull ?? resp.roomIds.firstOrNull;
      if (roomIdToJoin == null) {
        throw NotFoundException();
      }

      // The server already has us in this room, so a join changes nothing
      // there and no sync will bring it: a local copy that lacks the room
      // would wait for it forever (#10069). Take it from the server instead.
      if (alreadyJoined.contains(roomIdToJoin)) {
        final room = await client.loadJoinedRoomFromServer(roomIdToJoin);
        if (room != null) {
          return JoinResponse(roomId: roomIdToJoin, alreadyJoined: true);
        }
      }

      final joinResp = await client.joinRoomByIdWithAccessCheck(roomIdToJoin);
      final room = client.getRoomById(roomIdToJoin);

      // The join API call above succeeded — the membership is real. A null or
      // stale local room only means sync hasn't caught up (a class-link click
      // is a fresh page load, so the client may still be mid-initial-sync);
      // don't fail a join that happened, and never wait unboundedly (#7579).
      if (room == null) return joinResp;

      // Sometimes, the invite event comes through after the join event and
      // replaces it, so membership gets out of sync. In this case,
      // load the true value from the server.
      // Related github issue: https://github.com/pangeachat/client/issues/2098
      if (room.membership !=
          room
              .getParticipants()
              .firstWhereOrNull((u) => u.id == room.client.userID)
              ?.membership) {
        await room.requestParticipants();
      }

      return joinResp;
    } catch (e) {
      Sentry.addBreadcrumb(
        Breadcrumb(data: {"knockSpaceResponse": resp.toJson()}),
      );
      rethrow;
    }
  }
}
