import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import 'package:http/http.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/authentication/delete_account_exception.dart';
import 'package:fluffychat/features/authentication/email_link_not_clicked.dart';
import 'package:fluffychat/features/course_plans/courses/can_do_list_not_saved_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_language_lock.dart';
import 'package:fluffychat/features/discussions/discussion_join_exceptions.dart';
import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/features/support/support_message_not_sent_exception.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/network/room_gone.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_repo.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_mismatch_popup.dart';
import 'package:fluffychat/utils/other_party_can_receive.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'uia_request_manager.dart';

extension LocalizedExceptionExtension on Object {
  static String _formatFileSize(int size) {
    if (size < 1000) return '$size B';
    final i = (log(size) / log(1000)).floor();
    final num = (size / pow(1000, i));
    final round = num.round();
    final numString = round < 10
        ? num.toStringAsFixed(2)
        : round < 100
        ? num.toStringAsFixed(1)
        : round.toString();
    return '$numString ${'kMGTPEZY'[i - 1]}B';
  }

  String toLocalizedString(
    BuildContext context, [
    ExceptionContext? exceptionContext,
  ]) {
    // A Protected course's control refused the action: its sentence, never
    // the server's text, which reads "Invites have been disabled on this
    // server" on a refused invite.
    final protectedRefusal = ProtectedRefusal.fromError(this);
    if (protectedRefusal != null) {
      String? viewer;
      try {
        viewer = Matrix.of(context).client.userID;
      } on ProviderNotFoundException {
        // silent-ok: no signed-in account above this context; the refusal
        // reads in the managed student's words.
      }
      return protectedRefusal.message(L10n.of(context), viewer: viewer);
    }
    // Moderation refused it (a message, a display name): the refusal's own
    // sentence in the app language, not the server's English one.
    final moderationRefusal = ModerationRefusal.fromError(this);
    if (moderationRefusal != null) {
      return moderationRefusal.message(L10n.of(context));
    }
    // #Pangea
    if (this is CanDoListNotSavedException) {
      return (this as CanDoListNotSavedException).message(L10n.of(context));
    }

    if (this is SupportMessageNotSentException) {
      final cause = (this as SupportMessageNotSentException).cause;
      return cause?.toLocalizedString(context, exceptionContext) ??
          L10n.of(context).oopsSomethingWentWrong;
    }

    if (this is CourseLanguageLockedException) {
      return L10n.of(context).courseLanguageLocked;
    }

    if (this is DiscussionRemovedException) {
      return L10n.of(context).discussionRemoved;
    }

    if (this is DiscussionRoomNotArrivedException) {
      return L10n.of(context).discussionJoinArriving;
    }

    if (this is UnsubscribedException) {
      return L10n.of(context).unsubscribedResponseError;
    }

    if (this is InsufficientDataException) {
      return L10n.of(context).notEnoughToPractice;
    }

    if (this is IdenticalLanguageException) {
      return L10n.of(context).noIdenticalLanguages;
    }

    if (this is MissingLanguageException) {
      return L10n.of(context).missingLanguageException;
    }

    if (this is DeleteAccountException) {
      switch ((this as DeleteAccountException).error) {
        case DeleteAccountError.P_LIMIT_EXCEEDED:
          return L10n.of(context).tooManyRequestsWarning;
        case DeleteAccountError.P_FORBIDDEN:
          return L10n.of(context).noPermission;
        default:
          return (this as DeleteAccountException).serverMessage ??
              L10n.of(context).oopsSomethingWentWrong;
      }
    }
    // Pangea#
    // A choreo throttle (429) or a locally suppressed read: waiting is the
    // remedy, so "oops, something went wrong" would misdirect (#8705).
    if (RateLimitPause.isRateLimited(this)) {
      return L10n.of(context).errorRateLimited;
    }
    if (this is FileTooBigMatrixException) {
      final exception = this as FileTooBigMatrixException;
      return L10n.of(
        context,
      ).fileIsTooBigForServer(_formatFileSize(exception.maxFileSize));
    }
    if (this is OtherPartyCanNotReceiveMessages) {
      return L10n.of(context).otherPartyNotLoggedIn;
    }
    if (this is MatrixException) {
      switch ((this as MatrixException).error) {
        case MatrixError.M_FORBIDDEN:
          if (exceptionContext == ExceptionContext.changePassword) {
            return L10n.of(context).passwordIsWrong;
          }
          return L10n.of(context).noPermission;
        case MatrixError.M_LIMIT_EXCEEDED:
          return L10n.of(context).tooManyRequestsWarning;
        // #Pangea
        case MatrixError.M_THREEPID_AUTH_FAILED:
          return L10n.of(context).emailVerificationFailed;
        // Synapse's answer when the emailed link has not been clicked yet:
        // tell the learner to click it, not the server's wording.
        case MatrixError.M_UNAUTHORIZED
            when (this as MatrixException).isEmailLinkNotYetClicked:
          return L10n.of(context).clickOnEmailLinkDesc;
        case MatrixError.M_BAD_STATE:
          if ((this as MatrixException).errorMessage.contains(
            "user who was banned",
          )) {
            return L10n.of(context).cannotJoinBannedRoom;
          }
        case MatrixError.M_BAD_JSON:
          return L10n.of(context).invalidInput;
        // Pangea#
        default:
          if (exceptionContext == ExceptionContext.joinRoom) {
            return L10n.of(context).unableToJoinChat;
          }
          // #Pangea
          if ((this as MatrixException).isRoomGone) {
            return L10n.of(context).unableToJoinChat;
          }
          // Changing a password logs the user out of their other sessions
          // (logout_devices defaults to true server-side). On refresh-token
          // sessions Synapse can also tear down the current session's token,
          // so a follow-up request returns a raw 404 "No row found
          // (access_tokens)" (M_UNKNOWN, not M_UNKNOWN_TOKEN, so soft-logout
          // never catches it). Surface an actionable message instead of the
          // internal DB string. See ansible#191 / client#7670.
          if (exceptionContext == ExceptionContext.changePassword) {
            return L10n.of(context).changePasswordSessionExpired;
          }
          // Pangea#
          return (this as MatrixException).errorMessage;
      }
    }
    if (this is InvalidPassphraseException) {
      return L10n.of(context).wrongRecoveryKey;
    }
    if (this is BadServerLoginTypesException) {
      final serverVersions = (this as BadServerLoginTypesException)
          .serverLoginTypes
          .toString()
          .replaceAll('{', '"')
          .replaceAll('}', '"');
      final supportedVersions = (this as BadServerLoginTypesException)
          .supportedLoginTypes
          .toString()
          .replaceAll('{', '"')
          .replaceAll('}', '"');
      return L10n.of(
        context,
      ).badServerLoginTypesException(serverVersions, supportedVersions);
    }
    if (this is IOException ||
        this is SocketException ||
        this is SyncConnectionException ||
        this is ClientException) {
      return L10n.of(context).noConnectionToTheServer;
    }
    if (this is FormatException &&
        exceptionContext == ExceptionContext.checkHomeserver) {
      return L10n.of(context).doesNotSeemToBeAValidHomeserver;
    }
    if (this is FormatException &&
        exceptionContext == ExceptionContext.checkServerSupportInfo) {
      return L10n.of(context).noContactInformationProvided;
    }
    if (this is String) return toString();
    if (this is UiaException) return toString();

    if (exceptionContext == ExceptionContext.joinRoom) {
      return L10n.of(context).unableToJoinChat;
    }

    Logs().w('Something went wrong: ', this);
    return L10n.of(context).oopsSomethingWentWrong;
  }
}

enum ExceptionContext {
  changePassword,
  checkHomeserver,
  checkServerSupportInfo,
  joinRoom,
}
