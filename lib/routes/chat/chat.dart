import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart' as async;
import 'package:collection/collection.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:matrix/matrix.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_updater_mixin.dart';
import 'package:fluffychat/features/bot/bot_event_extension.dart';
import 'package:fluffychat/features/bot/bot_room_extension.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/dosage/dosage_audio_signals.dart';
import 'package:fluffychat/features/dosage/dosage_message_signals.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/features/join_codes/join_rule_extension.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/language_service.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/features/navigation/panel_focus.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/room_close_location.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/overlay/layer_link_and_key.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/features/overlay/overlay_position.dart';
import 'package:fluffychat/features/overlay/transparent_backdrop.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/features/subscription/widgets/paywall_card.dart';
import 'package:fluffychat/features/tutorials/chat_tutorial_trigger.dart';
import 'package:fluffychat/features/tutorials/tutorial_constants.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';
import 'package:fluffychat/pangea/common/widgets/room_unavailable_panel.dart';
import 'package:fluffychat/pangea/extensions/leave_room_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/extensions/send_failure_report_extension.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/pangea/spaces/load_participants_builder.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_background.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_earning_message.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_session_xp.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';
import 'package:fluffychat/routes/chat/chat_view.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/filling_goal_diamond.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/goal_star_animation.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_output.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/suggestion_card.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_state_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_card.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/writing_assistance_popup_slot.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/writing_asssitance_popup_manager.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/edit_type_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/pangea_text_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/writing_assistance_room_extension.dart';
import 'package:fluffychat/routes/chat/event_info_dialog.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event_cache.dart';
import 'package:fluffychat/routes/chat/events/extensions/pangea_event_extension.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/representation_content_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_repo.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_request_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/speech_to_text_response_model.dart';
import 'package:fluffychat/routes/chat/events/speech_to_text/stt_token_enrichment.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/streamed_stt_embed.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/stt_provenance.dart';
import 'package:fluffychat/routes/chat/events/streaming_stt/wav_writer.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/message_read_aloud_controller.dart';
import 'package:fluffychat/routes/chat/events/token_info_feedback/show_token_feedback_dialog.dart';
import 'package:fluffychat/routes/chat/events/token_info_feedback/token_info_feedback_request.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/routes/chat/gain_points_animation.dart';
import 'package:fluffychat/routes/chat/growth_animation.dart';
import 'package:fluffychat/routes/chat/message_analytics_feedback.dart';
import 'package:fluffychat/routes/chat/recording_result.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';
import 'package:fluffychat/routes/chat/scroll_target_move.dart';
import 'package:fluffychat/routes/chat/send_refused_dialog.dart';
import 'package:fluffychat/routes/chat/start_poll_bottom_sheet.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_selection_overlay.dart';
import 'package:fluffychat/routes/chat/toolbar/message_toolbar_host.dart';
import 'package:fluffychat/routes/chat/voice_analytics_feedback.dart';
import 'package:fluffychat/routes/settings/settings_learning/disable_language_tools_popup.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_popup.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_repo.dart';
import 'package:fluffychat/utils/account_config.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/navigation_util.dart';
import 'package:fluffychat/utils/other_party_can_receive.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/show_scaffold_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/share_scaffold_dialog.dart';
import 'package:fluffychat/widgets/star_rain_widget.dart';
import 'package:fluffychat/widgets/users/member_actions_popup_menu_button.dart';
import 'send_file_dialog.dart';
import 'send_file_failure.dart';
import 'send_location_dialog.dart';

// #Pangea
// Pangea#

// #Pangea
class _TimelineUpdateNotifier extends ChangeNotifier {
  void notify() {
    notifyListeners();
  }
}

/// Serializes [ChatController._getTimeline] across every chat controller. A
/// focus swap can suspend the outgoing room and load the incoming room in the
/// same frame; running two `room.getTimeline` calls at once is unsafe because
/// `getTimeline` overwrites the shared `room.timeline`. Each controller awaits
/// any in-flight load before starting its own. See `routing.instructions.md`.
///
/// The shared timeline is also why only one live view of a room is open at a
/// time. Folding the choreographer controller into the chat controller would
/// give rooms their own session state and could lift that limit.
Completer<void>? _getTimelineGate;
// Pangea#

class ChatPage extends StatelessWidget {
  final String roomId;
  final List<ShareItem>? shareItems;
  final String? eventId;

  // #Pangea
  /// The hosting panel's close control. Required: the room-gone state below
  /// renders its own chrome and must carry it (#7746, #8322).
  final Widget backButton;
  // Pangea#

  const ChatPage({
    super.key,
    required this.roomId,
    this.eventId,
    this.shareItems,
    // #Pangea
    required this.backButton,
    // Pangea#
  });

  @override
  Widget build(BuildContext context) {
    final room = Matrix.of(context).client.getRoomById(roomId);
    // #Pangea
    if (room?.isSpace == true &&
        GoRouterState.of(context).fullPath?.endsWith(":roomid") == true) {
      ErrorHandler.logError(
        e: "Space chat opened",
        s: StackTrace.current,
        data: {"roomId": roomId},
      );
      NavigationUtil.goToSpaceRoute(null, [], context);
    }

    if (room == null) {
      return RoomUnavailablePanel(closeButton: backButton);
    }
    // Pangea#

    return ChatPageWithRoom(
      key: Key('chat_page_${roomId}_$eventId'),
      room: room,
      shareItems: shareItems,
      eventId: eventId,
      // #Pangea
      backButton: backButton,
      // Pangea#
    );
  }
}

class ChatPageWithRoom extends StatefulWidget {
  final Room room;
  final List<ShareItem>? shareItems;
  final String? eventId;

  // #Pangea
  final Widget? backButton;
  // Pangea#

  const ChatPageWithRoom({
    super.key,
    required this.room,
    this.shareItems,
    this.eventId,
    // #Pangea
    this.backButton,
    // Pangea#
  });

  @override
  ChatController createState() => ChatController();
}

