import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/token_params/analytics_token.dart';
import 'package:fluffychat/features/navigation/token_params/course_details_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_token.dart';
import 'package:fluffychat/features/navigation/token_params/settings_token.dart';
import 'package:fluffychat/features/navigation/token_params/vocab_analytics_token.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';

void main() {
  List<PanelToken> right(String url) => parseOpenPanels(Uri.parse(url)).right;
  List<PanelToken> left(String url) => parseOpenPanels(Uri.parse(url)).left;

  group('PanelToken.parse / encode', () {
    test('bare type and type:param', () {
      expect(PanelToken.parse('chats'), const ChatsPanelToken());
      expect(
        PanelToken.parse('room:!abc'),
        RoomPanelToken(RoomTokenParam.parse('!abc')),
      );
    });

    test('only the first colon splits, so room ids survive', () {
      // A full id rides the URL percent-encoded; after decode the colon is back.
      final t = PanelToken.parse('room:!abc%3Ahome.server');
      expect(t, RoomPanelToken(RoomTokenParam.parse('!abc:home.server')));
    });

    test('malformed types are rejected', () {
      expect(PanelToken.parse(''), isNull);
      expect(PanelToken.parse('Bad'), isNull); // uppercase
      expect(PanelToken.parse('1abc'), isNull); // leading digit
      expect(PanelToken.parse(':param'), isNull); // empty type
    });

    test('a param its parser cannot read is skipped and reported once', () {
      ErrorHandler.resetReportedOnceKeysForTest();
      addTearDown(ErrorHandler.resetReportedOnceKeysForTest);

      // An invite field with no content after its marker makes the parser
      // read past the end of the field.
      expect(PanelToken.parse('coursepage:invite.'), isNull);
      expect(
        ErrorHandler.reportedOnceKeysForTest,
        contains('panel-token-param-coursepage'),
      );
    });

    test('a param its parser reads is not reported', () {
      ErrorHandler.resetReportedOnceKeysForTest();
      addTearDown(ErrorHandler.resetReportedOnceKeysForTest);

      expect(PanelToken.parse('coursepage:invite'), isNotNull);
      expect(ErrorHandler.reportedOnceKeysForTest, isEmpty);
    });

    test('the blocked-vocab push leaf round-trips (#6803)', () {
      const token = AnalyticsPanelToken(
        AnalyticsTokenParam(
          subpage: ProgressIndicatorEnum.wordsUsed,
          deleted: true,
        ),
      );
      expect(PanelToken.parse(token.encode()), token);

      // The leaf must survive a refresh or a shared link. ProgressIndicatorEnum
      // .fromRoute falls back to wordsUsed for anything it doesn't recognize, so
      // parsing the whole 'vocab/deleted' string would silently drop /deleted
      // and land on the ordinary vocab list.
      final parsed = right('/?right=analytics:vocab%2Fdeleted').single;
      expect(parsed, token);
      expect(parsed.param?.isPushed, isTrue);
    });

    test('a bare analytics param is not a push', () {
      const token = AnalyticsPanelToken(
        AnalyticsTokenParam(subpage: ProgressIndicatorEnum.wordsUsed),
      );
      expect(token.param?.isPushed, isFalse);
      expect(token.popped, isNull);
      expect(right('/?right=analytics:vocab').single, token);
    });

    test('encode round-trips a construct whose value has commas and colons', () {
      final token = VocabAnalyticsPanelToken(
        VocabAnalyticsTokenParam.parse('{"lemma":"a,b","type":"verb"}'),
      );
      final round = PanelToken.parse(token.encode());
      expect(round, token);
      // The raw encoding must not contain a literal comma or the splitter breaks.
      expect(token.encode().contains(','), isFalse);
    });
  });

  group('parseOpenPanels', () {
    test('empty / missing lists', () {
      expect(right('/chats'), isEmpty);
      expect(left('/chats?right=analytics:vocab'), isEmpty);
      expect(right('/'), isEmpty);
    });

    test('order is preserved across the comma list', () {
      final r = right('/chats?right=analytics:vocab,settingspage:style');
      expect(r.map((t) => t.type).toList(), [
        PanelTypesEnum.analytics,
        PanelTypesEnum.settingspage,
      ]);
      expect(r[0].param, isA<AnalyticsTokenParam>());
      expect(r[1].param, isA<SettingsTokenParam>());
    });

    test('an encoded comma inside a param does NOT split the list', () {
      // right=vocab:{"lemma":"a,b"} with the value percent-encoded.
      final encoded = Uri.encodeComponent('{"lemma":"a,b"}');
      final r = right('/chats?right=vocab:$encoded');
      expect(r.length, 1);
      expect(r.single.type, PanelTypesEnum.vocab);
      expect(r.single.param, isA<VocabAnalyticsTokenParam>());
    });

    test('wrong-column tokens are dropped', () {
      expect(right('/chats?right=room:!a'), isEmpty); // room is a left panel
      expect(
        left('/chats?left=analytics:vocab'),
        isEmpty,
      ); // analytics is a right panel
    });

    test('unknown types are dropped', () {
      expect(right('/chats?right=bogus:x,analytics:vocab').map((t) => t.type), [
        PanelTypesEnum.analytics,
      ]);
    });

    test('duplicate (type, param) pairs are deduped (no duplicate keys)', () {
      final r = right('/chats?right=analytics:vocab,analytics:vocab');
      expect(r.length, 1);
    });
  });

  group('parseOpenPanels sibling exclusion', () {
    test('at most one token per sibling group survives (first wins)', () {
      // vocab + grammar both belong to the `detail` group.
      final r = right('/chats?right=vocab:a,grammar:b');
      expect(r.map((t) => t.type).toList(), [PanelTypesEnum.vocab]);
    });

    test('room + session collapse to one live view (liveView group)', () {
      final l = left('/chats?left=room:!a,session:!b');
      expect(l.length, 1);
      expect(l.single.type, PanelTypesEnum.room);
    });

    test(
      'practice takes over the analytics surface (no analytics beside it)',
      () {
        final r = right('/chats?right=practice:vocab,analytics:vocab');
        expect(r.map((t) => t.type).toList(), [PanelTypesEnum.practice]);
      },
    );
  });

  group('orphan course/coursepage tokens (no course context)', () {
    test('a course token with no ?c= is dropped (would render blank)', () {
      // course/coursepage read their space from the ?c= context; without it
      // they have nothing to render, so a hand-edited / stale URL degrades to
      // the map.
      expect(left('/?left=course'), isEmpty);
      expect(left('/?left=coursepage:invite'), isEmpty);
    });

    test('a course token WITH its ?c= context survives', () {
      final l = left('/?c=!s&left=course');
      expect(l.map((t) => t.type).toList(), [PanelTypesEnum.course]);
    });

    test('a coursepage survives when its course context is present', () {
      final l = left('/?c=!s&left=course,coursepage:invite');
      expect(l.map((t) => t.type).toList(), [
        PanelTypesEnum.course,
        PanelTypesEnum.coursepage,
      ]);
    });
  });

  group('SettingsTokenParam fields', () {
    test('the discount page carries a gift link\'s promo code', () {
      final param = SettingsTokenParam.parse('subscription/discount.ABC-12_3');
      expect(param.subpage, SettingsTokenParam.discountPage);
      expect(param.promoCode, 'ABC-12_3');
      expect(param.build(), 'subscription/discount.ABC-12_3');
    });

    test('a bare discount page carries no code', () {
      final param = SettingsTokenParam.parse('subscription/discount');
      expect(param.promoCode, isNull);
      expect(param.build(), 'subscription/discount');
    });

    test('a code survives the field encoding and the URL round trip', () {
      const param = SettingsTokenParam(
        subpage: SettingsTokenParam.discountPage,
        promoCode: 'a.b c',
      );
      expect(SettingsTokenParam.parse(param.build()).promoCode, 'a.b c');
      final tokens = right(PRoutes.giftLink('a.b c'));
      expect(tokens, hasLength(1));
      expect((tokens.single.param as SettingsTokenParam).promoCode, 'a.b c');
    });

    test('the legacy managed token opens the Managed by page', () {
      final param = SettingsTokenParam.parse('managed.x');
      expect(param.subpage, SettingsTokenParam.managedPage);
      expect(param.roomId, 'x');
      expect(param.build(), startsWith('security/managed'));
    });

    test('a page name matches only exactly, not by prefix', () {
      final param = SettingsTokenParam.parse('security/managed-foo.x');
      expect(param.subpage, 'security/managed-foo.x');
      expect(param.roomId, isNull);
      expect(SettingsTokenParam.parse('security/managed.x').roomId, 'x');
    });

    test('the selected page still carries its plan id', () {
      final param = SettingsTokenParam.parse('subscription/selected.plan_1');
      expect(param.planId, 'plan_1');
      expect(param.promoCode, isNull);
      expect(param.build(), 'subscription/selected.plan_1');
    });

    test('popping the discount page drops the code with it', () {
      final token = SettingsPagePanelToken(
        SettingsTokenParam.parse('subscription/discount.ABC'),
      );
      final popped = token.popped?.param;
      expect(popped?.subpage, 'subscription');
      expect(popped?.promoCode, isNull);
    });
  });

  // The example workspace URLs routing.instructions.md carried before its
  // trim (#9609): each one reads as exactly what is on screen.
  group('example workspace URLs', () {
    test('/ is the bare world map', () {
      expect(left('/'), isEmpty);
      expect(right('/'), isEmpty);
      expect(activeSpaceIdFor(Uri.parse('/')), isNull);
    });

    test('the chat list with chat !abc open beside it', () {
      final l = left('/?left=chats,room:!abc');
      expect(l.map((t) => t.type), [PanelTypesEnum.chats, PanelTypesEnum.room]);
      expect((l[1].param as RoomTokenParam).id, '!abc');
    });

    test('inside course !s: the card left, vocabulary analytics right', () {
      const url = '/?c=!s&left=course&right=analytics:vocab';
      expect(activeSpaceIdFor(Uri.parse(url)), '!s');
      expect(left(url).map((t) => t.type), [PanelTypesEnum.course]);
      final summary = right(url).single;
      expect(summary.type, PanelTypesEnum.analytics);
      expect(
        (summary.param as AnalyticsTokenParam).subpage,
        ProgressIndicatorEnum.wordsUsed,
      );
    });

    test('the settings menu, Security beside it, pushed to change-email', () {
      final r = right('/?right=settings,settingspage:security/3pid');
      expect(r.map((t) => t.type), [
        PanelTypesEnum.settings,
        PanelTypesEnum.settingspage,
      ]);
      expect((r[1].param as SettingsTokenParam).subpage, 'security/3pid');
    });

    // #9791: the Chats page became Audio; a link to a page that no longer
    // exists showed the settings menu twice, side by side.
    test('an old Chats page link opens the Audio page', () {
      final r = right('/?right=settings,settingspage:chat');
      expect(r.map((t) => t.type), [
        PanelTypesEnum.settings,
        PanelTypesEnum.settingspage,
      ]);
      expect((r[1].param as SettingsTokenParam).subpage, 'audio');
    });

    test(
      'a link to a settings page that does not exist opens the menu once',
      () {
        for (final page in [
          'nosuchpage',
          'account',
          'security/nosuchpage',
          // Pages that need a field have nothing to show without it.
          'security/managed',
          'subscription/selected',
        ]) {
          expect(
            right('/?right=settings,settingspage:$page').map((t) => t.type),
            [PanelTypesEnum.settings],
            reason: page,
          );
          expect(right('/?right=settingspage:$page').map((t) => t.type), [
            PanelTypesEnum.settings,
          ], reason: '$page without the menu token');
        }
      },
    );

    test('every settings page the app opens is a known page', () {
      for (final page in [
        'learning',
        'style',
        'audio',
        'notifications',
        'devices',
        'subscription',
        'subscription/history',
        'subscription/discount.CODE',
        'subscription/selected.plan_1',
        'security',
        'security/managed.!room',
        'managed.!room',
        'security/password',
        'security/3pid',
        'security/ignorelist',
        'security/ignorelist/@someone:example.org',
        'profile',
        'profile/edit',
      ]) {
        expect(
          SettingsTokenParam.parse(page).isKnownPage,
          isTrue,
          reason: page,
        );
      }
    });

    test('the course card on its More tab, the invite page beside it', () {
      final l = left('/?c=!s&left=course:more,coursepage:invite');
      expect(l.map((t) => t.type), [
        PanelTypesEnum.course,
        PanelTypesEnum.coursepage,
      ]);
      expect(
        (l[0].param as CourseDetailsTokenParam).activeTab,
        SpaceSettingsTabs.more,
      );
      expect(
        (l[1].param as RoomSubpageTokenParam).subpage,
        RoomSubpageEnum.invite,
      );
    });

    test('vocabulary analytics, the adjective "abrigadoro" beside it', () {
      final r = right('/?right=analytics:vocab,vocab:abrigadoro.adj');
      expect(r.map((t) => t.type), [
        PanelTypesEnum.analytics,
        PanelTypesEnum.vocab,
      ]);
      final construct = (r[1].param as VocabAnalyticsTokenParam).constructId;
      expect(construct?.lemma, 'abrigadoro');
      expect(construct?.category, 'adj');
    });
  });
}
