import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/subscription/repo_v2/claim_promo_code_repo.dart';
import 'package:fluffychat/features/subscription/repo_v2/subscription_status_response.dart';
import 'package:fluffychat/features/subscription/repo_v2/validate_promo_code_response.dart';
import 'package:fluffychat/features/subscription/utils/storefront_gate.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/routes/settings/settings_subscription/free_pro_claim.dart';

/// Free-year codes on the discount page (subscriptions.instructions.md § Gift
/// link): where the claim is offered, who is told they already have Pro, how
/// the choreographer's refusals are read, and that expected refusals are not
/// reported as errors.
void main() {
  group('freeProClaimMode', () {
    FreeProClaimMode mode(
      TargetPlatform p,
      PurchasePresentation presentation, {
      bool isWeb = false,
    }) =>
        freeProClaimMode(isWeb: isWeb, platform: p, presentation: presentation);

    test('web and Android claim in place, whatever the storefront', () {
      for (final presentation in PurchasePresentation.values) {
        expect(
          mode(TargetPlatform.android, presentation),
          FreeProClaimMode.inApp,
        );
        expect(
          mode(TargetPlatform.iOS, presentation, isWeb: true),
          FreeProClaimMode.inApp,
        );
      }
    });

    test(
      'iOS claims on the web where steering is allowed, else not at all',
      () {
        expect(
          mode(TargetPlatform.iOS, PurchasePresentation.full),
          FreeProClaimMode.onWeb,
        );
        expect(
          mode(TargetPlatform.iOS, PurchasePresentation.hidden),
          FreeProClaimMode.none,
        );
      },
    );
  });

  group('heldPro', () {
    SubscriptionStatusResponse status(String? type, {String level = 'full'}) =>
        SubscriptionStatusResponse.fromJson({
          'access_level': level,
          'winning': type == null
              ? null
              : {
                  'type': type,
                  'status': 'active',
                  'ends_at': '2027-03-01T00:00:00+00:00',
                  'cancel_at_period_end': false,
                },
          'billing_issue': null,
          'entitlements': [],
          'manage_eligible': false,
          'trial_eligible': false,
          'trial_claimed': true,
          'trial_ends_at': null,
        });

    test('paid, comp and seat hold Pro until their end', () {
      for (final type in ['paid', 'comp', 'seat']) {
        expect(heldPro(status(type))?.until, DateTime.utc(2027, 3, 1));
      }
    });

    test('a trial or no access may claim', () {
      expect(heldPro(status('trial')), isNull);
      expect(heldPro(status(null, level: 'none')), isNull);
      expect(heldPro(null), isNull);
    });
  });

  test(
    'webClaimUrl marks the gift link for the browser and encodes the code',
    () {
      expect(
        webClaimUrl('https://app.pangea.chat/', 'TESOL26-ann2026'),
        'https://app.pangea.chat/gift/TESOL26-ann2026?claim=web',
      );
      expect(
        webClaimUrl('https://app.pangea.chat', 'a b'),
        'https://app.pangea.chat/gift/a%20b?claim=web',
      );
    },
  );

  test('validation response reads the claimable marker', () {
    final claimable = ValidatePromoCodeResponse.fromJson({
      'valid': true,
      'percent_off': 100.0,
      'claimable': true,
      'claim_months': 12,
    });
    expect(claimable.claimable, isTrue);
    expect(claimable.claimMonths, 12);
    final plain = ValidatePromoCodeResponse.fromJson({'valid': true});
    expect(plain.claimable, isFalse);
    expect(plain.claimMonths, isNull);
  });

  group('ClaimPromoCodeErrorParser', () {
    ClaimPromoCodeException parse(int status, Object? body) =>
        ClaimPromoCodeErrorParser().parse(
          http.Response(body == null ? '' : jsonEncode(body), status),
        );

    test('already subscribed carries the end date', () {
      final e = parse(409, {
        'detail': {
          'code': 'already_subscribed',
          'expiresAt': '2027-03-01T00:00:00+00:00',
        },
      });
      expect(e.refusal, ClaimPromoCodeRefusal.alreadySubscribed);
      expect(e.subscribedUntil, DateTime.utc(2027, 3, 1));
    });

    test('a used, invalid or ineligible code is unavailable', () {
      expect(
        parse(409, {
          'detail': {'code': 'already_redeemed'},
        }).refusal,
        ClaimPromoCodeRefusal.codeUnavailable,
      );
      expect(
        parse(422, {
          'detail': {'code': 'promo_not_claimable', 'reason': 'max_redeemed'},
        }).refusal,
        ClaimPromoCodeRefusal.codeUnavailable,
      );
    });

    test('anything else is a failure', () {
      expect(parse(503, null).refusal, ClaimPromoCodeRefusal.failed);
      expect(parse(502, 'oops').refusal, ClaimPromoCodeRefusal.failed);
      expect(
        ClaimPromoCodeErrorParser().parse(Exception('x')).refusal,
        ClaimPromoCodeRefusal.failed,
      );
    });

    test('a failed claim keeps the status-based severity', () {
      expect(
        PangeaHttpException.severityOf(
          const ClaimPromoCodeException(
            ClaimPromoCodeRefusal.failed,
            statusCode: 429,
          ),
        ),
        SentryLevel.warning,
      );
    });

    test('expected refusals are info, failures are errors', () {
      expect(
        PangeaHttpException.severityOf(
          const ClaimPromoCodeException(
            ClaimPromoCodeRefusal.alreadySubscribed,
          ),
        ),
        SentryLevel.info,
      );
      expect(
        PangeaHttpException.severityOf(
          const ClaimPromoCodeException(ClaimPromoCodeRefusal.codeUnavailable),
        ),
        SentryLevel.info,
      );
      expect(
        PangeaHttpException.severityOf(
          const ClaimPromoCodeException(ClaimPromoCodeRefusal.failed),
        ),
        SentryLevel.error,
      );
    });
  });

  test('the request leaves the code out of error reports', () {
    final request = ClaimPromoCodeRequest(userID: '@u:s', code: 'SECRET');
    expect(request.toJson(), {'code': 'SECRET'});
    expect(jsonEncode(request.toReportData()), isNot(contains('SECRET')));
  });
}