class ChatController extends State<ChatPageWithRoom>
    with WidgetsBindingObserver, AnalyticsUpdater
    implements MessageToolbarHost {
  // #Pangea
  @override
  ChatController? get chatController => this;

  final PangeaController pangeaController = MatrixState.pangeaController;
  late Choreographer choreographer;
  late GoRouter _router;

  StreamSubscription? _constructsSubscription;
  StreamSubscription? _tokensSubscription;

  late final MessageReadAloudController readAloudController;

  StreamSubscription? _readingAssistanceTutorialSubscription;

  StreamSubscription? _goalCompletionSubscription;
  StreamSubscription? _activityRolesSubscription;

  late final ValueNotifier<ActivityRoleGoal?> activeGoalNotifier;

  /// The event and token the chat tutorial sequence points at. Stored so any
  /// of its tutorials can be (re-)opened whenever the controller asks — on
  /// first launch, on back navigation, or after the toolbar is reopened.
  Event? _tutorialEvent;
  PangeaToken? tutorialToken;

  /// App-scoped: one controller runs every sequence, so a tutorial can outlive
  /// this chat. See tutorials.instructions.md.
  TutorialOverlayController get tutorialOverlayController =>
      MatrixState.tutorialOverlayController;

  final timelineUpdateNotifier = _TimelineUpdateNotifier();
  late final ActivityChatController activityController;
  late final WritingAssistancePopupManager _spanCardOverlayController;
  final ValueNotifier<bool> scrollableNotifier = ValueNotifier(false);
  // Pangea#
  @override
  Room get room => sendingClient.getRoomById(roomId) ?? widget.room;

  late Client sendingClient;

  @override
  Timeline? timeline;

  // #Pangea
  /// Reused message-event wrappers so parsed representations survive
  /// timeline rebuilds — see [PangeaMessageEventCache] (#8393 stage 2).
  final PangeaMessageEventCache pangeaMessageEvents = PangeaMessageEventCache();
  // Pangea#

  /// True while this room's timeline subscriptions are cancelled but the
  /// controller stays mounted (the panel lost focus without being removed). On
  /// refocus the timeline is reloaded. See [_suspendTimeline]/[_resumeTimeline].
  bool _timelineSuspended = false;

  /// True while a [_getTimeline] load is in flight (including waiting on the
  /// serialization gate), so [_resumeTimeline] won't queue a duplicate load on
  /// top of the initial one when focus is published just after mount.
  bool _timelineLoading = false;

  String? activeThreadId;

  late final String readMarkerEventId;

  String get roomId => widget.room.id;

  final AutoScrollController scrollController = AutoScrollController();

  late final FocusNode inputFocus;

  Timer? typingCoolDown;
  Timer? typingTimeout;
  bool currentlyTyping = false;
  // #Pangea
  // bool dragging = false;

  // void onDragEntered(dynamic _) => setState(() => dragging = true);

  // void onDragExited(dynamic _) => setState(() => dragging = false);

  // void onDragDone(DropDoneDetails details) async {
  //   setState(() => dragging = false);
  //   if (details.files.isEmpty) return;

  //   await showAdaptiveDialog(
  //     context: context,
  //     builder: (c) => SendFileDialog(
  //       files: details.files,
  //       room: room,
  //       outerContext: context,
  //       threadRootEventId: activeThreadId,
  //       threadLastEventId: threadLastEventId,
  //     ),
  //   );
  // }
  String? get tutorialTokenTargetKey =>
      _tutorialEvent != null && tutorialToken != null
      ? tutorialToken!.overlayTargetKey(_tutorialEvent!.eventId)
      : null;
  // Pangea#

  bool get canSaveSelectedEvent =>
      selectedEvents.length == 1 &&
      {
        MessageTypes.Video,
        MessageTypes.Image,
        MessageTypes.Sticker,
        MessageTypes.Audio,
        MessageTypes.File,
      }.contains(selectedEvents.single.messageType);

  void saveSelectedEvent(BuildContext context) =>
      selectedEvents.single.saveFile(context);

  List<Event> selectedEvents = [];

  final Set<String> unfolded = {};

  // #Pangea
  // Event? replyEvent;

  // Event? editEvent;

  ValueNotifier<Event?> replyEvent = ValueNotifier(null);
  ValueNotifier<Event?> editEvent = ValueNotifier(null);
  // Pangea#

  bool _scrolledUp = false;

  bool get showScrollDownButton =>
      _scrolledUp || timeline?.allowNewEvent == false;

  bool get selectMode => selectedEvents.isNotEmpty;

  /// Whether the learner's wallpaper is drawn behind this chat: they have one,
  /// and the activity image isn't replacing it.
  bool get showWallpaper =>
      room.client.applicationAccountConfig.wallpaperUrl != null &&
      !ActivityChatBackground.replacesWallpaper(room.activityPlan?.ownImageURL);

  final int _loadHistoryCount = 100;

  String pendingText = '';

  bool showEmojiPicker = false;

  String? get threadLastEventId {
    final threadId = activeThreadId;
    if (threadId == null) return null;
    return timeline?.events
        .filterByVisibleInGui(threadId: threadId)
        .firstOrNull
        ?.eventId;
  }

  void enterThread(String eventId) => setState(() {
    activeThreadId = eventId;
    selectedEvents.clear();
  });

  void closeThread() => setState(() {
    activeThreadId = null;
    selectedEvents.clear();
  });

  void recreateChat() async {
    final room = this.room;
    final userId = room.directChatMatrixID;
    if (userId == null) {
      throw Exception(
        'Try to recreate a room with is not a DM room. This should not be possible from the UI!',
      );
    }
    await showFutureLoadingDialog(
      context: context,
      future: () => room.invite(userId),
    );
  }

  void leaveChat() async {
    final success = await showFutureLoadingDialog(
      context: context,
      future: room.leave,
    );
    if (success.error != null) return;
    // #Pangea
    // context.go('/rooms');
    _closeLeftRoom();
    // Pangea#
  }

  /// Close ONLY the left room's token after the user leaves it — the rest of
  /// the workspace, notably the chat list, survives (#7561). Falls back to the
  /// bare exit when the room isn't open as a token (a pushed route).
  void _closeLeftRoom() => closeOwnRoomPanel(context, room.id);

  // #Pangea
  // void requestHistory([dynamic _]) async {
  Future<void> requestHistory() async {
    if (timeline == null) return;
    if (!timeline!.canRequestHistory) return;
    if (room.membership != Membership.join) return;
    // Pangea#
    Logs().v('Requesting history...');
    await timeline?.requestHistory(historyCount: _loadHistoryCount);
  }

  void requestFuture() async {
    final timeline = this.timeline;
    if (timeline == null) return;
    Logs().v('Requesting future...');

    final mostRecentEvent = timeline.events.filterByVisibleInGui().firstOrNull;

    await timeline.requestFuture(historyCount: _loadHistoryCount);

    if (mostRecentEvent != null) {
      setReadMarker(eventId: mostRecentEvent.eventId);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final index = timeline.events.filterByVisibleInGui().indexOf(
          mostRecentEvent,
        );
        if (index >= 0) {
          scrollController.scrollToIndex(
            index,
            preferPosition: AutoScrollPosition.begin,
          );
        }
      });
    }
  }

  void _updateScrollController() {
    if (!mounted) {
      return;
    }
    if (!scrollController.hasClients) return;
    // #Pangea
    // if (timeline?.allowNewEvent == false ||
    //     scrollController.position.pixels > 0 && _scrolledUp == false) {
    //   setState(() => _scrolledUp = true);
    // } else if (scrollController.position.pixels <= 0 && _scrolledUp == true) {
    //   setState(() => _scrolledUp = false);
    //   setReadMarker();
    // }
    // Pangea#
    // Scrolling back to the bottom is a re-ask for the chat tutorial, whose
    // scroll gate said "not yet" while the learner was up reading history.
    if (scrollController.position.pixels <=
        TutorialConstants.scrolledToBottomThreshold) {
      _maybeStartChatTutorialSequence();
    }
  }

  void _loadDraft() async {
    final prefs = Matrix.of(context).store;
    final draft = prefs.getString('draft_$roomId');
    if (draft != null && draft.isNotEmpty) {
      // #Pangea
      // sendController.text = draft;
      sendController.setSystemText(draft, EditTypeEnum.other);
      // Pangea#
    }
  }

  void _shareItems([dynamic _]) {
    final shareItems = widget.shareItems;
    if (shareItems == null || shareItems.isEmpty) return;
    if (!room.otherPartyCanReceiveMessages) {
      // #Pangea
      ScaffoldMessenger.of(
        context,
      ).showErrorSnackBar(L10n.of(context).otherPartyNotLoggedIn);
      // Pangea#
      return;
    }
    for (final item in shareItems) {
      if (item is FileShareItem) continue;
      // A shared text item is a genuine learner text send into this chat, so it
      // emits the dosage message-envelope + engagement signals once its event
      // id resolves — same send-then-POST as the composer path.
      if (item is TextShareItem) {
        final String text = item.value;
        unawaited(
          room
              .sendTextEvent(text)
              .then((eventId) {
                DosageMessageSignals.emitForSentMessage(
                  roomId: room.id,
                  userId: room.client.userID,
                  deviceId: room.client.deviceID,
                  accessToken: room.client.accessToken,
                  msgEventId: eventId,
                  body: text,
                );
              })
              .catchError((_) {}),
        );
      }
      // A forwarded text item is a genuine learner text send: emitForForwardedContent
      // sends the content and (for text only) emits the envelope with the resolved
      // id, so forwards aren't invisible to the live emitter.
      if (item is ContentShareItem) {
        unawaited(
          DosageMessageSignals.emitForForwardedContent(
            room,
            item.value,
          ).catchError((_) {}),
        );
      }
    }
    final files = shareItems
        .whereType<FileShareItem>()
        .map((item) => item.value)
        .toList();
    if (files.isEmpty) return;
    showAdaptiveDialog(
      context: context,
      builder: (c) => SendFileDialog(
        files: files,
        room: room,
        outerContext: context,
        threadRootEventId: activeThreadId,
        threadLastEventId: threadLastEventId,
      ),
    );
  }

  /// Whether Enter sends the message; Shift+Enter always adds a new line.
  /// Fixed per device since the Chats settings page was retired (#9791): on
  /// for computers, off for phones and tablets, in the app or a browser, where
  /// Return adds a new line and the send button sends.
  bool get _sendsOnEnter => !PlatformInfos.isPhoneOrTabletSystem;

  KeyEventResult _customEnterKeyHandling(FocusNode node, KeyEvent evt) {
    if (!HardwareKeyboard.instance.isShiftPressed &&
        evt.logicalKey.keyLabel == 'Enter' &&
        _sendsOnEnter) {
      if (evt is KeyDownEvent) {
        // #Pangea
        // send();
        onInputBarSubmitted();
        // Pangea#
      }
      return KeyEventResult.handled;
    } else if (evt.logicalKey.keyLabel == 'Enter' && evt is KeyDownEvent) {
      final currentLineNum =
          sendController.text
              .substring(0, sendController.selection.baseOffset)
              .split('\n')
              .length -
          1;
      final currentLine = sendController.text.split('\n')[currentLineNum];

      for (final pattern in [
        '- [ ] ',
        '- [x] ',
        '* [ ] ',
        '* [x] ',
        '- ',
        '* ',
        '+ ',
      ]) {
        if (currentLine.startsWith(pattern)) {
          if (currentLine == pattern) {
            return KeyEventResult.ignored;
          }
          sendController.text += '\n$pattern';
          return KeyEventResult.handled;
        }
      }

      return KeyEventResult.ignored;
    } else {
      return KeyEventResult.ignored;
    }
  }

  @override
  void initState() {
    inputFocus = FocusNode(onKeyEvent: _customEnterKeyHandling);

    scrollController.addListener(_updateScrollController);
    // #Pangea
    // inputFocus.addListener(_inputFocusListener);
    // Pangea#

    // #Pangea
    // _loadDraft();
    // Pangea#
    WidgetsBinding.instance.addPostFrameCallback(_shareItems);
    super.initState();

    sendingClient = Matrix.of(context).client;
    final lastEventThreadId =
        room.lastEvent?.relationshipType == RelationshipTypes.thread
        ? room.lastEvent?.relationshipEventId
        : null;
    readMarkerEventId = room.hasNewMessages
        ? lastEventThreadId ?? room.fullyRead
        : '';
    WidgetsBinding.instance.addObserver(this);
    // #Pangea
    // Learn "am I the focused left panel" from the shell's focus signal instead
    // of subscribing to every route change (which used to tear the chat down on
    // unrelated left-navigation). Registered on the global singleton, so no
    // BuildContext is needed and it can't double-subscribe via
    // didChangeDependencies.
    PanelFocusController.instance.addListener(_onFocusChanged);
    // Pangea#
    _tryLoadTimeline();
    // #Pangea
    _pangeaInit();
    _loadDraft();
    // Pangea#
  }

  // #Pangea
  // The level-up top-down snackbar is gone (#7432): level-ups now celebrate
  // at the level badge itself via [LevelUpBadgeCelebration], which the badge
  // surfaces (world cluster, analytics bar, chat app-bar avatar) subscribe to
  // the same `levelUpdateStream` this page used to consume.
  void _onUnlockConstructs(UnlockedConstructsUpdate update) {
    final constructs = update.constructs;
    final targetId = update.targetId;

    if (constructs.isEmpty || targetId == null) return;
    for (final construct in constructs) {
      GrowthAnimation.show(
        targetId,
        "${targetId}_unlocked_${construct.string}",
        MorphIcon(
          feature: MorphFeaturesEnum.fromString(construct.category),
          tag: construct.lemma,
          size: Size(24.0, 24.0),
        ),
      );
    }
  }

  void _onTokenUpdate(Set<ConstructIdentifier> constructs) {
    if (constructs.isEmpty) return;
    TokensUtil.instance.clearNewTokenCache();
  }

  // #Pangea
  // _botAudioListener removed: the bot no longer generates TTS, so it never
  // sends m.audio. A spoken reply to a voice note is now MessageReadAloudController's
  // voice mode, which routes through the client's own device/backend TTS gate.
  // Pangea#

  void _readingAssistanceTutorialListener(SyncUpdate update) {
    // Cheap gates only — this runs on every sync. The real evaluation is
    // coalesced and re-runs from several signals, because a message can
    // qualify only AFTER it arrived (see _checkChatTutorialSequence).
    if (!_canLaunchTutorialSequence) return;
    if (update.rooms?.join?[roomId]?.timeline?.events?.isNotEmpty != true) {
      return;
    }
    _maybeStartChatTutorialSequence();
  }

  /// At most one pending evaluation, however many signals ask.
  bool _chatTutorialCheckScheduled = false;

  void _maybeStartChatTutorialSequence() {
    if (_chatTutorialCheckScheduled) return;
    _chatTutorialCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chatTutorialCheckScheduled = false;
      _checkChatTutorialSequence();
    });
    // Without a frame coming the callback never runs and the flag latches —
    // and this trigger's signals (sync, init completers) arrive between frames.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Re-evaluates whether the latest message qualifies to start the chat
  /// tutorial sequence. Every clause reads state that arrives asynchronously —
  /// the profile, the message's language analysis, the analytics service that
  /// answers "is this word new" — so a "no" here only ever means "not yet",
  /// and each of those arrivals re-asks
  /// ([TutorialOverlayController.isPending]). The old shape evaluated once per
  /// sync event and dropped the message for good on any transient "no", which
  /// is why the sequence sometimes never fired on the learner's first
  /// qualifying message.
  void _checkChatTutorialSequence() {
    if (!mounted) return;
    // An unloaded profile reports every tutorial as already seen.
    if (!MatrixState
        .pangeaController
        .userController
        .initCompleter
        .isCompleted) {
      return;
    }
    if (!_canLaunchTutorialSequence) return;

    final timeline = this.timeline;
    final l2 =
        MatrixState.pangeaController.userController.userL2?.langCodeShort;
    if (timeline == null || l2 == null) return;

    // Read from the timeline, not the sync payload: the listener used to
    // require the sync batch's event to equal the timeline head, and lost the
    // message whenever the timeline hadn't absorbed it yet.
    final trigger = ChatTutorialTrigger.find(
      timeline,
      targetLanguage: l2,
      userId: Matrix.of(context).client.userID,
    );
    if (trigger == null) return;

    _startAssistanceTutorialSequence(trigger.event, trigger.token);
  }

  /// Registers what this chat can put on screen. Each launcher owns its own
  /// preparation, so the controller never has to know which host does what and
  /// this class grows no per-tutorial switch. See [TutorialLauncher].
  void _registerTutorialLaunchers() {
    if (!_hostsChatTutorials) return;
    tutorialOverlayController
      ..registerLauncher(
        TutorialEnum.readingAssistance,
        _launchReadingAssistanceTutorial,
      )
      ..registerLauncher(
        TutorialEnum.writingAssistance,
        _launchWritingAssistanceTutorial,
      )
      // Opener, not owner: SelectModeButtons owns those targets and only
      // exists while the toolbar is open, so this chat's job is to open it.
      ..registerLauncher(
        TutorialEnum.selectModeButtons,
        _openToolbarForSelectModeTutorial,
        role: TutorialLaunchRole.opener,
      );
  }

  void _unregisterTutorialLaunchers() {
    tutorialOverlayController
      ..unregisterLauncher(
        TutorialEnum.readingAssistance,
        _launchReadingAssistanceTutorial,
      )
      ..unregisterLauncher(
        TutorialEnum.writingAssistance,
        _launchWritingAssistanceTutorial,
      )
      ..unregisterLauncher(
        TutorialEnum.selectModeButtons,
        _openToolbarForSelectModeTutorial,
        role: TutorialLaunchRole.opener,
      );
  }

  /// Re-opens the toolbar so SelectModeButtons mounts and registers as the
  /// owner of the select-mode targets. Waits out the open animation so the
  /// buttons are laid out before the spotlight is positioned on one.
  Future<void> _openToolbarForSelectModeTutorial() async {
    final event = _tutorialEvent;
    if (!mounted || event == null) return;
    showToolbar(
      event,
      bypassBlockingOverlays: true,
      selectedToken: tutorialToken,
      isTutorial: true,
    );
    await Future.delayed(FluffyThemes.animationDuration);
  }

  /// Points at the message bubble itself, so the toolbar must be closed first —
  /// this runs on the way forward and on the way back, and only the back path
  /// can arrive with it open.
  Future<void> _launchReadingAssistanceTutorial() async {
    final event = _tutorialEvent;
    final token = tutorialToken;
    if (!mounted || event == null || token == null) return;

    inputFocus.unfocus();
    if (isToolbarOpen) {
      clearSelectedEvents();
      await Future.delayed(FluffyThemes.animationDuration);
      if (!mounted) return;
    }
    // Requested before a call's panel came over this chat: it stays queued
    // and launches when a host next asks, never over the call.
    if (_callPanelShowing) return;

    tutorialOverlayController.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: TutorialEnum.readingAssistance,
        stepsData: [
          TutorialStepData.single(
            targetKey: event.eventId,
            onTap: () async {
              showToolbar(
                event,
                bypassBlockingOverlays: true,
                isTutorial: true,
              );
            },
            canShowNextStep: () => isToolbarOpen,
          ),
        ],
      ),
      isFocused: isFocused,
    );
  }

  Future<void> _launchWritingAssistanceTutorial() async {
    if (!mounted || _callPanelShowing) return;
    tutorialOverlayController.launchTutorial(
      context: context,
      tutorial: TutorialModel(
        tutorialType: TutorialEnum.writingAssistance,
        stepsData: [
          TutorialStepData.single(
            targetKey: ChoreoConstants.inputTransformTargetKey,
            onTap: () async => inputFocus.requestFocus(),
            canShowNextStep: () => true,
          ),
        ],
      ),
      isFocused: isFocused,
    );
  }

  void _activityConfettiListener() {
    if (activityController.confettiNotifier.value) {
      final renderBox = context.findRenderObject();
      if (renderBox != null) {
        final box = renderBox as RenderBox;
        final offset = box.localToGlobal(Offset.zero);
        Logs().w("Chat context size: ${box.size}. Offset: $offset");
      }
      StarRainWidget.show(context, "star-rain-${widget.room.id}");
    }
  }

  /// Shows the current goal when the header shows none: once a role is taken,
  /// or once the activity plan has loaded.
  void _activityRolesListener() {
    if (activeGoalNotifier.value != null || room.currentGoal == null) return;
    activeGoalNotifier.value = room.currentGoal;
  }

  /// An earned goal is celebrated where it is shown (#10084). Its
  /// diamond fills and pulses and its XP bursts outward from it. Off, the
  /// diamond flies up from the message box and the XP bursts on the message
  /// that earned it, as before.
  static const bool _celebrateGoalAtDiamond = true;

  /// What each of the learner's unearned goals had paid in part when last
  /// seen, by goal id. Kept because an earned goal's progress has already
  /// left the room's state by the time it is celebrated.
  final Map<String, int> _goalXpPaidInPart = {};

  void _onGoalProgress() => _goalXpPaidInPart.addAll(room.ownGoalXpPaidInPart);

  /// Bursts what earning the goals paid, which is less than a goal's whole
  /// XP when some was paid as it filled: outward from the header's diamonds, or,
  /// with [_celebrateGoalAtDiamond] off, on the learner's own message that
  /// earned them (#9929). There, with no such message in view (a goal
  /// awarded at the summary or during a call, or judged on someone else's
  /// message) there is no burst: the diamond and the session XP still show
  /// it.
  void _burstGoalXp(Set<ActivityRoleGoal> goals) {
    if (_celebrateGoalAtDiamond) {
      if (!GoalHeaderSessionXp.shows(room)) return;
      for (final goal in goals) {
        PointsGainedAnimation.show(
          ActivitySessionConstants.goalMenuStarTargetId(goal.id),
          room.goalXpOnEarning(_goalXpPaidInPart[goal.id] ?? 0),
          tag: 'goal_points',
          outward: true,
        );
      }
      return;
    }
    final awardKey = room.ownAwardKey;
    final events = timeline?.events;
    if (awardKey == null || events == null) return;
    if (!GoalHeaderSessionXp.shows(room)) return;

    final latestOutputEvent = events.firstWhereOrNull(
      (e) => e.type == PangeaEventTypes.orchestratorOutput,
    );
    OrchestratorOutput? latestOutput;
    if (latestOutputEvent != null) {
      try {
        latestOutput = OrchestratorOutput.fromJson(latestOutputEvent.content);
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: latestOutputEvent.content);
      }
    }

    final eventId = goalEarningEventId(
      goals: goals,
      awardKey: awardKey,
      awarded: room.orchestratorAwardedGoals,
      latestOutput: latestOutput,
    );
    final earningMessage = eventId == null
        ? null
        : events.firstWhereOrNull((e) => e.eventId == eventId);
    if (earningMessage == null ||
        earningMessage.senderId != room.client.userID ||
        earningMessage.type != EventTypes.Message) {
      return;
    }
    // Its own overlay, since the message's analytics burst is usually still
    // up on the same anchor. The burst caps its particles below one goal's
    // XP, so several goals at once look the same as one.
    PointsGainedAnimation.show(
      earningMessage.eventId,
      room.goalXp,
      tag: 'goal_points',
    );
  }

  Future<void> _goalCompletionListener(Set<ActivityRoleGoal> goals) async {
    if (goals.isEmpty) return;

    final visibleGoal =
        activeGoalNotifier.value ?? room.ownRole?.allGoals.lastOrNull;

    if (visibleGoal == null) {
      activeGoalNotifier.value = room.currentGoal;
      return;
    }

    if (_celebrateGoalAtDiamond) {
      // The diamond fills, then pulses as its XP bursts, and only then does
      // the next goal take over.
      await Future.delayed(FillingGoalDiamond.rise);
      if (!mounted) return;
      _burstGoalXp(goals);
      await Future.delayed(FillingGoalDiamond.pulse);
      if (!mounted) return;
      activeGoalNotifier.value = room.currentGoal;
      return;
    }

    _burstGoalXp(goals);

    final completer = Completer();
    final waitStarted = DateTime.now();
    GoalStarAnimation.show(
      context,
      overlayKey: "goal-completion-star-${widget.room.id}",
      startTarget: ChoreoConstants.inputTransformTargetKey,
      endTarget: ActivitySessionConstants.goalMenuStarTargetId(visibleGoal.id),
      onClose: () => completer.complete(),
    );

    await completer.future.timeout(
      GoalStarAnimation.closeTimeout,
      onTimeout: () {
        // silent-ok: with frames off (a hidden tab or a backgrounded app) the
        // star can't fly until the learner comes back, so the wait is expected.
        if (!WidgetsBinding.instance.framesEnabled) return;
        // silent-ok: the timer fired late, on wake, after the device slept
        // with the star waiting; frames are back on by then.
        if (GoalStarAnimation.timedOutLate(waitStarted, DateTime.now())) {
          return;
        }
        ErrorHandler.logError(
          e: "Goal completion star animation timeout",
          data: {},
          level: SentryLevel.warning,
        );
      },
    );

    activeGoalNotifier.value = room.currentGoal;
  }

  /// Whether this chat is the focused/active surface right now. The shell
  /// publishes the one live left panel's token via [PanelFocusController] — a
  /// `room:` OR a `session:` token — and this matches by **bare room id**, so a
  /// completed-activity `session` review (a `session` token over its analytics
  /// list) is focused exactly like a live `room` chat; matching the full token
  /// type instead would leave a session permanently unfocused (frozen timeline,
  /// dead reading-assistance toolbar). Until navigation is fully `?left=`-driven
  /// (Phase 3+), a chat may still open as the route-driven center detail with no
  /// token, so fall back to the legacy route match; `_router` and this fallback
  /// retire once that migration completes. See `panel_focus.dart`.
  bool get isFocused {
    final focused = PanelFocusController.instance.focusedLeftToken;
    final fallback = _router.state.path == ':roomid';
    if (focused == null) {
      return fallback;
    }

    try {
      final panel = PanelToken.parse(focused);
      final param = panel?.param;
      if (param is! RoomTokenParam) return false;
      return shortRoomId(param.id) == shortRoomId(room.id);
    } catch (e) {
      return fallback;
    }
  }

  /// A call's panel covers this chat: the chat tutorial and the message
  /// toolbar must not open over it. They are not marked done, so they still
  /// come once the call is gone.
  bool get _callPanelShowing =>
      callPanelCovers(
        roomId,
        Matrix.of(context).activeCall.value,
        docksUnderGoals: room.docksCallUnderGoals,
      ) ||
      botCallPanelCovers(roomId, docksUnderGoals: room.docksCallUnderGoals);

  /// Whether this chat shows the chat tutorial sequence. A Medium session
  /// turns off message translation and writing help, the very tools the
  /// sequence teaches, so none of it runs there: it waits, with its progress
  /// kept, for the learner's next chat outside Medium.
  bool get _hostsChatTutorials => room.playLevel != PlayLevel.medium;

  bool get _canLaunchTutorialSequence {
    if (_callPanelShowing) return false;
    if (!_hostsChatTutorials) return false;
    // This trigger — a message carrying a word new to the learner — is the
    // reading-assistance step's own moment. Once that step is seen, the rest of
    // the sequence resumes from its own surfaces (the toolbar, the input bar),
    // so a new message must not reopen the toolbar unprompted.
    if (!tutorialOverlayController.isPending(TutorialEnum.readingAssistance)) {
      return false;
    }

    if (scrollController.hasClients) {
      // Near the bottom, not exactly at it: a reverse list rarely rests at
      // exactly 0 (keyboard insets, momentum, the goal-header spacer), and the
      // exact check silently retired the tutorial for anyone a few pixels off.
      return scrollController.position.pixels <=
          TutorialConstants.scrolledToBottomThreshold;
    }

    return true;
  }

  void _startAssistanceTutorialSequence(Event event, PangeaToken token) {
    if (!_canLaunchTutorialSequence) return;
    _tutorialEvent = event;
    tutorialToken = token;
    tutorialOverlayController.requestSequence(
      TutorialSequences.chatTutorialSequence,
    );
  }

  void _pangeaInit() {
    choreographer = Choreographer(inputFocus: inputFocus, room: room);
    // Created before the input listener is attached so a restored draft can't
    // fire onInputBarChanged against an uninitialized controller.
    readAloudController = MessageReadAloudController(
      room: room,
      currentTimeline: () => timeline,
      isSuppressed: () =>
          selectMode ||
          // The open toolbar is the app-wide "a message is open" state, and
          // this controller's own selection list is only a proxy for it
          // (#8396). The two diverge: the overlay is registered a frame before
          // the selection lands, a host can own its selection and never set one
          // here (the analytics example message), and a second controller for
          // the same room has an empty list while the visible one has the
          // message open. Read from the shared overlay registry so every one of
          // those stays quiet.
          isToolbarOpen ||
          sendController.text.isNotEmpty ||
          !isFocused ||
          // Recording is inline, not modal, so none of the conditions above
          // catch it. Speaking into a hot mic would be captured by the recorder
          // and uploaded to speech-to-text — and in voice mode the learner is
          // recording by construction.
          RecordingViewModelState.isRecordingAnywhere,
    );
    readAloudController.start();
    sendController.addListener(onInputBarChanged);
    final updater = Matrix.of(context).analyticsDataService.updateDispatcher;

    _spanCardOverlayController = WritingAssistancePopupManager(
      choreographer: choreographer,
      onFeedbackSubmitted: onWritingAssistanceFeedback,
    );

    _constructsSubscription?.cancel();
    _constructsSubscription = updater.unlockedConstructsStream.stream.listen(
      _onUnlockConstructs,
    );

    _tokensSubscription?.cancel();
    _tokensSubscription = updater.newConstructsStream.stream.listen(
      _onTokenUpdate,
    );

    _readingAssistanceTutorialSubscription?.cancel();
    _readingAssistanceTutorialSubscription = room.client.onSync.stream.listen(
      _readingAssistanceTutorialListener,
    );

    // The chat-tutorial trigger reads the profile and the analytics service,
    // and both can finish loading AFTER the qualifying message arrived — the
    // profile answers "is the tutorial pending", analytics answers "is this
    // word new" ({} while initializing). Their arrival re-asks, or the
    // learner's first qualifying message is dropped for good.
    MatrixState.pangeaController.userController.initCompleter.future.then(
      (_) => _maybeStartChatTutorialSequence(),
    );
    Matrix.of(context).analyticsDataService.initCompleter.future.then(
      (_) => _maybeStartChatTutorialSequence(),
    );

    activityController = ActivityChatController(
      userID: Matrix.of(context).client.userID!,
      room: room,
      inputFocus: inputFocus,
    );

    activityController.confettiNotifier.addListener(_activityConfettiListener);

    activeGoalNotifier = ValueNotifier(room.currentGoal);
    // A new current goal starts cut short again in the goal band.
    activeGoalNotifier.addListener(
      () => activityController.goalTextExpanded.value = false,
    );
    // The next goal's hint waits for the header to move on to that goal.
    activeGoalNotifier.addListener(_onGoalHint);
    // With no plan held yet there is no current goal to show: it is read
    // again once the plan lands, or a waiting hint would have no goal to
    // open for.
    ActivityPlanRepo.instance.addListener(_activityRolesListener);

    // Re-fetch the localized activity plan once on session open. The plan cache
    // keys on the canonical version, which a re-translation does NOT bump, so a
    // client holding a cached plan would otherwise never see updated goal text /
    // role names until the TTL lapses. Scoped to room open (not the per-getter
    // read, which the world map calls for every room) and stale-while-revalidate
    // so the visible plan never flickers.
    final activitySessionId = room.activityId;
    if (activitySessionId != null) {
      // Revalidate pinned to the session's version: this refreshes the
      // re-translation of the pinned version (goal text / role names) without
      // pulling newer canonical content into a live pinned session.
      ActivityPlanRepo.instance.ensure(
        activitySessionId,
        version: room.pinnedActivityVersionId,
        revalidate: true,
      );
    }

    _goalCompletionSubscription?.cancel();
    _goalCompletionSubscription = choreographer
        .orchestratorController
        .goalCompletionStream
        .stream
        .listen(_goalCompletionListener);

    choreographer.orchestratorController.awardedGoalsVersion.addListener(
      _onGoalProgress,
    );
    _onGoalProgress();

    final hint = choreographer.orchestratorController.hint;
    hint.addListener(_onGoalHint);
    // A hint already waiting when the chat opens shows too.
    _onGoalHint();

    _activityRolesSubscription?.cancel();
    // Role state only: the listener reads [Room.currentGoal], which resolves
    // through the activity-role event and the awarded-goal state the goal
    // stream already covers. Power-level and membership events used to be here
    // too, for the goal-header tutorial's own gate — that tutorial is gone
    // (#9145) and nothing left in this listener reads either.
    _activityRolesSubscription = room.client.onRoomState.stream
        .where(
          (event) =>
              event.roomId == room.id &&
              event.state.type == PangeaEventTypes.activityRole,
        )
        .listen((_) => _activityRolesListener());

    _registerTutorialLaunchers();

    inputFocus.addListener(_inputFocusListener);

    Future.delayed(const Duration(seconds: 1), () async {
      if (!mounted) return;
      await LanguageService.showDialogOnEmptyLanguage(context);
      if (mounted) setState(() {});
    });
  }
  // Pangea#

  final Set<String> expandedEventIds = {};

  void expandEventsFrom(Event event, bool expand) {
    final events = timeline!.events.filterByVisibleInGui(
      threadId: activeThreadId,
    );
    final start = events.indexOf(event);
    setState(() {
      for (var i = start; i < events.length; i++) {
        final event = events[i];
        if (!event.isCollapsedState) return;
        if (expand) {
          expandedEventIds.add(event.eventId);
        } else {
          expandedEventIds.remove(event.eventId);
        }
      }
    });
  }

  void _tryLoadTimeline() async {
    final initialEventId = widget.eventId;
    loadTimelineFuture = _getTimeline();
    try {
      await loadTimelineFuture;
      // The load stops early when the chat closed or [timeline] was cleared
      // under it (see _getTimelineInner); the positioning below needs both.
      if (!mounted || timeline == null) return;
      // We launched the chat with a given initial event ID:
      if (initialEventId != null) {
        scrollToEventId(initialEventId);
        return;
      }

      var readMarkerEventIndex = readMarkerEventId.isEmpty
          ? -1
          : timeline!.events
                .filterByVisibleInGui(
                  exceptionEventId: readMarkerEventId,
                  threadId: activeThreadId,
                )
                .indexWhere((e) => e.eventId == readMarkerEventId);

      // Read marker is existing but not found in first events. Try a single
      // requestHistory call before opening timeline on event context:
      if (readMarkerEventId.isNotEmpty && readMarkerEventIndex == -1) {
        await timeline?.requestHistory(historyCount: _loadHistoryCount);
        if (!mounted || timeline == null) return;
        readMarkerEventIndex = timeline!.events
            .filterByVisibleInGui(
              exceptionEventId: readMarkerEventId,
              threadId: activeThreadId,
            )
            .indexWhere((e) => e.eventId == readMarkerEventId);
      }

      if (readMarkerEventIndex > 1) {
        Logs().v('Scroll up to visible event', readMarkerEventId);
        scrollToEventId(readMarkerEventId, highlightEvent: false);
        return;
      } else if (readMarkerEventId.isNotEmpty && readMarkerEventIndex == -1) {
        _showScrollUpMaterialBanner(readMarkerEventId);
      }

      // Mark room as read on first visit if requirements are fulfilled
      setReadMarker();

      if (!mounted) return;
    } catch (e, s) {
      // The learner may have left the chat while it loaded, and a disposed
      // State has no context: reading it here threw and hid [e] (CLIENT-ETX).
      ErrorReporter(
        mounted ? context : null,
        'Unable to load timeline',
      ).onErrorCallback(e, s);
      rethrow;
    }
  }

  String? scrollUpBannerEventId;

  void discardScrollUpBannerEventId() => setState(() {
    scrollUpBannerEventId = null;
  });

  void _showScrollUpMaterialBanner(String eventId) => setState(() {
    scrollUpBannerEventId = eventId;
  });

  /// The event the scroll-up banner offers after a timeline load failed with
  /// [error], or null for no banner. Only a network failure while opening on
  /// [eventContextId] leaves somewhere to go back to; a plain open has no event
  /// to offer, and its fallback timeline has already loaded (CLIENT-CYX).
  @visibleForTesting
  static String? scrollUpBannerEventIdAfterLoadError(
    Object error,
    String? eventContextId,
  ) =>
      error is TimeoutException || error is IOException ? eventContextId : null;

  void updateView() {
    if (!mounted) return;
    setReadMarker();
    // #Pangea
    // setState(() {});
    if (mounted) timelineUpdateNotifier.notify();
    // Pangea#
  }

  Future<void>? loadTimelineFuture;

  int? animateInEventIndex;

  void onInsert(int i) {
    // setState will be called by updateView() anyway
    if (timeline?.allowNewEvent == true) animateInEventIndex = i;
  }

  // #Pangea
  List<Event> get visibleEvents =>
      timeline?.events.where((x) => x.isVisibleInGui).toList() ?? <Event>[];
  // Pangea#

  Future<void> _getTimeline({String? eventContextId}) async {
    _timelineLoading = true;
    try {
      // Serialize with any other controller's in-flight load (see
      // _getTimelineGate): a focus swap must not run two getTimeline calls at
      // once, since getTimeline overwrites the shared room.timeline.
      while (_getTimelineGate != null) {
        await _getTimelineGate!.future;
      }
      final gate = _getTimelineGate = Completer<void>();
      try {
        await _getTimelineInner(eventContextId: eventContextId);
      } finally {
        _getTimelineGate = null;
        gate.complete();
      }
    } finally {
      _timelineLoading = false;
    }
  }

  Future<void> _getTimelineInner({String? eventContextId}) async {
    // May resume here after an unbounded wait on the gate; bail if this
    // controller was disposed meanwhile so we don't touch a defunct context.
    if (!mounted) return;
    // Subscriptions are (re)attached below, so this room is no longer suspended.
    _timelineSuspended = false;
    await Matrix.of(context).client.roomsLoading;
    await Matrix.of(context).client.accountDataLoading;
    if (eventContextId != null &&
        (!eventContextId.isValidMatrixId || eventContextId.sigil != '\$')) {
      eventContextId = null;
    }
    try {
      timeline?.cancelSubscriptions();
      timeline = await room.getTimeline(
        onUpdate: updateView,
        eventContextId: eventContextId,
        onInsert: onInsert,
      );
      // #Pangea
      if (visibleEvents.length < 10 && timeline != null) {
        var prevNumEvents = timeline!.events.length;
        await requestHistory();
        var numRequests = 0;
        while (timeline != null &&
            timeline!.events.length > prevNumEvents &&
            visibleEvents.length < 10 &&
            numRequests <= 5) {
          prevNumEvents = timeline!.events.length;
          await requestHistory();
          numRequests++;
        }
      }
      // Pangea#
    } catch (e, s) {
      Logs().w('Unable to load timeline on event ID $eventContextId', e, s);
      if (!mounted) return;
      timeline = await room.getTimeline(
        onUpdate: updateView,
        onInsert: onInsert,
      );
      if (!mounted) return;
      final bannerEventId = scrollUpBannerEventIdAfterLoadError(
        e,
        eventContextId,
      );
      if (bannerEventId != null) _showScrollUpMaterialBanner(bannerEventId);
    }
    // [timeline] can be gone by now: the history requests above take a while,
    // and meanwhile the chat can close (dispose clears it) or a jump to
    // another event can clear it and queue a fresh load behind this one. This
    // load then has nothing left to finish (CLIENT-EXJ).
    if (!mounted || timeline == null) return;
    timeline!.requestKeys(onlineKeyBackupOnly: false);
    if (room.markedUnread) room.markUnread(false);

    return;
  }

  String? scrollToEventIdMarker;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // #Pangea
    super.didChangeAppLifecycleState(state);
    // On iOS, if the toolbar is open and the app is closed, then the user goes
    // back to do more toolbar activities, the toolbar buttons / selection don't
    // update properly. So, when the user closes the app, close the toolbar overlay.
    if (state == AppLifecycleState.paused) {
      clearSelectedEvents();
    }
    if (state == AppLifecycleState.hidden && !stopMediaStream.isClosed) {
      stopMediaStream.add(null);
    }
    // Pangea#
    if (state != AppLifecycleState.resumed) return;
    if (!mounted) return;
    setReadMarker();
  }

  Future<void>? _setReadMarkerFuture;

  /// Whether opening the chat has anything for a read receipt to mark.
  @visibleForTesting
  static bool needsReadMarker(Room room, Iterable<Event> events) =>
      room.hasNewMessages ||
      room.notificationCount != 0 ||
      events.any((event) => event.isUnreadRealizedNotice);

  void setReadMarker({String? eventId}) {
    // #Pangea
    if (room.client.userID == null ||
        eventId != null &&
            (eventId.contains("web") ||
                eventId.contains("android") ||
                eventId.contains("ios"))) {
      return;
    }
    // Pangea#
    if (eventId?.isValidMatrixId == false) return;
    if (_setReadMarkerFuture != null) return;
    if (_scrolledUp) return;
    if (scrollUpBannerEventId != null) return;

    if (eventId == null &&
        !needsReadMarker(room, this.timeline?.events ?? const [])) {
      return;
    }

    // Do not send read markers when app is not in foreground
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }

    final timeline = this.timeline;
    if (timeline == null || timeline.events.isEmpty) return;

    Logs().d('Set read marker...', eventId);
    // ignore: unawaited_futures
    _setReadMarkerFuture = timeline
        .setReadMarker(
          eventId: eventId,
          public: AppSettings.sendPublicReadReceipts.value,
        )
        // #Pangea
        // .then((_) {
        //   _setReadMarkerFuture = null;
        // });
        // One report, through the one sink: severity, the fingerprint and
        // the UnsubscribedException guard are all applied in [ErrorHandler]
        // (repos-and-error-handling.instructions.md § The contract), so a
        // direct `Sentry.captureException` here both double-reported and
        // opted out of them. `e` is passed unwrapped — the old
        // `PangeaWarningError("...$e")` stringified the failure and destroyed
        // the type the sink reads. What was a `where` tag rides in `data`.
        .catchError((e, s) {
          ErrorHandler.logError(
            e: e,
            s: s,
            data: {
              'where': 'setReadMarker',
              'eventId': eventId,
              'roomId': roomId,
            },
          );
        })
        // Cleared on both paths, not just success. The field is the in-flight
        // guard read at the top of this method, so leaving it set after a
        // failure disabled read markers for the rest of this controller's
        // life — one dropped request and the chat stopped marking read.
        .whenComplete(() {
          _setReadMarkerFuture = null;
        });
    // Pangea#
    if (eventId == null || eventId == timeline.room.lastEvent?.eventId) {
      Matrix.of(context).backgroundPush?.cancelNotification(roomId);
    }
  }

  @override
  void dispose() {
    timeline?.cancelSubscriptions();
    timeline = null;
    inputFocus.removeListener(_inputFocusListener);
    // #Pangea
    pangeaMessageEvents.clear();
    WidgetsBinding.instance.removeObserver(this);
    _storeInputTimeoutTimer?.cancel();
    timelineUpdateNotifier.dispose();
    typingCoolDown?.cancel();
    typingTimeout?.cancel();
    scrollController.removeListener(_updateScrollController);
    sendController.removeListener(onInputBarChanged);
    activityController.confettiNotifier.removeListener(
      _activityConfettiListener,
    );
    choreographer.orchestratorController.hint.removeListener(_onGoalHint);
    ActivityPlanRepo.instance.removeListener(_activityRolesListener);
    choreographer.orchestratorController.awardedGoalsVersion.removeListener(
      _onGoalProgress,
    );
    choreographer.dispose();
    activityController.dispose();
    readAloudController.dispose();
    MatrixState.pAnyState.closeAllOverlays(force: true);
    stopMediaStream.close();
    _constructsSubscription?.cancel();
    _tokensSubscription?.cancel();
    _readingAssistanceTutorialSubscription?.cancel();
    PanelFocusController.instance.removeListener(_onFocusChanged);
    _router.routeInformationProvider.removeListener(_onRouteChanged);
    scrollController.dispose();
    inputFocus.dispose();
    depressMessageButton.dispose();
    scrollableNotifier.dispose();
    TokensUtil.instance.clearNewTokenCache();
    _goalCompletionSubscription?.cancel();
    goalHintOpen.dispose();
    _activityRolesSubscription?.cancel();
    _unregisterTutorialLaunchers();
    // Nothing can show the remaining steps once this chat is gone. Progress is
    // persisted, so the next chat resumes where this one left off, and giving
    // the sequence up here is what lets a queued one start.
    tutorialOverlayController.releaseSequence(
      TutorialSequences.chatTutorialSequence,
    );
    activeGoalNotifier.dispose();
    //Pangea#
    super.dispose();
  }

  // #Pangea
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _router = GoRouter.of(context);
    // Transient UI teardown (stop media, close overlays) stays bound to route
    // changes — it must fire even in the legacy route-driven flow, where no
    // ?left= token exists so the focus signal never changes. Timeline focus is
    // handled separately by _onFocusChanged via PanelFocusController. _router is
    // also read for the legacy fallback in [isFocused].
    _router.routeInformationProvider
      ..removeListener(_onRouteChanged)
      ..addListener(_onRouteChanged);
    if (room.isSpace && isFocused) {
      ErrorHandler.logError(
        e: "Space chat opened",
        s: StackTrace.current,
        data: {"roomId": roomId},
      );
      NavigationUtil.goToSpaceRoute(null, [], context);
    }
  }

  /// Transient UI teardown on navigation, matching the pre-decoupling behavior:
  /// stop in-progress media and close this chat's overlays whenever the route
  /// changes. Bound to the router (not focus) so it also fires in the legacy
  /// route-driven flow — e.g. opening a chat subroute (search/details/invite)
  /// that keeps this controller mounted underneath — where no ?left= token
  /// exists and the focus signal therefore never changes.
  void _onRouteChanged() {
    if (!mounted) return;
    if (!stopMediaStream.isClosed) {
      stopMediaStream.add(null);
    }
    MatrixState.pAnyState.closeOverlay("star-rain-${widget.room.id}");
    MatrixState.pAnyState.closeAllOverlays();
  }

  /// Timeline lifecycle follows panel focus (the URL-driven left column): resume
  /// when this room becomes the live panel, suspend when another panel takes
  /// over while we stay mounted. In the legacy route-driven flow no focus signal
  /// is published, so this never fires and the timeline simply stays loaded (as
  /// before); [_onRouteChanged] handles transient teardown there instead.
  void _onFocusChanged() {
    if (!mounted) return;
    if (isFocused) {
      _resumeTimeline();
    } else {
      _suspendTimeline();
    }
  }

  /// Cancel timeline subscriptions but keep the [timeline] object and this
  /// controller mounted, so a refocus can resume without losing draft/scroll.
  void _suspendTimeline() {
    if (timeline == null || _timelineSuspended) return;
    timeline?.cancelSubscriptions();
    _timelineSuspended = true;
  }

  /// Reload the timeline on (re)focus if it was never loaded or was suspended.
  /// `room.getTimeline` overwrites `room.timeline`, so a full reload is the safe
  /// way to re-attach `onUpdate` after a suspend. Skips when a load is already
  /// in flight, so the post-mount focus publish can't double-load.
  void _resumeTimeline() {
    if (_timelineLoading) return;
    if (timeline != null && !_timelineSuspended) return;
    loadTimelineFuture = _getTimeline();
  }

  // TextEditingController sendController = TextEditingController();
  PangeaTextController get sendController => choreographer.textController;
  // Pangea#

  void setSendingClient(Client c) {
    // #Pangea
    // // first cancel typing with the old sending client
    // if (currentlyTyping) {
    //   // no need to have the setting typing to false be blocking
    //   typingCoolDown?.cancel();
    //   typingCoolDown = null;
    //   room.setTyping(false);
    //   currentlyTyping = false;
    // }
    // // then cancel the old timeline
    // // fixes bug with read reciepts and quick switching
    // loadTimelineFuture = _getTimeline(eventContextId: room.fullyRead).onError(
    //   ErrorReporter(
    //     context,
    //     'Unable to load timeline after changing sending Client',
    //   ).onErrorCallback,
    // );

    // // then set the new sending client
    // setState(() => sendingClient = c);
    // Pangea#
  }

  // #Pangea
  // void setActiveClient(Client c) => setState(() {
  //   Matrix.of(context).setActiveClient(c);
  // });
  // Pangea#

  // #Pangea
  Event? pangeaEditingEvent;
  void clearEditingEvent() {
    pangeaEditingEvent = null;
  }

  /// Add a fake event to the timeline to visually indicate that a message is being sent.
  /// Used when tokenizing after message send, specifically because tokenization for some
  /// languages takes some time.
  Future<String?> sendFakeMessage(Event? edit, Event? reply) async {
    if (sendController.text.trim().isEmpty) return null;
    final message = sendController.text;
    sendController.setSystemText("", EditTypeEnum.other);

    return room.sendFakeMessage(
      text: message,
      inReplyTo: reply,
      editEventId: edit?.eventId,
    );
  }

  // Future<void> send() async {
  //   if (sendController.text.trim().isEmpty) return;
  Future<void> send() async {
    // Close span card if open
    MatrixState.pAnyState.closeAllOverlays();

    // Resolved before the awaits below, not after: the learner may leave the
    // chat while the placeholder and tokenization are in flight, and a
    // disposed State has no `context` — the send itself must still complete
    // (#8834; the same t0 capture the voice send uses, #8371).
    final prefs = Matrix.of(context).store;

    final message = sendController.text;
    final edit = editEvent.value;
    final reply = replyEvent.value;
    editEvent.value = null;
    replyEvent.value = null;
    pendingText = '';

    choreographer.clearSuggestions();
    final tempEventId = await sendFakeMessage(edit, reply);
    if (!inputFocus.hasFocus) {
      inputFocus.requestFocus();
    }

    final content = await choreographer.getMessageContent(message);
    choreographer.clearWritingAssistance();

    if (message.trim().isEmpty) return;
    // A typed message ends the spoken exchange. Hooked at the send rather than
    // in onInputBarChanged so sends that never populate the input bar (activity
    // buttons, suggestion chips) also end it, and stopping here makes voice mode
    // a stop condition rather than only a don't-start gate.
    readAloudController.voiceMode = false;
    readAloudController.stopAndClear();
    // Pangea#
    _storeInputTimeoutTimer?.cancel();
    prefs.remove('draft_$roomId');
    var parseCommands = true;

    // #Pangea
    // final commandMatch = RegExp(r'^\/(\w+)').firstMatch(sendController.text);
    final commandMatch = RegExp(r'^\/(\w+)').firstMatch(message);
    // Pangea#
    if (commandMatch != null &&
        !sendingClient.commands.keys.contains(commandMatch[1]!.toLowerCase())) {
      // #Pangea
      // final l10n = L10n.of(context);
      // final dialogResult = await showOkCancelAlertDialog(
      //   context: context,
      //   title: l10n.commandInvalid,
      //   message: l10n.commandMissing(commandMatch[0]!),
      //   okLabel: l10n.sendAsText,
      //   cancelLabel: l10n.cancel,
      // );
      // if (dialogResult == OkCancelResult.cancel) return;
      // Pangea#
      parseCommands = false;
    }

    // ignore: unawaited_futures
    // #Pangea
    // room.sendTextEvent(
    //   sendController.text,
    //   inReplyTo: replyEvent,
    //   editEventId: editEvent.eventId,
    //   parseCommands: parseCommands,
    //   threadRootEventId: activeThreadId,
    // );
    // If the message and the sendController text don't match, it's possible
    // that there was a delay in tokenization before send, and the user started
    // typing a new message. We don't want to erase that, so only reset the input
    // bar text if the message is the same as the sendController text.
    if (message == sendController.text) {
      sendController.setSystemText("", EditTypeEnum.other);
    }

    final previousEdit = edit;
    if (showEmojiPicker && mounted) {
      hideEmojiPicker();
    }

    // The length, never the text: learner content stays out of Sentry.
    final sendFailureData = {
      'roomId': roomId,
      'textLength': message.length,
      'inReplyTo': reply?.eventId,
      'editEventId': edit?.eventId,
    };

    room
        .pangeaSendTextEvent(
          message,
          inReplyTo: reply,
          editEventId: edit?.eventId,
          parseCommands: parseCommands,
          originalWritten: content.originalWritten,
          tokensSent: content.tokensSent,
          tokensWritten: content.tokensWritten,
          choreo: content.choreo,
          txid: tempEventId,
          threadRootEventId: activeThreadId,
        )
        .then((String? msgEventId) async {
          // #Pangea
          // There's a listen in my_analytics_controller that decides when to auto-update
          // analytics based on when / how many messages the logged in user send. This
          // stream sends the data for newly sent messages.
          _sendMessageAnalytics(
            msgEventId,
            originalSent: PangeaRepresentation(
              langCode:
                  content.tokensSent?.detections?.firstOrNull?.langCode ??
                  LanguageKeys.unknownLanguage,
              text: message,
              originalSent: true,
              originalWritten: false,
            ),
            tokensSent: content.tokensSent,
            choreo: content.choreo,
          );

          // Best-effort dosage signals: a message envelope for EVERY new sent
          // message (incl. ones with no construct) + engagement activity. Fires
          // send-then-POST like the analytics dual-write, guarded on a resolved
          // event id, and is a no-op unless the dosage flags are enabled.
          // Passing editEventId makes an edit (a replacement of an existing
          // turn) count nothing — the emitter skips it so one turn stays one
          // envelope + one tick.
          DosageMessageSignals.emitForSentMessage(
            roomId: room.id,
            userId: room.client.userID,
            deviceId: room.client.deviceID,
            accessToken: room.client.accessToken,
            msgEventId: msgEventId,
            body: message,
            tokenCount: content.tokensSent?.tokens.length,
            langCode: content.tokensSent?.detections?.firstOrNull?.langCode,
            editEventId: edit?.eventId,
          );

          if (previousEdit != null) {
            pangeaEditingEvent = previousEdit;
          }

          GoogleAnalytics.sendMessage(room.id, room.joinCode ?? "");

          if (msgEventId == null) {
            ErrorHandler.logError(
              e: Exception('msgEventId is null'),
              s: StackTrace.current,
              data: {...sendFailureData, ...room.sendFailureData(tempEventId)},
            );
            return;
          }
        })
        .catchError((err, s) {
          if (err is EventTooLarge) {
            if (mounted) {
              showAdaptiveDialog(
                context: context,
                builder: (context) =>
                    SendRefusedDialog(message: L10n.of(context).tooLargeToSend),
              );
            }
            return;
          }
          final protectedRefusal = ProtectedRefusal.fromError(
            err,
            courseIds: room.protectedOwners,
          );
          if (protectedRefusal != null) {
            ErrorHandler.logError(
              e: err,
              s: s,
              data: sendFailureData,
              level: SentryLevel.info,
            );
            if (mounted) {
              showAdaptiveDialog(
                context: context,
                builder: (context) => SendRefusedDialog(
                  message: protectedRefusal.message(
                    L10n.of(context),
                    viewer: room.client.userID,
                  ),
                ),
              );
            }
            return;
          }
          ErrorHandler.logError(e: err, s: s, data: sendFailureData);
          final refusal = ModerationRefusal.fromError(err);
          if (refusal != null) {
            unawaited(
              _returnRefusedMessage(
                refusal,
                txid: tempEventId,
                message: message,
                reply: reply,
                edit: edit,
              ),
            );
          }
        });
    // sendController.value = TextEditingValue(
    //   text: pendingText,
    //   selection: const TextSelection.collapsed(offset: 0),
    // );

    // setState(() {
    //   sendController.text = pendingText;
    //   _inputTextIsEmpty = pendingText.isEmpty;
    //   replyEvent = null;
    //   editEvent = null;
    //   pendingText = '';
    // });
    // Pangea#
  }

  /// Moderation refused [message]: drop its failed bubble, give the text back
  /// to the composer (unless the learner has started another message) and say
  /// why, so they can edit it. Sending it unchanged would be refused again.
  Future<void> _returnRefusedMessage(
    ModerationRefusal refusal, {
    required String? txid,
    required String message,
    required Event? reply,
    required Event? edit,
  }) async {
    if (txid != null) {
      final failedEcho = await room.client.database.getEventById(txid, room);
      await failedEcho?.cancelSend();
    }
    if (!mounted) return;
    if (sendController.text.isEmpty &&
        replyEvent.value == null &&
        editEvent.value == null) {
      replyEvent.value = reply;
      editEvent.value = edit;
      sendController.setSystemText(message, EditTypeEnum.other);
    }
    await showAdaptiveDialog(
      context: context,
      builder: (context) =>
          SendRefusedDialog(message: refusal.message(L10n.of(context))),
    );
  }

  void sendFileAction({FileType type = FileType.any}) async {
    final files = await selectFiles(context, allowMultiple: true, type: type);
    if (files.isEmpty) return;
    await showAdaptiveDialog(
      context: context,
      builder: (c) => SendFileDialog(
        files: files,
        room: room,
        outerContext: context,
        threadRootEventId: activeThreadId,
        threadLastEventId: threadLastEventId,
      ),
    );
  }

  void sendImageFromClipBoard(Uint8List? image) async {
    if (image == null) return;
    await showAdaptiveDialog(
      context: context,
      builder: (c) => SendFileDialog(
        files: [XFile.fromData(image)],
        room: room,
        outerContext: context,
        threadRootEventId: activeThreadId,
        threadLastEventId: threadLastEventId,
      ),
    );
  }

  void openCameraAction() async {
    // Make sure the textfield is unfocused before opening the camera
    FocusScope.of(context).requestFocus(FocusNode());
    final file = await ImagePicker().pickImage(source: ImageSource.camera);
    if (file == null) return;

    await showAdaptiveDialog(
      context: context,
      builder: (c) => SendFileDialog(
        files: [file],
        room: room,
        outerContext: context,
        threadRootEventId: activeThreadId,
        threadLastEventId: threadLastEventId,
      ),
    );
  }

  void openVideoCameraAction() async {
    // Make sure the textfield is unfocused before opening the camera
    FocusScope.of(context).requestFocus(FocusNode());
    final file = await ImagePicker().pickVideo(
      source: ImageSource.camera,
      maxDuration: const Duration(minutes: 1),
    );
    if (file == null) return;

    await showAdaptiveDialog(
      context: context,
      builder: (c) => SendFileDialog(
        files: [file],
        room: room,
        outerContext: context,
        threadRootEventId: activeThreadId,
        threadLastEventId: threadLastEventId,
      ),
    );
  }

  /// Returns whether the message was sent. When it was not, the learner has
  /// been told why.
  Future<bool> onVoiceMessageSend(
    Future<RecordingResult?> recording, {
    // #Pangea
    // Phase-2 D8: when the streaming path sends a (possibly edited) transcript,
    // it hands the settled D9 provenance here so the send SKIPS re-transcribing
    // the WAV and embeds the SENT text + provenance instead. `null` on the batch
    // path (and when the streaming flag is off) -> today's exact behaviour.
    StreamingSttSendData? streamedTranscript,
    // Pangea#
  }) async {
    // #Pangea
    // Capture EVERYTHING context-derived at the ABSOLUTE TOP -- before
    // `stopMediaStream.add` and before the FIRST await (the Android sdkInt
    // check) -- while the context is GUARANTEED alive. Nothing context-derived
    // is resolved after ANY await, so navigation during the send can never
    // leave a capture (esp. `Matrix.of(context)` for the analytics sink)
    // reading a deactivated context.
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final decoupleTokenizer = Environment.voiceTranscriptDecoupleEnabled;
    // A streamed send ALWAYS embeds `stt_tokens: []` (streaming never tokenizes
    // inline), so it always drives the decoupled background-tokenize half — the
    // same machinery the batch decouple flag turns on. `decoupledSend` unifies
    // them; for a batch send (streamedTranscript == null) it equals
    // decoupleTokenizer, so the batch path stays byte-identical.
    final decoupledSend = voiceSendIsDecoupled(
      decoupleFlag: decoupleTokenizer,
      isStreamedSend: streamedTranscript != null,
    );
    // Captured UNCONDITIONALLY: BOTH send paths record analytics after the
    // send's awaits, so both need the sink resolved here rather than from a
    // possibly-defunct context later (#8371). `updateService` is a
    // `late final` assigned in the service constructor, so this read cannot
    // fail on a send that never reaches analytics.
    final VoiceAnalyticsSink voiceAnalyticsSink = Matrix.of(
      context,
    ).analyticsDataService.updateService.addAnalytics;
    final capturedRoom = room;
    final capturedRoomId = roomId;
    final capturedClientUserId = sendingClient.userID;
    // BOTH forms from the SAME t0 read: the embed uses the raw setting codes
    // (baseline speaker_l1/l2), the ASR uses the normalized short codes
    // (baseline ASR hint). Distinct representations -> flag-OFF ASR bytes stay
    // byte-identical to baseline; single read -> no mid-send drift (H3/BLOCKER).
    final voiceLangs = VoiceSendLanguages.capture(
      sourceCode: pangeaController.userController.userL1Code,
      targetCode: pangeaController.userController.userL2Code,
      sourceShort: pangeaController.userController.userL1?.langCodeShort,
      targetShort: pangeaController.userController.userL2?.langCodeShort,
    );

    stopMediaStream.add(null);
    if (PlatformInfos.isAndroid) {
      final info = await DeviceInfoPlugin().androidInfo;
      if (info.version.sdkInt < 19) {
        showOkAlertDialog(
          context: context,
          title: L10n.of(context).unsupportedAndroidVersion,
          message: L10n.of(context).unsupportedAndroidVersionLong,
          okLabel: L10n.of(context).close,
        );
        return false;
      }
    }

    final recorded = await recording;
    if (recorded == null) return false;
    final bytes = recorded.wav;
    // Every voice message carries its length, so speaking minutes can count it:
    // when the recorder reported none, it is read from the recorded WAV itself.
    final lengthMs = voiceMessageDurationMs(
      reported: recorded.milliseconds,
      bytes: bytes,
    );
    // Pangea#

    final file = MatrixAudioFile(
      bytes: bytes,
      name: 'recording${DateTime.now().microsecondsSinceEpoch}.wav',
    );

    // #Pangea
    final reply = replyEvent.value;
    replyEvent.value = null;

    // Get transcript first so we can embed it in the audio event,
    // allowing the bot (and other clients) to read it immediately
    // without waiting for a separate representation event. When the
    // tokenizer-decouple flag is on, fetch TEXT-ONLY (skip_tokenize) so the
    // send does not block on the LLM tokenizer; the tokens are computed and
    // attached in the background after send (_scheduleVoiceTranscriptEnrichment).
    //
    // Streaming (D8): the transcript is ALREADY settled (and possibly edited),
    // so we do NOT re-transcribe the WAV. Build a usable STT model from the
    // streamed provenance (the SENT text, empty tokens, word timings omitted
    // when edited) and a user_stt embed carrying the D9 provenance keys. The
    // embedded lang_code is the target L2 short code the streaming gate used.
    final SpeechToTextResponseModel? stt;
    final Map<String, dynamic>? userSttJson;
    if (streamedTranscript != null) {
      final model = streamedSttResponse(
        streamedTranscript,
        // Recording-time gated language from the streaming session, NOT the
        // send-time setting — a mid-flow L2 change must not relabel/mis-tokenize
        // the audio that was already transcribed in the gated language.
        langCode: streamedTranscript.langCode,
      );
      stt = model;
      userSttJson = userSttEmbedFromModel(model, streamedTranscript);
    } else {
      final transcriptResult = await _getVoiceMessageTranscript(
        file,
        skipTokenize: decoupleTokenizer,
        // Thread the ASR short codes captured at t0 (baseline representation),
        // never re-read current settings -- byte-identical to baseline yet
        // drift-free across a mid-send change (BLOCKER/H3).
        userL1: voiceLangs.asrL1,
        userL2: voiceLangs.asrL2,
      );
      stt = transcriptResult.result;
      userSttJson = stt?.toJson();
    }

    // The background tokenize snapshot is EVENT-sourced (D6): full_text /
    // lang_code / sender_l2 come from the embed, sender_l1 from the speaker_l1
    // captured at the top (before any await) and embedded below. It cannot
    // drift if the user changes their L1/L2 while the send is in flight, and
    // the background never re-reads current settings. A non-usable
    // (exhausted-fallback) transcript has nothing to tokenize -> no snapshot,
    // no background work. Built for ANY decoupled send (batch-flagged OR
    // streamed) — both embed empty tokens and need the background enrichment.
    final decoupleSnapshot =
        decoupledSend && stt != null && stt.hasUsableTranscript
        ? SttLangSnapshot.fromBaseStt(stt, speakerL1: voiceLangs.speakerL1)
        : null;
    // Pangea#

    final eventId = await room.sendVoiceMessage(
      file,
      scaffoldMessenger: scaffoldMessenger,
      inReplyTo: reply,
      threadRootEventId: activeThreadId,
      extraContent: {
        'info': {...file.info, 'duration': lengthMs},
        'org.matrix.msc3245.voice': {},
        'org.matrix.msc1767.audio': {
          'duration': lengthMs,
          'waveform': recorded.waveform,
        },
        'speaker_l1': voiceLangs.speakerL1,
        // For a streamed send, the spoken (target) language is the gated
        // language the relay transcribed in, captured at recording start —
        // not the (possibly since-changed) send-time L2 setting. The batch
        // path keeps the send-time value (its ASR runs at send time).
        'speaker_l2': streamedTranscript?.langCode ?? voiceLangs.speakerL2,
        MessageConstants.userStt: ?userSttJson,
      },
    );
    if (eventId == null) return false;

    // Best-effort dosage envelope for the voice send — the EXISTENCE half of
    // speaking (#104). It reports only that the message exists (and, via the
    // reporter below, that `voice_send` coverage may be declared): nothing
    // enumerates a room's timeline, so this client-originated row is the only way
    // the server learns a voice message happened at all. The DURATION half rides
    // a separate, capability-gated `voice_messages` row emitted just after this
    // (see the recordVoiceMessage call below).
    //
    // The other such row is a `pvm` construct use, and that has two holes this
    // envelope is immune to — a message whose tokens are all unsavable produces
    // none, and a streamed send's `pvm` uses arrive only via a background
    // enrichment pass that can be interrupted. Emitted here, immediately after
    // the send resolves and BEFORE either analytics branch, so neither hole can
    // take the envelope with it.
    //
    // Fire-and-forget, unlike listening: a lost envelope is recoverable because
    // the `m.audio` event is still in Matrix for the server to re-derive from.
    DosageMessageSignals.emitForSentMessage(
      roomId: capturedRoomId,
      userId: capturedClientUserId,
      deviceId: capturedRoom.client.deviceID,
      accessToken: capturedRoom.client.accessToken,
      msgEventId: eventId,
      // Counts only; `body` is never transmitted, only its length. A voice
      // message with no usable transcript still counts as a message — the
      // envelope's job is to say one exists.
      body: stt?.hasUsableTranscript == true ? stt!.transcript.text : "",
      // A decoupled or streamed send embeds `stt_tokens: []` and tokenizes in
      // the background, so an explicit 0 would be a claim rather than a count.
      // Pass null there and let the whitespace fallback approximate it.
      tokenCount: stt?.hasUsableTokens == true
          ? stt!.transcript.sttTokens.length
          : null,
      langCode: stt?.hasUsableTranscript == true ? stt!.langCode : null,
      // This envelope is the ONLY evidence the server gets that a voice message
      // exists, so `voice_send` coverage — which licenses it to serve a speaking
      // ZERO — may only be declared for a period whose envelopes landed. Report
      // the outcome so a lost one withholds the period instead. Still
      // fire-and-forget for this send: nothing below is awaited.
      onEnvelopeSettled: DosageAudioSignals.voiceSendReporter(
        userId: capturedClientUserId,
      ),
    );

    // The DURATION half of speaking (admin-dash-api#150 / #104). For a DM / 1:1 /
    // bot room the server's OTHER populate path — a teacher-token read of the
    // course session room's `m.audio` — cannot see this message, so the
    // `content.info.duration` the client holds right here (`lengthMs`, the same
    // value embedded in `info` above) is the ONLY place that magnitude exists.
    // Reported on the SAME audio-signals lane as a `voice_messages` row keyed by
    // the SAME `m.audio` event id ([eventId]) the envelope above and the `pvm`
    // uses carry, so the server dedups on `(sender, msg_id)` and never
    // double-counts against the Matrix-resolved path. Capability-gated
    // (Environment.dosageVoiceMessagesEnabled) so it can never post the field to
    // a server that predates #150. Synchronous + allocation-only; the POST is
    // unawaited on the analytics heartbeat, exactly like the envelope above, so
    // the send path never waits on it.
    DosageAudioSignals.recordVoiceMessage(
      msgId: eventId,
      roomId: capturedRoomId,
      durationMs: lengthMs,
      userId: capturedClientUserId,
      accessToken: capturedRoom.client.accessToken,
    );

    // The voice note is on the wire, so the learner is in a spoken exchange:
    // read the bot's next reply aloud. Set only after the send succeeds — a
    // failed upload must not leave the mode stuck on. Mirrors the rule the bot
    // used to apply when it generated the audio itself.
    readAloudController.voiceMode = true;

    if (stt != null) {
      // Route through the pure predicate so the flag-gated decision is
      // unit-tested (see shouldScheduleDecoupledEnrichment).
      if (shouldScheduleDecoupledEnrichment(
        decoupleFlag: decoupledSend,
        snapshot: decoupleSnapshot,
        sink: voiceAnalyticsSink,
      )) {
        // Send is done and the bot can reply from the embedded text; only a
        // usable transcript reaches here (an exhausted-fallback yields a null
        // snapshot -> the message stands, no background work, no crash).
        // Fire-and-forget so send is not blocked. The predicate above
        // guarantees both are non-null.
        _scheduleVoiceTranscriptEnrichment(
          eventId: eventId,
          baseStt: stt,
          snapshot: decoupleSnapshot!,
          analyticsSink: voiceAnalyticsSink,
          room: capturedRoom,
          roomId: capturedRoomId,
          clientUserId: capturedClientUserId,
        );
      } else if (!decoupledSend) {
        // Flag OFF and not a streamed send: the legacy inline analytics path.
        // Fire-and-forget like the decoupled branch above, so send never waits
        // on analytics -- and `unawaited` makes that explicit rather than
        // leaving a dropped Future.
        unawaited(
          _sendVoiceMessageAnalytics(
            eventId,
            stt,
            voiceAnalyticsSink,
            capturedRoomId,
          ),
        );
      }
    }
    return true;
  }

  /// Thin wiring for the decoupled voice send's background half: builds the
  /// injected dependencies from the refs captured at the top of
  /// [onVoiceMessageSend] and fires the coordinator. The coordinator owns the
  /// real-event lookup, the feedback dispatch, and ALL error-wrapping, so this
  /// returns immediately, reads NO widget `context`, and nothing escapes.
  void _scheduleVoiceTranscriptEnrichment({
    required String eventId,
    required SpeechToTextResponseModel baseStt,
    required SttLangSnapshot snapshot,
    required VoiceAnalyticsSink analyticsSink,
    required Room room,
    required String roomId,
    required String? clientUserId,
  }) {
    unawaited(
      runVoiceTranscriptEnrichment(
        baseStt: baseStt,
        snapshot: snapshot,
        clientUserId: clientUserId,
        // Real-event sender lookup deferred INTO the coordinator's guarded scope
        // (a DB/decryption throw there is caught, not an unhandled async error).
        // Own-ness is thus bound to the REAL sent event, never a hardcoded bool.
        resolveSenderId: () async =>
            (await room.getEventById(eventId))?.senderId,
        enrich: enrichSttWithTokens,
        recordAnalytics: buildVoiceAnalyticsRecorder(
          roomId: roomId,
          eventId: eventId,
          sink: analyticsSink,
        ),
        showFeedback: (richStt) =>
            _showVoiceAnalyticsFeedback(richStt, roomId, eventId),
        attach: (richStt) => attachSttRepresentation(
          send: room.sendPangeaEvent,
          parentEventId: eventId,
          richStt: richStt,
        ),
        onError: (e, s) => ErrorHandler.logError(
          e: e,
          s: s,
          data: {'roomId': roomId, 'eventId': eventId},
        ),
      ),
    );
  }

  /// Thin visual-feedback dispatch for the decoupled path: compute the
  /// constructs from [richStt] and show the (mounted-safe) overlay. The
  /// coordinator wraps this in its own catch, so a throw here is swallowed +
  /// logged and never affects the analytics recording.
  Future<void> _showVoiceAnalyticsFeedback(
    SpeechToTextResponseModel richStt,
    String roomId,
    String eventId,
  ) async {
    final constructs = richStt.constructs(roomId, eventId);
    if (constructs.isEmpty) return;
    final langCode = richStt.langCode.split('-').first;
    await _showAnalyticsFeedback(constructs, eventId, langCode);
  }

  void hideEmojiPicker() {
    setState(() => showEmojiPicker = false);
  }

  void emojiPickerAction() {
    if (showEmojiPicker) {
      inputFocus.requestFocus();
    } else {
      inputFocus.unfocus();
    }
    setState(() => showEmojiPicker = !showEmojiPicker);
  }

  // #Pangea
  // void _inputFocusListener() {
  //   if (showEmojiPicker && inputFocus.hasFocus) {
  //     setState(() => showEmojiPicker = false);
  //   }
  // }
  void _inputFocusListener() {
    if (!inputFocus.hasFocus || !_hostsChatTutorials) return;
    if (!tutorialOverlayController.isCurrentTutorial(
      TutorialEnum.writingAssistance,
    )) {
      return;
    }

    _launchWritingAssistanceTutorial();
  }
  // Pangea#

  void sendLocationAction() async {
    await showAdaptiveDialog(
      context: context,
      builder: (c) => SendLocationDialog(room: room),
    );
  }

  String _getSelectedEventString() {
    var copyString = '';
    if (selectedEvents.length == 1) {
      return selectedEvents.first
          .getDisplayEvent(timeline!)
          .calcLocalizedBodyFallback(MatrixLocals(L10n.of(context)));
    }
    for (final event in selectedEvents) {
      if (copyString.isNotEmpty) copyString += '\n\n';
      copyString += event
          .getDisplayEvent(timeline!)
          .calcLocalizedBodyFallback(
            MatrixLocals(L10n.of(context)),
            withSenderNamePrefix: true,
          );
    }
    return copyString;
  }

  void copyEventsAction() {
    Clipboard.setData(ClipboardData(text: _getSelectedEventString()));
    // #Pangea
    // setState(() {
    //   showEmojiPicker = false;
    //   selectedEvents.clear();
    // });
    clearSelectedEvents();
    // Pangea#
  }

  void deleteErrorEventsAction() async {
    try {
      if (selectedEvents.any((event) => event.status != EventStatus.error)) {
        throw Exception(
          'Tried to delete failed to send events but one event is not failed to sent',
        );
      }
      for (final event in selectedEvents) {
        await event.cancelSend();
      }
      // #Pangea
      // setState(selectedEvents.clear);
      clearSelectedEvents();
      await room.refreshLastEvent();
      // Pangea#
    } catch (e, s) {
      ErrorReporter(
        context,
        'Error while delete error events action',
      ).onErrorCallback(e, s);
    }
  }

  void redactEventsAction() async {
    final reasonInput = selectedEvents.any((event) => event.status.isSent)
        ? await showTextInputDialog(
            context: context,
            title: L10n.of(context).redactMessage,
            message: L10n.of(context).redactMessageDescription,
            isDestructive: true,
            hintText: L10n.of(context).optionalRedactReason,
            maxLength: 255,
            maxLines: 3,
            minLines: 1,
            okLabel: L10n.of(context).remove,
            cancelLabel: L10n.of(context).cancel,
            // #Pangea
            autoSubmit: true,
            // Pangea#
          )
        : null;
    // #Pangea
    // if (reasonInput == null) return;
    if (reasonInput == null) {
      clearSelectedEvents();
      return;
    }
    // Pangea#
    final reason = reasonInput.isEmpty ? null : reasonInput;
    await showFutureLoadingDialog(
      context: context,
      futureWithProgress: (onProgress) async {
        final count = selectedEvents.length;
        for (final (i, event) in selectedEvents.indexed) {
          onProgress(i / count);
          if (event.status.isSent) {
            if (event.canRedact) {
              await event.redactEvent(reason: reason);
            } else {
              final client = currentRoomBundle.firstWhere(
                (cl) => selectedEvents.first.senderId == cl!.userID,
                orElse: () => null,
              );
              if (client == null) {
                return;
              }
              final room = client.getRoomById(roomId)!;
              await Event.fromJson(
                event.toJson(),
                room,
              ).redactEvent(reason: reason);
            }
          } else {
            await event.cancelSend();
          }
        }
      },
    );
    // #Pangea
    // setState(() {
    //   showEmojiPicker = false;
    //   selectedEvents.clear();
    // });
    clearSelectedEvents();
    // Pangea#
  }

  List<Client?> get currentRoomBundle {
    final clients = Matrix.of(context).currentBundle!;
    clients.removeWhere((c) => c!.getRoomById(roomId) == null);
    return clients;
  }

  bool get canRedactSelectedEvents {
    if (isArchived) return false;
    final clients = Matrix.of(context).currentBundle;
    for (final event in selectedEvents) {
      if (!event.status.isSent) return false;
      // #Pangea
      // if (event.canRedact == false &&
      if (!room.canRedactEventFrom(event.senderId) &&
          // Pangea#
          !(clients!.any((cl) => event.senderId == cl!.userID))) {
        return false;
      }
    }
    return true;
  }

  bool get canPinSelectedEvents {
    if (isArchived ||
        !room.canChangeStateEvent(EventTypes.RoomPinnedEvents) ||
        selectedEvents.length != 1 ||
        !selectedEvents.single.status.isSent ||
        activeThreadId != null) {
      return false;
    }
    return true;
  }

  bool get canEditSelectedEvents {
    if (isArchived ||
        selectedEvents.length != 1 ||
        !selectedEvents.first.status.isSent) {
      return false;
    }
    return currentRoomBundle.any(
      (cl) => selectedEvents.first.senderId == cl!.userID,
    );
  }

  void forwardEventsAction() async {
    if (selectedEvents.isEmpty) return;
    final timeline = this.timeline;
    if (timeline == null) return;

    final forwardEvents = List<Event>.from(
      selectedEvents,
    ).map((event) => event.getDisplayEvent(timeline)).toList();

    await showScaffoldDialog(
      context: context,
      builder: (context) => ShareScaffoldDialog(
        items: forwardEvents
            // #Pangea
            // .map((event) => ContentShareItem(event.content))
            // .toList(),
            .map((event) {
              final content = Map<String, dynamic>.from(event.content);
              content.remove("m.relates_to");
              return ContentShareItem(content);
            })
            .toList(),
        // Pangea#
      ),
    );
    if (!mounted) return;
    // #Pangea
    // see https://github.com/pangeachat/client/issues/2536
    // setState(() => selectedEvents.clear());
    // Pangea#
  }

  void sendAgainAction() {
    // #Pangea
    if (selectedEvents.isEmpty) {
      ErrorHandler.logError(
        e: "No selected events in send again action",
        s: StackTrace.current,
        data: {"roomId": roomId},
      );
      clearSelectedEvents();
      return;
    }
    // Pangea#
    final event = selectedEvents.first;
    // #Pangea
    clearSelectedEvents();
    // Pangea#
    if (event.status.isError) {
      // Resend the failed send AND emit the dosage envelope for it once it
      // lands: emitForResend resends, then counts the learner's own text (reply
      // fallback stripped) under the RESOLVED event id — skipping file/media
      // resends and edit replacements, except a voice message, which records its
      // speaking duration. Fire-and-forget, never blocks the retry.
      unawaited(DosageMessageSignals.emitForResend(event).catchError((_) {}));
    }
    final allEditEvents = event
        .aggregatedEvents(timeline!, RelationshipTypes.edit)
        .where((e) => e.status.isError);
    for (final e in allEditEvents) {
      // An edit is the same learner turn (see the dosage edit guard), so a
      // resent edit never emits a new envelope/tick.
      e.sendAgain();
    }
    // #Pangea
    // setState(() => selectedEvents.clear());
    // Pangea#
  }

  void replyAction({Event? replyTo}) {
    // #Pangea
    replyEvent.value = replyTo ?? selectedEvents.first;
    clearSelectedEvents();
    // setState(() {
    //   replyEvent = replyTo ?? selectedEvents.first;
    //   selectedEvents.clear();
    // });
    // Pangea#
    inputFocus.requestFocus();
  }

  /// Scrolls up to the activity's photo or video, which sits with the plan
  /// at the top of the chat (#9929).
  void jumpToActivityMedia() {
    activityController.setShowDropdown(false);
    final plan = room.getState(PangeaEventTypes.activityPlan);
    if (plan is Event) scrollToEventId(plan.eventId, highlightEvent: false);
  }

  // #Pangea
  // void scrollToEventId(String eventId, {bool highlightEvent = true}) async {
  Future<bool> scrollToEventId(
    String eventId, {
    bool highlightEvent = true,
    int calls = 0,
  }) async {
    if (timeline == null) {
      Sentry.addBreadcrumb(
        Breadcrumb(
          message: 'Timeline is null when trying to scroll to event ID',
        ),
      );
      return false;
    }

    if (calls > 2) {
      ErrorHandler.logError(
        e: Exception('Too many attempts to scroll to event ID $eventId'),
        data: {'roomId': roomId, 'eventId': eventId, 'calls': calls},
      );
      return false;
    }
    // Pangea#
    final foundEvent = timeline!.events.firstWhereOrNull(
      (event) => event.eventId == eventId,
    );

    final eventIndex = foundEvent == null
        ? -1
        : timeline!.events
              .filterByVisibleInGui(
                exceptionEventId: eventId,
                threadId: activeThreadId,
              )
              .indexOf(foundEvent);

    // #Pangea
    // The event is loaded but filtered out of this view. Reloading around it
    // cannot change that (it only reloaded three times and reported): open the
    // view it belongs in, or stop when it is a kind the app never shows.
    if (eventIndex == -1 && foundEvent != null) {
      switch (scrollTargetMove(foundEvent, activeThreadId)) {
        case ScrollTargetMove.none:
          // Not shown by this app (isVisibleInPangeaGui): nothing to scroll to.
          Sentry.addBreadcrumb(
            Breadcrumb(
              message: 'Scroll target is an event the chat never shows',
            ),
          );
          return false;
        case ScrollTargetMove.enterThread:
          enterThread(foundEvent.threadRootId!);
        case ScrollTargetMove.closeThread:
          closeThread();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scrollToEventId(
          eventId,
          calls: calls + 1,
          highlightEvent: highlightEvent,
        );
      });
      return true;
    }
    // Pangea#
    if (eventIndex == -1) {
      setState(() {
        timeline = null;
        _scrolledUp = false;
        loadTimelineFuture = _getTimeline(eventContextId: eventId).onError(
          ErrorReporter(
            context,
            'Unable to load timeline after scroll to ID',
          ).onErrorCallback,
        );
      });
      await loadTimelineFuture;
      WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
        // #Pangea
        // scrollToEventId(eventId);
        scrollToEventId(
          eventId,
          calls: calls + 1,
          highlightEvent: highlightEvent,
        );
        // Pangea#
      });
      // #Pangea
      // return;
      return true;
      // Pangea#
    }
    if (highlightEvent) {
      setState(() {
        scrollToEventIdMarker = eventId;
      });
    }
    await scrollController.scrollToIndex(
      eventIndex + 1,
      duration: FluffyThemes.animationDuration,
      preferPosition: AutoScrollPosition.middle,
    );
    _updateScrollController();
    // #Pangea
    return true;
    // Pangea#
  }

  void scrollDown() async {
    if (!timeline!.allowNewEvent) {
      setState(() {
        timeline = null;
        _scrolledUp = false;
        loadTimelineFuture = _getTimeline().onError(
          ErrorReporter(
            context,
            'Unable to load timeline after scroll down',
          ).onErrorCallback,
        );
      });
      await loadTimelineFuture;
    }
    scrollController.jumpTo(0);
  }

  void onEmojiSelected(dynamic _, Emoji? emoji) {
    typeEmoji(emoji);
    // #Pangea
    // onInputBarChanged(sendController.text);
    onInputBarChanged();
    // Pangea#
  }

  void typeEmoji(Emoji? emoji) {
    if (emoji == null) return;
    final text = sendController.text;

    // #Pangea
    if (!sendController.selection.isValid) {
      sendController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    // Pangea#
    final selection = sendController.selection;
    final newText = sendController.text.isEmpty
        ? emoji.emoji
        : text.replaceRange(selection.start, selection.end, emoji.emoji);
    sendController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        // don't forget an UTF-8 combined emoji might have a length > 1
        offset: selection.baseOffset + emoji.emoji.length,
      ),
    );
  }

  void emojiPickerBackspace() {
    sendController
      ..text = sendController.text.characters.skipLast(1).toString()
      ..selection = TextSelection.fromPosition(
        TextPosition(offset: sendController.text.length),
      );
  }

  // #Pangea
  // void clearSelectedEvents() => setState(() {
  //   selectedEvents.clear();
  //   showEmojiPicker = false;
  // });

  // void clearSingleSelectedEvent() {
  //   if (selectedEvents.length <= 1) {
  //     clearSelectedEvents();
  //   }
  // }
  @override
  void clearSelectedEvents() {
    if (!mounted) return;
    if (!isToolbarOpen && selectedEvents.isEmpty) return;
    MatrixState.pAnyState.closeAllOverlays();
    depressMessageButton.value = false;

    setState(() {
      selectedEvents.clear();
      showEmojiPicker = false;
    });
  }

  @override
  void setSelectedEvent(Event event) {
    readAloudController.stopAndClear();
    setState(() {
      selectedEvents.clear();
      selectedEvents.add(event);
    });
  }
  // Pangea#

  void editSelectedEventAction() {
    // #Pangea
    // final client = currentRoomBundle.firstWhere(
    //   (cl) => selectedEvents.first.senderId == cl!.userID,
    //   orElse: () => null,
    // );
    // if (client == null) {
    //   return;
    // }
    // setSendingClient(client);
    // setState(() {
    //   pendingText = sendController.text;
    //   editEvent = selectedEvents.first;
    //   sendController.text = editEvent
    //       .getDisplayEvent(timeline!)
    //       .calcLocalizedBodyFallback(
    //         MatrixLocals(L10n.of(context)),
    //         withSenderNamePrefix: false,
    //         hideReply: true,
    //       );
    //   selectedEvents.clear();
    // });
    pendingText = sendController.text;
    editEvent.value = selectedEvents.first;
    sendController.text = editEvent.value!
        .getDisplayEvent(timeline!)
        .calcLocalizedBodyFallback(
          MatrixLocals(L10n.of(context)),
          withSenderNamePrefix: false,
          hideReply: true,
        );
    clearSelectedEvents();
    // Pangea#
    inputFocus.requestFocus();
  }

  void goToNewRoomAction() async {
    final result = await showFutureLoadingDialog(
      context: context,
      future: () async {
        final users = await room.requestParticipants(
          [Membership.join, Membership.leave],
          true,
          false,
        );
        users.sort((a, b) => a.powerLevel.compareTo(b.powerLevel));
        final via = users
            .map((user) => user.id.domain)
            .whereType<String>()
            .toSet()
            .take(10)
            .toList();
        return room.client.joinRoom(
          room
              .getState(EventTypes.RoomTombstone)!
              .parsedTombstoneContent
              .replacementRoom,
          via: via,
        );
      },
    );
    if (result.error != null) return;
    if (!mounted) return;
    context.go(
      WorkspaceNav.openRoomById(GoRouterState.of(context).uri, result.result!),
    );

    await showFutureLoadingDialog(context: context, future: room.leave);
  }

  // #Pangea
  // void onSelectMessage(Event event) {
  //   if (!event.redacted) {
  //     if (selectedEvents.contains(event)) {
  //       setState(() => selectedEvents.remove(event));
  //     } else {
  //       setState(() => selectedEvents.add(event));
  //     }
  //     selectedEvents.sort(
  //       (a, b) => a.originServerTs.compareTo(b.originServerTs),
  //     );
  //   }
  // }
  // Pangea#

  // #Pangea
  // void onInputBarSubmitted(String _) {
  //   send();
  //   FocusScope.of(context).requestFocus(inputFocus);
  // }
  Future<void> onInputBarSubmitted() async {
    if (MatrixState.pangeaController.subscriptionController.shouldShowPaywall) {
      PaywallCard.show(context, ChoreoConstants.inputTransformTargetKey);
      return;
    }
    await _onRequestWritingAssistance(manual: false, autosend: true);
  }
  // Pangea#

  void onAddPopupMenuButtonSelected(AddPopupMenuActions choice) {
    room.client.getConfig();

    switch (choice) {
      case AddPopupMenuActions.image:
        sendFileAction(type: FileType.image);
        return;
      case AddPopupMenuActions.video:
        sendFileAction(type: FileType.video);
        return;
      case AddPopupMenuActions.file:
        sendFileAction();
        return;
      case AddPopupMenuActions.poll:
        showAdaptiveBottomSheet(
          context: context,
          builder: (context) => StartPollBottomSheet(room: room),
        );
        return;
      case AddPopupMenuActions.photoCamera:
        openCameraAction();
        return;
      case AddPopupMenuActions.videoCamera:
        openVideoCameraAction();
        return;
      case AddPopupMenuActions.location:
        sendLocationAction();
        return;
    }
  }

  void unpinEvent(String eventId) async {
    final response = await showOkCancelAlertDialog(
      context: context,
      title: L10n.of(context).unpin,
      // #Pangea
      // message: L10n.of(context).confirmEventUnpin,
      message: L10n.of(context).confirmMessageUnpin,
      // Pangea#
      okLabel: L10n.of(context).unpin,
      cancelLabel: L10n.of(context).cancel,
    );
    if (response == OkCancelResult.ok) {
      final events = room.pinnedEventIds
        ..removeWhere((oldEvent) => oldEvent == eventId);
      // #Pangea
      if (scrollToEventIdMarker == eventId) {
        scrollToEventIdMarker = null;
      }
      // Pangea#
      showFutureLoadingDialog(
        context: context,
        future: () => room.setPinnedEvents(events),
      );
    }
  }

  // #Pangea
  // void pinEvent() {
  Future<void> pinEvent() async {
    // Pangea#
    final pinnedEventIds = room.pinnedEventIds;
    final selectedEventIds = selectedEvents.map((e) => e.eventId).toSet();
    final unpin =
        selectedEventIds.length == 1 &&
        pinnedEventIds.contains(selectedEventIds.single);
    if (unpin) {
      // #Pangea
      //pinnedEventIds.removeWhere(selectedEventIds.contains);
      unpinEvent(selectedEventIds.single);
      // Pangea#
    } else {
      pinnedEventIds.addAll(selectedEventIds);
    }
    // #Pangea
    // showFutureLoadingDialog(
    //   context: context,
    //   future: () => room.setPinnedEvents(pinnedEventIds),
    // );
    await showFutureLoadingDialog(
      context: context,
      future: () => room.setPinnedEvents(pinnedEventIds),
    );
    clearSelectedEvents();
    // Pangea#
  }

  Timer? _storeInputTimeoutTimer;
  static const Duration _storeInputTimeout = Duration(milliseconds: 500);

  // #Pangea
  // void onInputBarChanged(String text) {
  void onInputBarChanged() {
    // if (_inputTextIsEmpty != text.isEmpty) {
    //   setState(() {
    //     _inputTextIsEmpty = text.isEmpty;
    //   });
    // }
    final text = sendController.text;
    if (text.isNotEmpty) readAloudController.stopAndClear();
    // Pangea#
    _storeInputTimeoutTimer?.cancel();
    _storeInputTimeoutTimer = Timer(_storeInputTimeout, () async {
      final prefs = Matrix.of(context).store;
      await prefs.setString('draft_$roomId', text);
    });
    // #Pangea
    // if (text.endsWith(' ') && Matrix.of(context).hasComplexBundles) {
    //   final clients = currentRoomBundle;
    //   for (final client in clients) {
    //     final prefix = client!.sendPrefix;
    //     if ((prefix.isNotEmpty) &&
    //         text.toLowerCase() == '${prefix.toLowerCase()} ') {
    //       setSendingClient(client);
    //       setState(() {
    //         sendController.clear();
    //       });
    //       return;
    //     }
    //   }
    // }
    // Pangea#
    if (AppSettings.sendTypingNotifications.value) {
      typingCoolDown?.cancel();
      typingCoolDown = Timer(const Duration(seconds: 2), () {
        typingCoolDown = null;
        currentlyTyping = false;
        room.setTyping(false);
      });
      typingTimeout ??= Timer(const Duration(seconds: 30), () {
        typingTimeout = null;
        currentlyTyping = false;
      });
      if (!currentlyTyping) {
        currentlyTyping = true;
        room.setTyping(
          true,
          timeout: const Duration(seconds: 30).inMilliseconds,
        );
      }
    }
  }

  // #Pangea
  // bool _inputTextIsEmpty = true;
  // Pangea#

  bool get isArchived =>
      {Membership.leave, Membership.ban}.contains(room.membership);

  // #Pangea
  // void showEventInfo([Event? event]) =>
  //     (event ?? selectedEvents.single).showInfoDialog(context);
  void showEventInfo([Event? event]) {
    (event ?? selectedEvents.single).showInfoDialog(context);
    clearSelectedEvents();
  }
  // Pangea#

  void cancelReplyEventAction() => setState(() {
    // #Pangea
    // sendController.text = pendingText;
    sendController.setSystemText(pendingText, EditTypeEnum.other);
    // The record of the text just dropped goes with it (#10060).
    if (pendingText.isEmpty) choreographer.clearWritingAssistance();
    // Pangea#
    pendingText = '';
    // #Pangea
    // replyEvent = null;
    // editEvent = null;
    replyEvent.value = null;
    editEvent.value = null;
    // Pangea#
  });
  // #Pangea
  LayerLinkAndKey get igcButtonLink =>
      MatrixState.pAnyState.layerLinkAndKey("start_igc_button_${room.id}");

  ValueNotifier<bool> depressMessageButton = ValueNotifier(false);

  String? get buttonEventID => timeline?.events
      .firstWhereOrNull(
        (event) =>
            event.isVisibleInGui &&
            !event.isBotNotice &&
            event.senderId != room.client.userID &&
            !event.redacted,
      )
      ?.eventId;

  String? get refreshEventID {
    final candidate = timeline!.events.firstWhereOrNull(
      (event) =>
          event.isVisibleInGui &&
          !event.isBotNotice &&
          event.senderId != room.client.userID &&
          event.senderId == BotName.byEnvironment,
    );
    if (candidate == null) return null;

    final hasEdit = candidate.hasAggregatedEvents(
      timeline!,
      RelationshipTypes.edit,
    );
    final isRedacted = candidate.redacted;
    final isFirstBotDMMessage = candidate.isFirstBotDMMessage;

    if (hasEdit || isRedacted || isFirstBotDMMessage) return null;
    return candidate.eventId;
  }

  final StreamController<void> stopMediaStream = StreamController.broadcast();

  bool get isToolbarOpen => MatrixState.pAnyState.isOverlayOpen(
    overlayKey: "message_toolbar_overlay",
  );

  void showToolbar(
    Event event, {
    PangeaMessageEvent? pangeaMessageEvent,
    PangeaToken? selectedToken,
    MessagePracticeMode? mode,
    Event? nextEvent,
    Event? prevEvent,
    bool bypassBlockingOverlays = false,

    /// Whether a tutorial opened the toolbar rather than the learner. Marked at
    /// the call site rather than inferred, so read-aloud does not talk over the
    /// tutorial's own instruction. See "Reading on select" in
    /// client/.github/instructions/message-read-aloud.instructions.md
    bool isTutorial = false,
  }) async {
    // Shared with the message select overlay's semantics gate (#8721): a
    // message this returns on must announce no select button.
    if (!event.canOpenToolbar) return;
    if (_callPanelShowing) return;

    // Close emoji picker, if open
    if (showEmojiPicker) {
      hideEmojiPicker();
      return;
    }

    // Check if the user has set their languages. If not, prompt them to do so.
    if (!MatrixState.pangeaController.userController.languagesSet) {
      await LanguageService.showDialogOnEmptyLanguage(context);
      return;
    }

    // you've clicked a message so lets turn this off
    if (!InstructionsEnum.clickMessage.isToggledOff) {
      InstructionsEnum.clickMessage.setToggledOff(true);
    }

    if (!kIsWeb) {
      HapticFeedback.mediumImpact();
    }
    stopMediaStream.add(null);

    final isButton = buttonEventID == event.eventId;
    final keyboardOpen = inputFocus.hasFocus && PlatformInfos.isMobile;

    final delay = keyboardOpen
        ? const Duration(milliseconds: 500)
        : isButton
        ? const Duration(milliseconds: 200)
        : null;

    if (isButton) {
      depressMessageButton.value = true;
    }

    inputFocus.unfocus();

    if (delay != null) {
      OverlayUtil.showOverlay(
        context: context,
        child: TransparentBackdrop(
          backgroundColor: Colors.black,
          onDismiss: clearSelectedEvents,
          blurBackground: true,
          animateBackground: true,
          backgroundAnimationDuration: delay,
        ),
        displayDetails: CenteredOverlayDisplayDetails(
          overlayKey: "button_message_backdrop",
          bypassBlockingOverlays: bypassBlockingOverlays,
        ),
      );

      await Future.delayed(delay);

      if (!isFocused) {
        // The user has navigated away from the chat,
        // so we don't want to show the overlay.
        return;
      }
    }

    OverlayUtil.showOverlay(
      context: context,
      child: Semantics(
        container: true,
        child: MessageSelectionOverlay(
          host: this,
          event: event,
          timeline: timeline!,
          initialSelectedToken: selectedToken,
          nextEvent: nextEvent,
          prevEvent: prevEvent,
        ),
      ),
      displayDetails: CenteredOverlayDisplayDetails(
        onDismiss: clearSelectedEvents,
        blurBackground: true,
        backgroundColor: Colors.black,
        overlayKey: "message_toolbar_overlay",
        bypassBlockingOverlays: bypassBlockingOverlays,
        blockSemantics: true,
        keyboardModal: true,
      ),
    );

    // A deliberate tap on a message is a request to hear it, own messages
    // included. The controller owns which selections qualify.
    readAloudController.readSelectedMessage(
      pangeaMessageEvent ??
          PangeaMessageEvent(
            event: event,
            timeline: timeline!,
            ownMessage: event.senderId == event.room.client.userID,
          ),
      isTutorial: isTutorial,
      tokenSelected: selectedToken != null,
    );

    GoogleAnalytics.openMessageToolbar();
  }

  void _sendMessageAnalytics(
    String? eventId, {
    PangeaRepresentation? originalSent,
    PangeaMessageTokens? tokensSent,
    ChoreoRecordModel? choreo,
  }) {
    // There's a listen in my_analytics_controller that decides when to auto-update
    // analytics based on when / how many messages the logged in user send. This
    // stream sends the data for newly sent messages.
    if (originalSent?.langCodeMatchesL2 != true) {
      return;
    }

    final metadata = ConstructUseMetaData(
      roomId: roomId,
      timeStamp: DateTime.now(),
      eventId: eventId,
    );

    if (eventId != null && originalSent != null && tokensSent != null) {
      final List<OneConstructUse> constructs = [
        ...originalSent.vocabAndMorphUses(
          choreo: choreo,
          tokens: tokensSent.tokens,
          metadata: metadata,
        ),
      ];

      final langCode = originalSent.langCode.split('-').first;
      _showAnalyticsFeedback(constructs, eventId, langCode);
      addAnalytics(constructs, eventId, langCode);
    }
  }

  /// Thin wiring for the flag-OFF send's inline analytics: the coordinator owns
  /// the guards and the feedback/record ordering, so this reads NO widget
  /// `context` and nothing escapes. [sink] and [roomId] are the t0 captures
  /// from [onVoiceMessageSend] -- resolving the analytics service here instead
  /// would crash on a defunct context once the learner navigates away mid-send,
  /// and silently drop the record with it (#8371).
  Future<void> _sendVoiceMessageAnalytics(
    String eventId,
    SpeechToTextResponseModel stt,
    VoiceAnalyticsSink sink,
    String roomId,
  ) => recordInlineVoiceAnalytics(
    stt: stt,
    roomId: roomId,
    eventId: eventId,
    sink: sink,
    showFeedback: _showAnalyticsFeedback,
    onError: (e, s) => ErrorHandler.logError(
      e: e,
      s: s,
      data: {'roomId': roomId, 'eventId': eventId},
    ),
  );

  Future<async.Result<SpeechToTextResponseModel>> _getVoiceMessageTranscript(
    MatrixAudioFile file, {
    required String userL1,
    required String userL2,
    bool skipTokenize = false,
  }) async {
    // Use the CAPTURED t0 languages (threaded in), never re-read current
    // settings -- so the ASR language matches the embed's speaker_l1/l2 even if
    // the user changes their L1/L2 mid-send (H3).
    return SpeechToTextRepo.instance.get(
      buildVoiceSttRequest(
        audioContent: file.bytes,
        mimeType: file.mimeType,
        userL1: userL1,
        userL2: userL2,
        skipTokenize: skipTokenize,
      ),
    );
  }

  void showNextMatch({PangeaMatchState? match}) {
    final matchToShow =
        match ?? choreographer.igcController.openMatches.firstOrNull;

    if (matchToShow == null) {
      inputFocus.requestFocus();
      return;
    }

    final isSpanCardOpen = _spanCardOverlayController.isOpen;

    try {
      choreographer.igcController.setMatchToShow(matchToShow);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'match': matchToShow.toJson()});
      return;
    }

    if (!isSpanCardOpen) {
      final slot = WritingAssistancePopupSlot.measure(context);

      _spanCardOverlayController.open(
        context,
        openOverlay: (overlayKey) => OverlayUtil.showPositionedCard(
          context: context,
          cardToShow: WritingAssistancePopupFrame(
            slot: slot,
            builder: (cardMaxHeight) => SpanCard(
              controller: _spanCardOverlayController,
              maxHeight: cardMaxHeight,
            ),
          ),
          displayDetails: PositionedOverlayDisplayDetails(
            overlayKey: overlayKey,
            maxHeight: slot.maxHeight,
            maxWidth: slot.maxWidth,
            // The frame draws the container, so it can resize it.
            addBorder: false,
            transformTargetId: ChoreoConstants.inputTransformTargetKey,
            ignorePointer: true,
            // Taps outside the card still reach the input field and other
            // highlights, but taps on the card stop there (#8181).
            blockPointerThrough: true,
            isScrollable: false,
          ),
          overlayPosition: OverlayPosition.above,
        ),
      );
    }
  }

  void showSuggestion() {
    final suggestion = choreographer.orchestratorController.activeSuggestion;
    if (suggestion == null || suggestion.shuffledChoices.isEmpty) {
      Logs().w("Show suggestion called without active suggestion");
      return;
    }

    // The same slot, measured the same way as the span card's: the two cards
    // take turns in one place above the input field, so they are sized and
    // dressed by one set of rules rather than each by its own (#9074).
    final slot = WritingAssistancePopupSlot.measure(context);

    _spanCardOverlayController.open(
      context,
      openOverlay: (overlayKey) => OverlayUtil.showPositionedCard(
        context: context,
        cardToShow: WritingAssistancePopupFrame(
          slot: slot,
          builder: (cardMaxHeight) => SuggestionCard(
            controller: choreographer.orchestratorController,
            popupManager: _spanCardOverlayController,
            maxHeight: cardMaxHeight,
          ),
        ),
        displayDetails: PositionedOverlayDisplayDetails(
          overlayKey: overlayKey,
          maxHeight: slot.maxHeight,
          maxWidth: slot.maxWidth,
          // The frame draws the container, so it can resize it.
          addBorder: false,
          transformTargetId: ChoreoConstants.inputTransformTargetKey,
          ignorePointer: true,
          // Taps outside the card still reach the input field, but taps on the
          // card stop there (#8181).
          blockPointerThrough: true,
          isScrollable: false,
        ),
        overlayPosition: OverlayPosition.above,
      ),
    );
  }

  /// Whether the hint strip in the message bar is showing (#10084).
  final ValueNotifier<bool> goalHintOpen = ValueNotifier(false);

  /// A hint that has just arrived opens by itself; put away, it stays away
  /// until the orchestrator writes another.
  /// Whether a hint is waiting for the goal the header shows.
  bool get _goalHintShows => OrchestratorController.hintShows(
    hint: choreographer.orchestratorController.hint.value,
    shownGoalId: activeGoalNotifier.value?.id,
    currentGoalId: room.currentGoal?.id,
  );

  void _onGoalHint() => goalHintOpen.value = _goalHintShows;

  Future<void> onManualWritingAssistance() =>
      _onRequestWritingAssistance(manual: true);

  Future<void> onWritingAssistanceFeedback(String feedback) =>
      _onRequestWritingAssistance(feedback: feedback);

  Future<void> _onRequestWritingAssistance({
    bool manual = false,
    bool autosend = false,
    String? feedback,
  }) async {
    // Nothing to check in an empty composer: the lightbulb only opens and
    // closes the hint, so no language warning comes first.
    if (choreographer.assistanceState == AssistanceStateEnum.hinting) {
      // Opening follows the same rule as a hint that opens by itself, so
      // the lightbulb cannot open the next goal's hint while the earned
      // one is still being celebrated.
      if (manual) goalHintOpen.value = !goalHintOpen.value && _goalHintShows;
      return;
    }

    if (shouldShowLanguageMismatchPopupByActivity) {
      return showLanguageMismatchPopup(manual: manual, autosend: autosend);
    }

    if (_spanCardOverlayController.isOpen && !manual) {
      await _spanCardOverlayController.close();
    }

    final assistanceState = choreographer.assistanceState;

    if (assistanceState == AssistanceStateEnum.error) {
      final error = choreographer.errorService.error!;
      // #Pangea
      ScaffoldMessenger.of(context).showSnackBarAnnounced(
        SnackBar(
          duration: const Duration(seconds: 5),
          showCloseIcon: true,
          content: Text(error.toLocalizedString(context)),
        ),
        assertive: true,
      );
      // Pangea#
      choreographer.errorService.clear();
      return;
    }

    if (assistanceState == AssistanceStateEnum.noSub) {
      if (manual) {
        PaywallCard.show(
          context,
          ChoreoConstants.inputTransformTargetKey,
          force: true,
        );
      } else {
        await send();
      }
      return;
    }

    if (assistanceState == AssistanceStateEnum.fetching) {
      return;
    }

    // If this request should send on a success, and is not a manual request,
    // and assistance has already been requested or writing assistance should not run automatically in this room,
    // then just send the message instead of requesting assistance.
    if (autosend && !manual) {
      if (assistanceState != AssistanceStateEnum.notFetched ||
          !room.enableAutomaticWritingAssistance) {
        await send();
        return;
      }
    }

    if (assistanceState == AssistanceStateEnum.suggestionComplete) {
      if (autosend) {
        await send();
      }
      return;
    }

    // A tap on the check button after a check has finished: see
    // Choreographer.recheckWritingAssistance for what it runs.
    if (feedback == null &&
        manual &&
        assistanceState == AssistanceStateEnum.igcComplete) {
      await choreographer.recheckWritingAssistance();
    } else if (feedback == null) {
      await choreographer.requestWritingAssistance(manual: manual);
    } else {
      await choreographer.rerunWithFeedback(feedback);
    }

    // The run outlives the chat when the learner leaves mid-request, and a
    // disposed State has no context for the card, the composer focus, or a
    // send (CLIENT-EP8, #8993). #8952 declines the controller's own updates
    // after that exit; this is the caller's side of it.
    if (!mounted) return;

    if (choreographer.assistanceState == AssistanceStateEnum.fetched) {
      showNextMatch();
    } else if (choreographer.assistanceState ==
        AssistanceStateEnum.suggesting) {
      _spanCardOverlayController.isOpen
          ? _spanCardOverlayController.close()
          : showSuggestion();
    } else if (autosend) {
      await send();
    } else {
      inputFocus.requestFocus();
    }
  }

  void showLanguageMismatchPopup({bool manual = false, bool autosend = false}) {
    if (!shouldShowLanguageMismatchPopupByActivity) {
      return;
    }

    final langCode = room.activityPlan!.req.targetLanguage;
    final targetLanguage = PLanguageStore.byLangCode(langCode);

    if (targetLanguage == null) {
      ErrorHandler.logError(
        e: "Skipping language mismatch popup for missing language",
        data: {'activity_lang_code': langCode},
      );
      _onRequestWritingAssistance(manual: manual, autosend: autosend);
      return;
    }

    LanguageMismatchRepo.setRoom(roomId);
    LanguageMismatchPopup.show(
      context: context,
      targetId: ChoreoConstants.inputTransformTargetKey,
      message: L10n.of(context).languageMismatchDesc,
      targetLanguage: targetLanguage,
      onConfirm: () => WidgetsBinding.instance.addPostFrameCallback(
        (_) => _onRequestWritingAssistance(manual: manual, autosend: autosend),
      ),
    );
  }

  Future<void> updateLanguageOnMismatch(LanguageModel target) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final resp = await showFutureLoadingDialog(
      context: context,
      future: () async {
        clearSelectedEvents();
        await MatrixState.pangeaController.userController.updateTargetLanguage(
          target,
        );
      },
    );
    if (resp.isError) return;
    if (mounted) {
      messenger.hideCurrentSnackBar();
      // #Pangea
      messenger.showSnackBarAnnounced(
        SnackBar(
          content: Text(
            L10n.of(context).languageUpdated,
            textAlign: TextAlign.center,
          ),
        ),
      );
      // Pangea#
    }
  }

  void showDisableLanguageToolsPopup() {
    if (InstructionsEnum.disableLanguageTools.isToggledOff) {
      return;
    }

    InstructionsEnum.disableLanguageTools.setToggledOff(true);
    OverlayUtil.showPositionedCard(
      context: context,
      cardToShow: const DisableLanguageToolsPopup(
        overlayId: 'disable_language_tools_popup',
      ),
      displayDetails: PositionedOverlayDisplayDetails(
        maxHeight: 325,
        maxWidth: 325,
        transformTargetId: ChoreoConstants.inputTransformTargetKey,
        overlayKey: 'disable_language_tools_popup',
      ),
      overlayPosition: OverlayPosition.above,
    );
  }

  Future<void> _showAnalyticsFeedback(
    List<OneConstructUse> constructs,
    String eventId,
    String language,
  ) async {
    // Visual-only, best-effort. Because this now also runs from the background
    // decoupled-send path, the widget can be disposed mid-await; never touch
    // `context` after an await. `guardedAnalyticsFeedbackCounts` re-checks
    // `mounted` after each fetch and bails (null) cleanly, and we re-check once
    // more before rendering the overlay -- so navigation during the awaits can
    // never throw a late-context error (and never affects the recording).
    if (!mounted) return;
    final analyticsService = Matrix.of(context).analyticsDataService;
    final counts = await guardedAnalyticsFeedbackCounts(
      isMounted: () => mounted,
      fetchGrammar: () => analyticsService.getNewConstructCount(
        constructs,
        ConstructTypeEnum.morph,
        language,
      ),
      fetchVocab: () => analyticsService.getNewConstructCount(
        constructs,
        ConstructTypeEnum.vocab,
        language,
      ),
    );
    if (counts == null || !mounted) return;

    OverlayUtil.showOverlay(
      context: context,
      child: MessageAnalyticsFeedback(
        newGrammarConstructs: counts.grammar,
        newVocabConstructs: counts.vocab,
        close: () => MatrixState.pAnyState.closeOverlay(
          "msg_analytics_feedback_$eventId",
        ),
      ),
      displayDetails: TransformOverlayDisplayDetails(
        overlayKey: "msg_analytics_feedback_$eventId",
        transformTargetId: eventId,
        ignorePointer: true,
        closePrevOverlay: false,
        followerAnchor: Alignment.bottomRight,
        targetAnchor: Alignment.topRight,
      ),
    );
  }

  @override
  Future<void> showTokenFeedbackDialog(
    TokenInfoFeedbackRequestData requestData,
    String langCode,
    PangeaMessageEvent event,
  ) async {
    clearSelectedEvents();
    await TokenFeedbackUtil.showTokenFeedbackDialog(
      context,
      requestData: requestData,
      langCode: langCode,
      event: event,
    );
  }

  void toggleShowDropdown() {
    inputFocus.unfocus();
    activityController.toggleShowDropdown();

    if (!InstructionsEnum.showedActivityMenu.isToggledOff) {
      InstructionsEnum.showedActivityMenu.setToggledOff(true);
    }
  }

  Future<void> onLeave() async {
    final confirmed = await showOkCancelAlertDialog(
      context: context,
      title: L10n.of(context).areYouSure,
      message: L10n.of(context).leaveRoomDescription,
      okLabel: L10n.of(context).leave,
      cancelLabel: L10n.of(context).cancel,
      isDestructive: true,
    );
    if (confirmed != OkCancelResult.ok) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: widget.room.leaveIgnoringUnknownRoom,
    );

    if (result.isError) return;
    final r = Matrix.of(context).client.getRoomById(widget.room.id);
    if (r != null && r.membership != Membership.leave) {
      await Matrix.of(
        context,
      ).client.waitForRoomInSync(widget.room.id, leave: true);
    }

    if (!mounted) return;
    _closeLeftRoom();
  }

  Future<void> requestRegeneration(String eventId) async {
    final reason = await showTextInputDialog(
      context: context,
      title: L10n.of(context).requestRegeneration,
      hintText: L10n.of(context).optionalRegenerateReason,
      autoSubmit: true,
      maxLines: 5,
    );

    if (reason == null) return;

    clearSelectedEvents();
    await showFutureLoadingDialog(
      context: context,
      future: () => room.sendRegenerationRequest(eventId, reason: reason),
    );
  }
  // Pangea#

  void showActionsPopup({
    required User user,
    required Event event,
    required BuildContext positionContext,
  }) => showMemberActionsPopupMenu(
    context: context,
    positionContext: positionContext,
    user: user,
    onMention: () =>
        sendController.text += '${event.senderFromMemoryOrFallback.mention} ',
    room: room,
  );

  @override
  Widget build(BuildContext context) {
    // #Pangea
    return LoadParticipantsBuilder(
      room: room,
      builder: (context, participants) {
        if (!room.participantListComplete && participants.loading) {
          return Scaffold(
            appBar: AppBar(leading: widget.backButton),
            body: Center(child: CircularProgressIndicator.adaptive()),
          );
        }
        // Pangea#
        return ChatView(this);
      },
    );
  }
}

enum AddPopupMenuActions {
  image,
  video,
  file,
  poll,
  photoCamera,
  videoCamera,
  location,
}
