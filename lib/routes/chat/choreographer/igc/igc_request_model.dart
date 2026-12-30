import 'dart:convert';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/models/base_request_model.dart';
import 'package:fluffychat/pangea/common/models/llm_feedback_model.dart';
import 'package:fluffychat/pangea/common/utils/base_request.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/widgets/matrix.dart';

class IGCRequestModel extends BaseRequest with BaseRequestModel {
  final String fullText;
  final bool enableIT;
  final bool enableIGC;
  final String userId;
  final List<PreviousMessage> prevMessages;
  final List<LLMFeedbackModel<IGCResponseModel>> feedback;
  final bool? mock;
  final String? cefr;
  final String? l1;
  final String? l2;

  @override
  String get userCefr =>
      cefr ??
      MatrixState
          .pangeaController
          .userController
          .profile
          .userSettings
          .cefrLevel
          .string;

  @override
  String get userL1 =>
      l1 ?? MatrixState.pangeaController.userController.userL1Code!;

  @override
  String get userL2 =>
      l2 ?? MatrixState.pangeaController.userController.userL2Code!;

  IGCRequestModel({
    required this.fullText,
    required this.enableIGC,
    required this.enableIT,
    required this.userId,
    required this.prevMessages,
    this.feedback = const [],
    this.mock,
    this.cefr,
    this.l1,
    this.l2,
  });

  /// Creates a copy of this request with optional feedback.
  IGCRequestModel copyWithFeedback(
    List<LLMFeedbackModel<IGCResponseModel>> newFeedback,
    String fullText,
  ) => IGCRequestModel(
    fullText: fullText,
    enableIGC: enableIGC,
    enableIT: enableIT,
    userId: userId,
    prevMessages: prevMessages,
    feedback: newFeedback,
    mock: mock,
    cefr: cefr,
    l1: l1,
    l2: l2,
  );

  /// Content-based cache key mirroring the fields that distinguish requests
  /// in [==]/[hashCode]: trimmed input, languages, the IT/IGC toggles, user,
  /// and a hash of any feedback content.
  @override
  String get storageKey =>
      '${fullText.trim()}|$userL1|$userL2|$enableIT|$enableIGC|$userId|$_feedbackHash';

  @override
  Map<String, dynamic> toJson() {
    final json = {
      ModelKey.fullText: fullText,
      ModelKey.userL1: userL1,
      ModelKey.userL2: userL2,
      ChoreoConstants.enableIT: enableIT,
      ChoreoConstants.enableIGC: enableIGC,
      ModelKey.userId: userId,
      ChoreoConstants.prevMessages: jsonEncode(
        prevMessages.map((x) => x.toJson()).toList(),
      ),
      if (mock != null) ModelKey.mock: mock,
    };
    if (feedback.isNotEmpty) {
      json[ChoreoConstants.feedback] = feedback.map((f) => f.toJson()).toList();
    }
    return json;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    if (other is! IGCRequestModel) return false;

    return fullText.trim() == other.fullText.trim() &&
        fullText == other.fullText &&
        userL1 == other.userL1 &&
        userL2 == other.userL2 &&
        enableIT == other.enableIT &&
        enableIGC == other.enableIGC &&
        userId == other.userId &&
        _feedbackHash == other._feedbackHash;
  }

  /// Hash of feedback content for cache differentiation
  int get _feedbackHash =>
      feedback.isEmpty ? 0 : Object.hashAll(feedback.map((f) => f.feedback));

  @override
  int get hashCode => Object.hash(
    fullText.trim(),
    userL1,
    userL2,
    enableIT,
    enableIGC,
    userId,
    _feedbackHash,
  );
}

/// Previous text/audio message sent in chat
/// Contain message content, sender, and timestamp
class PreviousMessage {
  final String content;
  final String sender;
  final DateTime timestamp;

  const PreviousMessage({
    required this.content,
    required this.sender,
    required this.timestamp,
  });

  factory PreviousMessage.fromJson(Map<String, dynamic> json) =>
      PreviousMessage(
        content: json[ChoreoConstants.prevContent] ?? "",
        sender: json[ChoreoConstants.prevSender] ?? "",
        timestamp: json[ChoreoConstants.prevTimestamp] == null
            ? DateTime.now()
            : DateTime.parse(json[ChoreoConstants.prevTimestamp]),
      );

  Map<String, dynamic> toJson() => {
    ChoreoConstants.prevContent: content,
    ChoreoConstants.prevSender: sender,
    ChoreoConstants.prevTimestamp: timestamp.toIso8601String(),
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    if (other is! PreviousMessage) return false;

    return content == other.content &&
        sender == other.sender &&
        timestamp == other.timestamp;
  }

  @override
  int get hashCode {
    return Object.hash(content, sender, timestamp);
  }
}
