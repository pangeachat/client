// ignore_for_file: implementation_imports

import 'dart:developer';

import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/report_data.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_choreo_event.dart';
import 'package:fluffychat/routes/chat/events/extensions/pangea_event_extension.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';
import 'package:fluffychat/routes/chat/events/repo/tokens_repo.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

bool hasUsableRepresentationTokens(List<PangeaToken>? tokens) =>
    tokens?.isNotEmpty == true;

class RepresentationEvent {
  Event? _event;
  PangeaRepresentation? _content;
  PangeaMessageTokens? _tokens;
  ChoreoRecordModel? _choreo;
  Timeline timeline;
  Event parentMessageEvent;

  RepresentationEvent({
    required this.timeline,
    required this.parentMessageEvent,
    Event? event,
    PangeaRepresentation? content,
    PangeaMessageTokens? tokens,
    ChoreoRecordModel? choreo,
  }) {
    if (event != null && event.type != PangeaEventTypes.representation) {
      throw Exception(
        "${event.type} should not be used to make a RepresentationEvent",
      );
    }
    _event = event;
    _content = content;
    _tokens = tokens;
    _choreo = choreo;
  }

  Event? get event => _event;

  String get text => content.text;

  String get langCode => content.langCode;

  List<LanguageDetectionModel>? get detections =>
      (_tokens ?? content.tokens)?.detections;

  Set<Event> get tokenEvents =>
      _event?.aggregatedEvents(timeline, PangeaEventTypes.tokens) ?? {};

  Set<Event> get choreoEvents =>
      _event?.aggregatedEvents(timeline, PangeaEventTypes.choreoRecord) ?? {};

  // Note: in the case where the event is the originalSent or originalWritten event,
  // the content will be set on initialization by the PangeaMessageEvent
  // Otherwise, the content will be fetched from the event where it is stored in content[type]
  PangeaRepresentation get content {
    if (_content != null) return _content!;
    _content = _event?.getPangeaContent<PangeaRepresentation>();
    return _content!;
  }

  List<PangeaToken>? get tokens {
    if (_tokens != null) return _tokens!.tokens;

    // tokens embedded in the representation content (an atomic correction)
    // take precedence over child token events
    final embedded = content.tokens;
    if (embedded != null && embedded.tokens.isNotEmpty) {
      _tokens = embedded;
      return embedded.tokens;
    }

    if (_event == null) return null;

    if (tokenEvents.isEmpty) return null;
    _tokens = tokenEvents.last.getPangeaContent<PangeaMessageTokens>();
    return _tokens?.tokens;
  }

  ChoreoRecordModel? get choreo {
    if (_choreo != null) return _choreo;

    if (_event == null) {
      Sentry.addBreadcrumb(Breadcrumb(message: "_event and _choreo both null"));
      return null;
    }

    if (choreoEvents.isEmpty) return null;
    if (choreoEvents.length > 1) {
      debugger(when: kDebugMode);
      ErrorHandler.logError(
        e: Exception(
          'should not have more than one choreoEvent per representation ${_event?.eventId}',
        ),
        s: StackTrace.current,
        data: {"event": ReportData.scrub(_event?.toJson() ?? {})},
      );
    }

    return ChoreoEvent(event: choreoEvents.first).content;
  }

  List<OneConstructUse> get vocabAndMorphUses {
    if (tokens == null || tokens!.isEmpty) {
      return [];
    }

    final metadata = ConstructUseMetaData(
      roomId: parentMessageEvent.room.id,
      timeStamp: parentMessageEvent.originServerTs,
      eventId: parentMessageEvent.eventId,
    );

    return content.vocabAndMorphUses(
      tokens: tokens!,
      metadata: metadata,
      choreo: choreo,
    );
  }

  /// Finds the closest non-punctuation token to the given token.
  PangeaToken? getClosestNonPunctToken(PangeaToken token) {
    // If it's not punctuation, it's already the closest.
    if (token.pos != "PUNCT") return token;

    final list = tokens;
    if (list == null) return null;

    final index = list.indexOf(token);
    if (index == -1) return null;

    PangeaToken? left;
    PangeaToken? right;

    // Scan left
    for (int i = index - 1; i >= 0; i--) {
      if (list[i].pos != "PUNCT") {
        left = list[i];
        break;
      }
    }

    // Scan right
    for (int i = index + 1; i < list.length; i++) {
      if (list[i].pos != "PUNCT") {
        right = list[i];
        break;
      }
    }

    if (left == null) return right;
    if (right == null) return left;

    // Choose the nearest by distance
    final leftDistance = token.start - left.end;
    final rightDistance = right.start - token.end;

    return leftDistance < rightDistance ? left : right;
  }

  Future<Result<List<PangeaToken>>> requestTokens() async {
    if (hasUsableRepresentationTokens(tokens)) return Result.value(tokens!);
    final res = await TokensRepo.instance.get(
      TokensRequestModel(
        fullText: text,
        langCode: langCode,
        senderL1:
            MatrixState.pangeaController.userController.userL1?.langCode ??
            LanguageKeys.unknownLanguage,
        senderL2:
            MatrixState.pangeaController.userController.userL2?.langCode ??
            LanguageKeys.unknownLanguage,
      ),
    );

    if (res.isError) return Result.error(res.error!);

    final messageTokens = PangeaMessageTokens(
      tokens: res.result!.tokens,
      detections: res.result!.detections,
    );
    // Kept here as well as posted: the posted copy takes a moment to come back
    // from the room, and some rooms refuse it from the learner (#9833).
    _tokens = messageTokens;
    final event = _event;
    if (event != null && event.room.canSendEvent(PangeaEventTypes.tokens)) {
      _postTokens(event, messageTokens);
    }

    return Result.value(res.result!.tokens);
  }

  Future<void> _postTokens(Event event, PangeaMessageTokens tokens) async {
    final posted = await event.room.sendPangeaEvent(
      content: tokens.toJson(),
      parentEventId: event.eventId,
      type: PangeaEventTypes.tokens,
    );
    // After a jump to an older message, the timeline takes in no new events.
    if (posted != null) timeline.addAggregatedEvent(posted);
  }
}
